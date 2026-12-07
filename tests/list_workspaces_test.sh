# shellcheck shell=bash
# shellcheck disable=SC2154  # output, status, TEST_TMP e HUB_ROOT vêm de tests/run.sh
# Testes de scripts/list-workspaces.sh. Executar com tests/run.sh.
#
# Hub falso em $TEST_TMP/hub com workspaces reais (worktree e clone) e um `gh` falso que
# responde o PR de cada branch a partir de $TEST_TMP/prs (linhas "<branch> #<n> <STATE>").

setup_hub() {
  HUB="$TEST_TMP/hub"; WS="$HUB/workspace"; LIST="$HUB/scripts/list-workspaces.sh"
  mkdir -p "$HUB/scripts" "$WS" "$TEST_TMP/bin"
  cp "$HUB_ROOT/scripts/list-workspaces.sh" "$LIST"
  git init -q --bare -b main "$TEST_TMP/origin.git"
  git clone -q "$TEST_TMP/origin.git" "$TEST_TMP/main" 2>/dev/null
  echo a > "$TEST_TMP/main/a" && git -C "$TEST_TMP/main" add a && git -C "$TEST_TMP/main" commit -qm init
  git -C "$TEST_TMP/main" push -q origin main
  : > "$TEST_TMP/prs"
  cat > "$TEST_TMP/bin/gh" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == "auth" ]] && exit 0
