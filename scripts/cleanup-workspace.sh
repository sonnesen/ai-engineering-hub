#!/usr/bin/env bash
# =============================================================================
# cleanup-workspace.sh — remove com segurança um workspace criado por
# prepare-workspace.sh.
#
#   - Worktree  (workspace/<x>/.git é ARQUIVO): `git worktree remove`
#     + `git worktree prune` no repositório principal. A branch é preservada
#     (pode haver PR aberto).
#   - Clone     (workspace/<x>/.git é DIRETÓRIO): remove a pasta.
#
# Trabalho pendente RECUSA a remoção (mesmo com --yes), a menos que --force:
#   - worktree: alterações não commitadas (inclui arquivos novos);
#   - clone: alterações não commitadas, commits não enviados a nenhum remoto
#     e entradas de stash (tudo isso se perde com a pasta);
#   - ambos: commits não enviados dentro de submódulos.
#
# Também remove os resultados do run-sensors.sh desse workspace (workspace/.sensors/<x>).
# Só remove caminhos que estejam estritamente dentro de <hub>/workspace/.
#
# Uso:
#   scripts/cleanup-workspace.sh <nome-do-repo> <nome-da-branch> [--yes] [--force]
#   scripts/cleanup-workspace.sh <caminho-do-workspace>         [--yes] [--force]
# =============================================================================
set -euo pipefail

HUB_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORKSPACE_DIR="$HUB_ROOT/workspace"

log()  { printf '\033[1;34m[cleanup]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[cleanup]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[cleanup] ERRO:\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<EOF
Uso:
  $(basename "$0") <nome-do-repo> <nome-da-branch> [--yes]
  $(basename "$0") <caminho-do-workspace> [--yes]

  --yes, -y   Não pede confirmação (não autoriza perder trabalho pendente).
  --force     Remove mesmo com trabalho pendente (alterações não commitadas,
              commits não enviados, stash). O trabalho é DESCARTADO.
EOF
}

# --- Argumentos --------------------------------------------------------------
ASSUME_YES=false
FORCE=false
ARGS=()
for arg in "$@"; do
  case "$arg" in
    -y|--yes) ASSUME_YES=true ;;
    --force) FORCE=true ;;
    -h|--help) usage; exit 0 ;;
    *) ARGS+=("$arg") ;;
  esac
done

case ${#ARGS[@]} in
  1) TARGET="${ARGS[0]}" ;;
  2) TARGET="$WORKSPACE_DIR/${ARGS[0]}-${ARGS[1]//\//-}" ;;
  *) usage >&2; exit 2 ;;
esac

# shellcheck source=lib/require-git.sh
source "$HUB_ROOT/scripts/lib/require-git.sh"
require_git

[[ -d "$WORKSPACE_DIR" ]] || die "Diretório workspace/ não existe: $WORKSPACE_DIR"
[[ -e "$TARGET" ]] || die "Workspace não encontrado: $TARGET"

