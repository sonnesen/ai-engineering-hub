# shellcheck shell=bash
# shellcheck disable=SC2154  # output, status, TEST_TMP e HUB_ROOT vêm de tests/run.sh
# Testes de scripts/run-sensors.sh. Executar com tests/run.sh.
#
# Cada teste monta um Hub falso em $TEST_TMP/hub (cópia do script + lib) com um projeto em
# workspace/app. A execução usa ferramentas falsas (mvn, pytest, npm) em $TEST_TMP/bin, que
# imprimem saídas típicas e terminam com o código pedido em variáveis FAKE_*.

setup_hub() {
  HUB="$TEST_TMP/hub"; WS="$HUB/workspace"; APP="$WS/app"; SENSORS="$HUB/scripts/run-sensors.sh"
  mkdir -p "$HUB/scripts/lib" "$APP" "$TEST_TMP/bin"
  cp "$HUB_ROOT/scripts/run-sensors.sh" "$SENSORS"
  cp "$HUB_ROOT/scripts/lib/detect-stack.sh" "$HUB/scripts/lib/"
}
put() {  # <arquivo em workspace/app> [conteúdo]
  mkdir -p "$(dirname "$APP/$1")"
  printf '%s\n' "${2:-}" > "$APP/$1"
}
fake_tool() {  # <nome> <corpo do script>
  printf '#!/usr/bin/env bash\n%s\n' "$2" > "$TEST_TMP/bin/$1"
  chmod +x "$TEST_TMP/bin/$1"
}
sensors() { run env PATH="$TEST_TMP/bin:$PATH" "$SENSORS" "$@"; }
plan() { sensors "$APP" --dry-run; }

# --- Validações --------------------------------------------------------------
test_recusa_pasta_fora_de_workspace() {
  setup_hub; mkdir -p "$TEST_TMP/fora"
  sensors "$TEST_TMP/fora"
  assert_eq 2 "$status"; assert_contains "$output" "não está dentro de workspace/"
}

test_dry_run_vale_fora_de_workspace_sem_gravar_nada() {
  setup_hub; mkdir -p "$TEST_TMP/fora"; printf '<project/>\n' > "$TEST_TMP/fora/pom.xml"
  sensors "$TEST_TMP/fora" --dry-run
  assert_eq 0 "$status"; assert_contains "$output" "Build + testes	mvn -B clean verify"
  assert_not_exists "$WS/.sensors"
}

test_stack_sem_guia_retorna_2() {
  setup_hub; put go.mod 'module app'
  plan
  assert_eq 2 "$status"; assert_contains "$output" "Stack sem guia no Hub (go)"
}

test_monorepo_pede_o_modulo() {
  setup_hub; put api/pom.xml '<project/>'; put web/package.json '{}'
  plan
  assert_eq 2 "$status"; assert_contains "$output" "Rode por módulo"; assert_contains "$output" "api web"
  sensors "$APP/api" --dry-run
  assert_eq 0 "$status"; assert_contains "$output" "Build + testes	mvn -B clean verify"
}

# --- Plano (--dry-run) ---------------------------------------------------------
test_plano_maven_com_plugins_e_sem_wrapper() {
  setup_hub
  put pom.xml '<artifactId>spring-boot-starter-web</artifactId>
<artifactId>spotless-maven-plugin</artifactId>
<artifactId>jacoco-maven-plugin</artifactId>'
  plan
  assert_eq 0 "$status"
  assert_contains "$output" "Sem ./mvnw: usando mvn"
  assert_contains "$output" "Formatação	mvn -B spotless:check"
  assert_contains "$output" "Estilo	— (não configurado: sem Checkstyle no build)"
  assert_contains "$output" "Build + testes	mvn -B clean verify"
  assert_contains "$output" "Cobertura	mvn -B jacoco:report"
}

test_plano_gradle_com_wrapper() {
  setup_hub; put settings.gradle "include 'core'"; put core/build.gradle 'plugins { id "checkstyle" }'
  put gradlew ''; chmod +x "$APP/gradlew"
  plan
  assert_eq 0 "$status"
  assert_contains "$output" "Estilo	./gradlew checkstyleMain checkstyleTest"
  assert_contains "$output" "Build + testes	./gradlew check"
}

test_plano_python_com_uv_ruff_e_cobertura() {
  setup_hub; put uv.lock ''
  put pyproject.toml '[dependency-groups]
dev = ["ruff", "mypy", "pytest", "pytest-cov"]'
  plan
  assert_eq 0 "$status"
  assert_contains "$output" "Lint	uv run ruff check ."
  assert_contains "$output" "Formatação	uv run ruff format --check ."
  assert_contains "$output" "Tipos	uv run mypy ."
  assert_contains "$output" "Testes + cobertura	uv run pytest --cov --cov-report=term-missing"
}

