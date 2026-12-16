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
  cp "$HUB_ROOT/scripts/lib/detect-stack.sh" "$HUB_ROOT/scripts/lib/require-git.sh" \
     "$HUB_ROOT/scripts/lib/config.sh" "$FAKE_HUB/scripts/lib/"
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

# --- Modo worktree: o que muda e o que é preservado no repositório local -----
# Monta: remoto "origin" (bare), repositório local do usuário em $TEST_TMP/projetos/app
# (na branch main, com uma alteração não commitada e um stash) e um Hub falso ao lado.
setup_local_repo() {
  fake_hub
  ORIGIN="$TEST_TMP/origin.git"; APP="$TEST_TMP/projetos/app"
  git init -q --bare -b main "$ORIGIN"
  git clone -q "$ORIGIN" "$TEST_TMP/seed" 2>/dev/null
  echo v1 > "$TEST_TMP/seed/a.txt"
  git -C "$TEST_TMP/seed" add a.txt && git -C "$TEST_TMP/seed" commit -qm init
  git -C "$TEST_TMP/seed" push -q origin main
  git -C "$TEST_TMP/seed" push -q origin main:velha        # branch remota que depois some
  git clone -q "$ORIGIN" "$APP"
  git -C "$APP" fetch -q origin
  git -C "$ORIGIN" branch -q -D velha                       # removida no remoto
  echo "stash do usuário" >> "$APP/a.txt" && git -C "$APP" stash -q
  echo "trabalho do usuário" >> "$APP/a.txt"                # alteração não commitada
  install_fake_gh
}
# gh falso: clona do remoto local e responde à consulta da issue com $FAKE_ISSUE
# ("ESTADO|status", já no formato do --jq); sem FAKE_ISSUE a consulta falha. Registra as chamadas.
install_fake_gh() {
  mkdir -p "$TEST_TMP/bin"
  cat > "$TEST_TMP/bin/gh" <<FAKE
#!/usr/bin/env bash
echo "\$*" >> "$TEST_TMP/gh.log"
case "\$1 \$2" in
  "auth status") exit 0 ;;
  "repo clone") exec git clone -q "$ORIGIN" "\$4" ;;
  "api graphql") [[ -n "\${FAKE_ISSUE:-}" ]] || { echo "GraphQL: Could not resolve to an Issue" >&2; exit 1; }
                 echo "\$FAKE_ISSUE"; exit 0 ;;
