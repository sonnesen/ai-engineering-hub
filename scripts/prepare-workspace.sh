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
#   Nos dois modos, se houver .gitmodules, inicializa os submódulos (falha só avisa).
#
# Recusa como branch de trabalho main, master e a branch padrão do remoto (origin/HEAD,
# ex.: develop), as mesmas que o hook de guardrails protege (AGENTS.md §4).
#
# Exige a issue ativa da tarefa (AGENTS.md §3, docs/issue-flow.md): --issue <N> de
# $GITHUB_OWNER/<repo>, aberta e com status "In progress", consultada via `gh api graphql`
# antes de qualquer acesso a repositório. Falha fechado se a consulta não for possível.
# Branches audit/... (workflows/repo-audit.md, só leitura) dispensam a issue.
#
# Uso:
#   scripts/prepare-workspace.sh <nome-do-repo> <nome-da-branch> --issue <N>
#
# Variáveis de ambiente ou .env do Hub (opcionais; veja .env.example):
#   LOCAL_REPOS_DIR  Pasta dos repositórios locais (padrão: pasta que contém o Hub)
#   GITHUB_OWNER     Dono/organização no GitHub    (padrão: dono do remoto origin do Hub)
#
# Exemplos:
#   scripts/prepare-workspace.sh bookstore refactor/42-order-service --issue 42
#   scripts/prepare-workspace.sh bookstore audit/2026-12-16
# =============================================================================
set -euo pipefail

HUB_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HUB_NAME="$(basename "$HUB_ROOT")"
WORKSPACE_DIR="$HUB_ROOT/workspace"

log()  { printf '\033[1;34m[prepare]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[prepare]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[prepare] ERRO:\033[0m %s\n' "$*" >&2; exit 1; }

# --- Configuração ------------------------------------------------------------
# shellcheck source=lib/config.sh
source "$HUB_ROOT/scripts/lib/config.sh"

usage() {
  cat <<EOF
Uso: $(basename "$0") <nome-do-repo> <nome-da-branch> --issue <N>

Cria um workspace isolado em workspace/<repo>-<branch>.

  --issue <N>  issue da tarefa em \$GITHUB_OWNER/<repo>: precisa estar aberta e com
               status "In progress" (docs/issue-flow.md). Dispensada em branch audit/...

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
ISSUE=""
ARGS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --issue)   [[ $# -ge 2 ]] || { usage >&2; exit 2; }; ISSUE="$2"; shift 2 ;;
    --issue=*) ISSUE="${1#--issue=}"; shift ;;
    *)         ARGS+=("$1"); shift ;;
  esac
done
set -- ${ARGS[@]+"${ARGS[@]}"}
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

