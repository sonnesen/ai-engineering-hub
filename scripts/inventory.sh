#!/usr/bin/env bash
# =============================================================================
# inventory.sh — inventário dos repositórios de $LOCAL_REPOS_DIR, para priorizar trabalho.
#
# Somente leitura: não altera nenhum repositório (nem o .git) e não acessa a rede.
# Para cada repositório Git em $LOCAL_REPOS_DIR (exceto o próprio Hub), levanta:
#   - stack (detect-stack.sh; em monorepo, as stacks dos módulos de 1º nível);
#   - último commit e commits nos últimos 12 meses;
#   - CI configurado, arquivos de teste e sensores configurados (run-sensors.sh --dry-run);
#   - observações: sem remoto origin, sem wrapper Maven/Gradle, sem lockfile, alterações locais.
# Imprime em Markdown: resumo, listas de prioridades e a tabela completa (mais recente primeiro).
#
# Uso:
#   scripts/inventory.sh > inventario.md
#
# Configuração: LOCAL_REPOS_DIR (ambiente > .env do Hub > pasta que contém o Hub).
# =============================================================================
set -uo pipefail
shopt -s extglob  # padrões @(...) no compgen

HUB_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SENSORS="$HUB_ROOT/scripts/run-sensors.sh"

warn() { printf '\033[1;33m[inventário]\033[0m %s\n' "$*" >&2; }

case "${1:-}" in
  "") ;;
  -h|--help) sed -n '/^# Uso:/,/^# ====/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' | sed '$d'; exit 0 ;;
  *) echo "Uso: $(basename "$0")" >&2; exit 2 ;;
esac

# shellcheck source=lib/config.sh
source "$HUB_ROOT/scripts/lib/config.sh"
# shellcheck source=lib/detect-stack.sh
source "$HUB_ROOT/scripts/lib/detect-stack.sh"

[[ -d "$LOCAL_REPOS_DIR" ]] || { warn "LOCAL_REPOS_DIR não existe: $LOCAL_REPOS_DIR"; exit 2; }
HUB_REAL="$(realpath "$HUB_ROOT")"

# "java-core java-spring" -> "java-spring"; "java-core" sozinho fica.
compact_stack() { sed -E 's/java-core (java-)/\1/g' <<< "$1"; }

# Sensores configurados/total no plano do run-sensors.sh (vazio se não houver plano).
sensor_counts() {
  local plan
  plan="$("$SENSORS" "$1" --dry-run 2>/dev/null)" || return 0
  printf '%s/%s' "$(grep -cv $'\t— (não configurado' <<< "$plan")" "$(grep -c . <<< "$plan")"
}

TEST_FIND=(
  \( -name .git -o -name node_modules -o -name target -o -name build -o -name dist -o -name .venv \
     -o -name vendor -o -name .gradle \) -prune -o -type f
  \( -path '*/src/test/*' -o -name 'test_*.py' -o -name '*_test.py' -o -name '*.test.[jt]s' -o -name '*.test.[jt]sx'
     -o -name '*.spec.[jt]s' -o -name '*.spec.[jt]sx' -o -name '*_test.go' -o -name '*Tests.cs' \) -print
)

ci_of() {
  if compgen -G "$1/.github/workflows/*.y*ml" >/dev/null; then echo "GitHub Actions"
  elif [[ -f "$1/.gitlab-ci.yml" ]]; then echo "GitLab CI"
  elif [[ -f "$1/Jenkinsfile" ]]; then echo "Jenkins"
  elif [[ -f "$1/azure-pipelines.yml" ]]; then echo "Azure Pipelines"
  else echo "não"; fi
}

notes_of() {  # <dir>
  local dir="$1" notes=() url
  url="$(git -C "$dir" remote get-url origin 2>/dev/null)" || notes+=("sem origin")
  [[ -n "${url:-}" && "$url" != *github.com* ]] && notes+=("origin fora do GitHub")
  if [[ -f "$dir/pom.xml" && ! -f "$dir/mvnw" ]]; then notes+=("sem mvnw"); fi
  if { [[ -f "$dir/build.gradle" || -f "$dir/build.gradle.kts" || -f "$dir/settings.gradle" \
          || -f "$dir/settings.gradle.kts" ]]; } && [[ ! -f "$dir/gradlew" ]]; then notes+=("sem gradlew"); fi
  if [[ -f "$dir/package.json" ]] && ! compgen -G "$dir/@(package-lock.json|pnpm-lock.yaml|yarn.lock|bun.lock*)" >/dev/null
  then notes+=("sem lockfile"); fi
  # --no-optional-locks: o status não regrava o índice (.git/index) do repositório.
  [[ -n "$(git -C "$dir" --no-optional-locks status --porcelain 2>/dev/null | head -1)" ]] && notes+=("alterações locais")
  local IFS=","; echo "${notes[*]}" | sed 's/,/, /g'
}
PROGRESS=false; [[ -t 2 ]] && PROGRESS=true  # progresso só em terminal

ROWS=()        # data<TAB>linha markdown (para ordenar)
NO_GIT=()
declare -A BY_STACK=()
ACTIVE_NO_CI=() ACTIVE_NO_TESTS=() LOCAL_CHANGES=() NO_SENSORS=()
total=0 active=0
since="$(date -d '12 months ago' +%Y-%m-%d 2>/dev/null || date -v-12m +%Y-%m-%d)"

