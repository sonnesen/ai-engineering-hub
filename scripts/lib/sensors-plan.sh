#!/usr/bin/env bash
# =============================================================================
# sensors-plan.sh — plano de sensores por stack (tabelas "Sensores" de stacks/*.md).
#
# Parte do scripts/run-sensors.sh, que a carrega com `source`; não executa nada sozinha.
# Testes em tests/run_sensors_test.sh.
#
# Requer: DIR (pasta do projeto), PROJECT_ROOT (raiz do workspace, limite das buscas para cima),
# warn() e java_build_contains() (scripts/lib/detect-stack.sh).
# Preenche P_NAME, P_CMD e P_SKIP (comando vazio = sensor não configurado, com o motivo) e P_BLOCK
# (motivo para não executar um sensor configurado, ex.: dependências não instaladas).
# Com plano Node, também NODE_PLAN=true e NODE_VERSION_FILE (.nvmrc/.node-version achado, ou vazio).
# =============================================================================

# Cada sensor: nome, comando (vazio = não configurado), motivo quando não configurado e motivo
# quando configurado mas impedido de rodar.
P_NAME=() P_CMD=() P_SKIP=() P_BLOCK=()
GROUP=""          # rótulo da stack, usado quando há mais de uma
SENSOR_BLOCK=""   # impedimento dos sensores declarados a seguir
# shellcheck disable=SC2034  # lidas pelo run-sensors.sh (seleção da versão do Node)
NODE_PLAN=false NODE_VERSION_FILE=""
sensor() { P_NAME+=("$1${GROUP:+ ($GROUP)}"); P_CMD+=("$2"); P_SKIP+=(""); P_BLOCK+=("$SENSOR_BLOCK"); }
skip()   { P_NAME+=("$1${GROUP:+ ($GROUP)}"); P_CMD+=(""); P_SKIP+=("$2"); P_BLOCK+=(""); }

has_file() { local f; for f in "$@"; do compgen -G "$DIR/$f" >/dev/null && return 0; done; return 1; }

# Primeiro <nome> em DIR ou nas pastas acima, até PROJECT_ROOT (ex.: node_modules içado em npm workspaces).
find_up() {  # <nome> -> caminho (status 1 se não achar)
  local d="$DIR"
  while :; do
    [[ -e "$d/$1" ]] && { printf '%s\n' "$d/$1"; return 0; }
    [[ "$d" == "${PROJECT_ROOT:-$DIR}" || "$d" == / ]] && return 1
    d="$(dirname "$d")"
  done
}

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
biome_formatter_disabled() {  # <biome.json[c] ou vazio>: status 0 se "formatter": {"enabled": false}
  [[ -n "$1" ]] || return 1
  # biome.jsonc aceita comentários e vírgula final: remove-os fora de strings antes do json.loads.
  python3 -c 'import json,re,sys
src=open(sys.argv[1],encoding="utf-8").read()
src=re.sub(r"(\"(?:\\.|[^\"\\])*\")|//[^\n]*|/\*[\s\S]*?\*/",lambda m:m.group(1) or "",src)
src=re.sub(r"(\"(?:\\.|[^\"\\])*\")|,(\s*[]}])",lambda m:m.group(1) or m.group(2),src)
try: cfg=json.loads(src)
except ValueError: sys.exit(1)
fmt=cfg.get("formatter") if isinstance(cfg,dict) else None
sys.exit(0 if isinstance(fmt,dict) and fmt.get("enabled") is False else 1)' "$1"
}
plan_node() {  # <typescript|javascript>
  local pm exec_cmd test_script biome_config
  if has_file pnpm-lock.yaml; then pm="pnpm"; exec_cmd="pnpm exec"
  elif has_file yarn.lock; then pm="yarn"; exec_cmd="yarn"
  elif has_file bun.lockb bun.lock; then pm="bun"; exec_cmd="bunx"
  else pm="npm"; exec_cmd="npm exec --no --"
  fi
  local install
  case "$pm" in
    pnpm) install="pnpm install --frozen-lockfile" ;;
    yarn) install="yarn install --immutable" ;;
    bun)  install="bun install --frozen-lockfile" ;;
    *)    if find_up package-lock.json >/dev/null; then install="npm ci"; else install="npm install"; fi ;;
  esac
  # Sem dependências, os comandos falham com "não encontrado" e a tabela engana: os sensores não rodam.
  if ! find_up node_modules >/dev/null; then
    warn "Dependências não instaladas (node_modules ausente): rode \`$install\` antes; os sensores de Node não serão executados."
    SENSOR_BLOCK="não executado (dependências não instaladas: rode \`$install\`)"
  fi
  # shellcheck disable=SC2034  # lidas pelo run-sensors.sh
  NODE_PLAN=true NODE_VERSION_FILE="$(find_up .nvmrc || find_up .node-version)"

  if [[ "$1" == "typescript" ]]; then
    if [[ -n "$(pkg_script typecheck)" ]]; then sensor "Tipos" "$pm run typecheck"
    elif has_file tsconfig.json; then sensor "Tipos" "$exec_cmd tsc --noEmit"
    else skip "Tipos" "sem script typecheck nem tsconfig.json na raiz"; fi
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
  elif biome_config="$(find_up biome.json || find_up biome.jsonc)" || pkg_has_dep @biomejs/biome; then
    # Sem --write, `biome format` só verifica (saída 1 se houver arquivo a formatar). Com o formatter
    # desligado ele falha por não processar nada: aí não há sensor de formatação.
    if biome_formatter_disabled "$biome_config"; then skip "Formatação" "formatter do Biome desabilitado"
    else sensor "Formatação" "$exec_cmd biome format ."; fi
  else
    skip "Formatação" "sem Prettier nem Biome configurado"
  fi
  test_script="$(pkg_script test)"
  if [[ -n "$test_script" && "$test_script" != *"no test specified"* ]]; then sensor "Testes" "$pm test"
  elif pkg_has_dep vitest; then sensor "Testes" "$exec_cmd vitest run"
  elif pkg_has_dep jest; then sensor "Testes" "$exec_cmd jest"
  else skip "Testes" "sem script test nem vitest/jest"; fi
  if [[ -n "$(pkg_script build)" ]]; then sensor "Build" "$pm run build"; else skip "Build" "sem script build"; fi
  SENSOR_BLOCK=""
}
