# shellcheck shell=bash
# shellcheck disable=SC2154  # output, status, TEST_TMP e HUB_ROOT vêm de tests/run.sh
# Testes de scripts/lib/require-git.sh e da checagem nos scripts. Executar com tests/run.sh.

# shellcheck source=../scripts/lib/require-git.sh
source "$HUB_ROOT/scripts/lib/require-git.sh"

# git falso: responde `--version` com o texto dado e repassa o resto ao git real.
fake_git_version() {  # <saída de git --version>
  local real; real="$(command -v git)"
  mkdir -p "$TEST_TMP/bin"
  cat > "$TEST_TMP/bin/git" <<FAKE
#!/usr/bin/env bash
if [[ "\${1:-}" == "--version" ]]; then echo "$1"; exit 0; fi
exec "$real" "\$@"
FAKE
  chmod +x "$TEST_TMP/bin/git"
}
with_fake_git() { PATH="$TEST_TMP/bin:$PATH" "$@"; }

# --- version_at_least --------------------------------------------------------
test_compara_major_e_minor() {
  version_at_least 2.31.0 2.31 || fail "2.31.0 >= 2.31"
  version_at_least 2.45.1 2.31 || fail "2.45.1 >= 2.31"
  version_at_least 3.0 2.31    || fail "3.0 >= 2.31"
  version_at_least 2.100 2.31  || fail "2.100 >= 2.31 (comparação numérica, não textual)"
  if version_at_least 2.30.9 2.31; then fail "2.30.9 < 2.31"; fi
  if version_at_least 1.99 2.31;   then fail "1.99 < 2.31"; fi
}

# --- require_git -------------------------------------------------------------
die()  { echo "DIE: $*"; exit 1; }
warn() { echo "WARN: $*"; }

test_aceita_formatos_de_versao_de_cada_plataforma() {
  for v in "git version 2.31.0" "git version 2.39.5 (Apple Git-154)" "git version 2.45.1.windows.1"; do
    fake_git_version "$v"
    run with_fake_git require_git
    assert_eq 0 "$status" "recusou: $v"
    assert_eq "" "$output" "saída inesperada para: $v"
  done
}

test_recusa_versao_antiga() {
  fake_git_version "git version 2.30.2"
  run with_fake_git require_git
  assert_eq 1 "$status"
  assert_contains "$output" "git 2.30.2 é antigo demais"
  assert_contains "$output" ">= 2.31"
}

test_versao_ilegivel_avisa_e_segue() {
  fake_git_version "versão desconhecida"
  run with_fake_git require_git
  assert_eq 0 "$status"
  assert_contains "$output" "WARN: Não foi possível ler a versão do git"
}

# --- Nos scripts -------------------------------------------------------------
test_prepare_recusa_git_antigo_antes_de_qualquer_acao() {
  fake_git_version "git version 2.25.1"
  run with_fake_git env LOCAL_REPOS_DIR="$TEST_TMP/vazio" "$HUB_ROOT/scripts/prepare-workspace.sh" app feat/x
  assert_eq 1 "$status"
  assert_contains "$output" "git 2.25.1 é antigo demais"
}

test_prepare_help_funciona_com_git_antigo() {
  fake_git_version "git version 2.25.1"
  run with_fake_git "$HUB_ROOT/scripts/prepare-workspace.sh" --help
  assert_eq 0 "$status"
}

test_cleanup_recusa_git_antigo() {
  fake_git_version "git version 2.25.1"
  run with_fake_git "$HUB_ROOT/scripts/cleanup-workspace.sh" app feat/x --yes
  assert_eq 1 "$status"
  assert_contains "$output" "git 2.25.1 é antigo demais"
}

# --- Fora do bash: para com mensagem clara (ex.: `source` no zsh) -------------
test_require_git_fora_do_bash_para_com_mensagem() {
  local sh_bin
  for sh_bin in dash zsh; do
    command -v "$sh_bin" >/dev/null 2>&1 || continue
    # O source falha (status 1) antes do código só de bash; o shell de quem chamou segue vivo.
    run "$sh_bin" -c ". '$HUB_ROOT/scripts/lib/require-git.sh'; echo \"source=\$?\""
    assert_contains "$output" "requer bash"
    assert_contains "$output" "source=1"
    [[ "$output" != *"bad option"* && "$output" != *"rror"* ]] || fail "$sh_bin: erro além da mensagem: $output"
  done
}
