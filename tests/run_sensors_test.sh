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
  cp "$HUB_ROOT/scripts/lib/detect-stack.sh" "$HUB_ROOT/scripts/lib/"sensors-*.sh "$HUB/scripts/lib/"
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
  assert_contains "$output" "Testes	— (não configurado: sem pytest, Django nem testes unittest)"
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

test_plano_typescript_em_npm_workspaces_usa_scripts_da_raiz() {
  setup_hub; put package-lock.json '{}'; mkdir -p "$APP/node_modules"
  put package.json '{"workspaces": ["server", "web"],
 "scripts": {"typecheck": "npm run typecheck --workspaces", "lint": "eslint .", "test": "npm test --workspaces"}}'
  put server/package.json '{"devDependencies": {"typescript": "^5.6.0"}}'
  put server/tsconfig.json '{}'
  plan
  assert_eq 0 "$status"
  assert_contains "$output" "Stack : typescript"
  assert_contains "$output" "Tipos	npm run typecheck"
}

test_plano_typescript_sem_typecheck_nem_tsconfig_na_raiz() {
  setup_hub; mkdir -p "$APP/node_modules"
  put package.json '{"workspaces": ["web"], "scripts": {"test": "vitest run"}}'
  put web/tsconfig.json '{}'
  plan
  assert_eq 0 "$status"
  assert_contains "$output" "Tipos	— (não configurado: sem script typecheck nem tsconfig.json na raiz)"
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
  assert_contains "$output" "| Testes | — | não configurado (sem pytest, Django nem testes unittest) | - |"
}

test_biome_conta_como_formatacao() {
  # O `biome check` do lint já formata, mas o plano dizia "sem Prettier configurado" (docs/failure-log.md).
  setup_hub; put pnpm-lock.yaml ''; put tsconfig.json '{}'; mkdir -p "$APP/node_modules"
  put package.json '{"scripts": {"lint": "biome check ."}, "devDependencies": {"@biomejs/biome": "^2"}}'
  put biome.json '{ "formatter": { "indentStyle": "space" } }'
  plan
  assert_eq 0 "$status"
  assert_contains "$output" "Formatação	pnpm exec biome format ."
}

test_biome_so_na_dependencia_ou_so_em_jsonc() {
  setup_hub; mkdir -p "$APP/node_modules"
  put package.json '{"devDependencies": {"@biomejs/biome": "^2"}}'
  plan
  assert_contains "$output" "Formatação	npm exec --no -- biome format ."
  rm "$APP/package.json"; put package.json '{}'
  put biome.jsonc '{ "$schema": "https://biomejs.dev/schema.json", // comentário
  "linter": { "enabled": true, }, }'
  plan
  assert_contains "$output" "Formatação	npm exec --no -- biome format ."
}

test_biome_com_formatter_desligado_nao_e_sensor() {
  # Com o formatter desligado, `biome format .` falha por não processar nenhum arquivo.
  setup_hub; mkdir -p "$APP/node_modules"
  put package.json '{"devDependencies": {"@biomejs/biome": "^2"}}'
  put biome.jsonc '/* config */ { "formatter": { "enabled": false, }, // fim
}'
  plan
  assert_eq 0 "$status"
  assert_contains "$output" "Formatação	— (não configurado: formatter do Biome desabilitado)"
}

test_prettier_tem_precedencia_sobre_biome() {
  setup_hub; mkdir -p "$APP/node_modules"
  put package.json '{"devDependencies": {"@biomejs/biome": "^2", "prettier": "^3"}}'
  put .prettierrc '{}'
  plan
  assert_contains "$output" "Formatação	npm exec --no -- prettier --check ."
}

