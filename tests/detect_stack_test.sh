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

# Visto no keycloak-user-storage (core-trade-app): SPI Java pura cujo pom.xml cita "quarkus" só em
# comentários era detectada como java-quarkus.
test_framework_so_em_comentario_xml_nao_conta() {
  put pom.xml '<project>
  <!--
    roda dentro do Keycloak (Quarkus): bug quarkusio/quarkus#45650
  -->
  <artifactId>keycloak-core</artifactId> <!-- não é micronaut -->
</project>'
  assert_eq "java-core" "$(detect)"
}

test_framework_so_em_comentario_gradle_toml_ou_properties_nao_conta() {
  put build.gradle.kts '// migrar para quarkus?
/* avaliado micronaut
   e spring-boot */
dependencies { implementation("org.apache.commons:commons-lang3:3.17.0") }'
  put gradle/libs.versions.toml '# quarkus = "3.15.1"'
  put gradle.properties '  # micronautVersion=4.6.0'
  assert_eq "java-core" "$(detect)"
}

test_framework_fora_do_comentario_continua_detectado() {
  put pom.xml '<!-- comentário --><groupId>io.quarkus</groupId>'
  put api/build.gradle "sourceSets { main { java { exclude '**/*.tmp' } } }
dependencies { implementation 'org.springframework.boot:spring-boot-starter-web' } // web
repositories { maven { url 'https://maven.micronaut.io' } }"
  assert_eq "java-core java-spring java-quarkus java-micronaut" "$(detect)"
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

test_python_pipfile() {
  put Pipfile '[packages]'
  assert_eq "python" "$(detect)"
}

test_python_django_so_com_manage_py() {
  put manage.py 'os.environ.setdefault("DJANGO_SETTINGS_MODULE", "site.settings")'
  assert_eq "python" "$(detect)"
}

test_manage_py_que_nao_e_django_nao_e_python() {
  put manage.py 'print("x")'
  assert_eq "desconhecida" "$(detect)"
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

# --- Workspaces (npm/yarn/pnpm): o TypeScript pode estar só nos pacotes ---------------
test_typescript_em_npm_workspaces_pela_dependencia_dos_pacotes() {
  put package.json '{"workspaces": ["server", "web"], "devDependencies": {"eslint": "^10"}}'
  put server/package.json '{"devDependencies": {"typescript": "^5.6.0"}}'
  put web/package.json '{"devDependencies": {"vite": "^6"}}'
  assert_eq "typescript" "$(detect)"
}

test_typescript_em_pnpm_workspace_pelo_tsconfig_dos_pacotes() {
  put package.json '{"name": "raiz"}'
  put pnpm-workspace.yaml 'packages: ["packages/*"]'
  put packages/web/package.json '{"name": "web"}'
  put packages/web/tsconfig.json '{}'
  assert_eq "typescript" "$(detect)"
}

test_workspaces_sem_typescript_e_javascript() {
  put package.json '{"workspaces": {"packages": ["packages/*"]}}'
  put packages/a/package.json '{"dependencies": {"express": "^4"}}'
  assert_eq "javascript" "$(detect)"
}

test_workspaces_ignora_typescript_em_node_modules() {
  put package.json '{"workspaces": ["app"]}'
  put app/package.json '{"name": "app"}'
  put node_modules/lib/package.json '{"devDependencies": {"typescript": "^5"}}'
  put node_modules/lib/tsconfig.json '{}'
  assert_eq "javascript" "$(detect)"
}

test_sem_workspaces_tsconfig_em_subpasta_nao_conta() {
  put package.json '{"name": "x"}'
  put tools/tsconfig.json '{}'
  assert_eq "javascript" "$(detect)"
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

# --- Gradle multi-módulo sem build.gradle na raiz ------------------------------
test_settings_gradle_na_raiz_e_java() {
  put settings.gradle "include 'domain', 'application'"
  put application/build.gradle 'plugins { id "org.springframework.boot" version "3.3.0" }
dependencies { implementation "org.springframework.boot:spring-boot-starter-web" }'
  assert_eq "java-core java-spring" "$(detect)"
}

# --- Android (sem guia) --------------------------------------------------------
test_android_nao_e_java_core() {
  put build.gradle 'buildscript { dependencies { classpath "com.android.tools.build:gradle:8.5.0" } }'
  put app/build.gradle 'plugins { id "com.android.application" }'
  put app/src/main/AndroidManifest.xml '<manifest/>'
  assert_eq "desconhecida" "$(detect)"
  assert_eq "android" "$(detect_unsupported "$TEST_TMP/repo")"
}

test_android_de_modulo_unico_na_raiz() {
  put build.gradle 'plugins { id "com.android.application" }'
  put src/main/AndroidManifest.xml '<manifest/>'
  assert_eq "android" "$(detect_unsupported "$TEST_TMP/repo")"
}

test_biblioteca_java_com_modulo_android_continua_java() {
  put settings.gradle "include 'core', 'android'"
  put build.gradle 'plugins.withId("com.android.base") { }'
  put android/build.gradle 'plugins { id "com.android.library" }'
  put android/src/main/AndroidManifest.xml '<manifest/>'
  assert_eq "java-core" "$(detect)"
  assert_eq "" "$(detect_unsupported "$TEST_TMP/repo")"
}

# --- Stacks reconhecidas sem guia ---------------------------------------------
unsupported() { detect_unsupported "$TEST_TMP/repo"; }

test_go() {
  put go.mod 'module github.com/x/y'
  assert_eq "desconhecida" "$(detect)"
  assert_eq "go" "$(unsupported)"
}

test_dotnet_por_csproj_e_sln() {
  put App.Web.csproj '<Project Sdk="Microsoft.NET.Sdk.Web" />'
  assert_eq "dotnet" "$(unsupported)"
  rm "$TEST_TMP/repo/App.Web.csproj"
  put App.sln ''
  assert_eq "dotnet" "$(unsupported)"
}

test_html_estatico() {
  put index.html '<html></html>'
  assert_eq "html-estatico" "$(unsupported)"
}

test_index_html_com_package_json_nao_e_estatico() {
  put index.html '<html></html>'
  put package.json '{"name": "x"}'
  assert_eq "javascript" "$(detect)"
  assert_eq "" "$(unsupported)"
}

test_stack_suportada_nao_tem_sem_guia() {
  put pom.xml '<artifactId>spring-boot-starter-web</artifactId>'
  assert_eq "" "$(unsupported)"
}

# --- Módulos de 1º nível --------------------------------------------------------
modules() { detect_modules "$TEST_TMP/repo"; }

test_modulos_de_monorepo() {
  put crud-spring/pom.xml '<artifactId>spring-boot-starter-web</artifactId>'
  put crud-angular/package.json '{"devDependencies": {"typescript": "~5.4"}}'
  put wallet/go.mod 'module wallet'
  put docs/index.html '<html></html>'
  put README.md '# x'
  local esperado
  esperado="$(printf '%s\t%s\t%s\n' crud-angular typescript '' crud-spring 'java-core java-spring' '' wallet '' go)"
  assert_eq "$esperado" "$(modules)"
}

test_modulos_ignora_pastas_ocultas_e_de_build() {
  put .github/package.json '{}'
  put node_modules/lib/package.json '{}'
  put target/pom.xml '<x/>'
  put build/package.json '{}'
  put api/pyproject.toml '[project]'
  assert_eq "$(printf 'api\tpython\t')" "$(modules)"
}

test_modulos_sem_stack_nao_aparecem() {
  put notas/a.txt 'x'
  assert_eq "" "$(modules)"
}

# --- Fora do bash: para com mensagem clara (ex.: `source` no zsh) -------------
test_detect_stack_fora_do_bash_para_com_mensagem() {
  local sh_bin
  for sh_bin in dash zsh; do
    command -v "$sh_bin" >/dev/null 2>&1 || continue
    # O source falha (status 1) antes do código só de bash; o shell de quem chamou segue vivo.
    run "$sh_bin" -c ". '$HUB_ROOT/scripts/lib/detect-stack.sh'; echo \"source=\$?\""
    assert_contains "$output" "requer bash"
    assert_contains "$output" "source=1"
    [[ "$output" != *"bad option"* && "$output" != *"rror"* ]] || fail "$sh_bin: erro além da mensagem: $output"
  done
}
