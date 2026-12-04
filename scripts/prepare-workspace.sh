#!/usr/bin/env bash
# =============================================================================
# prepare-workspace.sh — cria um workspace isolado para o agente trabalhar.
#
# Estratégia híbrida:
#   1. Se o repositório existe em $LOCAL_REPOS_DIR/<repo> (com .git), cria uma
#      git worktree isolada em workspace/<repo>-<branch>, baseada em origin/HEAD.
#      Os arquivos, a branch em uso e o stash da pasta local não mudam, mas o
#      repositório (.git) dela é atualizado: fetch --prune do origin, origin/HEAD
#      (se ausente), a branch de trabalho e o registro da worktree. Veja o README.
#   2. Caso contrário, clona o repositório do GitHub via `gh repo clone`
#      para workspace/<repo>-<branch> e cria a branch de trabalho.
#
# Uso:
#   scripts/prepare-workspace.sh <nome-do-repo> <nome-da-branch>
#
# Variáveis de ambiente ou .env do Hub (opcionais; veja .env.example):
#   LOCAL_REPOS_DIR  Pasta dos repositórios locais (padrão: pasta que contém o Hub)
#   GITHUB_OWNER     Dono/organização no GitHub    (padrão: dono do remoto origin do Hub)
#
# Exemplo:
#   scripts/prepare-workspace.sh bookstore refactor/order-service
# =============================================================================
set -euo pipefail

HUB_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HUB_NAME="$(basename "$HUB_ROOT")"
WORKSPACE_DIR="$HUB_ROOT/workspace"

log()  { printf '\033[1;34m[prepare]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[prepare]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[prepare] ERRO:\033[0m %s\n' "$*" >&2; exit 1; }

