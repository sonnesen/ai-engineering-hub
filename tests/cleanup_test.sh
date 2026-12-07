# shellcheck shell=bash
# shellcheck disable=SC2154  # output, status, TEST_TMP e HUB_ROOT vêm de tests/run.sh
# Testes de scripts/cleanup-workspace.sh. Executar com tests/run.sh.
#
# Cada teste monta um Hub falso em $TEST_TMP/hub (cópia do script + workspace/),
# um remoto "origin" e um repositório principal para as worktrees.

setup_hub() {
  HUB="$TEST_TMP/hub"; WS="$HUB/workspace"; CLEANUP="$HUB/scripts/cleanup-workspace.sh"
  mkdir -p "$HUB/scripts/lib" "$WS"
  cp "$HUB_ROOT/scripts/cleanup-workspace.sh" "$CLEANUP"
  cp "$HUB_ROOT/scripts/lib/require-git.sh" "$HUB_ROOT/scripts/lib/config.sh" "$HUB/scripts/lib/"
  git init -q --bare -b main "$TEST_TMP/origin.git"
  git clone -q "$TEST_TMP/origin.git" "$TEST_TMP/seed" 2>/dev/null
  echo a > "$TEST_TMP/seed/a"
  git -C "$TEST_TMP/seed" add a
  git -C "$TEST_TMP/seed" commit -qm init
  git -C "$TEST_TMP/seed" push -q origin main
  git clone -q "$TEST_TMP/origin.git" "$TEST_TMP/main"
}
new_worktree() { git -C "$TEST_TMP/main" worktree add -q -b "$1" "$WS/$2" origin/main 2>/dev/null; }
new_clone()    { git clone -q "$TEST_TMP/origin.git" "$WS/$1" 2>/dev/null; }

# --- Worktree ----------------------------------------------------------------
test_worktree_limpa_e_removida() {
  setup_hub; new_worktree b1 wt
  run "$CLEANUP" "$WS/wt" --yes
  assert_eq 0 "$status"; assert_not_exists "$WS/wt"
  git -C "$TEST_TMP/main" show-ref --verify --quiet refs/heads/b1 || fail "a branch b1 deveria ser preservada"
}

test_worktree_com_alteracao_e_recusada_mesmo_com_yes() {
  setup_hub; new_worktree b1 wt; echo x >> "$WS/wt/a"
  run "$CLEANUP" "$WS/wt" --yes
  assert_eq 1 "$status"; assert_exists "$WS/wt"
  assert_contains "$output" "Alterações não commitadas"
}

test_worktree_com_arquivo_novo_e_recusada() {
  setup_hub; new_worktree b1 wt; echo n > "$WS/wt/novo.txt"
  run "$CLEANUP" "$WS/wt" --yes
  assert_eq 1 "$status"; assert_exists "$WS/wt"
}

test_worktree_com_alteracao_e_force_e_removida() {
  setup_hub; new_worktree b1 wt; echo x >> "$WS/wt/a"
  run "$CLEANUP" "$WS/wt" --yes --force
  assert_eq 0 "$status"; assert_not_exists "$WS/wt"
}

test_worktree_com_commit_sem_push_e_removida() {
  # O commit fica na branch do repositório principal; nada se perde.
  setup_hub; new_worktree b1 wt
  echo y >> "$WS/wt/a"; git -C "$WS/wt" commit -qam c
  run "$CLEANUP" "$WS/wt" --yes
  assert_eq 0 "$status"; assert_not_exists "$WS/wt"
}

# --- Clone -------------------------------------------------------------------
test_clone_limpo_e_removido() {
  setup_hub; new_clone c
  run "$CLEANUP" "$WS/c" --yes
  assert_eq 0 "$status"; assert_not_exists "$WS/c"
}

test_clone_branch_nova_sem_commits_e_removido() {
  setup_hub; new_clone c; git -C "$WS/c" switch -qc feat/x
  run "$CLEANUP" "$WS/c" --yes
  assert_eq 0 "$status"; assert_not_exists "$WS/c"
}

