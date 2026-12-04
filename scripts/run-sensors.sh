#!/usr/bin/env bash
# =============================================================================
# run-sensors.sh — roda os sensores da stack de um workspace e resume os resultados.
#
# Implementa as tabelas "Sensores" de stacks/*.md (AGENTS.md §3, passos 1 e 4):
# detecta a stack, monta o plano, roda na ordem dos guias SÓ os sensores que o
# projeto já configurou (os ausentes aparecem como "não configurado") e imprime
# uma tabela pronta para a seção "Evidência dos sensores" de templates/pr-body.md.
#
# Não instala dependências, não roda builds nativos (só se pedidos ou no CI, ver
# guias de framework) e só executa em pastas dentro de workspace/ (--dry-run: qualquer pasta).
#
# Uso:
#   scripts/run-sensors.sh [<pasta>] [--baseline <execução>] [--dry-run] [--timeout <min>]
#
#   <pasta>       workspace ou módulo dentro dele (padrão: pasta atual); com --dry-run, qualquer pasta
#   --baseline    pasta (ou resultados.tsv) de uma execução anterior: a tabela
#                 ganha as colunas Baseline e Resultado e marca as regressões
#                 (sensor que era verde e não é mais, mais falhas, menos testes
#                 passando, mais testes pulados, cobertura menor, sensor que deixou
#                 de rodar), também gravadas em regressoes.tsv
#   --dry-run     só mostra o plano, sem executar
#   --timeout     limite por sensor, em minutos (padrão: 30)
#
# Resultados: workspace/.sensors/<workspace>/<módulo>/<data-hora>/
#   resultados.tsv, resumo.md e um .log por sensor (removidos pelo cleanup-workspace.sh).
#   resultados.tsv: sensor, comando, resultado, tempo e métricas
#   ("passando=N falhando=N pulados=N cobertura=N.N", só as encontradas).
#   regressoes.tsv (só com --baseline e regressão): sensor e motivos; o list-workspaces.sh o lê.
#
# Testes: contagem pelo log (Maven, pytest, jest, vitest, node --test); no Gradle, pelos
# relatórios JUnit XML de build/test-results.
#
# Cobertura de linhas em %: relatório XML/CSV do JaCoCo (no Gradle, habilite reports.xml),
# linha TOTAL do pytest-cov e linha "All files" do jest/vitest (com cobertura ligada).
#
# Limite de 3 tentativas (AGENTS.md §4): um sensor que não fica verde em 3 execuções seguidas
# do mesmo workspace/módulo é marcado na tabela e em limite.tsv; o hook passa a pedir
# confirmação do usuário para rodar os sensores de novo nesse workspace/módulo.
#
# Saída: 0 se algum sensor rodou e todos ficaram verdes; 1 se algum falhou ou nenhum rodou;
#        2 em erro de uso ou stack sem plano; 3 se todos ficaram verdes, mas há regressão
#        em relação à --baseline; 4 se algum sensor falhou pela 3ª vez seguida.
# =============================================================================
set -uo pipefail

HUB_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORKSPACE_DIR="$HUB_ROOT/workspace"

log()  { printf '\033[1;34m[sensores]\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33m[sensores]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[sensores] ERRO:\033[0m %s\n' "$*" >&2; exit 2; }

usage() {
  sed -n '/^# Uso:/,/^# Saída/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' | sed '$d'
}

# --- Argumentos --------------------------------------------------------------
TARGET="" BASELINE="" DRY_RUN=false TIMEOUT_MIN=30
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --dry-run) DRY_RUN=true ;;
    --baseline) [[ $# -ge 2 ]] || die "--baseline exige um caminho."; BASELINE="$2"; shift ;;
    --timeout) [[ "${2:-}" =~ ^[0-9]+$ ]] || die "--timeout exige minutos (número inteiro)."; TIMEOUT_MIN="$2"; shift ;;
    -*) usage >&2; exit 2 ;;
    *) [[ -z "$TARGET" ]] || { usage >&2; exit 2; }; TARGET="$1" ;;
  esac
  shift
done
TARGET="${TARGET:-$PWD}"