for dir in "$LOCAL_REPOS_DIR"/*/; do
  dir="${dir%/}"; name="$(basename "$dir")"
  [[ "$(realpath "$dir")" == "$HUB_REAL" ]] && continue
  if [[ ! -e "$dir/.git" ]]; then NO_GIT+=("$name"); continue; fi
  total=$((total + 1))
  $PROGRESS && printf '\r\033[K[inventário] %d: %s' "$total" "$name" >&2

  last="$(git -C "$dir" log -1 --format=%cs 2>/dev/null)"; last="${last:--}"
  recent="$(git -C "$dir" rev-list --count --since="$since" HEAD 2>/dev/null || echo 0)"

  stack="$(detect_stack "$dir")" unsupported="$(detect_unsupported "$dir")" sensors="" category=""
  if [[ "$stack" != "desconhecida" ]]; then
    category="$(compact_stack "$stack")"
    stack_cell="$category${unsupported:+ + $unsupported}"
    sensors="$(sensor_counts "$dir")"
  elif [[ -n "$unsupported" ]]; then
    category="sem guia: $unsupported"; stack_cell="$unsupported (sem guia)"
  else
    modules="$(detect_modules "$dir")"
    if [[ -n "$modules" ]]; then
      category="monorepo"
      # Um rótulo por módulo (stack compacta ou a stack sem guia), contando os repetidos: "java-spring×3, go".
      stack_cell="monorepo: $(while IFS=$'\t' read -r _ module_stack module_unsupported; do
          label="$(compact_stack "$module_stack")"; echo "${label:-$module_unsupported}"
        done <<< "$modules" | sort | uniq -c | sort -k1,1nr -k2 \
        | awk '{printf "%s%s%s", sep, $2, ($1 > 1 ? "×" $1 : ""); sep=", "}')"
      configured=0 planned=0
      while IFS=$'\t' read -r module _; do
        counts="$(sensor_counts "$dir/$module")"
        [[ -n "$counts" ]] || continue
        configured=$((configured + ${counts%/*})); planned=$((planned + ${counts#*/}))
      done <<< "$modules"
      [[ $planned -gt 0 ]] && sensors="$configured/$planned"
    else
      category="desconhecida"; stack_cell="desconhecida"
    fi
  fi
  BY_STACK["$category"]=$(( ${BY_STACK["$category"]:-0} + 1 ))

  ci="$(ci_of "$dir")"
  tests="$(find "$dir" "${TEST_FIND[@]}" 2>/dev/null | wc -l | tr -d ' ')"
  repo_notes="$(notes_of "$dir")"

  if [[ "$recent" -gt 0 ]]; then
    active=$((active + 1))
    [[ "$ci" == "não" ]] && ACTIVE_NO_CI+=("$name")
    [[ "$tests" -eq 0 ]] && ACTIVE_NO_TESTS+=("$name")
  fi
  [[ "$repo_notes" == *"alterações locais"* ]] && LOCAL_CHANGES+=("$name")
  [[ "${sensors%/*}" == "0" ]] && NO_SENSORS+=("$name")

  ROWS+=("$last"$'\t'"| $name | $stack_cell | $last | $recent | $ci | $([[ $tests -gt 0 ]] && echo "$tests arq." || echo "não") | ${sensors:--} | ${repo_notes:-} |")
done
$PROGRESS && printf '\r\033[K' >&2

join() { local IFS=","; echo "$*" | sed 's/,/, /g'; }

echo "# Inventário de repositórios"
echo
echo "Gerado em $(date +%Y-%m-%d) a partir de \`$LOCAL_REPOS_DIR\` por \`scripts/inventory.sh\` (somente leitura)."
echo
echo "## Resumo"
echo
echo "- **$total** repositórios Git; **$active** com commits nos últimos 12 meses (desde $since)."
[[ ${#NO_GIT[@]} -gt 0 ]] && echo "- ${#NO_GIT[@]} pastas sem Git (ignoradas): $(join "${NO_GIT[@]}")."
echo
echo "| Stack | Repositórios |"
echo "|---|---|"
for key in "${!BY_STACK[@]}"; do printf '%s\t%s\n' "${BY_STACK[$key]}" "$key"; done | sort -t$'\t' -k1,1nr -k2,2 \
  | while IFS=$'\t' read -r n key; do echo "| $key | $n |"; done
echo
echo "## Pontos de atenção"
echo
echo "- **Ativos sem CI** (${#ACTIVE_NO_CI[@]}): $(join "${ACTIVE_NO_CI[@]}")"
echo "- **Ativos sem arquivos de teste** (${#ACTIVE_NO_TESTS[@]}): $(join "${ACTIVE_NO_TESTS[@]}")"
echo "- **Com plano, mas nenhum sensor configurado** (${#NO_SENSORS[@]}): $(join "${NO_SENSORS[@]}")"
echo "- **Com alterações locais não commitadas** (${#LOCAL_CHANGES[@]}): $(join "${LOCAL_CHANGES[@]}")"
echo
echo "## Repositórios"
echo
echo "Sensores = configurados/previstos no plano do \`run-sensors.sh\` (em monorepo, soma dos módulos)."
echo
echo "| Repositório | Stack | Último commit | Commits 12m | CI | Testes | Sensores | Observações |"
echo "|---|---|---|---|---|---|---|---|"
if [[ ${#ROWS[@]} -gt 0 ]]; then
  printf '%s\n' "${ROWS[@]}" | sort -t$'\t' -k1,1r | cut -f2-
fi