test_plano_python_sem_ferramentas() {
  setup_hub; put requirements.txt 'flask'
  plan
  assert_eq 0 "$status"
  assert_contains "$output" "Lint	— (não configurado: sem ruff configurado)"
  assert_contains "$output" "Testes	— (não configurado: sem pytest configurado)"
}

test_plano_typescript_com_pnpm_e_scripts() {
  setup_hub; put pnpm-lock.yaml ''; put tsconfig.json '{}'; mkdir -p "$APP/node_modules"
  put package.json '{"scripts": {"typecheck": "tsc", "lint": "eslint .", "test": "vitest", "build": "vite build"},
 "devDependencies": {"typescript": "^5", "prettier": "^3"}}'
  put .prettierrc '{}'
  plan
  assert_eq 0 "$status"
  assert_contains "$output" "Tipos	pnpm run typecheck"
  assert_contains "$output" "Lint	pnpm run lint"
  assert_contains "$output" "Formatação	pnpm exec prettier --check ."
  assert_contains "$output" "Testes	pnpm test"
  assert_contains "$output" "Build	pnpm run build"
  [[ "$output" != *"node_modules ausente"* ]] || fail "não deveria avisar sobre node_modules"
}

test_plano_javascript_sem_testes_e_sem_node_modules() {
  setup_hub
  put package.json '{"scripts": {"test": "echo \"Error: no test specified\" && exit 1"}}'
  plan
  assert_eq 0 "$status"
  assert_contains "$output" "node_modules ausente"
  assert_contains "$output" "Tipos	— (não configurado: sem checkJs nem script typecheck)"
  assert_contains "$output" "Testes	— (não configurado: sem script test nem vitest/jest)"
}

test_plano_com_duas_stacks_rotula_os_sensores() {
  setup_hub; put pom.xml '<project/>'; put package.json '{"scripts": {"build": "x"}}'
  plan
  assert_eq 0 "$status"
  assert_contains "$output" "Build + testes (java)	mvn -B clean verify"
  assert_contains "$output" "Build (javascript)	npm run build"
}

# --- Execução ------------------------------------------------------------------
maven_project() {
  setup_hub
  put pom.xml '<artifactId>maven-checkstyle-plugin</artifactId>'
  # Duas linhas de resumo (dois módulos) e uma linha por classe, que não deve ser somada.
  fake_tool mvn 'case "$*" in
  *checkstyle*) echo "[ERROR] checkstyle violation"; exit "${FAKE_CHECKSTYLE:-0}" ;;
  *verify*) echo "[INFO] Tests run: 3, Failures: 0, Errors: 0, Skipped: 0, Time elapsed: 0.1 s -- in a.ATest"
            echo "[INFO] Tests run: 3, Failures: 0, Errors: 0, Skipped: 0"
            echo "[ERROR] Tests run: 5, Failures: 1, Errors: 0, Skipped: 1"
            exit "${FAKE_VERIFY:-0}" ;;
esac'
}

test_execucao_verde_grava_resultados_e_resume() {
  maven_project
  fake_tool mvn 'case "$*" in *verify*) echo "[INFO] Tests run: 4, Failures: 0, Errors: 0, Skipped: 1";; esac'
  sensors "$APP"
  assert_eq 0 "$status"
  assert_contains "$output" "| Sensor | Comando | Resultado | Tempo |"
  assert_contains "$output" "| Estilo | \`mvn -B checkstyle:check\` | verde |"
  assert_contains "$output" "| Build + testes | \`mvn -B clean verify\` | verde: 3 passando, 1 pulados |"
  assert_contains "$output" "| Formatação | — | não configurado (sem Spotless no build) | - |"
  local out; out="$(ls -d "$WS/.sensors/app/_raiz"/*)"
  assert_exists "$out/resultados.tsv"; assert_exists "$out/resumo.md"; assert_exists "$out/3-build-e-testes.log"
  assert_exists "$out/2-estilo.log"
  assert_not_exists "$APP/resultados.tsv"
}

test_execucao_com_falha_retorna_1_e_soma_modulos() {
  maven_project
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_CHECKSTYLE=1 FAKE_VERIFY=1 "$SENSORS" "$APP"
  assert_eq 1 "$status"
  assert_contains "$output" "| Estilo | \`mvn -B checkstyle:check\` | vermelho (saída 1) |"
  assert_contains "$output" "vermelho (saída 1): 6 passando, 1 falhando, 1 pulados"
}

