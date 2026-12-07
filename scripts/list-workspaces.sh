#!/usr/bin/env bash
# =============================================================================
# list-workspaces.sh — lista os workspaces em workspace/ e o que falta para removê-los.
#
# Somente leitura. Para cada workspace/<repo>-<branch>, mostra:
#   - modo (worktree ou clone) e branch;
#   - pendências que o cleanup-workspace.sh recusaria perder: alterações não
#     commitadas, commits que não estão em nenhum remoto e, em clone, stash;
#   - estado do PR da branch (via gh; "-" com --no-pr ou sem gh autenticado);
#   - última execução do run-sensors.sh (workspace/.sensors/<workspace>), com as
#     regressões em relação à baseline e o limite de 3 tentativas atingido, se houver.
# No fim, sugere o cleanup dos workspaces com PR mergeado/fechado e sem pendências (mergeado em
# worktree: com --delete-branch) e resume o registro de auditoria do hook (workspace/.logs/guardrails.jsonl): negadas e confirmações pedidas.
#
# Uso:
#   scripts/list-workspaces.sh [--no-pr]
# =============================================================================
set -uo pipefail

HUB_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORKSPACE_DIR="$HUB_ROOT/workspace"

CHECK_PR=true
case "${1:-}" in
  "") ;;
  --no-pr) CHECK_PR=false ;;
  -h|--help) sed -n '/^# Uso:/,/^# ====/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' | sed '$d'; exit 0 ;;
  *) echo "Uso: $(basename "$0") [--no-pr]" >&2; exit 2 ;;
esac

if $CHECK_PR && ! { command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; }; then
  printf '\033[1;33m[workspaces]\033[0m %s\n' "GitHub CLI ausente ou não autenticado: estado dos PRs omitido." >&2
  CHECK_PR=false
fi

guardrails_summary() {  # resumo do registro de auditoria do hook, se houver
  local log="$WORKSPACE_DIR/.logs/guardrails.jsonl" denies asks since
  [[ -s "$log" ]] || return 0
  denies="$(grep -c '"decision": "deny"' "$log")"
  asks="$(grep -c '"decision": "ask"' "$log")"
  since="$(head -1 "$log" | sed -nE 's/.*"ts": "([0-9-]{10})T.*/\1/p')"
  echo
  echo "Guardrails desde ${since:-?}: $(plural "$denies" negada negadas), $(plural "$asks" confirmação confirmações) pedidas (workspace/.logs/guardrails.jsonl)."
}

count_lines() { if [[ -z "$1" ]]; then echo 0; else printf '%s\n' "$1" | wc -l | tr -d ' '; fi; }
plural() { [[ "$1" -eq 1 ]] && printf '%s %s' "$1" "$2" || printf '%s %s' "$1" "$3"; }