while [[ $# -gt 0 ]]; do [[ "$1" == "--head" ]] && head="$2"; shift; done
awk -v b="$head" '$1 == b { print $2 " " $3 }' "$PRS_FILE"
EOF
  chmod +x "$TEST_TMP/bin/gh"
}
list() { run env PATH="$TEST_TMP/bin:$PATH" PRS_FILE="$TEST_TMP/prs" "$LIST" "$@"; }
new_worktree() { git -C "$TEST_TMP/main" worktree add -q -b "$1" "$WS/$2" origin/main 2>/dev/null; }
new_clone()    { git clone -q "$TEST_TMP/origin.git" "$WS/$1" 2>/dev/null; git -C "$WS/$1" switch -q -c "$2"; }
row() { grep -E "^$1 " <<< "$output"; }  # linha da tabela do workspace <nome>

test_sem_workspaces() {
  setup_hub
  list
  assert_eq 0 "$status"; assert_contains "$output" "Nenhum workspace"
}

test_worktree_limpa_com_pr_mergeado_e_removivel() {
  setup_hub; new_worktree feat/a app-feat-a
  printf 'feat/a #12 MERGED\n' > "$TEST_TMP/prs"
  list
  assert_eq 0 "$status"
  assert_contains "$(row app-feat-a)" "worktree"
  assert_contains "$(row app-feat-a)" "feat/a"
  assert_contains "$(row app-feat-a)" "nenhuma"
  assert_contains "$(row app-feat-a)" "#12 mergeado"
  assert_contains "$output" "scripts/cleanup-workspace.sh workspace/app-feat-a --yes --delete-branch"
}

test_pr_fechado_sem_merge_preserva_a_branch_na_sugestao() {
  setup_hub; new_worktree feat/f app-feat-f
  printf 'feat/f #14 CLOSED\n' > "$TEST_TMP/prs"
  list
  assert_contains "$output" "scripts/cleanup-workspace.sh workspace/app-feat-f --yes"
  [[ "$output" != *"app-feat-f --yes --delete-branch"* ]] || fail "PR fechado sem merge não deveria apagar a branch"
}

test_pendencias_impedem_sugestao_de_remocao() {
  setup_hub; new_worktree feat/b app-feat-b
  echo x >> "$WS/app-feat-b/a"; echo n > "$WS/app-feat-b/novo"
  printf 'feat/b #13 CLOSED\n' > "$TEST_TMP/prs"
  list
  assert_contains "$(row app-feat-b)" "2 alterações"
  assert_contains "$(row app-feat-b)" "#13 fechado"
  [[ "$output" != *"cleanup-workspace.sh workspace/app-feat-b"* ]] || fail "não deveria sugerir remover"
}

test_clone_com_commit_nao_enviado_e_stash() {
  setup_hub; new_clone app-feat-c feat/c
  echo y >> "$WS/app-feat-c/a" && git -C "$WS/app-feat-c" stash -q
  echo z > "$WS/app-feat-c/b" && git -C "$WS/app-feat-c" add b && git -C "$WS/app-feat-c" commit -qm b
  list
  assert_contains "$(row app-feat-c)" "clone"
  assert_contains "$(row app-feat-c)" "1 commit não enviado, 1 stash"
  assert_contains "$(row app-feat-c)" "sem PR"
}

test_pr_aberto_nao_e_removivel() {
  setup_hub; new_worktree feat/d app-feat-d
  printf 'feat/d #14 OPEN\n' > "$TEST_TMP/prs"
  list
  assert_contains "$(row app-feat-d)" "#14 aberto"
  [[ "$output" != *"podem ser removidos"* ]] || fail "PR aberto não deveria ser sugerido para remoção"
}

test_no_pr_nao_consulta_o_github() {
  setup_hub; new_worktree feat/e app-feat-e
  printf 'feat/e #15 MERGED\n' > "$TEST_TMP/prs"
  list --no-pr
  assert_eq 0 "$status"
  [[ "$(row app-feat-e)" != *"#15"* ]] || fail "--no-pr não deveria consultar o gh"
}

test_mostra_ultima_execucao_dos_sensores() {
  setup_hub; new_worktree feat/f app-feat-f
  local old="$WS/.sensors/app-feat-f/_raiz/20260101-000000" new="$WS/.sensors/app-feat-f/_raiz/20260102-000000"
  mkdir -p "$old" "$new"
  printf 'Build + testes\tx\tvermelho (saída 1)\t3s\n' > "$old/resultados.tsv"
  printf 'Formatação\t—\tnão configurado (sem Spotless no build)\t-\nBuild + testes\tx\tverde: 3 passando\t3s\n' \
    > "$new/resultados.tsv"
  list
  assert_contains "$(row app-feat-f)" "verde 1/1 (20260102-000000)"
}

test_pasta_que_nao_e_git_aparece_marcada() {
  setup_hub; mkdir -p "$WS/lixo"
  list
  assert_contains "$(row lixo)" "não é worktree nem clone"
}

test_ignora_a_pasta_de_resultados_dos_sensores() {
  setup_hub; mkdir -p "$WS/.sensors/x"
  list
  assert_contains "$output" "Nenhum workspace"
}

test_mostra_regressoes_da_ultima_execucao() {
  setup_hub; new_worktree feat/g app-feat-g
  local run="$WS/.sensors/app-feat-g/_raiz/20260103-000000"
  mkdir -p "$run"
  printf 'Testes\tpytest\tverde: 5 passando, 2 pulados\t1s\tpassando=5 falhando=0 pulados=2\n' > "$run/resultados.tsv"
  printf 'Testes\tpulados 0 → 2\n' > "$run/regressoes.tsv"
  list
  assert_contains "$(row app-feat-g)" "verde 1/1, 1 regressão (20260103-000000)"
}

test_mostra_limite_de_tentativas() {
  setup_hub; new_worktree feat/h app-feat-h
  local run="$WS/.sensors/app-feat-h/_raiz/20260104-000000"
  mkdir -p "$run"
  printf 'Estilo\tmvn checkstyle:check\tvermelho (saída 1)\t1s\t\n' > "$run/resultados.tsv"
  printf 'Estilo\t3\n' > "$run/limite.tsv"
  list
  assert_contains "$(row app-feat-h)" "vermelho 1/1, limite de tentativas atingido (20260104-000000)"
}

# --- Registro de auditoria do hook ---------------------------------------------
test_resume_o_registro_de_auditoria_do_hook() {
  setup_hub; mkdir -p "$WS/.logs"
  printf '%s\n' \
    '{"ts": "2026-12-01T10:00:00+00:00", "session": "", "tool": "Bash", "cwd": "/x", "decision": "deny", "reasons": ["a"]}' \
    '{"ts": "2026-12-02T10:00:00+00:00", "session": "", "tool": "Bash", "cwd": "/x", "decision": "ask", "reasons": ["b"]}' \
    '{"ts": "2026-12-03T10:00:00+00:00", "session": "", "tool": "Write", "cwd": "/x", "decision": "ask", "reasons": ["c"]}' \
    > "$WS/.logs/guardrails.jsonl"
  list --no-pr
  assert_eq 0 "$status"
  assert_contains "$output" "Nenhum workspace"
  assert_contains "$output" "Guardrails desde 2026-12-01: 1 negada, 2 confirmações pedidas"
  new_worktree feat/i app-feat-i
  list --no-pr
  assert_contains "$output" "Guardrails desde 2026-12-01"
  [[ -z "$(row .logs)" ]] || fail ".logs não é um workspace"
}

test_sem_registro_de_auditoria_nao_mostra_resumo() {
  setup_hub
  list --no-pr
  [[ "$output" != *"Guardrails desde"* ]] || fail "sem registro, sem resumo"
}
