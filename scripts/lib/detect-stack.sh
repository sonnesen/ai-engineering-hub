#!/usr/bin/env bash
# =============================================================================
# detect-stack.sh — funções de detecção de stack usadas pelo prepare-workspace.sh.
#
# Carregue com `source`; não executa nada sozinho. Uso:
#   source scripts/lib/detect-stack.sh
#   detect_stack <diretório>   # imprime as stacks separadas por espaço ou "desconhecida"
#
# Regras em AGENTS.md §2. Testes em tests/detect_stack_test.sh.
# =============================================================================

# Procura um termo nos arquivos de build Java (todos os módulos + version catalog do Gradle).
java_build_contains() {
  local dir="$1" term="$2"
  grep -rqs \
    --include=pom.xml --include='build.gradle' --include='build.gradle.kts' \
    --include='settings.gradle*' --include='libs.versions.toml' --include='gradle.properties' \
    --exclude-dir=.git --exclude-dir=node_modules --exclude-dir=target \
    --exclude-dir=build --exclude-dir=.gradle --exclude-dir=.mvn \
    -e "$term" "$dir"
}

# Java: java-core sempre + guia(s) do framework detectado (ver AGENTS.md §2).
detect_java_stacks() {
  local dir="$1" stacks=("java-core")
  java_build_contains "$dir" 'spring-boot' && stacks+=("java-spring")
  java_build_contains "$dir" 'quarkus'     && stacks+=("java-quarkus")
  java_build_contains "$dir" 'micronaut'   && stacks+=("java-micronaut")
  echo "${stacks[*]}"
}

detect_stack() {
  local dir="$1" stacks=()
  if [[ -f "$dir/pom.xml" || -f "$dir/build.gradle" || -f "$dir/build.gradle.kts" ]]; then
    local java_stacks
    read -r -a java_stacks <<< "$(detect_java_stacks "$dir")"
    stacks+=("${java_stacks[@]}")
  fi
  if [[ -f "$dir/pyproject.toml" || -f "$dir/setup.py" || -f "$dir/setup.cfg" ]] \
     || compgen -G "$dir/requirements*.txt" >/dev/null; then
    stacks+=("python")
  fi
  # TypeScript: tsconfig*.json na raiz ou dependência "typescript"; senão, package.json é JavaScript.
  if compgen -G "$dir/tsconfig*.json" >/dev/null \
     || { [[ -f "$dir/package.json" ]] && grep -q '"typescript"[[:space:]]*:' "$dir/package.json"; }; then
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
