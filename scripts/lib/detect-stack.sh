#!/usr/bin/env bash
# =============================================================================
# detect-stack.sh — funções de detecção de stack usadas pelo prepare-workspace.sh.
#
# Requer bash (usa read -a, compgen e arrays). Carregue com `source`; não executa
# nada sozinho. Uso:
#   source scripts/lib/detect-stack.sh
#   detect_stack <dir>        # stacks com guia em stacks/, separadas por espaço, ou "desconhecida"
#   detect_unsupported <dir>  # stacks reconhecidas, mas sem guia (android, go, dotnet, html-estatico)
#   detect_modules <dir>      # uma linha por subpasta de 1º nível com stack: <pasta>\t<com guia>\t<sem guia>
#
# As três olham só o diretório informado (detect_stack inclui os módulos Java filhos e, em
# workspaces de Node, os pacotes, para decidir entre TypeScript e JavaScript).
# Regras em AGENTS.md §2. Testes em tests/detect_stack_test.sh.
# =============================================================================

# Carregada fora do bash (ex.: `source` no zsh), pararia adiante com erros confusos.
if [ -z "${BASH_VERSION:-}" ]; then
  echo "scripts/lib/detect-stack.sh requer bash: carregue-a de um script bash (ex.: bash -c 'source scripts/lib/detect-stack.sh; ...')." >&2
  return 1 2>/dev/null || exit 1
fi

# Subpastas ignoradas por detect_modules (dependências, saídas de build, IDE, CI).
DETECT_SKIP_DIRS=" node_modules target build dist out vendor bin obj docs "

# Imprime um arquivo de build sem os comentários, para que um framework só citado em comentário
# não conte (ex.: pom.xml de uma SPI do Keycloak que explica um bug do Quarkus). pom.xml: <!-- -->;
# Gradle: /* */ e // (só no início da linha ou após espaço, para não cortar "https://" nem
# padrões como '**/*.java'); .toml e .properties: linhas iniciadas por #.
strip_build_comments() {
  local file="$1" mode="c"
  case "$file" in
    *.xml) mode="xml" ;;
    *.toml|*.properties) mode="hash" ;;
  esac
  awk -v mode="$mode" '
    mode == "hash" { if ($0 !~ /^[[:space:]]*#/) print; next }
    {
      line = $0; out = ""
      while (1) {
        if (incomment) {
          i = index(line, mode == "xml" ? "-->" : "*/")
          if (!i) { line = ""; break }
          line = substr(line, i + (mode == "xml" ? 3 : 2)); incomment = 0
        }
        if (mode == "xml") { i = index(line, "<!--"); skip = 4 }
        else if (match(line, /(^|[[:space:]])\/\*/)) { i = RSTART + RLENGTH - 2; skip = 2 }
        else i = 0
        if (!i) { out = out line; break }
        out = out substr(line, 1, i - 1); line = substr(line, i + skip); incomment = 1
      }
      if (mode == "c") sub(/(^|[[:space:]])\/\/.*/, "", out)
      print out
    }' "$file"
}

# Procura um termo nos arquivos de build Java (todos os módulos + version catalog do Gradle),
# fora de comentários.
java_build_contains() {
  local dir="$1" term="$2" file
  while IFS= read -r -d '' file; do
    # grep sem -q: lê toda a saída, sem SIGPIPE no awk (falso negativo com pipefail).
    strip_build_comments "$file" | grep -e "$term" >/dev/null && return 0
  done < <(grep -rlsZ \
    --include=pom.xml --include='build.gradle' --include='build.gradle.kts' \
    --include='settings.gradle*' --include='libs.versions.toml' --include='gradle.properties' \
    --exclude-dir=.git --exclude-dir=node_modules --exclude-dir=target \
    --exclude-dir=build --exclude-dir=.gradle --exclude-dir=.mvn \
    -e "$term" "$dir")
  return 1
}

# Arquivo de build Java na raiz (inclui settings.gradle de multi-módulo Gradle sem build.gradle na raiz).
has_java_build() {
  local dir="$1"
  [[ -f "$dir/pom.xml" || -f "$dir/build.gradle" || -f "$dir/build.gradle.kts" \
     || -f "$dir/settings.gradle" || -f "$dir/settings.gradle.kts" ]]
}

# App Android (Gradle, mas os sensores e padrões de java-core.md não se aplicam): manifesto no
# módulo app/ ou na raiz. Biblioteca Java com módulos Android (ex.: grpc-java) continua Java.
is_android() {
  has_java_build "$1" \
    && [[ -f "$1/app/src/main/AndroidManifest.xml" || -f "$1/src/main/AndroidManifest.xml" ]]
}

# Java: java-core sempre + guia(s) do framework detectado (ver AGENTS.md §2).
detect_java_stacks() {
  local dir="$1" stacks=("java-core")
  java_build_contains "$dir" 'spring-boot' && stacks+=("java-spring")
  java_build_contains "$dir" 'quarkus'     && stacks+=("java-quarkus")
  java_build_contains "$dir" 'micronaut'   && stacks+=("java-micronaut")
  echo "${stacks[*]}"
}

# Workspaces de Node (npm/yarn: "workspaces" no package.json; pnpm: pnpm-workspace.yaml) em que o
# TypeScript está só nos pacotes: procura tsconfig*.json ou a dependência "typescript" num package.json
# até 3 níveis abaixo (cobre server/ e packages/web/), ignorando node_modules, .git e saídas de build.
node_workspaces_use_typescript() {
  local dir="$1" file
  grep -qs '"workspaces"[[:space:]]*:' "$dir/package.json" || [[ -f "$dir/pnpm-workspace.yaml" ]] || return 1
  while IFS= read -r -d '' file; do
    case "$(basename "$file")" in
      tsconfig*.json) return 0 ;;
      package.json) grep -qs '"typescript"[[:space:]]*:' "$file" && return 0 ;;
    esac
  done < <(find "$dir" -maxdepth 3 \( -name node_modules -o -name .git -o -name dist -o -name build \) -prune \
             -o -type f \( -name 'tsconfig*.json' -o -name package.json \) -print0)
  return 1
}

