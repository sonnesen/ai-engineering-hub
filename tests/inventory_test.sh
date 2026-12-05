# shellcheck shell=bash
# shellcheck disable=SC2154  # output, status, TEST_TMP e HUB_ROOT vêm de tests/run.sh
# Testes de scripts/inventory.sh. Executar com tests/run.sh.
#
# Monta $TEST_TMP/projetos (LOCAL_REPOS_DIR) com repositórios de vários tipos e um Hub
# falso dentro dele (cópia dos scripts), como no uso real.

setup_repos() {
  REPOS="$TEST_TMP/projetos"; HUB="$REPOS/hub"; INVENTORY="$HUB/scripts/inventory.sh"
  mkdir -p "$HUB/scripts/lib"
  cp "$HUB_ROOT/scripts/inventory.sh" "$HUB_ROOT/scripts/run-sensors.sh" "$HUB/scripts/"
  cp "$HUB_ROOT/scripts/lib/"*.sh "$HUB/scripts/lib/"
  git init -q "$HUB"
}
# new_repo <nome> <data do commit: AAAA-MM-DD> <arquivo> <conteúdo> [<arquivo> <conteúdo>...]
new_repo() {
  local name="$1" date="$2" dir="$REPOS/$1"; shift 2
  git init -q -b main "$dir"
  while [[ $# -gt 0 ]]; do
    mkdir -p "$(dirname "$dir/$1")"; printf '%s\n' "$2" > "$dir/$1"; shift 2
  done
  git -C "$dir" add -A
  GIT_AUTHOR_DATE="$date 12:00:00" GIT_COMMITTER_DATE="$date 12:00:00" git -C "$dir" commit -qm init
  git -C "$dir" remote add origin "https://github.com/fulano/$name.git"
}
inventory() { run env LOCAL_REPOS_DIR="$REPOS" "$INVENTORY"; }
row() { grep -E "^\| $1 \|" <<< "$output"; }

recent_date() { date -d '10 days ago' +%Y-%m-%d 2>/dev/null || date -v-10d +%Y-%m-%d; }

test_inventario_completo() {
  setup_repos
  local recent; recent="$(recent_date)"
  new_repo api "$recent" \
    pom.xml '<artifactId>spring-boot-starter-web</artifactId><artifactId>jacoco-maven-plugin</artifactId>' \
    mvnw '' .github/workflows/ci.yml 'on: push' src/test/java/ATest.java 'class ATest {}'
  new_repo antigo 2020-01-15 requirements.txt 'flask'
  new_repo mono "$recent" api/pom.xml '<artifactId>spring-boot-starter</artifactId>' \
    web/package.json '{"devDependencies": {"typescript": "^5"}}' web/src/a.test.ts 'x'
  new_repo carteira 2024-05-01 go.mod 'module carteira'
  mkdir -p "$REPOS/notas"
  echo x >> "$REPOS/api/pom.xml"   # alteração local

  inventory
  assert_eq 0 "$status"
  assert_contains "$output" "**4** repositórios Git; **2** com commits nos últimos 12 meses"
  assert_contains "$output" "1 pastas sem Git (ignoradas): notas."
  [[ "$output" != *"| hub |"* ]] || fail "o Hub não deveria aparecer no inventário"

  assert_contains "$(row api)" "| api | java-spring | $recent | 1 | GitHub Actions | 1 arq. | 2/4 | alterações locais |"
  assert_contains "$(row antigo)" "| antigo | python | 2020-01-15 | 0 | não | não | 0/4 |"
  assert_contains "$(row mono)" "| mono | monorepo: java-spring, typescript | $recent | 1 | não | 1 arq. |"
  # Sensores somados dos módulos; observações só da raiz. web/ não tem tsconfig.json nem script typecheck:
  # "Tipos" não conta como configurado (tsc --noEmit falharia sem tsconfig).
  assert_contains "$(row mono)" "| 1/9 |  |"
  assert_contains "$(row carteira)" "| carteira | go (sem guia) | 2024-05-01 | 0 | não | não | - |"

  assert_contains "$output" "| java-spring | 1 |"
  assert_contains "$output" "| sem guia: go | 1 |"
  assert_contains "$output" "**Ativos sem CI** (1): mono"
  assert_contains "$output" "**Com plano, mas nenhum sensor configurado** (1): antigo"
  assert_contains "$output" "**Com alterações locais não commitadas** (1): api"
}

test_ordena_do_commit_mais_recente_para_o_mais_antigo() {
  setup_repos
  new_repo velho 2019-03-01 pom.xml '<project/>'
  new_repo novo 2023-03-01 pom.xml '<project/>'
  inventory
  local first; first="$(grep -nE '^\| (novo|velho) \|' <<< "$output" | head -1)"
  assert_contains "$first" "| novo |"
}

test_nao_altera_os_repositorios() {
  setup_repos
  new_repo api 2023-03-01 pom.xml '<project/>'
  touch "$REPOS/api/pom.xml"   # stat diferente do índice: um `git status` comum regravaria o índice
  local before; before="$(stat -c %Y "$REPOS/api/.git/index" 2>/dev/null || stat -f %m "$REPOS/api/.git/index")"
  sleep 1
  inventory
  assert_eq 0 "$status"
  assert_eq "$before" "$(stat -c %Y "$REPOS/api/.git/index" 2>/dev/null || stat -f %m "$REPOS/api/.git/index")" \
    "o índice do repositório foi regravado"
}