esac
exit 1
FAKE
  chmod +x "$TEST_TMP/bin/gh"
}
ISSUE_OK="OPEN|In progress"
prepare_app() {  # <branch> [args extras; padrão: --issue 7, em In progress]
  local branch="$1"; shift
  [[ $# -gt 0 ]] || set -- --issue 7
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_ISSUE="${FAKE_ISSUE-$ISSUE_OK}" LOCAL_REPOS_DIR="$TEST_TMP/projetos" \
    GITHUB_OWNER=dono "$FAKE_HUB/scripts/prepare-workspace.sh" app "$branch" "$@"
}

test_worktree_preserva_branch_arquivos_e_stash_do_usuario() {
  setup_local_repo
  before_status="$(git -C "$APP" status --porcelain)"
  prepare_app feat/x
  assert_eq 0 "$status"
  assert_eq "main" "$(git -C "$APP" branch --show-current)" "a branch em uso pelo usuário mudou"
  assert_eq "$before_status" "$(git -C "$APP" status --porcelain)" "o estado dos arquivos do usuário mudou"
  assert_contains "$(cat "$APP/a.txt")" "trabalho do usuário"
  assert_eq 1 "$(git -C "$APP" stash list | wc -l | tr -d ' ')" "o stash do usuário mudou"
}

test_worktree_cria_branch_sem_upstream_e_registra_worktree() {
  setup_local_repo
  prepare_app feat/x
  assert_eq 0 "$status"
  git -C "$APP" show-ref --verify --quiet refs/heads/feat/x || fail "branch feat/x não foi criada"
  assert_eq "" "$(git -C "$APP" config --get branch.feat/x.remote || true)" "branch nova não deveria ter upstream"
  assert_contains "$(git -C "$APP" worktree list)" "$FAKE_HUB/workspace/app-feat-x"
}

test_worktree_de_branch_remota_cria_rastreamento() {
  setup_local_repo
  git -C "$TEST_TMP/seed" push -q origin main:feat/remota
  prepare_app feat/remota
  assert_eq 0 "$status"
  assert_eq "origin" "$(git -C "$APP" config --get branch.feat/remota.remote)"
}

test_worktree_fetch_prune_remove_referencias_remotas_apagadas() {
  setup_local_repo
  git -C "$APP" show-ref --verify --quiet refs/remotes/origin/velha || fail "pré-condição: origin/velha deveria existir"
  prepare_app feat/x
  assert_eq 0 "$status"
  if git -C "$APP" show-ref --verify --quiet refs/remotes/origin/velha; then
    fail "origin/velha deveria ter sido removida pelo fetch --prune"
  fi
}

test_worktree_define_origin_head_quando_ausente() {
  setup_local_repo
  git -C "$APP" remote set-head origin --delete
  prepare_app feat/x
  assert_eq 0 "$status"
  assert_eq "origin/main" "$(git -C "$APP" symbolic-ref --short refs/remotes/origin/HEAD)"
}

# --- Branch padrão do remoto (ex.: develop) é protegida ------------------------
# Torna develop a branch padrão do remoto (HEAD do bare) e a reflete no repositório local.
use_develop_as_default() {
  git -C "$TEST_TMP/seed" push -q origin main:develop
  git -C "$ORIGIN" symbolic-ref HEAD refs/heads/develop
  git -C "$APP" fetch -q origin
  git -C "$APP" remote set-head origin --auto >/dev/null
}

test_worktree_recusa_a_branch_padrao_do_remoto() {
  setup_local_repo; use_develop_as_default
  prepare_app develop
  assert_eq 1 "$status"
  assert_contains "$output" "'develop' é a branch padrão do remoto"
  assert_not_exists "$FAKE_HUB/workspace/app-develop"
  assert_eq 1 "$(git -C "$APP" worktree list | wc -l | tr -d ' ')" "nenhuma worktree deveria ter sido criada"
}

test_worktree_aceita_main_quando_nao_e_a_padrao_mas_continua_recusando_pelo_nome() {
  setup_local_repo; use_develop_as_default
  prepare_app main
  assert_eq 1 "$status"; assert_contains "$output" "Proibido trabalhar diretamente em 'main'"
  prepare_app feat/x
  assert_eq 0 "$status"
  assert_contains "$output" "base: origin/develop"
}

test_worktree_recusa_branch_que_colide_com_workspace_existente() {
  setup_local_repo
  prepare_app feat/a-b
  assert_eq 0 "$status"
  prepare_app feat-a/b
  assert_eq 1 "$status"
  assert_contains "$output" "Colisão de nomes"
  assert_contains "$output" "da branch 'feat/a-b'"
  git -C "$APP" show-ref --verify --quiet refs/heads/feat-a/b && fail "a branch feat-a/b não deveria ter sido criada"
  assert_eq "feat/a-b" "$(git -C "$FAKE_HUB/workspace/app-feat-a-b" branch --show-current)"
}

test_worktree_existente_da_mesma_branch_sugere_reutilizar() {
  setup_local_repo
  prepare_app feat/x
  prepare_app feat/x
  assert_eq 1 "$status"
  assert_contains "$output" "Workspace já existe"
}

# --- Issue ativa (docs/issue-flow.md) ------------------------------------------
assert_nada_preparado() {
  assert_not_exists "$FAKE_HUB/workspace/app-feat-7-x"
  assert_eq 1 "$(git -C "$APP" worktree list | wc -l | tr -d ' ')" "nenhuma worktree deveria ter sido criada"
}

test_issue_em_in_progress_prepara_e_aparece_no_resumo() {
  setup_local_repo
  prepare_app feat/7-x
  assert_eq 0 "$status" "$output"
  assert_contains "$output" "Issue       : #7 (In progress)"
  assert_contains "$(cat "$TEST_TMP/gh.log")" "o=dono -f r=app -F n=7"
}

test_issue_aceita_forma_com_igual_e_antes_dos_posicionais() {
  setup_local_repo
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_ISSUE="$ISSUE_OK" LOCAL_REPOS_DIR="$TEST_TMP/projetos" GITHUB_OWNER=dono \
    "$FAKE_HUB/scripts/prepare-workspace.sh" --issue=7 app feat/7-x
  assert_eq 0 "$status" "$output"
}

test_sem_issue_recusa_antes_de_tocar_no_repositorio() {
  setup_local_repo
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_ISSUE="$ISSUE_OK" LOCAL_REPOS_DIR="$TEST_TMP/projetos" GITHUB_OWNER=dono \
    "$FAKE_HUB/scripts/prepare-workspace.sh" app feat/7-x
  assert_eq 1 "$status"; assert_contains "$output" "Informe a issue da tarefa: --issue <N>"
  assert_nada_preparado
}

test_issue_fora_de_in_progress_recusa() {
  setup_local_repo
  for st in "" Draft Backlog Todo "In review"; do
    FAKE_ISSUE="OPEN|$st" prepare_app feat/7-x
    assert_eq 1 "$status" "status '$st' deveria recusar"
    assert_contains "$output" "está em '${st:-sem status}', não em 'In progress'"
  done
  assert_nada_preparado
}

test_issue_fechada_recusa() {
  setup_local_repo
  FAKE_ISSUE="CLOSED|Done" prepare_app feat/7-x
  assert_eq 1 "$status"; assert_contains "$output" "não está aberta (estado: CLOSED)"
  assert_nada_preparado
}

test_falha_na_consulta_da_issue_recusa() {
  setup_local_repo
  FAKE_ISSUE="" prepare_app feat/7-x
  assert_eq 1 "$status"; assert_contains "$output" "Não foi possível consultar a issue #7 de dono/app"
  assert_contains "$output" "Could not resolve to an Issue"
  assert_nada_preparado
}

test_numero_de_issue_invalido_recusa() {
  setup_local_repo
  prepare_app feat/7-x --issue 7a
  assert_eq 1 "$status"; assert_contains "$output" "Número de issue inválido: '7a'"
  prepare_app feat/7-x --issue
  assert_eq 2 "$status"
}

test_branch_audit_dispensa_issue_sem_consultar_o_github() {
  setup_local_repo
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_ISSUE="" LOCAL_REPOS_DIR="$TEST_TMP/projetos" GITHUB_OWNER=dono \
    "$FAKE_HUB/scripts/prepare-workspace.sh" app audit/2026-12-16
  assert_eq 0 "$status" "$output"
  [[ ! -s "$TEST_TMP/gh.log" ]] || fail "o gh não deveria ter sido chamado: $(cat "$TEST_TMP/gh.log")"
  case "$output" in *"Issue       :"*) fail "branch audit/ não deveria mostrar issue" ;; esac
}

test_branch_audit_ignora_issue_informada_com_aviso() {
  setup_local_repo
  FAKE_ISSUE="" prepare_app audit/2026-12-16 --issue 7
  assert_eq 0 "$status" "$output"
  assert_contains "$output" "dispensa issue; --issue 7 ignorado"
}

# --- Modo clone (gh falso que clona do remoto local) ---------------------------
setup_clone() {
  setup_local_repo
  rm -rf "$APP"                                  # sem repositório local: modo clone
}
prepare_clone() {  # <branch>
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_ISSUE="$ISSUE_OK" LOCAL_REPOS_DIR="$TEST_TMP/projetos" GITHUB_OWNER=dono \
    "$FAKE_HUB/scripts/prepare-workspace.sh" app "$1" --issue 7
}

test_clone_cria_workspace_na_branch_de_trabalho() {
  setup_clone
  prepare_clone feat/x
  assert_eq 0 "$status" "$output"
  assert_contains "$output" "Modo        : clone"
  assert_eq "feat/x" "$(git -C "$FAKE_HUB/workspace/app-feat-x" branch --show-current)"
}

test_clone_recusa_a_branch_padrao_e_descarta_o_clone() {
  setup_clone
  git -C "$TEST_TMP/seed" push -q origin main:develop
  git -C "$ORIGIN" symbolic-ref HEAD refs/heads/develop
  prepare_clone develop
  assert_eq 1 "$status"
  assert_contains "$output" "'develop' é a branch padrão do remoto"
  assert_not_exists "$FAKE_HUB/workspace/app-develop"
}

# --- Submódulos -----------------------------------------------------------------
# Remoto com um submódulo "lib" (de outro remoto local). O git >= 2.38.1 bloqueia o protocolo
# file em submódulos; os testes o liberam via ambiente (vale também para os scripts chamados).
seed_submodule() {  # [url do submódulo]
  export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always
  git init -q --bare -b main "$TEST_TMP/lib.git"
  git clone -q "$TEST_TMP/lib.git" "$TEST_TMP/lib-seed" 2>/dev/null
  echo lib > "$TEST_TMP/lib-seed/lib.txt"
  git -C "$TEST_TMP/lib-seed" add lib.txt && git -C "$TEST_TMP/lib-seed" commit -qm lib
  git -C "$TEST_TMP/lib-seed" push -q origin main
  git -C "$TEST_TMP/seed" submodule add -q "$TEST_TMP/lib.git" lib 2>/dev/null
  if [[ -n "${1:-}" ]]; then
    git -C "$TEST_TMP/seed" config -f .gitmodules submodule.lib.url "$1"
    git -C "$TEST_TMP/seed" add .gitmodules
  fi
  git -C "$TEST_TMP/seed" commit -qm submodulo
  git -C "$TEST_TMP/seed" push -q origin main
}

test_worktree_inicializa_submodulos() {
  setup_local_repo; seed_submodule
  prepare_app feat/x
  assert_eq 0 "$status" "$output"
  assert_eq "lib" "$(cat "$FAKE_HUB/workspace/app-feat-x/lib/lib.txt")"
  assert_contains "$output" "Submódulos  : inicializados"
}

test_clone_inicializa_submodulos() {
  setup_clone; seed_submodule
  prepare_clone feat/x
  assert_eq 0 "$status" "$output"
  assert_eq "lib" "$(cat "$FAKE_HUB/workspace/app-feat-x/lib/lib.txt")"
}

test_falha_nos_submodulos_so_avisa() {
  setup_local_repo; seed_submodule "$TEST_TMP/nao-existe.git"
  prepare_app feat/x
  assert_eq 0 "$status" "$output"
  assert_contains "$output" "Não foi possível inicializar os submódulos"
  assert_contains "$output" "Submódulos  : FALHOU ao inicializar"
  assert_exists "$FAKE_HUB/workspace/app-feat-x"
}

test_sem_submodulos_nao_mostra_a_linha() {
  setup_local_repo
  prepare_app feat/x
  assert_eq 0 "$status"
  case "$output" in *"Submódulos"*) fail "não deveria mencionar submódulos" ;; esac
}

