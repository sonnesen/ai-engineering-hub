#!/usr/bin/env bash
# =============================================================================
# test.sh — roda todas as verificações do Hub (as mesmas do CI).
#
#   1. shellcheck nos scripts e testes de shell (obrigatório no CI; local, se instalado)
#   2. tests/run.sh          — testes de shell (detecção, cleanup, prepare)
#   3. unittest              — testes do hook .claude/hooks/guardrails.py
#   4. tests/check-docs.sh   — coerência entre documentos e código
#
# Uso: scripts/test.sh
# =============================================================================
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
export PYTHONDONTWRITEBYTECODE=1

failed=()
step() {  # <nome> <comando...>
  local name="$1"; shift
  printf '\n\033[1;34m== %s\033[0m\n' "$name"
  "$@" || failed+=("$name")
}

shell_files=(scripts/*.sh scripts/lib/*.sh tests/*.sh)
if command -v shellcheck >/dev/null 2>&1; then
  step "shellcheck" shellcheck --external-sources --source-path=SCRIPTDIR --severity=warning "${shell_files[@]}"
elif [[ "${CI:-}" == "true" ]]; then
  step "shellcheck" false  # no CI o shellcheck é obrigatório
  printf 'shellcheck não encontrado no CI.\n' >&2
else
  printf '\n\033[1;33m== shellcheck: não instalado, pulado (instale com: sudo apt install shellcheck)\033[0m\n'
fi

step "testes de shell" tests/run.sh
step "testes do hook de guardrails" python3 -m unittest discover -s tests -p 'test_*.py'
step "coerência da documentação" tests/check-docs.sh

echo
if [[ ${#failed[@]} -gt 0 ]]; then
  printf '\033[1;31mFalhou:\033[0m %s\n' "${failed[*]}"
  exit 1
fi
printf '\033[1;32mTudo verde.\033[0m\n'
