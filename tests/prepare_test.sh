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

# --- Configuração: padrões portáveis, .env e ambiente ------------------------
# Copia o script para um Hub falso em $TEST_TMP/projetos/hub e lê os valores em --help.
fake_hub() {
  FAKE_HUB="$TEST_TMP/projetos/hub"
  mkdir -p "$FAKE_HUB/scripts/lib"
  cp "$HUB_ROOT/scripts/prepare-workspace.sh" "$FAKE_HUB/scripts/"
  cp "$HUB_ROOT/scripts/lib/detect-stack.sh" "$FAKE_HUB/scripts/lib/"
  git init -q "$FAKE_HUB"
}
help_value() {  # <variável> -> valor exibido em --help
  env -u LOCAL_REPOS_DIR -u GITHUB_OWNER "$@" "$FAKE_HUB/scripts/prepare-workspace.sh" --help \
    | sed -n "s/^  $VAR *(atual: \(.*\))\$/\1/p"
}

test_local_repos_dir_padrao_e_a_pasta_do_hub() {
  fake_hub; VAR=LOCAL_REPOS_DIR
  assert_eq "$TEST_TMP/projetos" "$(help_value)"
}

test_github_owner_padrao_vem_do_origin_https() {
  fake_hub; VAR=GITHUB_OWNER
  git -C "$FAKE_HUB" remote add origin https://github.com/fulano/ai-engineering-hub.git
  assert_eq "fulano" "$(help_value)"
}

test_github_owner_padrao_vem_do_origin_ssh() {
  fake_hub; VAR=GITHUB_OWNER
  git -C "$FAKE_HUB" remote add origin git@github.com:org-x/ai-engineering-hub.git
  assert_eq "org-x" "$(help_value)"
}

test_github_owner_sem_origin_fica_nao_definido() {
  fake_hub; VAR=GITHUB_OWNER
  assert_eq "não definido" "$(help_value)"
}

test_env_do_hub_sobrepoe_os_padroes() {
  fake_hub
  git -C "$FAKE_HUB" remote add origin https://github.com/fulano/hub.git
  printf 'LOCAL_REPOS_DIR=/srv/repos\nGITHUB_OWNER="minha-org"\n' > "$FAKE_HUB/.env"
  VAR=LOCAL_REPOS_DIR; assert_eq "/srv/repos" "$(help_value)"
  VAR=GITHUB_OWNER;    assert_eq "minha-org" "$(help_value)"
}

test_ambiente_sobrepoe_o_env_do_hub() {
  fake_hub
  printf 'GITHUB_OWNER=do-arquivo\n' > "$FAKE_HUB/.env"
  VAR=GITHUB_OWNER; assert_eq "do-ambiente" "$(help_value GITHUB_OWNER=do-ambiente)"
}

# --- Leitura do .env: formatos aceitos e avisos ------------------------------
test_env_aceita_export_aspas_simples_e_espacos() {
  fake_hub
  cat > "$FAKE_HUB/.env" <<'ENV'
export LOCAL_REPOS_DIR='/srv/com espaco'
  GITHUB_OWNER = minha-org
ENV
  VAR=LOCAL_REPOS_DIR; assert_eq "/srv/com espaco" "$(help_value)"
  VAR=GITHUB_OWNER;    assert_eq "minha-org" "$(help_value)"
}

test_env_ignora_comentarios_e_comentario_no_fim_da_linha() {
  fake_hub
  cat > "$FAKE_HUB/.env" <<'ENV'
# comentário
   # comentário indentado

GITHUB_OWNER=minha-org   # dono no GitHub
LOCAL_REPOS_DIR="/srv/repos # não é comentário dentro de aspas"
ENV
  VAR=GITHUB_OWNER;    assert_eq "minha-org" "$(help_value)"
  VAR=LOCAL_REPOS_DIR; assert_eq "/srv/repos # não é comentário dentro de aspas" "$(help_value)"
}

test_env_aceita_aspas_seguidas_de_comentario() {
  fake_hub
  printf "GITHUB_OWNER='minha-org'   # entre aspas simples\nLOCAL_REPOS_DIR=\"/srv/repos\" # duplas\n" > "$FAKE_HUB/.env"
  VAR=GITHUB_OWNER;    assert_eq "minha-org" "$(help_value)"
  VAR=LOCAL_REPOS_DIR; assert_eq "/srv/repos" "$(help_value)"
}

test_env_expande_til_para_home() {
  fake_hub
  printf 'LOCAL_REPOS_DIR=~/projetos\n' > "$FAKE_HUB/.env"
  VAR=LOCAL_REPOS_DIR; assert_eq "/home/fulano/projetos" "$(help_value HOME=/home/fulano)"
}

test_env_aceita_fim_de_linha_crlf() {
  fake_hub
  printf 'GITHUB_OWNER=minha-org\r\n' > "$FAKE_HUB/.env"
  VAR=GITHUB_OWNER; assert_eq "minha-org" "$(help_value)"
}

test_env_ultima_ocorrencia_vale() {
  fake_hub
  printf 'GITHUB_OWNER=primeira\nGITHUB_OWNER=segunda\n' > "$FAKE_HUB/.env"
  VAR=GITHUB_OWNER; assert_eq "segunda" "$(help_value)"
}

test_env_avisa_chave_desconhecida_e_linha_invalida() {
  fake_hub
  printf 'GITHUB_OWNR=erro-de-digitacao\nisto nao e uma atribuicao\n' > "$FAKE_HUB/.env"
  run env -u LOCAL_REPOS_DIR -u GITHUB_OWNER "$FAKE_HUB/scripts/prepare-workspace.sh" --help
  assert_eq 0 "$status"
  assert_contains "$output" "linha 1: chave desconhecida 'GITHUB_OWNR'"
  assert_contains "$output" "linha 2 ignorada"
}
