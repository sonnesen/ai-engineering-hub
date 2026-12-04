# shellcheck shell=bash
# shellcheck disable=SC2154  # output, status, TEST_TMP e HUB_ROOT vêm de tests/run.sh
# Testes das validações de entrada de scripts/prepare-workspace.sh. Executar com tests/run.sh.
#
# Só casos que param antes de qualquer acesso a rede ou a repositórios.

PREPARE="$HUB_ROOT/scripts/prepare-workspace.sh"

test_ajuda() {
  run "$PREPARE" --help
  assert_eq 0 "$status"; assert_contains "$output" "Uso:"
}

test_sem_argumentos_retorna_2() {
  run "$PREPARE"
  assert_eq 2 "$status"
}

test_recusa_master() {
  run "$PREPARE" algum-repo master
  assert_eq 1 "$status"; assert_contains "$output" "Proibido trabalhar diretamente em 'master'"
}

test_recusa_main() {
  run "$PREPARE" algum-repo main
  assert_eq 1 "$status"; assert_contains "$output" "Proibido trabalhar diretamente em 'main'"
}

test_recusa_nome_de_branch_invalido() {
  run "$PREPARE" algum-repo "feat/com espaco"
  assert_eq 1 "$status"; assert_contains "$output" "Nome de branch inválido"
}

test_recusa_nome_de_repo_invalido() {
  run "$PREPARE" "../outro" feat/x
  assert_eq 1 "$status"; assert_contains "$output" "Nome de repositório inválido"
}

test_recusa_o_proprio_hub() {
  run "$PREPARE" "$(basename "$HUB_ROOT")" feat/x
  assert_eq 1 "$status"; assert_contains "$output" "O Hub não pode criar workspace de si mesmo"
}