detect_stack() {
  local dir="$1" stacks=()
  if has_java_build "$dir" && ! is_android "$dir"; then
    local java_stacks
    read -r -a java_stacks <<< "$(detect_java_stacks "$dir")"
    stacks+=("${java_stacks[@]}")
  fi
  # Python: manifestos (inclusive Pipfile do Pipenv) ou manage.py de um projeto Django sem manifesto.
  if [[ -f "$dir/pyproject.toml" || -f "$dir/setup.py" || -f "$dir/setup.cfg" || -f "$dir/Pipfile" ]] \
     || compgen -G "$dir/requirements*.txt" >/dev/null \
     || grep -qs DJANGO_SETTINGS_MODULE "$dir/manage.py"; then
    stacks+=("python")
  fi
  # TypeScript: tsconfig*.json na raiz, dependência "typescript" ou, em workspaces, nos pacotes;
  # senão, package.json é JavaScript.
  if compgen -G "$dir/tsconfig*.json" >/dev/null \
     || { [[ -f "$dir/package.json" ]] && grep -q '"typescript"[[:space:]]*:' "$dir/package.json"; } \
     || { [[ -f "$dir/package.json" ]] && node_workspaces_use_typescript "$dir"; }; then
    stacks+=("typescript")
  elif [[ -f "$dir/package.json" ]]; then
    stacks+=("javascript")
  fi
  if [[ ${#stacks[@]} -eq 0 ]]; then
    echo "desconhecida"
  else
    echo "${stacks[*]}"
  fi
}

# Stacks reconhecidas que não têm guia: o agente não deve seguir sem confirmar com o usuário.
detect_unsupported() {
  local dir="$1" others=()
  is_android "$dir" && others+=("android")
  [[ -f "$dir/go.mod" ]] && others+=("go")
  if compgen -G "$dir/*.csproj" >/dev/null || compgen -G "$dir/*.sln" >/dev/null \
     || compgen -G "$dir/*.fsproj" >/dev/null; then
    others+=("dotnet")
  fi
  # Site estático: index.html na raiz e nenhuma outra stack.
  if [[ ${#others[@]} -eq 0 && -f "$dir/index.html" && "$(detect_stack "$dir")" == "desconhecida" ]]; then
    others+=("html-estatico")
  fi
  echo "${others[*]}"
}

detect_modules() {
  local dir="$1" sub name stacks unsupported
  for sub in "$dir"/*/; do
    [[ -d "$sub" ]] || continue
    name="$(basename "$sub")"
    [[ "$name" == .* || "$DETECT_SKIP_DIRS" == *" $name "* ]] && continue
    stacks="$(detect_stack "$sub")"
    unsupported="$(detect_unsupported "$sub")"
    [[ "$stacks" == "desconhecida" ]] && stacks=""
    if [[ -n "$stacks" || -n "$unsupported" ]]; then
      printf '%s\t%s\t%s\n' "$name" "$stacks" "$unsupported"
    fi
  done
}
