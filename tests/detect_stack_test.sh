# shellcheck shell=bash
# shellcheck disable=SC2154  # output, status, TEST_TMP e HUB_ROOT vêm de tests/run.sh
# Testes de scripts/lib/detect-stack.sh (AGENTS.md §2). Executar com tests/run.sh.

# shellcheck source=../scripts/lib/detect-stack.sh
source "$HUB_ROOT/scripts/lib/detect-stack.sh"

# Cria <arquivo> (com diretórios) em $TEST_TMP/repo e grava o conteúdo opcional.
put() {
  mkdir -p "$(dirname "$TEST_TMP/repo/$1")"
  printf '%s\n' "${2:-}" > "$TEST_TMP/repo/$1"
}
detect() { detect_stack "$TEST_TMP/repo"; }

test_pasta_vazia_e_desconhecida() {
  mkdir -p "$TEST_TMP/repo"
  assert_eq "desconhecida" "$(detect)"
}

test_build_so_em_subpasta_e_desconhecida() {
  put servico-a/pom.xml '<artifactId>spring-boot-starter-web</artifactId>'
  assert_eq "desconhecida" "$(detect)"
}

test_java_puro() {
  put pom.xml '<artifactId>commons-lang3</artifactId>'
  assert_eq "java-core" "$(detect)"
}

test_spring_boot_maven() {
  put pom.xml '<artifactId>spring-boot-starter-parent</artifactId>'
  assert_eq "java-core java-spring" "$(detect)"
}

test_quarkus_gradle_kts() {
  put build.gradle.kts 'plugins { id("io.quarkus") }'
  assert_eq "java-core java-quarkus" "$(detect)"
}

test_micronaut_gradle_properties() {
  put build.gradle 'plugins { id "io.micronaut.application" }'
  put gradle.properties 'micronautVersion=4.6.0'
  assert_eq "java-core java-micronaut" "$(detect)"
}

test_framework_em_modulo_filho() {
  put pom.xml '<modules><module>api</module></modules>'
  put api/pom.xml '<groupId>io.quarkus</groupId>'
  assert_eq "java-core java-quarkus" "$(detect)"
}

test_framework_no_version_catalog() {
  put build.gradle 'dependencies { implementation libs.boot.web }'
  put gradle/libs.versions.toml 'boot-web = { module = "org.springframework.boot:spring-boot-starter-web" }'
  assert_eq "java-core java-spring" "$(detect)"
}

test_ignora_pastas_de_build() {
  put pom.xml '<artifactId>commons-lang3</artifactId>'
  put target/classes/pom.xml '<groupId>io.micronaut</groupId>'
  put build/tmp/build.gradle 'id "io.quarkus"'
  assert_eq "java-core" "$(detect)"
}

test_python_pyproject() {
  put pyproject.toml '[project]'
  assert_eq "python" "$(detect)"
}

test_python_requirements() {
  put requirements-dev.txt 'pytest'
  assert_eq "python" "$(detect)"
}

test_typescript_por_tsconfig() {
  put package.json '{"name": "x"}'
  put tsconfig.json '{}'
  assert_eq "typescript" "$(detect)"
}

test_typescript_por_tsconfig_base() {
  put tsconfig.base.json '{}'
  assert_eq "typescript" "$(detect)"
}

test_typescript_por_dependencia() {
  put package.json '{"devDependencies": {"typescript": "^5.6.0"}}'
  assert_eq "typescript" "$(detect)"
}

test_javascript_puro() {
  put package.json '{"name": "x", "dependencies": {"express": "^4"}}'
  assert_eq "javascript" "$(detect)"
}

test_varias_stacks() {
  put pom.xml '<artifactId>spring-boot-starter-web</artifactId>'
  put package.json '{"devDependencies": {"typescript": "^5"}}'
  assert_eq "java-core java-spring typescript" "$(detect)"
}