test_sem_formatador_registra_ausencia() {
  setup_hub; mkdir -p "$APP/node_modules"; put package.json '{}'
  plan
  assert_contains "$output" "Formatação	— (não configurado: sem Prettier nem Biome configurado)"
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

# --- Cobertura em % --------------------------------------------------------------
pytest_cov_project() {  # pytest falso: FAKE_PASSED testes passando e FAKE_COV% de cobertura
  setup_hub; put pyproject.toml '[project]
dependencies = ["pytest", "pytest-cov"]'
  fake_tool pytest 'echo "Name      Stmts   Miss  Cover"; echo "TOTAL       130     10  ${FAKE_COV:-92.31}%"
echo "===== ${FAKE_PASSED:-2} passed in 0.1s ====="; exit "${FAKE_EXIT:-0}"'
}
last_run() { ls -d "$WS/.sensors/app/_raiz"/* | tail -1; }

test_cobertura_do_pytest_cov() {
  pytest_cov_project
  sensors "$APP"
  assert_eq 0 "$status"
  assert_contains "$output" "| Testes + cobertura | \`pytest --cov --cov-report=term-missing\` | verde: 2 passando; 92,31% das linhas cobertas |"
  assert_contains "$(cat "$(last_run)/resultados.tsv")" "passando=2 falhando=0 pulados=0 cobertura=92.31"
}

test_cobertura_do_vitest_usa_a_coluna_de_linhas() {
  setup_hub; mkdir -p "$APP/node_modules"
  put package.json '{"scripts": {"test": "vitest run --coverage"}}'
  fake_tool npm 'printf "      Tests  4 passed (4)\n"
printf "File       | %% Stmts | %% Branch | %% Funcs | %% Lines |\nAll files  |   90.1  |   50    |   100   |   88.5  |\n"'
  sensors "$APP"
  assert_eq 0 "$status"
  assert_contains "$output" "verde: 4 passando; 88,5% das linhas cobertas"
}

test_cobertura_do_jacoco_soma_os_modulos_e_ignora_relatorio_antigo() {
  setup_hub; put pom.xml '<artifactId>jacoco-maven-plugin</artifactId>'
  put velho/target/site/jacoco/jacoco.xml '<report name="velho"><counter type="LINE" missed="1000" covered="0"/></report>'
  touch -d '2020-01-01' "$APP/velho/target/site/jacoco/jacoco.xml"
  fake_tool mvn 'case "$*" in
  *jacoco:report*)
    for m in a:20:80 b:10:10; do IFS=: read -r mod missed covered <<< "$m"
      mkdir -p "$mod/target/site/jacoco"
      printf "<?xml version=\"1.0\"?><!DOCTYPE report PUBLIC \"-//JACOCO//DTD Report 1.1//EN\" \"report.dtd\"><report name=\"%s\"><package name=\"p\"><counter type=\"LINE\" missed=\"999\" covered=\"1\"/></package><counter type=\"INSTRUCTION\" missed=\"1\" covered=\"1\"/><counter type=\"LINE\" missed=\"%s\" covered=\"%s\"/></report>" "$mod" "$missed" "$covered" > "$mod/target/site/jacoco/jacoco.xml"
    done ;;
  *verify*) echo "[INFO] Tests run: 3, Failures: 0, Errors: 0, Skipped: 0" ;;
esac'
  sensors "$APP"
  assert_eq 0 "$status"
  # (80 + 10) / (20 + 80 + 10 + 10) = 75%; o relatório "velho" é de antes da execução.
  assert_contains "$output" "| Cobertura | \`mvn -B jacoco:report\` | verde: 75,0% das linhas cobertas |"
}

test_jacoco_sem_xml_avisa() {
  setup_hub; put build.gradle 'plugins { id "jacoco" }'
  fake_tool gradle 'mkdir -p build/reports/jacoco/test/html; exit 0'
  sensors "$APP"
  assert_eq 0 "$status"
  assert_contains "$output" "sem relatório XML/CSV do JaCoCo"
  assert_contains "$output" "| Cobertura | \`gradle jacocoTestReport\` | verde |"
}

# --- Regressão em relação à baseline --------------------------------------------
test_regressao_com_tudo_verde_retorna_3() {
  pytest_cov_project
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_PASSED=5 FAKE_COV=90 "$SENSORS" "$APP"
  local baseline; baseline="$(last_run)"; sleep 1
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_PASSED=4 FAKE_COV=85 "$SENSORS" "$APP" --baseline "$baseline"
  assert_eq 3 "$status"
  assert_contains "$output" "verde: 4 passando; 85% das linhas cobertas ⚠️ **regressão** (passando 5 → 4; cobertura 90,0% → 85,0%) |"
  assert_contains "$output" "**Regressões em relação à baseline: 1**"
  assert_contains "$output" "pior que a baseline"
}

test_sem_regressao_retorna_0() {
  pytest_cov_project
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_PASSED=5 FAKE_COV=90 "$SENSORS" "$APP"
  local baseline; baseline="$(last_run)"; sleep 1
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_PASSED=6 FAKE_COV=90.02 "$SENSORS" "$APP" --baseline "$baseline"
  assert_eq 0 "$status"
  [[ "$output" != *"regressão"* ]] || fail "não deveria marcar regressão: $output"
}

test_sensor_que_era_verde_e_falhou_marca_regressao() {
  maven_project
  sensors "$APP"
  local baseline; baseline="$(last_run)"; sleep 1
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_CHECKSTYLE=1 "$SENSORS" "$APP" --baseline "$baseline"
  assert_eq 1 "$status"
  assert_contains "$output" "| Estilo | \`mvn -B checkstyle:check\` | verde | vermelho (saída 1) ⚠️ **regressão** (estava verde) |"
}

test_sensor_que_deixou_de_rodar_e_regressao() {
  maven_project
  sensors "$APP"
  local baseline; baseline="$(last_run)"; sleep 1
  printf 'Arquitetura\tmvn archunit\tverde\t3s\t\n' >> "$baseline/resultados.tsv"
  put pom.xml '<project/>'  # o Checkstyle saiu do build
  sensors "$APP" --baseline "$baseline"
  assert_eq 3 "$status"
  assert_contains "$output" "| Estilo | — | verde | não configurado (sem Checkstyle no build) ⚠️ **regressão** (sensor deixou de rodar) |"
  assert_contains "$output" "| Arquitetura | — | verde | ausente ⚠️ **regressão** (sensor deixou de rodar) |"
}

test_baseline_antiga_sem_metricas_compara_pelo_texto() {
  maven_project
  local baseline="$TEST_TMP/antiga.tsv"
  printf 'Build + testes\tmvn -B clean verify\tverde: 9 passando\t5s\n' > "$baseline"
  sensors "$APP" --baseline "$baseline"
  assert_eq 3 "$status"
  assert_contains "$output" "(passando 9 → 6; pulados 0 → 1)"
}

test_mais_testes_pulados_e_regressao() {
  setup_hub; put pyproject.toml '[project]
dependencies = ["pytest"]'
  fake_tool pytest 'echo "===== 5 passed${FAKE_SKIPPED:+, $FAKE_SKIPPED skipped} in 0.1s ====="'
  sensors "$APP"
  local baseline; baseline="$(last_run)"; sleep 1
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_SKIPPED=2 "$SENSORS" "$APP" --baseline "$baseline"
  assert_eq 3 "$status"
  assert_contains "$output" "verde: 5 passando, 2 pulados ⚠️ **regressão** (pulados 0 → 2) |"
  assert_contains "$(cat "$(last_run)/regressoes.tsv")" "Testes	pulados 0 → 2"
}

test_baseline_antiga_sem_pulados_no_texto_conta_zero() {
  maven_project  # o mvn falso imprime 1 pulado
  local baseline="$TEST_TMP/antiga.tsv"
  printf 'Build + testes\tmvn -B clean verify\tverde: 6 passando\t5s\n' > "$baseline"
  sensors "$APP" --baseline "$baseline"
  assert_contains "$output" "(pulados 0 → 1)"
}

test_sem_regressao_nao_grava_regressoes_tsv() {
  maven_project
  sensors "$APP"
  local baseline; baseline="$(last_run)"; sleep 1
  sensors "$APP" --baseline "$baseline"
  assert_eq 0 "$status"
  assert_not_exists "$(last_run)/regressoes.tsv"
}

# --- Contagem de testes do Gradle (JUnit XML) ------------------------------------
gradle_project() {  # gradle falso: grava TEST-*.xml em core/build/test-results/test (FAKE_WRITE=0 não grava)
  setup_hub; put settings.gradle "include 'core'"; put core/build.gradle 'plugins { id "java" }'
  fake_tool gradle 'if [[ "${FAKE_WRITE:-1}" == 1 ]]; then
  d=core/build/test-results/test; mkdir -p "$d"
  printf "<?xml version=\"1.0\"?><testsuite name=\"a.ATest\" tests=\"4\" skipped=\"1\" failures=\"${FAKE_FAILURES:-0}\" errors=\"0\"/>" > "$d/TEST-a.ATest.xml"
  printf "<?xml version=\"1.0\"?><testsuite name=\"a.BTest\" tests=\"3\" skipped=\"0\" failures=\"0\" errors=\"0\"/>" > "$d/TEST-a.BTest.xml"
fi
exit "${FAKE_EXIT:-0}"'
}

test_gradle_conta_testes_pelos_relatorios_junit() {
  gradle_project
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_FAILURES=1 FAKE_EXIT=1 "$SENSORS" "$APP"
  assert_eq 1 "$status"
  assert_contains "$output" "| Build + testes | \`gradle check\` | vermelho (saída 1): 5 passando, 1 falhando, 1 pulados |"
  assert_contains "$(cat "$(last_run)/resultados.tsv")" "passando=5 falhando=1 pulados=1"
}

test_gradle_up_to_date_com_build_verde_usa_o_cache() {
  gradle_project
  sensors "$APP"; sleep 1
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_WRITE=0 "$SENSORS" "$APP"  # tarefa test UP-TO-DATE
  assert_eq 0 "$status"
  assert_contains "$output" "verde: 6 passando, 1 pulados (inclui resultados do cache do Gradle)"
}

test_gradle_com_build_vermelho_ignora_xml_antigo() {
  gradle_project
  sensors "$APP"; sleep 1
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_WRITE=0 FAKE_EXIT=1 "$SENSORS" "$APP"  # ex.: falha de compilação
  assert_eq 1 "$status"
  assert_contains "$output" "| Build + testes | \`gradle check\` | vermelho (saída 1) |"
}

test_gradle_regressao_de_testes_pulados() {
  gradle_project
  sensors "$APP"
  local baseline; baseline="$(last_run)"; sleep 1
  fake_tool gradle 'd=core/build/test-results/test; mkdir -p "$d"; rm -f "$d"/*.xml
printf "<testsuites><testsuite name=\"a.ATest\" tests=\"7\" skipped=\"3\" failures=\"0\" errors=\"0\"/></testsuites>" > "$d/TEST-a.ATest.xml"'
  sensors "$APP" --baseline "$baseline"
  assert_eq 3 "$status"
  assert_contains "$output" "(passando 6 → 4; pulados 1 → 3)"
}

# --- Django e unittest (sem pytest) ------------------------------------------------
test_plano_django_com_e_sem_coverage() {
  setup_hub; put requirements.txt 'Django==4.2'; put manage.py 'import os'
  plan
  assert_eq 0 "$status"
  assert_contains "$output" "Testes	python3 manage.py test"
  assert_contains "$output" "Cobertura	— (não configurado: sem coverage)"
  put requirements.txt 'Django==4.2
coverage==7.4'
  plan
  assert_contains "$output" "Testes + cobertura	coverage run manage.py test && coverage report"
}

test_plano_django_detectado_pelo_manage_py_e_com_uv() {
  setup_hub; put uv.lock ''; put pyproject.toml '[project]
name = "x"'
  put manage.py 'os.environ.setdefault("DJANGO_SETTINGS_MODULE", "site.settings")'
  plan
  assert_contains "$output" "Testes	uv run python manage.py test"
}

test_plano_unittest_na_raiz_e_em_pasta_sem_init() {
  setup_hub; put setup.py 'from setuptools import setup'; put pkg/test_a.py 'import unittest'
  put pkg/__init__.py ''
  plan
  assert_contains "$output" "Testes	python3 -m unittest discover"
  [[ "$output" != *"discover -s"* ]] || fail "não deveria usar -s"
  setup_hub; put requirements.txt 'requests'; put tests/test_b.py 'from unittest import TestCase'
  plan
  assert_contains "$output" "Testes	python3 -m unittest discover -s tests"
}

test_plano_com_pytest_continua_usando_pytest() {
  setup_hub; put requirements.txt 'Django
pytest-django
pytest'
  put manage.py ''
  plan
  assert_contains "$output" "Testes	pytest"
  [[ "$output" != *"manage.py test"* ]] || fail "com pytest, não deveria usar manage.py test"
}

test_plano_sem_testes_unittest_em_venv() {
  setup_hub; put requirements.txt 'flask'; put .venv/lib/test_x.py 'import unittest'
  plan
  assert_contains "$output" "Testes	— (não configurado: sem pytest, Django nem testes unittest)"
}

test_conta_testes_do_unittest_e_do_django() {
  setup_hub; put requirements.txt 'Django'; put manage.py ''
  fake_tool python3 'echo "Creating test database for alias '"'"'default'"'"'..." >&2
echo "..sFx" >&2; echo "----------------------------------------------------------------------" >&2
echo "Ran 9 tests in 0.042s" >&2; echo "" >&2
echo "FAILED (failures=1, errors=1, skipped=2, expected failures=1)" >&2; exit 1'
  sensors "$APP"
  assert_eq 1 "$status"
  assert_contains "$output" "| Testes | \`python3 manage.py test\` | vermelho (saída 1): 4 passando, 2 falhando, 3 pulados |"
}

test_conta_unittest_ok_e_cobertura_do_coverage() {
  setup_hub; put requirements.txt 'coverage'; put tests/test_a.py 'import unittest'
  fake_tool coverage 'case "$1" in
  run) printf "...\n------\nRan 3 tests in 0.001s\n\nOK (skipped=1)\n" >&2 ;;
  report) printf "Name    Stmts   Miss  Cover\nTOTAL      40      4    90%%\n" ;;
esac'
  sensors "$APP"
  assert_eq 0 "$status"
  assert_contains "$output" "| Testes + cobertura | \`coverage run -m unittest discover -s tests && coverage report\` | verde: 2 passando, 1 pulados; 90% das linhas cobertas |"
}

test_plano_pipenv_usa_pipenv_run() {
  setup_hub; put Pipfile '[packages]
django = "*"'
  put Pipfile.lock '{}'; put manage.py 'os.environ.setdefault("DJANGO_SETTINGS_MODULE", "x.settings")'
  plan
  assert_eq 0 "$status"
  assert_contains "$output" "Testes	pipenv run python manage.py test"
}

# --- Trecho de erro do sensor que falhou ---------------------------------------------
test_sensor_vermelho_mostra_trecho_do_log() {
  maven_project
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_CHECKSTYLE=1 "$SENSORS" "$APP"
  assert_eq 1 "$status"
  assert_contains "$output" "Trecho de $(last_run)/2-estilo.log:"
  assert_contains "$output" "    1│ [ERROR] checkstyle violation"
  assert_contains "$(cat "$(last_run)/resumo.md")" "| Estilo | \`mvn -B checkstyle:check\` | vermelho (saída 1) |"
  [[ "$(cat "$(last_run)/resumo.md")" != *"│"* ]] || fail "o trecho não deve entrar na tabela do PR"
}

test_sensor_verde_nao_mostra_trecho() {
  maven_project
  sensors "$APP"
  assert_eq 0 "$status"
  [[ "$output" != *"Trecho de"* ]] || fail "sensor verde não deve mostrar trecho do log"
}

test_trecho_traz_primeiros_erros_e_fim_do_log() {
  setup_hub; put pom.xml '<project/>'
  fake_tool mvn 'for i in $(seq 1 200); do
  case $i in
    5) echo "[INFO] Tests run: 3, Failures: 0, Errors: 0, Skipped: 0" ;;
    7) printf "\033[31m[ERROR] Falha em a.ATest\033[0m\n" ;;
    *) echo "linha $i" ;;
  esac
done; exit 1'
  sensors "$APP"
  assert_eq 1 "$status"
  assert_contains "$output" "    7│ [ERROR] Falha em a.ATest"
  assert_contains "$output" "  191│ linha 191"
  assert_contains "$output" "  200│ linha 200"
  assert_contains "$output" "     …"
  [[ "$output" != *"  100│"* ]] || fail "o meio do log não deve aparecer"
  [[ "$output" != *"    5│"* ]] || fail "linha [INFO] do Maven não é erro"
}

# --- Limite de 3 tentativas (AGENTS.md §4) -------------------------------------------
three_runs() {  # roda 3 vezes com FAKE_CHECKSTYLE dos argumentos ($1 $2 $3)
  local i=0 code
  for code in "$@"; do
    i=$((i + 1)); [[ $i -gt 1 ]] && sleep 1
    run env PATH="$TEST_TMP/bin:$PATH" FAKE_CHECKSTYLE="$code" "$SENSORS" "$APP"
  done
}

test_terceira_falha_seguida_atinge_o_limite() {
  maven_project
  three_runs 1 1
  assert_eq 1 "$status"
  [[ "$output" != *"falha seguida"* ]] || fail "2ª falha ainda não é o limite"
  assert_not_exists "$(last_run)/limite.tsv"
  sleep 1; run env PATH="$TEST_TMP/bin:$PATH" FAKE_CHECKSTYLE=1 "$SENSORS" "$APP"
  assert_eq 4 "$status"
  assert_contains "$output" "| Estilo | \`mvn -B checkstyle:check\` | vermelho (saída 1) 🛑 **3ª falha seguida** |"
  assert_contains "$output" "**Limite de 3 tentativas atingido**"
  assert_contains "$output" "PARE (AGENTS.md §4)"
  assert_contains "$(cat "$(last_run)/limite.tsv")" "Estilo	3"
}

test_verde_no_meio_zera_a_contagem() {
  maven_project
  three_runs 1 0 1
  assert_eq 1 "$status"
  sleep 1; run env PATH="$TEST_TMP/bin:$PATH" FAKE_CHECKSTYLE=1 "$SENSORS" "$APP"
  assert_eq 1 "$status"  # 2 seguidas depois do verde
  assert_not_exists "$(last_run)/limite.tsv"
}

test_limite_conta_por_sensor() {
  maven_project
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_CHECKSTYLE=1 "$SENSORS" "$APP"; sleep 1
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_VERIFY=1 "$SENSORS" "$APP"; sleep 1
  run env PATH="$TEST_TMP/bin:$PATH" FAKE_VERIFY=1 FAKE_CHECKSTYLE=1 "$SENSORS" "$APP"
  assert_eq 1 "$status"  # Estilo: 1, verde, 1; Build: verde, 1, 1
  assert_not_exists "$(last_run)/limite.tsv"
}

# --- Node: dependências e versão --------------------------------------------------
# Projeto npm com lint e testes; o npm falso grava em ran.txt cada comando e o node que o PATH entrega.
node_project() {
  setup_hub; put package-lock.json '{}'
  put package.json '{"scripts": {"lint": "eslint .", "test": "vitest run"}}'
  fake_tool npm "echo \"\$* \$(node --version 2>/dev/null)\" >> '$TEST_TMP/ran.txt'"
}
fake_node() {  # <pasta bin> <versão>
  mkdir -p "$1"; printf '#!/usr/bin/env bash\necho %s\n' "$2" > "$1/node"; chmod +x "$1/node"
}
fake_nvm() {  # <versão pedida> <pasta bin do node dessa versão>: nvm.sh cujo `nvm which` a conhece
  mkdir -p "$TEST_TMP/nvm"
  printf 'nvm() { [[ "$1" == which && "$2" == %s ]] && echo %s/node; }\n' "$1" "$2" > "$TEST_TMP/nvm/nvm.sh"
}
node_sensors() { run env PATH="$TEST_TMP/bin:$PATH" NVM_DIR="$TEST_TMP/nvm" "$SENSORS" "$@"; }

test_sem_node_modules_nao_executa_e_indica_a_instalacao() {
  node_project; fake_node "$TEST_TMP/bin" v24.18.0
  node_sensors "$APP"
  assert_eq 1 "$status"
  assert_contains "$output" "Dependências não instaladas (node_modules ausente): rode \`npm ci\`"
  assert_contains "$output" "| Lint | \`npm run lint\` | não executado (dependências não instaladas: rode \`npm ci\`) |"
  assert_contains "$output" "| Testes | \`npm test\` | não executado (dependências não instaladas: rode \`npm ci\`) |"
  assert_not_exists "$TEST_TMP/ran.txt"
  [[ "$output" != *"comando não encontrado"* ]] || fail "não deveria dizer comando não encontrado"
}

test_sem_lockfile_indica_npm_install() {
  node_project; rm "$APP/package-lock.json"; fake_node "$TEST_TMP/bin" v24.18.0
  node_sensors "$APP"
  assert_contains "$output" "não executado (dependências não instaladas: rode \`npm install\`)"
}

test_nao_executado_nao_conta_para_o_limite() {
  node_project; fake_node "$TEST_TMP/bin" v24.18.0
  node_sensors "$APP"; sleep 1; node_sensors "$APP"; sleep 1; node_sensors "$APP"
  assert_eq 1 "$status"
  [[ "$output" != *"falha seguida"* ]] || fail "sensor não executado não é tentativa"
  assert_not_exists "$(last_run)/limite.tsv"
}

test_modulo_usa_node_modules_e_nvmrc_da_raiz_do_workspace() {
  setup_hub; mkdir -p "$APP/node_modules"; put .nvmrc '24'
  put package.json '{"workspaces": ["web"]}'
  put web/package.json '{"scripts": {"test": "vitest run"}, "devDependencies": {"vitest": "^5"}}'
  fake_tool npm "echo \"\$* \$(node --version)\" >> '$TEST_TMP/ran.txt'"
  fake_node "$TEST_TMP/bin" v24.18.0
  node_sensors "$APP/web"
  assert_eq 0 "$status"
  [[ "$output" != *"node_modules ausente"* ]] || fail "node_modules da raiz do workspace vale para o módulo"
  assert_contains "$output" "Node: v24.18.0 (.nvmrc: 24)"
}

test_usa_a_versao_do_nvmrc_via_nvm() {
  node_project; mkdir -p "$APP/node_modules"; put .nvmrc '24'
  fake_node "$TEST_TMP/bin" v26.13.1; fake_node "$TEST_TMP/n24" v24.18.0; fake_nvm 24 "$TEST_TMP/n24"
  node_sensors "$APP"
  assert_eq 0 "$status"
  assert_contains "$(cat "$TEST_TMP/ran.txt")" "run lint v24.18.0"
  assert_contains "$(cat "$TEST_TMP/ran.txt")" "test v24.18.0"
  assert_contains "$output" "Node: v24.18.0 (.nvmrc: 24; selecionado via nvm, o PATH tinha v26.13.1)"
}

test_versao_do_node_version_ja_ativa_so_registra() {
  node_project; mkdir -p "$APP/node_modules"; put .node-version 'v24.18'
  fake_node "$TEST_TMP/bin" v24.18.0
  node_sensors "$APP"
  assert_eq 0 "$status"
  assert_contains "$output" "Node: v24.18.0 (.node-version: 24.18)"
}

test_versao_divergente_sem_nvm_avisa_no_resumo() {
  node_project; mkdir -p "$APP/node_modules"; put .nvmrc '24'
  fake_node "$TEST_TMP/bin" v26.13.1
  node_sensors "$APP"
  assert_eq 0 "$status"
  assert_contains "$output" "**Atenção:** os sensores rodaram com Node v26.13.1, mas o .nvmrc pede 24"
  assert_contains "$(cat "$(last_run)/resumo.md")" "**Atenção:**"
}

test_versao_nao_numerica_nao_e_comparada() {
  node_project; mkdir -p "$APP/node_modules"; put .nvmrc 'lts/*'
  fake_node "$TEST_TMP/bin" v26.13.1
  node_sensors "$APP"
  assert_eq 0 "$status"
  assert_contains "$output" "Node: v26.13.1 (.nvmrc: lts/*, não comparado)"
}

# --- Baseline com o workspace já alterado (AGENTS.md §3, passo 1) ---------------
# Repositório git em workspace/app, com origin/HEAD no primeiro commit (o ponto de partida).
git_app() {
  git -C "$APP" init -q
  git -C "$APP" add -A && git -C "$APP" commit -q -m inicio
  git -C "$APP" update-ref refs/remotes/origin/HEAD HEAD
}

test_primeira_execucao_com_commit_avisa_que_nao_serve_de_baseline() {
  maven_project; git_app
  put src/A.java 'class A {}'; git -C "$APP" add -A; git -C "$APP" commit -q -m mudanca
  sensors "$APP"
  assert_eq 0 "$status"
  assert_contains "$output" "**Atenção: esta execução não serve de baseline.**"
  assert_contains "$output" "1 commit(s) e 0 arquivo(s) não commitado(s)"
  assert_contains "$(cat "$(last_run)/resumo.md")" "não serve de baseline"
  assert_contains "$(cat "$(last_run)/alterado.txt")" "1 commit(s)"
}

test_primeira_execucao_com_arquivo_nao_commitado_avisa() {
  maven_project; git_app
  put src/Novo.java 'class Novo {}'
  sensors "$APP"
  assert_contains "$output" "0 commit(s) e 1 arquivo(s) não commitado(s)"
}

test_primeira_execucao_sem_mudancas_nao_avisa() {
  maven_project; git_app
  sensors "$APP"
  assert_eq 0 "$status"
  [[ "$output" != *"não serve de baseline"* ]] || fail "não deveria avisar: $output"
  assert_not_exists "$(last_run)/alterado.txt"
}

test_execucoes_seguintes_com_mudancas_nao_avisam() {
  maven_project; git_app
  sensors "$APP"; sleep 1
  put src/Novo.java 'class Novo {}'
  sensors "$APP"
  [[ "$output" != *"não serve de baseline"* ]] || fail "não deveria avisar: $output"
}

test_mudanca_em_outro_modulo_nao_conta() {
  setup_hub
  put api/pom.xml '<project/>'; put web/pom.xml '<project/>'
  fake_tool mvn 'echo "[INFO] Tests run: 1, Failures: 0, Errors: 0, Skipped: 0"'
  git_app
  put web/src/W.java 'class W {}'
  sensors "$APP/api"
  assert_eq 0 "$status"
  [[ "$output" != *"não serve de baseline"* ]] || fail "não deveria avisar: $output"
}

test_usar_execucao_alterada_como_baseline_repete_o_aviso() {
  maven_project; git_app
  put src/Novo.java 'class Novo {}'
  sensors "$APP"
  local baseline; baseline="$(last_run)"; sleep 1
  sensors "$APP" --baseline "$baseline"
  assert_eq 0 "$status"
  assert_contains "$output" "a baseline informada foi tirada com o workspace já alterado (0 commit(s) e 1 arquivo(s)"
}
