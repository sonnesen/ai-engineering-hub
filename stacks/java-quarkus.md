# Guia de Stack — Java / Quarkus

> **Pré-requisito:** leia antes `stacks/java-core.md` (linguagem, imutabilidade, `Optional`, exceções,
> Virtual Threads e **sensores**). Este guia cobre **apenas** o ecossistema Quarkus.

Carregue este guia quando o arquivo de build (`pom.xml`, `build.gradle*`) contiver `quarkus`
(`io.quarkus.platform:quarkus-bom`, `quarkus-maven-plugin` ou plugin Gradle `io.quarkus`).

## 1. Descoberta rápida

- Versão do Quarkus: `quarkus.platform.version` (Maven) ou `quarkusPlatformVersion` em `gradle.properties`.
  Quarkus 3.x → `jakarta.*`; 2.x → `javax.*` (não misture).
- Extensões instaladas: `./mvnw quarkus:list-extensions --installed` (ou leia as dependências `io.quarkus:quarkus-*`).
- Stack REST: `quarkus-rest` / `quarkus-resteasy-reactive` (RESTEasy Reactive) vs. `quarkus-resteasy` (clássico).
- Modelo reativo (Mutiny `Uni`/`Multi`) ou imperativo? Siga o modelo predominante do projeto.
- Configuração: `src/main/resources/application.properties` com perfis `%dev.`, `%test.`, `%prod.`.
- Build nativo: perfil `native` e/ou `quarkus.package.type=native` / `quarkus.native.enabled=true`.

## 2. Padrões (feedforward)

### CDI / Jakarta EE (ArC)
- Beans com escopo explícito: `@ApplicationScoped` (padrão para serviços), `@RequestScoped` quando houver
  estado por requisição. `@Singleton` só quando o proxy for indesejado e entendido.
- **Injeção via construtor** com campos `final` (construtor único dispensa `@Inject`).
  Se o projeto padroniza `@Inject` em campo *package-private* (comum em Quarkus), siga o padrão existente
  de forma consistente — nunca use `@Autowired`.
- Evite membros `private` injetados por campo (forçam reflection); prefira construtor ou *package-private*.
- Produtores com `@Produces`; configuração tipada com `@ConfigMapping` (interfaces) em vez de muitos `@ConfigProperty`.

### Camada web — JAX-RS / RESTEasy Reactive
- Recursos com `@Path`, `@GET`/`@POST`..., `@Produces`/`@Consumes`; finos, delegando ao serviço.
- Requests/responses como `record`; nunca exponha entidades Panache diretamente.
- Erros: `@ServerExceptionMapper` (RESTEasy Reactive) ou `ExceptionMapper<T>`; resposta consistente
  (ex.: Problem Details).
- Validação com Hibernate Validator (`quarkus-hibernate-validator`): `@Valid` nos parâmetros de entrada.
- RESTEasy Reactive: métodos bloqueantes rodam em worker thread; use `@Blocking`/`@NonBlocking` ou
  `@RunOnVirtualThread` (Java 21+) conscientemente. **Nunca** bloqueie o event loop (I/O bloqueante
  em método que retorna `Uni` sem `@Blocking`).

### Hibernate ORM with Panache
- Siga **um** padrão por projeto: *Active Record* (`extends PanacheEntity`) **ou** *Repository*
  (`implements PanacheRepository<T>`). Não misture.
- `@Transactional` (`jakarta.transaction.Transactional`) na camada de serviço, não no recurso REST.
- Consultas paginadas (`page(Page.of(...))`) e projeções (`project(Record.class)`) para leituras.
- Evite N+1 com `JOIN FETCH`/entity graphs.

### Compatibilidade com GraalVM / Native Image
- Evite reflection dinâmica, `Class.forName`, proxies dinâmicos e carregamento de recursos em runtime.
- Classes acessadas por reflection (ex.: DTOs serializados fora do fluxo REST, bibliotecas de terceiros)
  devem ter `@RegisterForReflection` (ou configuração equivalente).
- Inicialização estática pesada (`static {}` com I/O) quebra o build nativo — mova para `@Startup`/`StartupEvent`.
- Prefira extensões Quarkus às bibliotecas "cruas" equivalentes (elas trazem a configuração nativa).

### Testes
- `@QuarkusTest` + REST Assured para testes de recurso; `@QuarkusIntegrationTest` contra o artefato
  empacotado (JVM ou nativo).
- Mocks com `@InjectMock` (`quarkus-junit5-mockito`); `@TestProfile` para configurações específicas.
- **Dev Services**: bancos/brokers sobem automaticamente via Testcontainers quando não há URL configurada
  para `%test`. Não configure URLs fixas em `%test` que desliguem Dev Services sem motivo.
- Testes unitários de serviços puros não precisam de `@QuarkusTest` (mais rápidos).

## 3. Antipadrões a corrigir (quando no escopo)

`@Autowired`/anotações Spring em projeto Quarkus · bloqueio do event loop · mistura Active Record/Repository ·
`@Transactional` no recurso REST · reflection sem `@RegisterForReflection` · injeção em campo `private` ·
entidades Panache expostas na API · inicialização estática com I/O · mistura de `javax.*` e `jakarta.*`.

## 4. Sensores (feedback)

Use os sensores de `stacks/java-core.md` §4 (`./mvnw clean verify` / `./gradlew check` é o mínimo;
`verify` também roda `@QuarkusIntegrationTest` via failsafe). Específicos do Quarkus:

| Sensor            | Maven                                   | Gradle                                   | Quando |
|-------------------|-----------------------------------------|------------------------------------------|--------|
| Build nativo + ITs| `./mvnw verify -Dnative`                | `./gradlew build -Dquarkus.native.enabled=true` | Se o projeto já entrega nativo (CI/perfil `native`) ou se a mudança tocar reflection/serialização |

- Build nativo exige GraalVM/Mandrel ou container builder (`-Dquarkus.native.container-build=true`).
  Se o ambiente não suportar, registre no PR que o sensor nativo não foi executado.
- Não use `quarkus:dev` como sensor (modo interativo).