[[ -d "$TARGET" ]] || die "Pasta não encontrada: $TARGET"
DIR="$(realpath "$TARGET")"
WS_REAL="$(realpath -m "$WORKSPACE_DIR")"
# Executar sensores roda código do repositório: só dentro de workspace/. O --dry-run só lê
# arquivos e mostra o plano, então vale para qualquer pasta (ex.: o inventory.sh).
case "$DIR" in
  "$WS_REAL"/*) ;;
  *) $DRY_RUN || die "Recusado: '$DIR' não está dentro de workspace/. Prepare um com scripts/prepare-workspace.sh." ;;
esac
REL="${DIR#"$WS_REAL"/}"
WS_NAME="${REL%%/*}"
MODULE="${REL#"$WS_NAME"}"; MODULE="${MODULE#/}"
$DRY_RUN || [[ "$WS_NAME" != .* ]] || die "Recusado: '$DIR' não é um workspace."

BASELINE_TSV=""
if [[ -n "$BASELINE" ]]; then
  if [[ -d "$BASELINE" ]]; then BASELINE_TSV="$BASELINE/resultados.tsv"; else BASELINE_TSV="$BASELINE"; fi
  [[ -f "$BASELINE_TSV" ]] || die "Baseline não encontrada: $BASELINE_TSV"
fi

# shellcheck source=lib/detect-stack.sh
source "$HUB_ROOT/scripts/lib/detect-stack.sh"

# --- Plano -------------------------------------------------------------------
# Cada sensor: nome, comando (vazio = não executado) e motivo quando não executado.
P_NAME=() P_CMD=() P_SKIP=()
GROUP=""  # rótulo da stack, usado quando há mais de uma
sensor() { P_NAME+=("$1${GROUP:+ ($GROUP)}"); P_CMD+=("$2"); P_SKIP+=(""); }
skip()   { P_NAME+=("$1${GROUP:+ ($GROUP)}"); P_CMD+=(""); P_SKIP+=("$2"); }

has_file() { local f; for f in "$@"; do compgen -G "$DIR/$f" >/dev/null && return 0; done; return 1; }

# Java (stacks/java-core.md §4; os guias de framework só acrescentam sensores nativos, não rodados aqui).
plan_java() {
  local tool
  if has_file pom.xml; then
    if [[ -x "$DIR/mvnw" ]]; then tool="./mvnw"; else tool="mvn"; warn "Sem ./mvnw: usando mvn (registre como dívida)."; fi
    java_build_contains "$DIR" spotless   && sensor "Formatação" "$tool -B spotless:check"   || skip "Formatação" "sem Spotless no build"
    java_build_contains "$DIR" checkstyle && sensor "Estilo" "$tool -B checkstyle:check"     || skip "Estilo" "sem Checkstyle no build"
    sensor "Build + testes" "$tool -B clean verify"
    java_build_contains "$DIR" jacoco     && sensor "Cobertura" "$tool -B jacoco:report"     || skip "Cobertura" "sem JaCoCo no build"
  else
    if [[ -x "$DIR/gradlew" ]]; then tool="./gradlew"; else tool="gradle"; warn "Sem ./gradlew: usando gradle (registre como dívida)."; fi
    java_build_contains "$DIR" spotless   && sensor "Formatação" "$tool spotlessCheck"       || skip "Formatação" "sem Spotless no build"
    java_build_contains "$DIR" checkstyle && sensor "Estilo" "$tool checkstyleMain checkstyleTest" || skip "Estilo" "sem Checkstyle no build"
    sensor "Build + testes" "$tool check"
    java_build_contains "$DIR" jacoco     && sensor "Cobertura" "$tool jacocoTestReport"     || skip "Cobertura" "sem JaCoCo no build"
  fi
}

# Python (stacks/python.md §4): via uv/poetry quando houver lockfile.
py_uses() {
  grep -qsi -e "$1" "$DIR"/pyproject.toml "$DIR"/requirements*.txt "$DIR"/setup.cfg "$DIR"/tox.ini "$DIR"/Pipfile \
    "$DIR"/ruff.toml "$DIR"/.ruff.toml "$DIR"/mypy.ini "$DIR"/pytest.ini "$DIR"/poetry.lock "$DIR"/uv.lock
}
plan_python() {
  local run=""
  if has_file uv.lock; then run="uv run "; elif has_file poetry.lock; then run="poetry run "
  elif has_file Pipfile.lock; then run="pipenv run "; fi
  if py_uses ruff || has_file ruff.toml .ruff.toml; then
    sensor "Lint" "${run}ruff check ."
    sensor "Formatação" "${run}ruff format --check ."
  else
    skip "Lint" "sem ruff configurado"
    if py_uses black; then sensor "Formatação" "${run}black --check ."; else skip "Formatação" "sem ruff/black configurado"; fi
  fi
  if py_uses mypy || has_file mypy.ini; then sensor "Tipos" "${run}mypy ."; else skip "Tipos" "sem mypy configurado"; fi
  local py="${run:+${run}python}" tests=""
  py="${py:-python3}"
  if py_uses pytest || has_file pytest.ini conftest.py tests/conftest.py; then
    if py_uses pytest-cov; then
      sensor "Testes + cobertura" "${run}pytest --cov --cov-report=term-missing"
    else
      sensor "Testes" "${run}pytest"
      skip "Cobertura" "sem pytest-cov"
    fi
    return
  fi
  # Sem pytest: o runner de testes do Django ou o unittest da biblioteca padrão.
  if has_file manage.py && { py_uses django || grep -qs DJANGO_SETTINGS_MODULE "$DIR/manage.py"; }; then
    tests="manage.py test"
  elif py_has_unittest_tests; then
    tests="-m unittest discover"
    local d
    for d in tests test; do  # pasta de testes sem __init__.py: o discover a partir da raiz não a acha
      if [[ -d "$DIR/$d" && ! -f "$DIR/$d/__init__.py" ]] && compgen -G "$DIR/$d/test*.py" >/dev/null; then
        tests="-m unittest discover -s $d"; break
      fi
    done
  fi
  if [[ -z "$tests" ]]; then
    skip "Testes" "sem pytest, Django nem testes unittest"
  elif py_uses '^coverage\b' || py_uses '"coverage[[>=<~!" ]' || has_file .coveragerc; then
    sensor "Testes + cobertura" "${run}coverage run $tests && ${run}coverage report"
  else
    sensor "Testes" "$py $tests"
    skip "Cobertura" "sem coverage"
  fi
}

# Arquivos test*.py que usam unittest, fora de ambientes virtuais e dependências.
py_has_unittest_tests() {
  grep -rlqs --include='test*.py' --exclude-dir={.git,.venv,venv,env,node_modules,site-packages,build,dist} \
    -e 'import unittest' -e 'from unittest' -e 'unittest.TestCase' "$DIR"
}

# TypeScript/JavaScript (stacks/typescript.md e javascript.md §4): scripts do package.json primeiro.
pkg_script() {  # imprime o script <nome> do package.json (vazio se não existir)
  python3 -c 'import json,sys
try: print(json.load(open(sys.argv[1])).get("scripts",{}).get(sys.argv[2],""))
except Exception: pass' "$DIR/package.json" "$1"
}
pkg_has_dep() { grep -qs "\"$1\"[[:space:]]*:" "$DIR/package.json"; }
plan_node() {  # <typescript|javascript>
  local pm exec_cmd test_script
  if has_file pnpm-lock.yaml; then pm="pnpm"; exec_cmd="pnpm exec"
  elif has_file yarn.lock; then pm="yarn"; exec_cmd="yarn"
  elif has_file bun.lockb bun.lock; then pm="bun"; exec_cmd="bunx"
  else pm="npm"; exec_cmd="npm exec --no --"
  fi
  [[ -d "$DIR/node_modules" ]] || warn "node_modules ausente: instale as dependências ($pm install) antes de rodar os sensores."

  if [[ "$1" == "typescript" ]]; then
    if [[ -n "$(pkg_script typecheck)" ]]; then sensor "Tipos" "$pm run typecheck"
    else sensor "Tipos" "$exec_cmd tsc --noEmit"; fi
  elif [[ -n "$(pkg_script typecheck)" ]]; then
    sensor "Tipos" "$pm run typecheck"
  elif has_file jsconfig.json && grep -qs '"checkJs"[[:space:]]*:[[:space:]]*true' "$DIR/jsconfig.json"; then
    sensor "Tipos" "$exec_cmd tsc --noEmit -p jsconfig.json"
  else
    skip "Tipos" "sem checkJs nem script typecheck"
  fi
  if [[ -n "$(pkg_script lint)" ]]; then sensor "Lint" "$pm run lint"
  elif has_file 'eslint.config.*' '.eslintrc*' || pkg_has_dep eslint; then sensor "Lint" "$exec_cmd eslint ."
  else skip "Lint" "sem ESLint configurado"; fi
  if [[ -n "$(pkg_script format:check)" ]]; then
    sensor "Formatação" "$pm run format:check"
  elif has_file 'prettier.config.*' '.prettierrc*' || grep -qs '"prettier"[[:space:]]*:[[:space:]]*[{"]' "$DIR/package.json"; then
    sensor "Formatação" "$exec_cmd prettier --check ."
  else
    skip "Formatação" "sem Prettier configurado"
  fi
  test_script="$(pkg_script test)"
  if [[ -n "$test_script" && "$test_script" != *"no test specified"* ]]; then sensor "Testes" "$pm test"
  elif pkg_has_dep vitest; then sensor "Testes" "$exec_cmd vitest run"
  elif pkg_has_dep jest; then sensor "Testes" "$exec_cmd jest"
  else skip "Testes" "sem script test nem vitest/jest"; fi
  if [[ -n "$(pkg_script build)" ]]; then sensor "Build" "$pm run build"; else skip "Build" "sem script build"; fi
}

STACK="$(detect_stack "$DIR")"
if [[ "$STACK" == "desconhecida" ]]; then
  unsupported="$(detect_unsupported "$DIR")"
  [[ -z "$unsupported" ]] || die "Stack sem guia no Hub ($unsupported): não há sensores definidos. Confirme com o usuário."
  modules="$(detect_modules "$DIR" | cut -f1 | tr '\n' ' ')"
  [[ -z "$modules" ]] || die "Nenhuma stack na raiz. Rode por módulo: scripts/run-sensors.sh $DIR/<módulo> (módulos: ${modules% })"
  die "Stack não detectada em $DIR."
fi

read -r -a stacks <<< "$STACK"
java_done=false group_count=0
for s in "${stacks[@]}"; do
  case "$s" in java-core|python|typescript|javascript) group_count=$((group_count + 1)) ;; esac
done
for s in "${stacks[@]}"; do
  case "$s" in
    java-core|java-spring|java-quarkus|java-micronaut)
      $java_done && continue
      java_done=true
      [[ $group_count -gt 1 ]] && GROUP="java"
      plan_java ;;
    python)
      [[ $group_count -gt 1 ]] && GROUP="python"
      plan_python ;;
    typescript|javascript)
      [[ $group_count -gt 1 ]] && GROUP="$s"
      plan_node "$s" ;;
    *) die "Stack '$s' sem plano de sensores em run-sensors.sh." ;;
  esac
  GROUP=""
done

log "Pasta : $DIR"
log "Stack : $STACK"

# --- Execução ----------------------------------------------------------------
strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g'; }

# Testes a partir do log: "<passando> <falhando> <pulados>" (vazio se não achou resumo; melhor esforço).
test_counts() {
  local log_file="$1" line passed=0 failed=0 skipped=0 found=false
  local clean; clean="$(strip_ansi < "$log_file")"
  # Maven (Surefire/Failsafe): linhas de resumo por módulo, sem "Time elapsed".
  while IFS= read -r line; do
    if [[ "$line" =~ Tests\ run:\ ([0-9]+),\ Failures:\ ([0-9]+),\ Errors:\ ([0-9]+),\ Skipped:\ ([0-9]+)$ ]]; then
      found=true
      failed=$((failed + BASH_REMATCH[2] + BASH_REMATCH[3]))
      skipped=$((skipped + BASH_REMATCH[4]))
      passed=$((passed + BASH_REMATCH[1] - BASH_REMATCH[2] - BASH_REMATCH[3] - BASH_REMATCH[4]))
    fi
  done <<< "$clean"
  if ! $found; then
    # unittest/Django ("Ran 5 tests in 0.1s" + "OK (skipped=1)" / "FAILED (failures=1, errors=2)"),
    # pytest ("= 3 passed, 1 skipped in 0.1s ="), jest ("Tests: 1 failed, 3 passed, 4 total"),
    # vitest ("Tests  1 failed | 3 passed (4)") e node --test ("# pass 3" / "# fail 1").
    # Soma todas as linhas de resumo (ex.: npm test --workspaces roda uma suíte por pacote).
    if grep -qE '^Ran [0-9]+ tests? in ' <<< "$clean"; then
      unittest_counts <<< "$clean"; return
    fi
    line="$(grep -E '^=+ .*(passed|failed|error).* in [0-9.]+s' <<< "$clean")"
    [[ -n "$line" ]] || line="$(grep -E '^[[:space:]]*Tests:?[[:space:]]+[0-9]' <<< "$clean")"
    if [[ -z "$line" ]]; then
      line="$(grep -E '^# (pass|fail|skipped) [0-9]+' <<< "$clean" | sed -E 's/^# (pass|fail|skipped) ([0-9]+)/\2 \1/' | tr '\n' ' ')"
    fi
    [[ -n "$line" ]] || return 0
    found=true
    local n word
    while read -r n word; do
      case "$word" in
        pass|passed) passed=$((passed + n)) ;;
        fail|failed|error|errors) failed=$((failed + n)) ;;
        skip|skipped|todo) skipped=$((skipped + n)) ;;
      esac
    done < <(grep -oE '[0-9]+ (passed|failed|errors?|skipped|todo|pass|fail)\b' <<< "$line")
  fi
  $found && printf '%s %s %s' "$passed" "$failed" "$skipped"
}

# Testes dos relatórios JUnit XML do Gradle (build/test-results/<tarefa>/TEST-*.xml), já que o log não
# traz contagem: "<passando> <falhando> <pulados> <cache>" (vazio se não houver). Uma pasta de tarefa
# entra se tiver XML desta execução (mais novo que <marcador>) ou se o build passou (<saída> 0): XML
# antigo, aí, é de tarefa UP-TO-DATE/FROM-CACHE e vale para o código atual (<cache> = 1). Com o build
# vermelho, XML antigo pode ser de outra versão do código (ex.: a compilação falhou) e é ignorado.
junit_counts() {  # <pasta> <marcador> <saída do sensor>
  python3 - "$1" "$2" "$3" <<'PY'
import os, sys
import xml.etree.ElementTree as ET

root, since, exit_code = sys.argv[1], os.path.getmtime(sys.argv[2]), int(sys.argv[3])
task_dirs = []
for dirpath, dirnames, filenames in os.walk(root):
    dirnames[:] = [d for d in dirnames if d not in (".git", "node_modules", "src", ".gradle")]
    if os.path.basename(os.path.dirname(dirpath)) == "test-results" and \
            os.path.basename(os.path.dirname(os.path.dirname(dirpath))) == "build":
        xmls = [os.path.join(dirpath, f) for f in filenames if f.startswith("TEST-") and f.endswith(".xml")]
        if xmls:
            task_dirs.append(xmls)
passed = failed = skipped = 0
found = cached = False
for xmls in task_dirs:
    fresh = any(os.path.getmtime(x) >= since for x in xmls)
    if not fresh and exit_code != 0:
        continue
    for path in xmls:
        try:
            top = ET.parse(path).getroot()
        except (ET.ParseError, OSError):
            continue
        for suite in ([top] if top.tag == "testsuite" else top.findall("testsuite")):
            try:
                tests, fail = int(suite.get("tests", 0)), int(suite.get("failures", 0)) + int(suite.get("errors", 0))
                skip = int(suite.get("skipped", 0))
            except ValueError:
                continue
            found = True
            failed += fail; skipped += skip; passed += tests - fail - skip
    cached = cached or not fresh
if found:
    print(passed, failed, skipped, int(cached))
PY
}

# Cobertura de linhas (%) impressa no log: pytest-cov ("TOTAL  120  10  92%") ou
# jest/vitest ("All files |  85.71 |  66.6 |  100 |  85.71 |", 5º campo = % Lines).
coverage_from_log() {
  local clean line
  clean="$(strip_ansi < "$1")"
  line="$(grep -E '^TOTAL[[:space:]].*[0-9.]+%[[:space:]]*$' <<< "$clean" | tail -1)"
  if [[ -n "$line" ]]; then
    awk '{ v = $NF; sub(/%$/, "", v); print v }' <<< "$line"; return
  fi
  line="$(grep -E '^[[:space:]]*All files[[:space:]]*\|' <<< "$clean" | tail -1)"
  [[ -n "$line" ]] && awk -F'|' '{ v = $5; gsub(/[[:space:]]/, "", v); if (v ~ /^[0-9.]+$/) print v }' <<< "$line"
}

# Cobertura de linhas (%) dos relatórios XML/CSV do JaCoCo gerados nesta execução (mais novos
# que <marcador>). Relatório agregado, se houver; senão, soma os módulos.
coverage_from_jacoco() {  # <pasta> <marcador>
  python3 - "$1" "$2" <<'PY'
import csv, os, sys
import xml.etree.ElementTree as ET

root, since = sys.argv[1], os.path.getmtime(sys.argv[2])
reports = {}  # pasta -> arquivo (XML tem prioridade sobre CSV na mesma pasta)
for dirpath, dirnames, filenames in os.walk(root):
    dirnames[:] = [d for d in dirnames if d not in (".git", "node_modules", "src", ".gradle")]
    if "jacoco" not in dirpath.lower():
        continue
    for f in filenames:
        path = os.path.join(dirpath, f)
        if f.endswith((".xml", ".csv")) and os.path.getmtime(path) >= since:
            if dirpath not in reports or f.endswith(".xml"):
                reports[dirpath] = path
aggregate = {d: p for d, p in reports.items() if "aggregate" in d.lower()}
missed = covered = 0
for path in (aggregate or reports).values():
    try:
        if path.endswith(".xml"):
            report = ET.parse(path).getroot()
            if report.tag != "report":
                continue
            for counter in report.findall("counter"):
                if counter.get("type") == "LINE":
                    missed += int(counter.get("missed")); covered += int(counter.get("covered"))
        else:
            with open(path, newline="") as fh:
                for row in csv.DictReader(fh):
                    missed += int(row["LINE_MISSED"]); covered += int(row["LINE_COVERED"])
    except (ET.ParseError, KeyError, ValueError, OSError):
        continue
if missed + covered:
    print(f"{100 * covered / (missed + covered):.1f}")
PY
}

pt_pct() { printf '%s%%' "${1/./,}"; }  # 82.3 -> 82,3%

# Resumo do unittest (inclui o runner do Django), somando várias execuções:
#   Ran 7 tests in 0.012s            OK (skipped=1, expected failures=1)
#   Ran 3 tests in 0.002s            FAILED (failures=1, errors=1, unexpected successes=1)
unittest_counts() {
  awk '
    /^Ran [0-9]+ tests? in / { ran += $2; next }
    /^(OK|FAILED)( \(|$)/ {
      n = split($0, parts, /[(),]/)
      for (i = 1; i <= n; i++) {
        if (split(parts[i], kv, "=") != 2) continue
        key = kv[1]; gsub(/^ +| +$/, "", key); value = kv[2] + 0
        if (key == "failures" || key == "errors" || key == "unexpected successes") failed += value
        else if (key == "skipped" || key == "expected failures") skipped += value
      }
    }
    END { printf "%d %d %d", ran - failed - skipped, failed, skipped }'
}

slug() {  # "Formatação (java)" -> "formatacao-java"
  sed -e 'y/áàâãéêíóôõúçÁÀÂÃÉÊÍÓÔÕÚÇ/aaaaeeioooucAAAAEEIOOOUC/' -e 's/+/e/g' <<< "$1" \
    | tr '[:upper:] ' '[:lower:]-' | tr -cd 'a-z0-9-' | tr -s '-'
}

if $DRY_RUN; then
  for i in "${!P_NAME[@]}"; do
    if [[ -n "${P_CMD[$i]}" ]]; then printf '%s\t%s\n' "${P_NAME[$i]}" "${P_CMD[$i]}"
    else printf '%s\t— (não configurado: %s)\n' "${P_NAME[$i]}" "${P_SKIP[$i]}"; fi
  done
  exit 0
fi

ran_any=false
for c in "${P_CMD[@]}"; do [[ -n "$c" ]] && ran_any=true; done

OUT_DIR="$WORKSPACE_DIR/.sensors/$WS_NAME/${MODULE:-_raiz}/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT_DIR"
TSV="$OUT_DIR/resultados.tsv"
: > "$TSV"
any_red=false
MARKER="$OUT_DIR/.inicio"; : > "$MARKER"  # relatórios mais novos que isto são desta execução
TIMEOUT_CMD=()
command -v timeout >/dev/null 2>&1 && TIMEOUT_CMD=(timeout "${TIMEOUT_MIN}m")

for i in "${!P_NAME[@]}"; do
  name="${P_NAME[$i]}" cmd="${P_CMD[$i]}"
  if [[ -z "$cmd" ]]; then
    printf '%s\t%s\t%s\t%s\t\n' "$name" "—" "não configurado (${P_SKIP[$i]})" "-" >> "$TSV"
    continue
  fi
  log_file="$OUT_DIR/$((i + 1))-$(slug "$name").log"
  log "Rodando $name: $cmd"
  start=$SECONDS
  (cd "$DIR" && CI=true "${TIMEOUT_CMD[@]}" bash -c "$cmd") > "$log_file" 2>&1
  code=$?
  elapsed=$((SECONDS - start))
  case $code in
    0)   result="verde" ;;
    124) result="tempo esgotado (${TIMEOUT_MIN} min)"; any_red=true ;;
    127) result="indisponível (comando não encontrado)"; any_red=true ;;
    *)   result="vermelho (saída $code)"; any_red=true ;;
  esac
  details=() metrics=() coverage=""
  if [[ "$name" == Testes* || "$name" == "Build + testes"* ]]; then
    counts="$(test_counts "$log_file")" from_cache=0
    [[ -n "$counts" || "$cmd" != *gradle* ]] || counts="$(junit_counts "$DIR" "$MARKER" "$code")"
    if [[ -n "$counts" ]]; then
      read -r n_pass n_fail n_skip from_cache <<< "$counts"
      text="$n_pass passando"
      [[ $n_fail -gt 0 ]] && text+=", $n_fail falhando"
      [[ $n_skip -gt 0 ]] && text+=", $n_skip pulados"
      [[ "${from_cache:-0}" == 1 ]] && text+=" (inclui resultados do cache do Gradle)"
      details+=("$text"); metrics+=("passando=$n_pass" "falhando=$n_fail" "pulados=$n_skip")
    fi
    coverage="$(coverage_from_log "$log_file")"
  fi
  if [[ "$name" == Cobertura* ]]; then
    coverage="$(coverage_from_jacoco "$DIR" "$MARKER")"
    [[ -n "$coverage" || $code -ne 0 ]] || warn "  $name: sem relatório XML/CSV do JaCoCo, a % não aparece (no Gradle, habilite reports.xml)."
  fi
  if [[ -n "$coverage" ]]; then
    details+=("$(pt_pct "$coverage") das linhas cobertas"); metrics+=("cobertura=$coverage")
  fi
  if [[ ${#details[@]} -gt 0 ]]; then
    joined="$(printf '%s; ' "${details[@]}")"; result+=": ${joined%; }"
  fi
  printf '%s\t%s\t%s\t%s\t%s\n' "$name" "$cmd" "$result" "${elapsed}s" "${metrics[*]}" >> "$TSV"
  log "  → $result (${elapsed}s)"
done

# --- Limite de 3 tentativas (AGENTS.md §4) ------------------------------------
# Execuções seguidas, da mais nova para a mais antiga, em que o sensor rodou e não ficou verde.
failure_streak() {  # <sensor>
  local runs run tsv result streak=0
  mapfile -t runs < <(find "$(dirname "$OUT_DIR")" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort -r)
  for run in "${runs[@]}"; do
    tsv="$(dirname "$OUT_DIR")/$run/resultados.tsv"
    result="$(awk -F'\t' -v s="$1" '$1 == s && $2 != "—" { print $3 }' "$tsv" 2>/dev/null)"
    [[ -n "$result" && "$result" != verde* ]] || break
    streak=$((streak + 1))
  done
  echo "$streak"
}
declare -A LIMIT=()
while IFS=$'\t' read -r name cmd result _; do
  [[ "$cmd" == "—" || "$result" == verde* ]] && continue
  streak="$(failure_streak "$name")"
  [[ $streak -ge 3 ]] && LIMIT["$name"]="$streak"
done < "$TSV"
if [[ ${#LIMIT[@]} -gt 0 ]]; then
  for name in "${!LIMIT[@]}"; do printf '%s\t%s\n' "$name" "${LIMIT[$name]}"; done > "$OUT_DIR/limite.tsv"
fi
limit_mark() { [[ -n "${LIMIT[$1]:-}" ]] && printf ' 🛑 **%sª falha seguida**' "${LIMIT[$1]}"; }

# --- Resumo ------------------------------------------------------------------
baseline_of() {  # <sensor> -> resultado da baseline
  [[ -n "$BASELINE_TSV" ]] || return 0
  awk -F'\t' -v s="$1" '$1 == s { print $3; found = 1 } END { if (!found) print "—" }' "$BASELINE_TSV"
}

# Regressões em relação à baseline: uma linha "<sensor>\t<motivos>" por sensor que piorou.
# Baselines antigas (sem a coluna de métricas): as contagens saem do texto do resultado.
regressions() {  # <baseline.tsv> <atual.tsv>
  python3 - "$1" "$2" <<'PY'
import re, sys

def load(path):
    rows = {}
    for line in open(path, encoding="utf-8"):
        cols = line.rstrip("\n").split("\t")
        if len(cols) < 4:
            continue
        metrics = dict(kv.split("=", 1) for kv in (cols[4].split() if len(cols) > 4 else []) if "=" in kv)
        for key, word in (("passando", "passando"), ("falhando", "falhando"), ("pulados", "pulados")):
            m = re.search(r"(\d+) " + word, cols[2])
            if key not in metrics and m:
                metrics[key] = m.group(1)
        if "passando" in metrics:  # resumo de testes no texto sem "N pulados" = 0 pulados
            metrics.setdefault("pulados", "0")
        rows[cols[0]] = {"ran": cols[1] != "—", "green": cols[2].startswith("verde"), "m": metrics}
    return rows

def pct(v):
    return f"{float(v):.1f}".replace(".", ",") + "%"

base, cur = load(sys.argv[1]), load(sys.argv[2])
for name, b in base.items():
    c = cur.get(name)
    if b["ran"] and (c is None or not c["ran"]):
        print(f"{name}\tsensor deixou de rodar")
        continue
    if c is None:
        continue
    notes = []
    if b["green"] and not c["green"]:
        notes.append("estava verde")
    bm, cm = b["m"], c["m"]
    if "falhando" in bm and "falhando" in cm and int(cm["falhando"]) > int(bm["falhando"]):
        notes.append(f"falhas {bm['falhando']} → {cm['falhando']}")
    if "passando" in bm and "passando" in cm and int(cm["passando"]) < int(bm["passando"]):
        notes.append(f"passando {bm['passando']} → {cm['passando']}")
    if "pulados" in bm and "pulados" in cm and int(cm["pulados"]) > int(bm["pulados"]):
        notes.append(f"pulados {bm['pulados']} → {cm['pulados']}")
    if "cobertura" in bm and "cobertura" in cm and float(cm["cobertura"]) < float(bm["cobertura"]) - 0.05:
        notes.append(f"cobertura {pct(bm['cobertura'])} → {pct(cm['cobertura'])}")
    elif "cobertura" in bm and "cobertura" not in cm and c["ran"]:
        notes.append("cobertura deixou de ser medida")
    if notes:
        print(f"{name}\t{'; '.join(notes)}")
PY
}

declare -A REGRESSION=()
if [[ -n "$BASELINE_TSV" ]]; then
  while IFS=$'\t' read -r name why; do
    [[ -n "$name" ]] && REGRESSION["$name"]="$why"
  done < <(regressions "$BASELINE_TSV" "$TSV")
fi
if [[ ${#REGRESSION[@]} -gt 0 ]]; then
  for name in "${!REGRESSION[@]}"; do printf '%s\t%s\n' "$name" "${REGRESSION[$name]}"; done > "$OUT_DIR/regressoes.tsv"
fi
regression_mark() { [[ -n "${REGRESSION[$1]:-}" ]] && printf ' ⚠️ **regressão** (%s)' "${REGRESSION[$1]}"; }

{
  if [[ -n "$BASELINE_TSV" ]]; then
    echo "| Sensor | Comando | Baseline | Resultado |"
    echo "|---|---|---|---|"
  else
    echo "| Sensor | Comando | Resultado | Tempo |"
    echo "|---|---|---|---|"
  fi
  while IFS=$'\t' read -r name cmd result elapsed _; do
    [[ "$cmd" != "—" ]] && cmd="\`$cmd\`"
    if [[ -n "$BASELINE_TSV" ]]; then
      printf '| %s | %s | %s | %s%s%s |\n' "$name" "$cmd" "$(baseline_of "$name")" "$result" \
        "$(regression_mark "$name")" "$(limit_mark "$name")"
    else
      printf '| %s | %s | %s%s | %s |\n' "$name" "$cmd" "$result" "$(limit_mark "$name")" "$elapsed"
    fi
  done < "$TSV"
  if [[ -n "$BASELINE_TSV" ]]; then  # sensores da baseline que sumiram do plano
    while IFS=$'\t' read -r name _; do
      grep -q "^$(printf '%s' "$name" | sed 's/[][\.*^$/]/\\&/g')"$'\t' "$TSV" && continue
      printf '| %s | — | %s | ausente%s |\n' "$name" "$(baseline_of "$name")" "$(regression_mark "$name")"
    done < "$BASELINE_TSV"
  fi
  if [[ ${#REGRESSION[@]} -gt 0 ]]; then
    echo
    echo "**Regressões em relação à baseline: ${#REGRESSION[@]}** (motivo na coluna Resultado)."
  fi
  if [[ ${#LIMIT[@]} -gt 0 ]]; then
    echo
    echo "**Limite de 3 tentativas atingido** (🛑): pare, desfaça a tentativa em andamento e reporte"
    echo "diagnóstico, hipóteses e próximos passos (AGENTS.md §4)."
  fi
} > "$OUT_DIR/resumo.md"

echo
cat "$OUT_DIR/resumo.md"
echo
log "Logs e resultados: $OUT_DIR"
log "Para comparar depois das mudanças: scripts/run-sensors.sh $DIR --baseline $OUT_DIR"
if ! $ran_any; then
  warn "Nenhum sensor configurado no projeto: nada foi verificado. Registre a ausência no PR (não é verde)."
  exit 1
fi
if [[ ${#LIMIT[@]} -gt 0 ]]; then
  for name in "${!LIMIT[@]}"; do warn "$name falhou ${LIMIT[$name]} vezes seguidas (limite de 3 tentativas)."; done
  warn "PARE (AGENTS.md §4): desfaça a tentativa em andamento e reporte diagnóstico, hipóteses e próximos passos."
  warn "Rodar os sensores de novo aqui passa a pedir confirmação do usuário (saída 4)."
  exit 4
fi
$any_red && exit 1
if [[ ${#REGRESSION[@]} -gt 0 ]]; then
  for name in "${!REGRESSION[@]}"; do warn "Regressão em $name: ${REGRESSION[$name]}"; done
  warn "Todos verdes, mas pior que a baseline: corrija ou justifique no PR (saída 3)."
  exit 3
fi
exit 0
