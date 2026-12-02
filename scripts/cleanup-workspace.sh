#!/usr/bin/env bash
# =============================================================================
# cleanup-workspace.sh — remove com segurança um workspace criado por
# prepare-workspace.sh.
#
#   - Worktree  (workspace/<x>/.git é ARQUIVO): `git worktree remove --force`
#     + `git worktree prune` no repositório principal. A branch é preservada
#     (pode haver PR aberto).
#   - Clone     (workspace/<x>/.git é DIRETÓRIO): remove a pasta, avisando
#     antes se houver commits não enviados ao remoto.
#
# Só remove caminhos que estejam estritamente dentro de <hub>/workspace/.
#
# Uso:
#   scripts/cleanup-workspace.sh <nome-do-repo> <nome-da-branch> [--yes]
#   scripts/cleanup-workspace.sh <caminho-do-workspace>         [--yes]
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

  --yes, -y   Não pede confirmação.
EOF
}

# --- Argumentos --------------------------------------------------------------
ASSUME_YES=false
ARGS=()
for arg in "$@"; do
  case "$arg" in
    -y|--yes) ASSUME_YES=true ;;
    -h|--help) usage; exit 0 ;;
    *) ARGS+=("$arg") ;;
  esac
done

case ${#ARGS[@]} in
  1) TARGET="${ARGS[0]}" ;;
  2) TARGET="$WORKSPACE_DIR/${ARGS[0]}-${ARGS[1]//\//-}" ;;
  *) usage >&2; exit 2 ;;
esac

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

confirm() {
  $ASSUME_YES && return 0
  local answer
  read -r -p "$1 [s/N] " answer
  [[ "$answer" =~ ^[sSyY]$ ]]
}

# --- Worktree ----------------------------------------------------------------
if [[ -f "$TARGET_REAL/.git" ]]; then
  COMMON_DIR="$(git -C "$TARGET_REAL" rev-parse --path-format=absolute --git-common-dir)"
  MAIN_REPO="$(dirname "$COMMON_DIR")"
  BRANCH="$(git -C "$TARGET_REAL" branch --show-current || true)"

  log "Tipo: git worktree"
  log "Repositório principal: $MAIN_REPO"
  log "Branch: ${BRANCH:-<detached>}"

  if [[ -n "$(git -C "$TARGET_REAL" status --porcelain)" ]]; then
    warn "Há alterações NÃO commitadas nesta worktree; elas serão perdidas."
  fi

  confirm "Remover worktree '$TARGET_REAL'?" || { log "Cancelado."; exit 0; }

  git -C "$MAIN_REPO" worktree remove --force "$TARGET_REAL"
  git -C "$MAIN_REPO" worktree prune
  log "Worktree removida. A branch '${BRANCH:-?}' foi preservada no repositório local."
  [[ -n "$BRANCH" ]] && log "Para apagá-la (após merge do PR): git -C $MAIN_REPO branch -d $BRANCH"
  exit 0
fi

# --- Clone temporário --------------------------------------------------------
if [[ -d "$TARGET_REAL/.git" ]]; then
  log "Tipo: clone temporário"

  if [[ -n "$(git -C "$TARGET_REAL" status --porcelain)" ]]; then
    warn "Há alterações NÃO commitadas neste clone; elas serão perdidas."
  fi
  if git -C "$TARGET_REAL" rev-parse --abbrev-ref --symbolic-full-name '@{u}' >/dev/null 2>&1; then
    UNPUSHED="$(git -C "$TARGET_REAL" log --oneline '@{u}..' || true)"
    if [[ -n "$UNPUSHED" ]]; then
      warn "Commits NÃO enviados ao remoto:"
      printf '%s\n' "$UNPUSHED" >&2
    fi
  else
    warn "A branch atual não possui upstream; commits locais podem não ter sido enviados."
  fi

  confirm "Remover clone '$TARGET_REAL'?" || { log "Cancelado."; exit 0; }

  rm -rf -- "$TARGET_REAL"
  log "Clone removido."
  exit 0
fi

die "'$TARGET_REAL' não parece ser uma worktree nem um clone Git. Nada foi removido."