pending_of() {  # <dir> <modo>
  local dir="$1" mode="$2" parts=() n head=()
  n="$(count_lines "$(git -C "$dir" status --porcelain 2>/dev/null)")"
  [[ "$n" -gt 0 ]] && parts+=("$(plural "$n" alteração alterações)")
  git -C "$dir" rev-parse --verify --quiet HEAD >/dev/null && head=(HEAD)
  if [[ ${#head[@]} -gt 0 ]]; then
    n="$(count_lines "$(git -C "$dir" log --oneline HEAD --not --remotes 2>/dev/null)")"
    [[ "$n" -gt 0 ]] && parts+=("$(plural "$n" "commit não enviado" "commits não enviados")")
  fi
  if [[ "$mode" == "clone" ]]; then  # numa worktree, o stash é do repositório local, não do workspace
    n="$(count_lines "$(git -C "$dir" stash list 2>/dev/null)")"
    [[ "$n" -gt 0 ]] && parts+=("$(plural "$n" stash stashes)")
  fi
  if [[ ${#parts[@]} -eq 0 ]]; then echo "nenhuma"; else local IFS=","; echo "${parts[*]}" | sed 's/,/, /g'; fi
}

pr_of() {  # <dir> <branch>
  $CHECK_PR || { echo "-"; return; }
  [[ -n "$2" ]] || { echo "-"; return; }
  local pr
  pr="$(cd "$1" && gh pr list --head "$2" --state all --limit 1 --json number,state \
          --jq '.[0] | "#\(.number) \(.state)"' 2>/dev/null)" || { echo "?"; return; }
  case "$pr" in
    "" | "null"*) echo "sem PR" ;;
    *" OPEN") echo "${pr% *} aberto" ;;
    *" MERGED") echo "${pr% *} mergeado" ;;
    *" CLOSED") echo "${pr% *} fechado" ;;
    *) echo "$pr" ;;
  esac
}

sensors_of() {  # <nome do workspace> -> resumo da última execução do run-sensors.sh
  local tsv green=0 red=0 total=0 result
  tsv="$(find "$WORKSPACE_DIR/.sensors/$1" -name resultados.tsv 2>/dev/null | sort | tail -1)"
  [[ -n "$tsv" ]] || { echo "-"; return; }
  while IFS=$'\t' read -r _ _ result _; do
    case "$result" in
      "não configurado"*) continue ;;
      verde*) green=$((green + 1)) ;;
      *) red=$((red + 1)) ;;
    esac
    total=$((total + 1))
  done < "$tsv"
  local when regressions="" n
  when="$(basename "$(dirname "$tsv")")"
  if [[ -s "$(dirname "$tsv")/regressoes.tsv" ]]; then
    n="$(count_lines "$(cat "$(dirname "$tsv")/regressoes.tsv")")"
    regressions=", $(plural "$n" regressão regressões)"
  fi
  [[ -s "$(dirname "$tsv")/limite.tsv" ]] && regressions+=", limite de tentativas atingido"
  if [[ $total -eq 0 ]]; then echo "nenhum configurado$regressions ($when)"
  elif [[ $red -eq 0 ]]; then echo "verde $green/$total$regressions ($when)"
  else echo "vermelho $red/$total$regressions ($when)"; fi
}

rows=() removable=()
for dir in "$WORKSPACE_DIR"/*/; do
  [[ -d "$dir" ]] || continue
  dir="${dir%/}"; name="$(basename "$dir")"
  if [[ -f "$dir/.git" ]]; then mode="worktree"
  elif [[ -d "$dir/.git" ]]; then mode="clone"
  else rows+=("$name"$'\t'"?"$'\t'"-"$'\t'"não é worktree nem clone"$'\t'"-"$'\t'"-"); continue
  fi
  branch="$(git -C "$dir" branch --show-current 2>/dev/null)"
  pending="$(pending_of "$dir" "$mode")"
  pr="$(pr_of "$dir" "$branch")"
  rows+=("$name"$'\t'"$mode"$'\t'"${branch:-(destacado)}"$'\t'"$pending"$'\t'"$pr"$'\t'"$(sensors_of "$name")")
  # PR mergeado numa worktree: a branch local também sai (o cleanup confere que os commits estão no remoto).
  if [[ "$pending" == "nenhuma" && "$pr" == *mergeado && "$mode" == "worktree" ]]; then
    removable+=("$name --yes --delete-branch")
  elif [[ "$pending" == "nenhuma" && ( "$pr" == *mergeado || "$pr" == *fechado ) ]]; then
    removable+=("$name --yes")
  fi
done

if [[ ${#rows[@]} -eq 0 ]]; then
  echo "Nenhum workspace em $WORKSPACE_DIR."
  guardrails_summary
  exit 0
fi

{
  printf 'WORKSPACE\tMODO\tBRANCH\tPENDÊNCIAS\tPR\tSENSORES\n'
  printf '%s\n' "${rows[@]}"
} | if command -v column >/dev/null 2>&1; then column -t -s $'\t'; else cat; fi

if [[ ${#removable[@]} -gt 0 ]]; then
  echo
  echo "PR mergeado/fechado e sem pendências; podem ser removidos:"
  for name in "${removable[@]}"; do
    echo "  scripts/cleanup-workspace.sh workspace/$name"
  done
fi
guardrails_summary