test_clone_com_commit_nao_enviado_e_recusado() {
  setup_hub; new_clone c; git -C "$WS/c" switch -qc feat/y
  echo z >> "$WS/c/a"; git -C "$WS/c" commit -qam novo
  run "$CLEANUP" "$WS/c" --yes
  assert_eq 1 "$status"; assert_exists "$WS/c"
  assert_contains "$output" "Commits não enviados"
}

test_clone_com_stash_e_recusado() {
  setup_hub; new_clone c; echo s >> "$WS/c/a"; git -C "$WS/c" stash -q
  run "$CLEANUP" "$WS/c" --yes
  assert_eq 1 "$status"; assert_exists "$WS/c"
  assert_contains "$output" "stash"
}

test_clone_com_commit_em_head_destacado_e_recusado() {
  setup_hub; new_clone c; git -C "$WS/c" switch -q --detach
  echo d >> "$WS/c/a"; git -C "$WS/c" commit -qam det
  run "$CLEANUP" "$WS/c" --yes
  assert_eq 1 "$status"; assert_exists "$WS/c"
}

test_clone_com_commit_nao_enviado_e_force_e_removido() {
  setup_hub; new_clone c; git -C "$WS/c" switch -qc feat/y
  echo z >> "$WS/c/a"; git -C "$WS/c" commit -qam novo
  run "$CLEANUP" "$WS/c" --yes --force
  assert_eq 0 "$status"; assert_not_exists "$WS/c"
}

test_repositorio_sem_commits_e_removido() {
  setup_hub; git init -q "$WS/vazio"
  run "$CLEANUP" "$WS/vazio" --yes
  assert_eq 0 "$status"; assert_not_exists "$WS/vazio"
}

test_force_respondendo_nao_mantem() {
  setup_hub; new_clone c; echo s >> "$WS/c/a"
  set +e; output="$(echo n | "$CLEANUP" "$WS/c" --force 2>&1)"; status=$?; set -e
  assert_eq 0 "$status"; assert_exists "$WS/c"
  assert_contains "$output" "Cancelado"
}

test_sem_entrada_para_confirmar_falha_e_indica_yes() {
  setup_hub; new_worktree b1 wt
  set +e; output="$("$CLEANUP" "$WS/wt" < /dev/null 2>&1)"; status=$?; set -e
  assert_eq 1 "$status"; assert_exists "$WS/wt"
  assert_contains "$output" "--yes"
}

# --- Guardrails de caminho ---------------------------------------------------
test_recusa_caminho_fora_de_workspace() {
  setup_hub; mkdir -p "$TEST_TMP/fora/.git"
  run "$CLEANUP" "$TEST_TMP/fora" --yes
  assert_eq 1 "$status"; assert_exists "$TEST_TMP/fora"
  assert_contains "$output" "não está dentro"
}

test_recusa_subdiretorio_do_workspace() {
  setup_hub; new_clone c; mkdir -p "$WS/c/sub"
  run "$CLEANUP" "$WS/c/sub" --yes
  assert_eq 1 "$status"; assert_exists "$WS/c/sub"
}

# --- Resultados do run-sensors.sh (workspace/.sensors/<workspace>) -------------
test_remove_resultados_dos_sensores_do_workspace() {
  setup_hub; new_worktree b1 wt; new_clone wt2
  mkdir -p "$WS/.sensors/wt/_raiz/20260101-000000" "$WS/.sensors/wt2/_raiz/20260101-000000"
  run "$CLEANUP" "$WS/wt" --yes
  assert_eq 0 "$status"
  assert_not_exists "$WS/.sensors/wt"
  assert_exists "$WS/.sensors/wt2"   # outro workspace (mesmo prefixo) é preservado
  run "$CLEANUP" "$WS/wt2" --yes
  assert_eq 0 "$status"; assert_not_exists "$WS/.sensors/wt2"
}

test_recusa_mantem_resultados_dos_sensores() {
  setup_hub; new_worktree b1 wt; echo x >> "$WS/wt/a"
  mkdir -p "$WS/.sensors/wt/_raiz/20260101-000000"
  run "$CLEANUP" "$WS/wt" --yes
  assert_eq 1 "$status"; assert_exists "$WS/.sensors/wt"
}