# --- Configuração ------------------------------------------------------------
# Lê o .env do Hub para ENVFILE_<CHAVE>. Formato (mesmas regras do hook de guardrails):
#   CHAVE=valor · `export CHAVE=valor` · espaços ao redor de `=` · aspas simples ou duplas
#   `# comentário` em linha própria ou após o valor (fora de aspas) · `~/` vira $HOME · CRLF
# Chave repetida: vale a última. Chave desconhecida ou linha inválida: aviso, e a linha é ignorada.
ENV_LINE_RE='^(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=[[:space:]]*(.*)$'
DOUBLE_QUOTED_RE='^"([^"]*)"[[:space:]]*(#.*)?$'   # aspas, com comentário opcional depois
SINGLE_QUOTED_RE="^'([^']*)'[[:space:]]*(#.*)?\$"
load_env_file() {
  local file="$1" line key value n=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    n=$((n + 1))
    line="${line%$'\r'}"
    line="${line#"${line%%[![:space:]]*}"}"   # remove espaços à esquerda
    line="${line%"${line##*[![:space:]]}"}"   # e à direita
    [[ -z "$line" || "$line" == \#* ]] && continue
    if [[ ! "$line" =~ $ENV_LINE_RE ]]; then
      warn ".env linha $n ignorada (formato esperado: CHAVE=valor): $line"
      continue
    fi
    key="${BASH_REMATCH[2]}"; value="${BASH_REMATCH[3]}"
    if [[ "$value" =~ $DOUBLE_QUOTED_RE || "$value" =~ $SINGLE_QUOTED_RE ]]; then
      value="${BASH_REMATCH[1]}"
    else
      value="${value%%[[:space:]]#*}"           # comentário no fim da linha
      value="${value%"${value##*[![:space:]]}"}"
    fi
    # shellcheck disable=SC2088  # compara o til literal do arquivo, para expandi-lo aqui
    if [[ "$value" == "~" || "$value" == "~/"* ]]; then
      value="$HOME${value:1}"
    fi
    case "$key" in
      LOCAL_REPOS_DIR|GITHUB_OWNER) printf -v "ENVFILE_$key" '%s' "$value" ;;
      *) warn ".env linha $n: chave desconhecida '$key' ignorada (use LOCAL_REPOS_DIR ou GITHUB_OWNER)." ;;
    esac
  done < "$file"
}

ENVFILE_LOCAL_REPOS_DIR="" ENVFILE_GITHUB_OWNER=""
if [[ -f "$HUB_ROOT/.env" ]]; then
  load_env_file "$HUB_ROOT/.env"
fi

# Valores padrão portáveis: a pasta que contém o Hub e o dono do remoto origin do Hub.
default_github_owner() {
  local url
  url="$(git -C "$HUB_ROOT" remote get-url origin 2>/dev/null)" || return 0
  if [[ "$url" =~ github\.com[:/]([^/]+)/ ]]; then
    printf '%s' "${BASH_REMATCH[1]}"
  fi
  return 0
}
# Precedência: variável de ambiente > .env do Hub > padrão.
LOCAL_REPOS_DIR="${LOCAL_REPOS_DIR:-${ENVFILE_LOCAL_REPOS_DIR:-$(dirname "$HUB_ROOT")}}"
GITHUB_OWNER="${GITHUB_OWNER:-${ENVFILE_GITHUB_OWNER:-$(default_github_owner)}}"

usage() {
  cat <<EOF
Uso: $(basename "$0") <nome-do-repo> <nome-da-branch>

Cria um workspace isolado em workspace/<repo>-<branch>.

Variáveis de ambiente:
  LOCAL_REPOS_DIR  (atual: $LOCAL_REPOS_DIR)
  GITHUB_OWNER     (atual: ${GITHUB_OWNER:-não definido})

Também podem ser definidas no .env do Hub (veja .env.example).
EOF
}

# --- Validação de argumentos -------------------------------------------------
if [[ $# -eq 1 && ( "$1" == "-h" || "$1" == "--help" ) ]]; then
  usage; exit 0
fi
[[ $# -eq 2 ]] || { usage >&2; exit 2; }

# shellcheck source=lib/require-git.sh
source "$HUB_ROOT/scripts/lib/require-git.sh"
require_git

REPO_NAME="$1"
BRANCH_NAME="$2"

[[ "$REPO_NAME" =~ ^[A-Za-z0-9._-]+$ ]] \
  || die "Nome de repositório inválido: '$REPO_NAME' (use apenas letras, números, '.', '_' e '-')."
[[ "$REPO_NAME" != "$HUB_NAME" ]] \
  || die "O Hub não pode criar workspace de si mesmo."
git check-ref-format --branch "$BRANCH_NAME" >/dev/null 2>&1 \
  || die "Nome de branch inválido: '$BRANCH_NAME'."
case "$BRANCH_NAME" in
  main|master) die "Proibido trabalhar diretamente em '$BRANCH_NAME'. Use uma branch de trabalho (ex.: refactor/xyz)." ;;
esac

BRANCH_SLUG="${BRANCH_NAME//\//-}"
DEST="$WORKSPACE_DIR/${REPO_NAME}-${BRANCH_SLUG}"
LOCAL_REPO="$LOCAL_REPOS_DIR/$REPO_NAME"

mkdir -p "$WORKSPACE_DIR"

[[ ! -e "$DEST" ]] \
  || die "Workspace já existe: $DEST
       Reutilize-o ou remova com: scripts/cleanup-workspace.sh $REPO_NAME $BRANCH_NAME"

# --- Detecção de stack -------------------------------------------------------
# shellcheck source=lib/detect-stack.sh
source "$HUB_ROOT/scripts/lib/detect-stack.sh"

# --- Modo 1: worktree a partir do repositório local --------------------------
prepare_worktree() {
  log "Repositório local encontrado: $LOCAL_REPO"
  log "Modo: git worktree (seus arquivos, branch atual e stash não mudam; o .git local recebe fetch, a branch e a worktree)."

  git -C "$LOCAL_REPO" remote get-url origin >/dev/null 2>&1 \
    || die "O repositório local não possui remote 'origin'."

  log "Atualizando referências remotas (git fetch origin --prune)..."
  git -C "$LOCAL_REPO" fetch origin --prune

  if ! git -C "$LOCAL_REPO" rev-parse --verify --quiet "refs/remotes/origin/HEAD" >/dev/null; then
    log "origin/HEAD ausente; detectando branch padrão remota..."
    git -C "$LOCAL_REPO" remote set-head origin --auto >/dev/null \
      || die "Não foi possível determinar origin/HEAD."
  fi
  local base
  base="$(git -C "$LOCAL_REPO" symbolic-ref --short refs/remotes/origin/HEAD)"

  if git -C "$LOCAL_REPO" show-ref --verify --quiet "refs/heads/$BRANCH_NAME"; then
    # Uma branch não pode estar em duas worktrees ao mesmo tempo.
    if git -C "$LOCAL_REPO" worktree list --porcelain | grep -qx "branch refs/heads/$BRANCH_NAME"; then
      die "A branch '$BRANCH_NAME' já está em uso por outra worktree (veja: git -C $LOCAL_REPO worktree list)."
    fi
    log "Branch local '$BRANCH_NAME' já existe; criando worktree a partir dela."
    git -C "$LOCAL_REPO" worktree add "$DEST" "$BRANCH_NAME"
  elif git -C "$LOCAL_REPO" show-ref --verify --quiet "refs/remotes/origin/$BRANCH_NAME"; then
    log "Branch remota 'origin/$BRANCH_NAME' encontrada; criando branch de rastreamento."
    git -C "$LOCAL_REPO" worktree add --track -b "$BRANCH_NAME" "$DEST" "origin/$BRANCH_NAME"
  else
    log "Criando nova branch '$BRANCH_NAME' a partir de '$base'."
    git -C "$LOCAL_REPO" worktree add --no-track -b "$BRANCH_NAME" "$DEST" "$base"
  fi
  MODE="worktree"
  BASE_REF="$base"
}

# --- Modo 2: clone sob demanda via GitHub CLI --------------------------------
prepare_clone() {
  log "Repositório não encontrado em $LOCAL_REPO."
  log "Modo: clone sob demanda de $GITHUB_OWNER/$REPO_NAME via GitHub CLI."

  [[ -n "$GITHUB_OWNER" ]] \
    || die "GITHUB_OWNER não definido e o remoto origin do Hub não é do GitHub. Defina-o no ambiente ou no .env (veja .env.example)."
  command -v gh >/dev/null 2>&1 || die "GitHub CLI (gh) não instalado."
  gh auth status >/dev/null 2>&1 || die "GitHub CLI não autenticado. Execute: gh auth login"

  gh repo clone "$GITHUB_OWNER/$REPO_NAME" "$DEST"

  if git -C "$DEST" show-ref --verify --quiet "refs/remotes/origin/$BRANCH_NAME"; then
    log "Branch remota 'origin/$BRANCH_NAME' encontrada; fazendo checkout."
    git -C "$DEST" switch "$BRANCH_NAME"
  else
    log "Criando nova branch '$BRANCH_NAME'."
    git -C "$DEST" switch -c "$BRANCH_NAME"
  fi
  MODE="clone"
  BASE_REF="$(git -C "$DEST" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || echo 'origin/HEAD')"
}

MODE=""
BASE_REF=""
if [[ -e "$LOCAL_REPO/.git" ]]; then
  prepare_worktree
else
  prepare_clone
fi

STACK="$(detect_stack "$DEST")"
UNSUPPORTED="$(detect_unsupported "$DEST")"
# Nada reconhecido na raiz (ex.: monorepo) → detecta cada subpasta de 1º nível.
MODULES=""
if [[ "$STACK" == "desconhecida" && -z "$UNSUPPORTED" ]]; then
  MODULES="$(detect_modules "$DEST")"
fi

GUIDES=()      # guias a carregar (sem repetição, na ordem em que aparecem)
NO_GUIDE=()    # stacks reconhecidas sem guia
add_guides()   { local s; for s in $1; do [[ " ${GUIDES[*]} " == *" $s "* ]]   || GUIDES+=("$s"); done; }
add_no_guide() { local s; for s in $1; do [[ " ${NO_GUIDE[*]} " == *" $s "* ]] || NO_GUIDE+=("$s"); done; }

[[ "$STACK" != "desconhecida" ]] && add_guides "$STACK"
add_no_guide "$UNSUPPORTED"

echo
log "Workspace pronto."
cat <<EOF
  Modo        : $MODE
  Repositório : ${GITHUB_OWNER:-?}/$REPO_NAME
  Branch      : $BRANCH_NAME (base: $BASE_REF)
  Caminho     : $DEST
EOF
if [[ -n "$MODULES" ]]; then
  echo "  Stack(s)    : desconhecida na raiz; módulos detectados:"
  while IFS= read -r line; do
    # Tab é espaço em branco para o IFS (colunas vazias sumiriam); separa por '|'.
    IFS='|' read -r module module_stacks module_unsupported <<< "${line//$'\t'/|}"
    label="$module_stacks"
    [[ -n "$module_unsupported" ]] && label="${label:+$label }$module_unsupported (sem guia)"
    printf '                %-24s %s\n' "$module/" "$label"
    add_guides "$module_stacks"
    add_no_guide "$module_unsupported"
  done <<< "$MODULES"
else
  echo "  Stack(s)    : $STACK${UNSUPPORTED:+ (sem guia: $UNSUPPORTED)}"
fi
if [[ ${#GUIDES[@]} -gt 0 ]]; then
  echo "  Guias       :"
  for s in "${GUIDES[@]}"; do
    echo "                $HUB_ROOT/stacks/$s.md"
  done
fi
if [[ -n "$MODULES" ]]; then
  warn "Monorepo: confirme com o usuário quais módulos serão alterados e carregue só os guias deles (AGENTS.md §2)."
fi
if [[ ${#NO_GUIDE[@]} -gt 0 ]]; then
  warn "Stack sem guia no Hub (${NO_GUIDE[*]}): não siga sem guia; confirme com o usuário como prosseguir (AGENTS.md §2)."
elif [[ ${#GUIDES[@]} -eq 0 ]]; then
  warn "Stack não detectada automaticamente. Inspecione o repositório antes de prosseguir."
fi
echo
echo "Próximo passo: trabalhe SOMENTE dentro de $DEST"
echo "Ao finalizar : scripts/cleanup-workspace.sh $REPO_NAME $BRANCH_NAME"
