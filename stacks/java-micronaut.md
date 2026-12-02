# Guia de Stack — Java / Micronaut

> **Pré-requisito:** leia antes `stacks/java-core.md` (linguagem, imutabilidade, `Optional`, exceções,
> Virtual Threads e **sensores**). Este guia cobre **apenas** o ecossistema Micronaut.

Carregue este guia quando o arquivo de build (`pom.xml`, `build.gradle*`) contiver `micronaut`
(`io.micronaut.platform:micronaut-parent`, `micronaut-maven-plugin` ou plugin Gradle `io.micronaut.application`).

## 1. Descoberta rápida

- Versão do Micronaut: `micronaut.version` (Maven) ou `micronautVersion` em `gradle.properties`.
  Micronaut 4.x → `jakarta.*` e Micronaut Serialization por padrão; 3.x → pode usar Jackson databind.
- **Annotation processors** configurados (`micronaut-inject-java`, `micronaut-data-processor`,
  `micronaut-serde-processor`, `micronaut-validation-processor`). Sem eles, DI/Data/Serde não funcionam.
- Runtime HTTP (`netty`, `jetty`...) e se o projeto é reativo (Reactor/RxJava) ou imperativo.
- Configuração: `application.yml`/`application.properties` e ambientes (`application-<env>.yml`).

## 2. Padrões (feedforward)

### Injeção de dependência em tempo de compilação
- Beans com `@Singleton` (padrão para serviços), `@Prototype`, `@RequestScope` quando necessário.
  `@Context` apenas para beans que devem iniciar com o contexto.
- **Injeção via construtor** com campos `private final` (construtor único dispensa `@Inject`).
  Nunca use `@Autowired` nem anotações do Spring.
- A DI é gerada em compilação: **não** use reflection, `Class.forName` ou proxies dinâmicos para resolver beans.
  Use `@Factory` + `@Bean`/`@Singleton` para objetos de terceiros, `@Requires` para beans condicionais.
- Configuração tipada com `@ConfigurationProperties` (records/interfaces) ou `@EachProperty`.

### Camada web (`@Controller`)
- `@Controller("/caminho")` com `@Get`/`@Post`...; controllers finos, delegando ao serviço.
- Requests/responses como `record`; nunca exponha entidades.
- Validação: `@Valid` + `@Introspected`/`@Serdeable` nos records de entrada (validação também é gerada em compilação).
- Erros: `ExceptionHandler<E, HttpResponse<?>>` (`@Produces @Singleton @Requires(classes = ...)`) ou
  `@Error` local; resposta consistente (ex.: Problem JSON via `micronaut-problem-json`).
- Operações bloqueantes em controllers: `@ExecuteOn(TaskExecutors.BLOCKING)` (ou `VIRTUAL` em Java 21+).
  **Nunca** bloqueie o event loop do Netty.

### Serialização sem reflection
- DTOs serializados devem ter `@Serdeable` (ou `@Serdeable.Serializable`/`@Serdeable.Deserializable`).
- Tipos de terceiros: `@SerdeImport(Tipo.class)`. Não adicione `jackson-databind` para "contornar" erros de serde.

### Micronaut Data
- `@Repository` em interfaces (`CrudRepository`, `PageableRepository`, `JdbcRepository`/`JpaRepository`).
- Consultas são validadas em compilação: prefira métodos derivados e `@Query` explícito; projeções em records.
- `@Transactional` (`jakarta.transaction.Transactional`) na camada de serviço; `@ReadOnly` em consultas.
- Evite N+1 com `@Join`.

### HTTP Client declarativo
- Integrações externas via interface `@Client("id-ou-url")` com `@Get`/`@Post`; URL e timeouts em configuração
  (`micronaut.http.services.<id>`), nunca hardcoded.
- Trate erros de cliente (`HttpClientResponseException`) explicitamente no serviço que consome.

### Testes
- `@MicronautTest` (JUnit 5) para testes com contexto; `@MockBean` para substituir dependências.
- Clientes declarativos `@Client("/")` ou `HttpClient` injetado para testar controllers.
- Test Resources (`micronaut-test-resources`) ou Testcontainers para banco/mensageria.
- `@Property`/`@MicronautTest(environments = ...)` para configuração específica de teste.

## 3. Antipadrões a corrigir (quando no escopo)

`@Autowired`/anotações Spring em projeto Micronaut · reflection em runtime · DTO sem `@Serdeable` ·
`jackson-databind` adicionado só para contornar serde · I/O bloqueante no event loop ·
URLs hardcoded em `@Client` · `@Transactional` no controller · annotation processor ausente/desalinhado.

## 4. Sensores (feedback)

Use os sensores de `stacks/java-core.md` §4 (`./mvnw clean verify` / `./gradlew check` é o mínimo;
a compilação já valida DI, consultas do Micronaut Data e serde). Específicos do Micronaut:

| Sensor        | Maven                                     | Gradle                    | Quando |
|---------------|-------------------------------------------|---------------------------|--------|
| Build nativo  | `./mvnw package -Dpackaging=native-image` | `./gradlew nativeCompile` | Se o projeto já entrega nativo (CI) ou se a mudança tocar serialização/reflection |
| Testes nativos| —                                         | `./gradlew nativeTest`    | Idem, se configurado |

- Build nativo exige GraalVM. Se o ambiente não suportar, registre no PR que o sensor nativo não foi executado.
- Erro de compilação vindo de annotation processor é sinal de configuração/uso incorreto — corrija a causa,
  não desabilite o processor.