test_recusa_remover_a_pasta_de_resultados() {
  setup_hub; mkdir -p "$WS/.sensors/wt"
  run "$CLEANUP" "$WS/.sensors" --yes
  assert_eq 1 "$status"; assert_exists "$WS/.sensors/wt"
}

# --- Submódulos ------------------------------------------------------------------
# Repositório principal com submódulo "lib"; o workspace o inicializa como o prepare faz.
setup_submodule() {
  export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always
  git init -q --bare -b main "$TEST_TMP/lib.git"
  git clone -q "$TEST_TMP/lib.git" "$TEST_TMP/lib-seed" 2>/dev/null
  git -C "$TEST_TMP/lib-seed" commit -q --allow-empty -m lib
  git -C "$TEST_TMP/lib-seed" push -q origin main
  git -C "$TEST_TMP/seed" submodule add -q "$TEST_TMP/lib.git" lib 2>/dev/null
  git -C "$TEST_TMP/seed" commit -qm submodulo
  git -C "$TEST_TMP/seed" push -q origin main
  git -C "$TEST_TMP/main" pull -q
}
commit_in_submodule() {  # <workspace>: commit no submódulo e o ponteiro no principal
  git -C "$1/lib" commit -q --allow-empty -m "trabalho no submódulo"
  git -C "$1" commit -qam "aponta lib"
}

test_worktree_com_submodulo_limpo_e_removida() {
  setup_hub; setup_submodule; new_worktree b1 wt
  git -C "$WS/wt" submodule update -q --init
  run "$CLEANUP" "$WS/wt" --yes
  assert_eq 0 "$status" "$output"; assert_not_exists "$WS/wt"
}

test_worktree_com_commit_nao_enviado_no_submodulo_e_recusada() {
  setup_hub; setup_submodule; new_worktree b1 wt
  git -C "$WS/wt" submodule update -q --init
  commit_in_submodule "$WS/wt"
  run "$CLEANUP" "$WS/wt" --yes
  assert_eq 1 "$status"; assert_exists "$WS/wt"
  assert_contains "$output" "Commits em submódulos não enviados"
  assert_contains "$output" "lib: "
}

test_clone_com_commit_nao_enviado_no_submodulo_e_recusado() {
  setup_hub; setup_submodule; new_clone cl
  git -C "$WS/cl" submodule update -q --init
  commit_in_submodule "$WS/cl"
  git -C "$WS/cl" push -q origin main
  run "$CLEANUP" "$WS/cl" --yes
  assert_eq 1 "$status"; assert_exists "$WS/cl"
  assert_contains "$output" "Commits em submódulos não enviados"
}

# --- Colisão de nomes (feat/a-b e feat-a/b geram a mesma pasta) ----------------
test_repo_branch_recusa_workspace_de_outra_branch_com_mesma_pasta() {
  setup_hub; new_worktree feat/a-b app-feat-a-b
  run "$CLEANUP" app feat-a/b --yes
  assert_eq 1 "$status"; assert_exists "$WS/app-feat-a-b"
  assert_contains "$output" "workspace da branch 'feat/a-b'"
}

test_repo_branch_remove_workspace_da_propria_branch() {
  setup_hub; new_worktree feat/a-b app-feat-a-b
  run "$CLEANUP" app feat/a-b --yes
  assert_eq 0 "$status"; assert_not_exists "$WS/app-feat-a-b"
}

# --- --delete-branch -------------------------------------------------------------
has_branch() { git -C "$TEST_TMP/main" show-ref --verify --quiet "refs/heads/$1"; }
# Repositórios locais em $TEST_TMP (o "main" faz o papel de $LOCAL_REPOS_DIR/<repo>).
cleanup_local() { run env LOCAL_REPOS_DIR="$TEST_TMP" "$CLEANUP" "$@"; }

test_delete_branch_sem_commits_proprios_apaga_a_branch() {
  # Auditoria: a branch não tem commits além de origin/main.
  setup_hub; new_worktree audit/x wt
  run "$CLEANUP" "$WS/wt" --yes --delete-branch
  assert_eq 0 "$status"; assert_not_exists "$WS/wt"
  ! has_branch audit/x || fail "a branch audit/x deveria ter sido apagada"
  assert_contains "$output" "Branch local 'audit/x' apagada"
}