test_comando_nao_encontrado_e_indisponivel() {
  maven_project
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_CHECKSTYLE=127 "$SENSORS" "$APP"
  assert_eq 1 "$status"
  assert_contains "$output" "indisponível (comando não encontrado)"
}

test_baseline_gera_colunas_baseline_e_resultado() {
  maven_project
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_VERIFY=1 "$SENSORS" "$APP"
  local baseline; baseline="$(ls -d "$WS/.sensors/app/_raiz"/*)"
  sleep 1  # nova pasta (data-hora com segundos)
  sensors "$APP" --baseline "$baseline"
  assert_eq 0 "$status"
  assert_contains "$output" "| Sensor | Comando | Baseline | Resultado |"
  assert_contains "$output" "| Build + testes | \`mvn -B clean verify\` | vermelho (saída 1): 6 passando, 1 falhando, 1 pulados | verde: 6 passando, 1 falhando, 1 pulados |"
}

test_baseline_inexistente_retorna_2() {
  maven_project
  sensors "$APP" --baseline "$TEST_TMP/nao-existe"
  assert_eq 2 "$status"; assert_contains "$output" "Baseline não encontrada"
}

test_conta_testes_do_pytest() {
  setup_hub; put pyproject.toml '[project]
dependencies = ["pytest"]'
  fake_tool pytest 'echo "tests/test_a.py ..s"; echo "========= 2 passed, 1 skipped in 0.12s ========="'
  sensors "$APP"
  assert_eq 0 "$status"
  assert_contains "$output" "| Testes | \`pytest\` | verde: 2 passando, 1 pulados |"
}

test_conta_testes_do_vitest_e_roda_com_ci() {
  setup_hub; mkdir -p "$APP/node_modules"
  put package.json '{"scripts": {"test": "vitest"}}'
  fake_tool npm '[[ "${CI:-}" == "true" ]] || { echo "watch mode"; exit 9; }
printf " Test Files  2 passed (2)\n      Tests  1 failed | 7 passed (8)\n"; exit 1'
  sensors "$APP"
  assert_eq 1 "$status"
  assert_contains "$output" "| Testes | \`npm test\` | vermelho (saída 1): 7 passando, 1 falhando |"
}

test_conta_testes_do_jest() {
  setup_hub; mkdir -p "$APP/node_modules"
  put package.json '{"scripts": {"test": "jest"}}'
  fake_tool npm 'echo "Tests:       2 skipped, 10 passed, 12 total"'
  sensors "$APP"
  assert_eq 0 "$status"
  assert_contains "$output" "verde: 10 passando, 2 pulados"
}

test_sem_nenhum_sensor_configurado_nao_e_verde() {
  setup_hub; put requirements.txt 'flask'
  sensors "$APP"
  assert_eq 1 "$status"
  assert_contains "$output" "Nenhum sensor configurado"
  assert_contains "$output" "| Testes | — | não configurado (sem pytest configurado) | - |"
}

test_javascript_usa_scripts_typecheck_e_format_check() {
  setup_hub; mkdir -p "$APP/node_modules"
  put package.json '{"scripts": {"typecheck": "tsc -b", "format:check": "prettier --check ."}}'
  plan
  assert_eq 0 "$status"
  assert_contains "$output" "Tipos	npm run typecheck"
  assert_contains "$output" "Formatação	npm run format:check"
}

test_soma_os_resumos_de_varias_suites() {
  # npm test --workspaces: uma suíte vitest por pacote.
  setup_hub; mkdir -p "$APP/node_modules"
  put package.json '{"scripts": {"test": "npm test --workspaces"}}'
  fake_tool npm 'printf "      Tests  37 passed (37)\n      Tests  7 failed | 29 passed (36)\n"; exit 1'
  sensors "$APP"
  assert_eq 1 "$status"
  assert_contains "$output" "vermelho (saída 1): 66 passando, 7 falhando"
  local out; out="$(ls -d "$WS/.sensors/app/_raiz"/*)"
  assert_exists "$out/4-testes.log"
}

test_nome_do_log_sem_acentos() {
  setup_hub; mkdir -p "$APP/node_modules"
  put package.json '{"scripts": {"format:check": "x"}}'
  fake_tool npm 'exit 0'
  sensors "$APP"
  local out; out="$(ls -d "$WS/.sensors/app/_raiz"/*)"
  assert_exists "$out/3-formatacao.log"
}