# --- Resumo de stacks: monorepo e stacks sem guia ------------------------------
# Publica arquivos no remoto (seed) antes do prepare: <caminho> <conteúdo> ...
seed_files() {
  while [[ $# -gt 0 ]]; do
    mkdir -p "$(dirname "$TEST_TMP/seed/$1")"
    printf '%s\n' "$2" > "$TEST_TMP/seed/$1"
    git -C "$TEST_TMP/seed" add "$1"
    shift 2
  done
  git -C "$TEST_TMP/seed" commit -qm arquivos
  git -C "$TEST_TMP/seed" push -q origin main
}

test_resumo_lista_modulos_de_monorepo_e_guias() {
  setup_local_repo
  seed_files api/pom.xml '<artifactId>spring-boot-starter-web</artifactId>' \
             web/package.json '{"devDependencies": {"typescript": "~5.4"}}' \
             wallet/go.mod 'module wallet'
  prepare_app feat/x
  assert_eq 0 "$status"
  assert_contains "$output" "desconhecida na raiz; módulos detectados:"
  assert_contains "$output" "api/                     java-core java-spring"
  assert_contains "$output" "wallet/                  go (sem guia)"
  assert_contains "$output" "$FAKE_HUB/stacks/java-spring.md"
  assert_contains "$output" "$FAKE_HUB/stacks/typescript.md"
  assert_contains "$output" "Monorepo: confirme com o usuário"
  assert_contains "$output" "Stack sem guia no Hub (go)"
}

test_resumo_de_stack_sem_guia_na_raiz() {
  setup_local_repo
  seed_files go.mod 'module app'
  prepare_app feat/x
  assert_eq 0 "$status"
  assert_contains "$output" "Stack(s)    : desconhecida (sem guia: go)"
  assert_contains "$output" "Stack sem guia no Hub (go)"
}

test_resumo_de_stack_suportada_nao_avisa() {
  setup_local_repo
  seed_files pyproject.toml '[project]'
  prepare_app feat/x
  assert_eq 0 "$status"
  assert_contains "$output" "Stack(s)    : python"
  assert_contains "$output" "$FAKE_HUB/stacks/python.md"
  [[ "$output" != *"sem guia"* && "$output" != *"Monorepo"* ]] || fail "não deveria avisar: $output"
}
