#!/usr/bin/env bash
# =============================================================================
# prepare-workspace.sh — cria um workspace isolado para o agente trabalhar.
#
# Estratégia híbrida:
#   1. Se o repositório existe em $LOCAL_REPOS_DIR/<repo> (com .git), cria uma
#      git worktree isolada em workspace/<repo>-<branch>, baseada em origin/HEAD.
#      A pasta local do usuário NUNCA é alterada (apenas a worktree é registrada).
#   2. Caso contrário, clona o repositório do GitHub via `gh repo clone`
#      para workspace/<repo>-<branch> e cria a branch de trabalho.
#
# Uso:
#   scripts/prepare-workspace.sh <nome-do-repo> <nome-da-branch>
#
# Variáveis de ambiente (opcionais):
#   LOCAL_REPOS_DIR  Pasta dos repositórios locais (padrão: /home/sonne/projects)
#   GITHUB_OWNER     Dono/organização no GitHub    (padrão: sonnesen)
#
# Exemplo:
#   scripts/prepare-workspace.sh bookstore refactor/order-service
# =============================================================================
set -euo pipefail

HUB_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HUB_NAME="$(basename "$HUB_ROOT")"
WORKSPACE_DIR="$HUB_ROOT/workspace"

# Carrega LOCAL_REPOS_DIR/GITHUB_OWNER do .env do hub, se existir.
# Variáveis já exportadas no ambiente têm precedência sobre o .env.
if [[ -f "$HUB_ROOT/.env" ]]; then
  while IFS='=' read -r key value || [[ -n "$key" ]]; do
    key="${key//[[:space:]]/}"
    case "$key" in
      LOCAL_REPOS_DIR|GITHUB_OWNER)
        if [[ -z "${!key:-}" ]]; then
          value="${value%\"}"; value="${value#\"}"
          printf -v "$key" '%s' "$value"
        fi
        ;;
    esac
  done < "$HUB_ROOT/.env"
fi

# Valores padrão
LOCAL_REPOS_DIR="${LOCAL_REPOS_DIR:-/home/sonne/projects}"
GITHUB_OWNER="${GITHUB_OWNER:-sonnesen}"

log()  { printf '\033[1;34m[prepare]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[prepare]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[prepare] ERRO:\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<EOF
Uso: $(basename "$0") <nome-do-repo> <nome-da-branch>

Cria um workspace isolado em workspace/<repo>-<branch>.

Variáveis de ambiente:
  LOCAL_REPOS_DIR  (atual: $LOCAL_REPOS_DIR)
  GITHUB_OWNER     (atual: $GITHUB_OWNER)
EOF
}

# --- Validação de argumentos -------------------------------------------------
if [[ $# -eq 1 && ( "$1" == "-h" || "$1" == "--help" ) ]]; then
  usage; exit 0
fi
[[ $# -eq 2 ]] || { usage >&2; exit 2; }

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

# --- Modo 1: worktree a partir do repositório local --------------------------
prepare_worktree() {
  log "Repositório local encontrado: $LOCAL_REPO"
  log "Modo: git worktree (o diretório local do usuário não será alterado)."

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

echo
log "Workspace pronto."
cat <<EOF
  Modo        : $MODE
  Repositório : $GITHUB_OWNER/$REPO_NAME
  Branch      : $BRANCH_NAME (base: $BASE_REF)
  Caminho     : $DEST
  Stack(s)    : $STACK
EOF
if [[ "$STACK" != "desconhecida" ]]; then
  echo "  Guias       :"
  for s in $STACK; do
    echo "                $HUB_ROOT/stacks/$s.md"
  done
else
  warn "Stack não detectada automaticamente. Inspecione o repositório antes de prosseguir."
fi
echo
echo "Próximo passo: trabalhe SOMENTE dentro de $DEST"
echo "Ao finalizar : scripts/cleanup-workspace.sh $REPO_NAME $BRANCH_NAME"