# --- Guardrail: o alvo precisa estar estritamente dentro de workspace/ -------
WS_REAL="$(realpath "$WORKSPACE_DIR")"
TARGET_REAL="$(realpath "$TARGET")"
case "$TARGET_REAL" in
  "$WS_REAL"/*) ;;
  *) die "Recusado: '$TARGET_REAL' não está dentro de '$WS_REAL'." ;;
esac
[[ "$TARGET_REAL" != "$WS_REAL" ]] || die "Recusado: não é permitido remover o próprio workspace/."
# Apenas o primeiro nível (workspace/<repo>-<branch>)
[[ "$(dirname "$TARGET_REAL")" == "$WS_REAL" ]] \
  || die "Recusado: informe a raiz do workspace (workspace/<repo>-<branch>), não um subdiretório."

# Branches diferentes podem gerar a mesma pasta ('/' vira '-': feat/a-b e feat-a/b → <repo>-feat-a-b).
# Com <repo> <branch>, só remove se a pasta for mesmo dessa branch.
if [[ ${#ARGS[@]} -eq 2 && -e "$TARGET_REAL/.git" ]]; then
  WORKSPACE_BRANCH="$(git -C "$TARGET_REAL" branch --show-current 2>/dev/null || true)"
  if [[ -n "$WORKSPACE_BRANCH" && "$WORKSPACE_BRANCH" != "${ARGS[1]}" ]]; then
    die "Recusado: $TARGET_REAL é o workspace da branch '$WORKSPACE_BRANCH', não de '${ARGS[1]}' (nomes que geram a mesma pasta). Para removê-lo, use: $(basename "$0") ${ARGS[0]} $WORKSPACE_BRANCH"
  fi
fi

# Resultados do scripts/run-sensors.sh deste workspace (workspace/.sensors/<workspace>).
remove_sensor_results() {
  local results
  results="$WS_REAL/.sensors/$(basename "$TARGET_REAL")"
  if [[ -d "$results" ]]; then
    rm -rf -- "$results"
    log "Resultados dos sensores removidos: $results"
  fi
}

confirm() {
  $ASSUME_YES && return 0
  local answer
  # Sem entrada (ex.: `! comando` no Claude Code ou stdin em /dev/null), a pergunta não tem quem a
  # responda: falha com a saída, em vez de um "Cancelado." que parece decisão do usuário.
  if ! read -r -p "$1 [s/N] " answer; then
    printf '\n' >&2
    die "Sem entrada para confirmar (terminal não interativo). Para remover sem pergunta, repita com --yes."
  fi
  [[ "$answer" =~ ^[sSyY]$ ]]
}

# Trabalho que seria perdido; cada item é um bloco de texto para o relatório.
PENDING=()

pending_add() {  # <título> <detalhes>
  local details
  details="$(printf '%s\n' "$2" | head -n 20)"
  [[ "$(printf '%s\n' "$2" | wc -l)" -gt 20 ]] && details+=$'\n  ...'
  PENDING+=("$1:"$'\n'"$(printf '%s\n' "$details" | sed 's/^/    /')")
}

check_uncommitted() {
  local status
  status="$(git -C "$1" status --porcelain)"
  [[ -z "$status" ]] || pending_add "Alterações não commitadas (inclui arquivos novos)" "$status"
}

# Só para clone: commits de qualquer branch local (ou HEAD destacado) que não
# estão em nenhum remoto, e entradas de stash.
check_clone_only() {
  local unpushed stash head=()
  git -C "$1" rev-parse --verify --quiet HEAD >/dev/null && head=(HEAD)  # repo sem commits não tem HEAD
  unpushed="$(git -C "$1" log --oneline --branches ${head[@]+"${head[@]}"} --not --remotes)"
  [[ -z "$unpushed" ]] || pending_add "Commits não enviados a nenhum remoto" "$unpushed"
  stash="$(git -C "$1" stash list)"
  [[ -z "$stash" ]] || pending_add "Entradas de stash" "$stash"
}

# Worktree e clone: commits feitos dentro de submódulos e não enviados. O repositório do submódulo
# fica dentro do .git do workspace (.git/worktrees/<x>/modules ou .git/modules) e some com ele.
check_submodules() {
  [[ -f "$1/.gitmodules" ]] || return 0
  local unpushed
  # shellcheck disable=SC2016  # $displaypath é expandido pelo git submodule foreach
  unpushed="$(git -C "$1" submodule foreach --quiet --recursive \
    'git log --oneline HEAD --not --remotes | sed "s|^|$displaypath: |"' 2>/dev/null || true)"
  [[ -z "$unpushed" ]] || pending_add "Commits em submódulos não enviados a nenhum remoto" "$unpushed"
}

# Recusa (ou, com --force, avisa) se houver trabalho pendente.
guard_pending() {
  [[ ${#PENDING[@]} -eq 0 ]] && return 0
  local item
  for item in "${PENDING[@]}"; do
    printf '  %s\n' "$item" >&2
  done
  if ! $FORCE; then
    die "Há trabalho pendente que seria perdido; nada foi removido.
       Salve-o (commit + push) ou, para descartá-lo de propósito, repita com --force."
  fi
  warn "--force: o trabalho pendente acima será DESCARTADO."
}

# --- Worktree ----------------------------------------------------------------
if [[ -f "$TARGET_REAL/.git" ]]; then
  COMMON_DIR="$(git -C "$TARGET_REAL" rev-parse --path-format=absolute --git-common-dir)"
  MAIN_REPO="$(dirname "$COMMON_DIR")"
  BRANCH="$(git -C "$TARGET_REAL" branch --show-current || true)"

  log "Tipo: git worktree"
  log "Repositório principal: $MAIN_REPO"
  log "Branch: ${BRANCH:-<detached>}"

  check_uncommitted "$TARGET_REAL"
  check_submodules "$TARGET_REAL"
  guard_pending

  confirm "Remover worktree '$TARGET_REAL'?" || { log "Cancelado."; exit 0; }

  git -C "$MAIN_REPO" worktree remove --force "$TARGET_REAL"
  git -C "$MAIN_REPO" worktree prune
  remove_sensor_results
  log "Worktree removida. A branch '${BRANCH:-?}' foi preservada no repositório local."
  [[ -n "$BRANCH" ]] && log "Para apagá-la (após merge do PR): git -C $MAIN_REPO branch -d $BRANCH"
  exit 0
fi

# --- Clone temporário --------------------------------------------------------
if [[ -d "$TARGET_REAL/.git" ]]; then
  log "Tipo: clone temporário"

  check_uncommitted "$TARGET_REAL"
  check_clone_only "$TARGET_REAL"
  check_submodules "$TARGET_REAL"
  guard_pending

  confirm "Remover clone '$TARGET_REAL'?" || { log "Cancelado."; exit 0; }

  rm -rf -- "$TARGET_REAL"
  log "Clone removido."
  remove_sensor_results
  exit 0
fi

die "'$TARGET_REAL' não parece ser uma worktree nem um clone Git. Nada foi removido."