test_delete_branch_com_commit_so_local_nao_remove_nada() {
  setup_hub; new_worktree b1 wt
  echo y >> "$WS/wt/a"; git -C "$WS/wt" commit -qam c
  run "$CLEANUP" "$WS/wt" --yes --delete-branch
  assert_eq 1 "$status"; assert_exists "$WS/wt"
  has_branch b1 || fail "a branch b1 deveria ser preservada"
  assert_contains "$output" "Commits da branch 'b1' fora de qualquer remoto"
}

test_delete_branch_com_branch_enviada_apaga() {
  setup_hub; new_worktree b1 wt
  echo y >> "$WS/wt/a"; git -C "$WS/wt" commit -qam c; git -C "$WS/wt" push -q origin b1 2>/dev/null
  run "$CLEANUP" "$WS/wt" --yes --delete-branch
  assert_eq 0 "$status"; assert_not_exists "$WS/wt"
  ! has_branch b1 || fail "a branch b1 deveria ter sido apagada"
}

test_delete_branch_busca_merge_feito_depois_do_prepare() {
  # O merge chega ao remoto por fora; só o fetch do cleanup mostra que os commits estão lá.
  setup_hub; new_worktree b1 wt
  echo y >> "$WS/wt/a"; git -C "$WS/wt" commit -qam c
  git -C "$TEST_TMP/seed" fetch -q "$TEST_TMP/main" b1
  git -C "$TEST_TMP/seed" merge -q --ff-only FETCH_HEAD
  git -C "$TEST_TMP/seed" push -q origin main
  run "$CLEANUP" "$WS/wt" --yes --delete-branch
  assert_eq 0 "$status"
  ! has_branch b1 || fail "a branch b1 deveria ter sido apagada"
}

test_delete_branch_em_head_destacado_nao_remove_nada() {
  setup_hub; git -C "$TEST_TMP/main" worktree add -q --detach "$WS/wt" origin/main 2>/dev/null
  run "$CLEANUP" "$WS/wt" --yes --delete-branch
  assert_eq 1 "$status"; assert_exists "$WS/wt"
  assert_contains "$output" "HEAD destacado"
}

test_sem_delete_branch_preserva_e_sugere_a_flag() {
  setup_hub; new_worktree b1 wt
  run "$CLEANUP" "$WS/wt" --yes
  assert_eq 0 "$status"; has_branch b1 || fail "a branch b1 deveria ser preservada"
  assert_contains "$output" "cleanup-workspace.sh main b1 --delete-branch"
}

test_delete_branch_sem_workspace_apaga_do_repositorio_local() {
  # Workspace removido antes (cleanup sem a flag): a branch ficou no repositório local.
  setup_hub; new_worktree audit/x main-audit-x
  run "$CLEANUP" "$WS/main-audit-x" --yes
  has_branch audit/x || fail "pré-condição: a branch deveria existir"
  cleanup_local main audit/x --yes --delete-branch
  assert_eq 0 "$status"
  ! has_branch audit/x || fail "a branch audit/x deveria ter sido apagada"
}

test_delete_branch_sem_workspace_recusa_commits_so_locais() {
  setup_hub; new_worktree b1 main-b1
  echo y >> "$WS/main-b1/a"; git -C "$WS/main-b1" commit -qam c
  run "$CLEANUP" "$WS/main-b1" --yes
  cleanup_local main b1 --yes --delete-branch
  assert_eq 1 "$status"; has_branch b1 || fail "a branch b1 deveria ser preservada"
}

test_delete_branch_recusa_branch_protegida() {
  setup_hub
  cleanup_local main main --yes --delete-branch
  assert_eq 1 "$status"; has_branch main || fail "a main deveria ser preservada"
  assert_contains "$output" "branch protegida"
}

test_delete_branch_sem_workspace_e_sem_branch_falha() {
  setup_hub
  cleanup_local main nao-existe --yes --delete-branch
  assert_eq 1 "$status"; assert_contains "$output" "não existe"
}