# --- Issue ativa (AGENTS.md §3, docs/issue-flow.md) ---------------------------
# Antes de qualquer acesso a repositório: sem issue em In progress, nada é preparado.
ISSUE_LINE=""
check_issue() {
  if [[ "$BRANCH_NAME" == audit/* ]]; then
    [[ -z "$ISSUE" ]] || warn "Branch audit/ (só leitura) dispensa issue; --issue $ISSUE ignorado."
    ISSUE=""; return 0
  fi
  [[ -n "$ISSUE" ]] \
    || die "Informe a issue da tarefa: --issue <N>. Nenhum código sem issue em In progress (docs/issue-flow.md)."
  [[ "$ISSUE" =~ ^[1-9][0-9]*$ ]] || die "Número de issue inválido: '$ISSUE'."
  [[ -n "$GITHUB_OWNER" ]] \
    || die "GITHUB_OWNER não definido: não há como consultar a issue #$ISSUE. Defina-o no ambiente ou no .env."
  command -v gh >/dev/null 2>&1 || die "GitHub CLI (gh) não instalado: não há como consultar a issue #$ISSUE."

  local repo="$GITHUB_OWNER/$REPO_NAME" out state st
  # shellcheck disable=SC2016  # $o, $r e $n são variáveis do GraphQL, não do shell
  out="$(gh api graphql \
          -f query='query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){issue(number:$n){state status{name}}}}' \
          -f o="$GITHUB_OWNER" -f r="$REPO_NAME" -F n="$ISSUE" \
          --jq '.data.repository.issue | "\(.state)|\(.status.name // "")"' 2>&1)" \
    || die "Não foi possível consultar a issue #$ISSUE de $repo (gh api graphql): $out"
  IFS='|' read -r state st <<< "$out"
  [[ "$state" == "OPEN" ]] \
    || die "A issue #$ISSUE de $repo não está aberta (estado: ${state:-desconhecido}). Use uma issue aberta em In progress."
  [[ "$st" == "In progress" ]] \
    || die "A issue #$ISSUE de $repo está em '${st:-sem status}', não em 'In progress'. Siga o fluxo de docs/issue-flow.md: com a issue aprovada (Backlog), mova-a para In progress antes de implementar."
  log "Issue #$ISSUE de $repo: aberta, em In progress."
  ISSUE_LINE="#$ISSUE (In progress)"
}
check_issue

BRANCH_SLUG="${BRANCH_NAME//\//-}"
DEST="$WORKSPACE_DIR/${REPO_NAME}-${BRANCH_SLUG}"
LOCAL_REPO="$LOCAL_REPOS_DIR/$REPO_NAME"

mkdir -p "$WORKSPACE_DIR"

if [[ -e "$DEST" ]]; then
  # Branches diferentes podem gerar a mesma pasta ('/' vira '-': feat/a-b e feat-a/b).
  existing_branch=""
  [[ -e "$DEST/.git" ]] && existing_branch="$(git -C "$DEST" branch --show-current 2>/dev/null || true)"
  if [[ -n "$existing_branch" && "$existing_branch" != "$BRANCH_NAME" ]]; then
    die "Colisão de nomes: $DEST já é o workspace da branch '$existing_branch',
       e '$BRANCH_NAME' geraria a mesma pasta. Escolha outro nome de branch."
  fi
  die "Workspace já existe: $DEST
       Reutilize-o ou remova com: scripts/cleanup-workspace.sh $REPO_NAME $BRANCH_NAME"
fi

# A branch padrão do remoto (para onde origin/HEAD aponta, ex.: develop) também é protegida,
# como no hook de guardrails (AGENTS.md §4): trabalhar nela levaria a commit/push proibidos.
refuse_default_branch() {  # <branch padrão> [pasta a remover antes de sair]
  [[ -n "$1" && "$BRANCH_NAME" == "$1" ]] || return 0
  [[ -z "${2:-}" ]] || rm -rf "$2"
  die "'$BRANCH_NAME' é a branch padrão do remoto (origin/HEAD): proibido trabalhar diretamente nela. Use uma branch de trabalho (ex.: feat/xyz)."
}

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
  refuse_default_branch "${base#origin/}"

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
  # O clone acabou de ser criado e não tem trabalho: se a branch pedida for a padrão, ele é descartado.
  refuse_default_branch "$(git -C "$DEST" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##')" "$DEST"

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

# --- Submódulos --------------------------------------------------------------
# Nem worktree nem clone os trazem: sem eles o build de quem os usa quebra.
SUBMODULES="sem submódulos"
init_submodules() {
  [[ -f "$DEST/.gitmodules" ]] || return 0
  log "Inicializando submódulos (git submodule update --init --recursive)..."
  if git -C "$DEST" submodule update --init --recursive; then
    SUBMODULES="inicializados"
  else
    SUBMODULES="FALHOU ao inicializar"
    warn "Não foi possível inicializar os submódulos (acesso ou rede). O build pode quebrar sem eles.
       Tente de novo dentro do workspace: git submodule update --init --recursive"
  fi
}

MODE=""
BASE_REF=""
if [[ -e "$LOCAL_REPO/.git" ]]; then
  prepare_worktree
else
  prepare_clone
fi
init_submodules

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
[[ -n "$ISSUE_LINE" ]] && echo "  Issue       : $ISSUE_LINE"
[[ -f "$DEST/.gitmodules" ]] && echo "  Submódulos  : $SUBMODULES"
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
