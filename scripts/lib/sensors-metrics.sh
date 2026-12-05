#!/usr/bin/env bash
# =============================================================================
# sensors-metrics.sh — contagem de testes e cobertura a partir dos logs e relatórios.
#
# Parte do scripts/run-sensors.sh, que a carrega com `source`; não executa nada sozinha.
# Testes em tests/run_sensors_test.sh.
# =============================================================================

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

# Trecho de um log de sensor que falhou, para o agente ver o erro sem abrir o arquivo:
# as primeiras <máx.> linhas com cara de erro e as <fim> últimas linhas, com o número da linha
# no log ("  42│ texto"), "…" nos saltos e cada linha cortada em 300 caracteres. Linhas [INFO]
# do Maven ficam de fora da busca por erro ("Errors: 0" não é erro).
log_excerpt() {  # <log> [máx. de linhas de erro (20)] [linhas do fim (10)]
  strip_ansi < "$1" | awk -v max="${2:-20}" -v tail_n="${3:-10}" '
    { text = substr($0, 1, 300); ring[NR % tail_n] = text }
    found < max && !/^\[INFO\]/ && /ERROR|FAIL|Error|Exception|Traceback|error:|✗|✕/ {
      found++; hit_nr[found] = NR; hit[found] = text
    }
    END {
      first_tail = NR - tail_n + 1; if (first_tail < 1) first_tail = 1
      prev = 0
      for (k = 1; k <= found && hit_nr[k] < first_tail; k++) {
        if (prev && hit_nr[k] > prev + 1) print "     …"
        printf "%5d│ %s\n", hit_nr[k], hit[k]; prev = hit_nr[k]
      }
      for (i = first_tail; i <= NR; i++) {
        if (prev && i > prev + 1) print "     …"
        printf "%5d│ %s\n", i, ring[i % tail_n]; prev = i
      }
    }'
}
