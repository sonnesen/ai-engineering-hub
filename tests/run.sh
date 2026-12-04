#!/usr/bin/env bash
# =============================================================================
# run.sh — executor mínimo dos testes de shell (sem dependências externas).
#
# Carrega cada tests/*_test.sh e roda cada função test_* em um subshell, com
# um diretório temporário próprio em $TEST_TMP e `set -e` ativo.
#
# Uso:
#   tests/run.sh                         # todos os arquivos
#   tests/run.sh tests/cleanup_test.sh   # arquivos específicos
# =============================================================================
# shellcheck disable=SC2034  # output, status e TEST_TMP são lidos pelos arquivos de teste
set -uo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HUB_ROOT="$(cd "$TESTS_DIR/.." && pwd)"
export HUB_ROOT

# Identidade fixa para commits feitos pelos testes.
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

# --- Asserções ---------------------------------------------------------------
fail() { printf '      %s\n' "$@" >&2; exit 1; }

assert_eq() {  # <esperado> <obtido> [mensagem]
  [[ "$1" == "$2" ]] || fail "${3:-valores diferentes}" "esperado: '$1'" "obtido:   '$2'"
}
assert_contains() {  # <texto> <trecho>
  [[ "$1" == *"$2"* ]] || fail "texto não contém '$2':" "$1"
}
assert_exists()     { [[ -e "$1" ]] || fail "deveria existir: $1"; }
assert_not_exists() { [[ ! -e "$1" ]] || fail "não deveria existir: $1"; }

# Roda um comando guardando saída (stdout+stderr) em $output e código em $status.
run() {
  set +e
  output="$("$@" 2>&1)"
  status=$?
  set -e
}

# --- Execução ----------------------------------------------------------------
files=("$@")
[[ ${#files[@]} -gt 0 ]] || files=("$TESTS_DIR"/*_test.sh)

passed=0 failed=0 failures=()
for file in "${files[@]}"; do
  file="$(cd "$(dirname "$file")" && pwd)/$(basename "$file")"  # cada teste roda em outro diretório
  printf '%s\n' "$(basename "$file")"
  mapfile -t names < <(bash -c "source '$file'; declare -F" | awk '$3 ~ /^test_/ {print $3}')
  for name in "${names[@]}"; do
    tmp="$(mktemp -d)"
    # Fora de `if`: dentro de uma condição o bash desliga o `set -e` até no subshell.
    # shellcheck disable=SC1090  # arquivo de teste definido em tempo de execução
    ( set -e; TEST_TMP="$tmp"; cd "$tmp"; source "$file"; "$name" ) >"$tmp.log" 2>&1
    rc=$?
    if [[ $rc -eq 0 ]]; then
      passed=$((passed + 1)); printf '  ok    %s\n' "$name"
    else
      failed=$((failed + 1)); failures+=("$(basename "$file"): $name")
      printf '  FALHA %s\n' "$name"; sed 's/^/        /' "$tmp.log"
    fi
    rm -rf "$tmp" "$tmp.log"
  done
done

printf '\n%d ok, %d falha(s)\n' "$passed" "$failed"
if [[ $failed -gt 0 ]]; then
  printf '  - %s\n' "${failures[@]}"
  exit 1
fi
