#!/usr/bin/env bash
# =============================================================================
# require-git.sh — exige a versão mínima do git usada pelos scripts do Hub.
#
# Requer bash. Carregue com `source` depois de definir die() e warn(); não executa nada sozinho. Uso:
#   source scripts/lib/require-git.sh
#   require_git          # encerra com erro (die) se o git faltar ou for antigo
#
# Por que 2.31: cleanup-workspace.sh usa `git rev-parse --path-format=absolute`
# (2.31); prepare-workspace.sh usa `git switch` (2.23) e `worktree add --track/--no-track`.
# Testes em tests/require_git_test.sh.
# =============================================================================

# Carregada fora do bash (ex.: `source` no zsh), pararia adiante com erros confusos.
if [ -z "${BASH_VERSION:-}" ]; then
  echo "scripts/lib/require-git.sh requer bash: carregue-a de um script bash (ex.: bash -c 'source scripts/lib/require-git.sh; ...')." >&2
  return 1 2>/dev/null || exit 1
fi

GIT_MIN_VERSION="2.31"

# version_at_least <instalada> <mínima> -> 0 se instalada >= mínima (compara major.minor).
version_at_least() {
  local have_major have_minor min_major min_minor
  [[ "$1" =~ ^([0-9]+)\.([0-9]+) ]] || return 2
  have_major="${BASH_REMATCH[1]}"; have_minor="${BASH_REMATCH[2]}"
  [[ "$2" =~ ^([0-9]+)\.([0-9]+) ]] || return 2
  min_major="${BASH_REMATCH[1]}"; min_minor="${BASH_REMATCH[2]}"
  (( have_major > min_major || (have_major == min_major && have_minor >= min_minor) ))
}

require_git() {
  command -v git >/dev/null 2>&1 || die "git não encontrado. Instale o git >= $GIT_MIN_VERSION."
  local raw version
  raw="$(git --version 2>/dev/null || true)"   # ex.: "git version 2.39.5 (Apple Git-154)"
  if [[ ! "$raw" =~ ([0-9]+\.[0-9]+[0-9.]*) ]]; then
    warn "Não foi possível ler a versão do git ('$raw'); seguindo sem checar (mínimo: $GIT_MIN_VERSION)."
    return 0
  fi
  version="${BASH_REMATCH[1]}"
  version_at_least "$version" "$GIT_MIN_VERSION" \
    || die "git $version é antigo demais; os scripts do Hub exigem git >= $GIT_MIN_VERSION. Atualize o git."
}
