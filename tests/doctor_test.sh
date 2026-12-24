# shellcheck shell=bash
# shellcheck disable=SC2154  # output, status, TEST_TMP e HUB_ROOT vêm de tests/run.sh
# Testes de scripts/doctor.sh. Executar com tests/run.sh.
#
# Cada teste monta um Hub falso em $TEST_TMP/hub (doctor, libs e hook) e roda o doctor com
# PATH restrito a $TEST_TMP/bin: só as ferramentas ligadas por tools(), mais as falsas de fake().

setup_hub() {
  HUB="$TEST_TMP/hub"; BIN="$TEST_TMP/bin"
  mkdir -p "$HUB/scripts/lib" "$HUB/.claude" "$BIN"
  cp "$HUB_ROOT/scripts/doctor.sh" "$HUB/scripts/"
  cp "$HUB_ROOT/scripts/lib/config.sh" "$HUB_ROOT/scripts/lib/require-git.sh" "$HUB/scripts/lib/"
  cp -r "$HUB_ROOT/.claude/hooks" "$HUB/.claude/"
  git init -q -b feat/x "$HUB"
  git -C "$HUB" remote add origin https://github.com/dono-teste/hub.git
  # Utilitários básicos de que o doctor, as libs e o hook precisam.
  tools bash env dirname sed cat git python3 timeout realpath
  fake gh 'exit 0'
  fake shellcheck 'exit 0'
}
tools() {  # <comando...>: liga o comando real em $BIN
  local t
  for t in "$@"; do ln -sf "$(command -v "$t")" "$BIN/$t"; done
}
fake() {  # <nome> <corpo do script>
  rm -f "$BIN/$1"
  printf '#!%s\n%s\n' "$(command -v bash)" "$2" > "$BIN/$1"
  chmod +x "$BIN/$1"
}
doctor() { run env -i HOME="$TEST_TMP" PATH="$BIN" "$(command -v bash)" "$HUB/scripts/doctor.sh" "$@"; }

test_ambiente_completo_sai_com_0() {
  setup_hub
  doctor
  assert_eq 0 "$status" "$output"
  assert_contains "$output" "hook de guardrails responde"
  assert_contains "$output" "GITHUB_OWNER=dono-teste"
  assert_contains "$output" "Ambiente pronto"
}

test_sem_python_avisa_que_os_guardrails_estao_desligados() {
  setup_hub; rm "$BIN/python3"
  doctor
  assert_eq 1 "$status"
  assert_contains "$output" "python3 não encontrado"
  assert_contains "$output" "SEM os guardrails"
}

test_python_antigo_e_erro() {
  setup_hub; fake python3 'echo 3.8'
  doctor
  assert_eq 1 "$status"
  assert_contains "$output" "python3 3.8 é antigo demais"
}

test_python_sem_tomllib_so_avisa() {
  setup_hub
  real="$(command -v python3)"
  fake python3 "case \"\$*\" in *version_info*) echo 3.10 ;; *) exec '$real' \"\$@\" ;; esac"
  doctor
  assert_eq 0 "$status" "$output"
  assert_contains "$output" "python3 3.10: sem tomllib"
  assert_contains "$output" "hook de guardrails responde"
}

test_hook_que_nao_nega_e_erro() {
  setup_hub; printf 'print("")\n' > "$HUB/.claude/hooks/guardrails.py"
  doctor
  assert_eq 1 "$status"
  assert_contains "$output" "não negou um git push --force"
}

test_git_antigo_e_erro() {
  setup_hub
  real="$(command -v git)"
  fake git "if [[ \"\${1:-}\" == --version ]]; then echo 'git version 2.30.2'; exit 0; fi; exec '$real' \"\$@\""
  doctor
  assert_eq 1 "$status"
  assert_contains "$output" "git 2.30.2 é antigo demais"
}

test_gh_ausente_ou_sem_login_e_erro() {
  setup_hub; rm "$BIN/gh"
  doctor
  assert_eq 1 "$status"; assert_contains "$output" "gh não encontrado"
  fake gh 'exit 1'
  doctor
  assert_eq 1 "$status"; assert_contains "$output" "gh auth login"
  doctor --no-gh
  assert_eq 0 "$status" "$output"; assert_contains "$output" "autenticação não verificada"
}

test_falta_de_timeout_e_erro_mas_o_hook_e_verificado() {
  setup_hub; rm "$BIN/timeout"
  doctor
  assert_eq 1 "$status"
  assert_contains "$output" "timeout não encontrado"
  assert_contains "$output" "hook de guardrails responde"
}

test_configuracao_invalida() {
  setup_hub
  git -C "$HUB" remote remove origin
  printf 'LOCAL_REPOS_DIR=/nao/existe\nGITHUB_OWNR=erro\n' > "$HUB/.env"
  doctor
  assert_eq 1 "$status"
  assert_contains "$output" "LOCAL_REPOS_DIR=/nao/existe não é uma pasta"
  assert_contains "$output" "chave desconhecida 'GITHUB_OWNR'"
  assert_contains "$output" "GITHUB_OWNER vazio"
}

test_sem_shellcheck_so_avisa() {
  setup_hub; rm "$BIN/shellcheck"
  doctor
  assert_eq 0 "$status" "$output"
  assert_contains "$output" "shellcheck não encontrado"
}

test_opcao_invalida_sai_com_2() {
  setup_hub
  doctor --xyz
  assert_eq 2 "$status"; assert_contains "$output" "Uso:"
}

test_sem_copilot_nao_ha_secao_dele() {
  setup_hub
  doctor
  assert_eq 0 "$status" "$output"
  [[ "$output" != *"Copilot"* ]] || fail "não deveria citar o Copilot: $output"
}

test_copilot_com_hub_confiavel_confere_o_hook() {
  setup_hub; fake copilot 'exit 0'
  mkdir -p "$TEST_TMP/.copilot"
  printf '// gerenciado\n{"trustedFolders": ["%s"]}\n' "$HUB" > "$TEST_TMP/.copilot/config.json"
  doctor
  assert_eq 0 "$status" "$output"
  assert_contains "$output" "hook entende as escritas do Copilot CLI"
  assert_contains "$output" "Hub é pasta confiável"
}

test_copilot_sem_pasta_confiavel_avisa() {
  setup_hub; fake copilot 'exit 0'
  doctor
  assert_eq 0 "$status" "$output"
  assert_contains "$output" "não está nas pastas confiáveis"
}

test_copilot_com_hook_que_ignora_o_patch_e_erro() {
  setup_hub; fake copilot 'exit 0'
  # hook que só entende o formato do Claude: nega o push, mas deixa o patch passar
  cat > "$HUB/.claude/hooks/guardrails.py" <<'PY'
import sys
if '"Bash"' in sys.stdin.read():
    print('{"hookSpecificOutput": {"permissionDecision": "deny"}}')
PY
  doctor
  assert_eq 1 "$status"
  assert_contains "$output" "não negou uma escrita no formato do Copilot CLI"
}
