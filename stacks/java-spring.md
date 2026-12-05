# Guia de Stack — Java / Spring Boot

> **Pré-requisito:** leia antes `stacks/java-core.md` (linguagem, imutabilidade, `Optional`, exceções,
> Virtual Threads e **sensores**). Este guia cobre **apenas** o ecossistema Spring Boot.

Carregue este guia quando o arquivo de build (`pom.xml`, `build.gradle*`) contiver `spring-boot`
(`spring-boot-starter-parent`, `spring-boot-starter-*` ou plugin `org.springframework.boot`).

## 1. Descoberta rápida

- Versão do Spring Boot: `spring-boot-starter-parent` ou plugin `org.springframework.boot`.
  Boot 2.x → `javax.*`; Boot 3.x e 4.x → `jakarta.*` (não misture). Boot 4.x (Spring Framework 7, Jakarta EE 11,
  Jackson 3, Java 17+) muda starters, Jackson e testes: veja a seção 3 antes de mexer num projeto 4.x ou migrar.
- Starters em uso (`web` no 3.x, `webmvc` no 4.x, `webflux`, `data-jpa`, `validation`, `security`, `actuator`).
  MVC (servlet) e WebFlux (reativo) têm modelos diferentes — siga o que o projeto usa.
- Configuração: `application.yml`/`application.properties` e perfis (`application-<perfil>.yml`).

## 2. Padrões (feedforward)

### Injeção de dependência
- **Injeção via construtor** com campos `private final`. Proibido `@Autowired` em campo ou setter.
  Construtor único dispensa `@Autowired`.
- Estereótipos adequados: `@RestController`, `@Service`, `@Repository`, `@Component`, `@Configuration`.

### Camada web (`@RestController`)
- **Controllers finos**: apenas mapeamento HTTP (`@GetMapping`, `@PostMapping`...), validação e delegação
  ao serviço. Nenhuma regra de negócio ou acesso a repositório no controller.
- Requests/responses como `record`; nunca exponha entidades JPA.
- Erros centralizados em `@RestControllerAdvice` retornando `ProblemDetail` (RFC 9457).
- `ResponseEntity` apenas quando precisar controlar status/headers; caso contrário retorne o DTO.

### Bean Validation
- `@Valid` nos parâmetros `@RequestBody`; `@Validated` na classe para validar `@PathVariable`/`@RequestParam`.
- Restrições (`@NotBlank`, `@Positive`, `@Email`...) nos records de entrada, não nas entidades de domínio
  como única linha de defesa.

### Spring Data
- Interfaces `JpaRepository`/`CrudRepository`; consultas derivadas simples, `@Query` para o resto.
- Projeções (records/interfaces) para leituras; evite carregar entidades inteiras sem necessidade.
- Evite N+1: `@EntityGraph`/`JOIN FETCH`; nada de `FetchType.EAGER` indiscriminado.
- `@Transactional` na camada de serviço, não no controller; `readOnly = true` em consultas.

### Configuração e runtime
- Configuração tipada com `@ConfigurationProperties` (+ records) em vez de `@Value` espalhado.
- Virtual Threads (Boot 3.2+ e Java 21+): `spring.threads.virtual.enabled=true`, somente se no escopo.
- Jackson no Boot 4.x: o mapper autoconfigurado é um `JsonMapper` (Jackson 3). Para
  customizar, use `JsonMapperBuilderCustomizer` ou defina um bean `JsonMapper`, não um `ObjectMapper`.

### Testes
- Slices: `@WebMvcTest` (controllers, com `MockMvc`), `@DataJpaTest` (repositórios), `@JsonTest` quando aplicável.
- Mocks de beans: `@MockitoBean`/`@MockitoSpyBean` (Spring Framework 6.2+, pacote
  `org.springframework.test.context.bean.override.mockito`). `@MockBean`/`@SpyBean` do Boot foram depreciados no
  3.4 para remoção no 4.0: não os use em código novo, e numa migração troque-os antes de subir para o 4.x.
- `@SpringBootTest` com parcimônia (fluxos ponta a ponta); combine com Testcontainers
  (`@ServiceConnection` no Boot 3.1+). No Boot 4.x, declare o cliente de teste que o teste usa:
  `@AutoConfigureMockMvc`, `@AutoConfigureRestTestClient` ou `@AutoConfigureWebTestClient`.
- Evite `@DirtiesContext` — ele derruba o cache de contexto e torna a suíte lenta.

## 3. Spring Boot 4.x

Fonte: guia de migração e notas de versão do Spring Boot 4.0, 4.1 e 4.2 (wiki do `spring-projects/spring-boot`),
a documentação de referência e o javadoc. Num projeto 4.x, siga isto; numa migração 3.x → 4.x, siga também
`workflows/dependency-upgrade.md`.

- **Plataforma:** Java 17+ (prefira a LTS mais recente que o projeto já usa), Spring Framework 7, Jakarta EE 11
  (Servlet 6.1), Hibernate ORM 7, Jackson 3, Kotlin 2.2+, Gradle 8.14+ ou 9. **Undertow foi removido**: projeto
  que o usa precisa trocar de servidor (Tomcat ou Jetty) antes de migrar.
- **Starters modulares.** `spring-boot-starter-web` → `spring-boot-starter-webmvc`; `-web-services` →
  `-webservices`; `-oauth2-client`/`-oauth2-resource-server`/`-oauth2-authorization-server` →
  `spring-boot-starter-security-oauth2-*`; `-aop` → `spring-boot-starter-aspectj`. Flyway e Liquibase precisam do
  starter próprio (`spring-boot-starter-flyway`/`-liquibase`); Spring Batch com metadados em banco,
  `spring-boot-starter-batch-jdbc`.
- **Testes modulares.** Declare o starter de teste de cada tecnologia usada (`spring-boot-starter-<tecnologia>-test`);
  as anotações de slice ficam nos módulos `spring-boot-<tecnologia>-test` (ex.: `@WebMvcTest` em
  `spring-boot-webmvc-test`). `@WithMockUser` exige `spring-boot-starter-security-test`. Os starters `spring-boot-starter-classic` e
  `spring-boot-starter-test-classic` trazem o classpath antigo como passo intermediário de migração, não como
  destino.
- **Jackson 3.** Grupo `com.fasterxml.jackson` → `tools.jackson` (exceto `jackson-annotations`, que mantém
  `com.fasterxml.jackson.annotation`). `@JsonComponent` → `@JacksonComponent`, `@JsonMixin` → `@JacksonMixin`,
  `Jackson2ObjectMapperBuilderCustomizer` → `JsonMapperBuilderCustomizer`; propriedades `spring.jackson.read.*`/
  `write.*` → `spring.jackson.json.read.*`/`json.write.*`. O suporte a Jackson 2 existe só em forma depreciada:
  não o use em código novo e não misture as duas versões no mesmo fluxo de serialização.
- **Null safety com JSpecify.** As APIs do Spring usam anotações JSpecify; build com verificador de nulos ou
  Kotlin pode passar a falhar. Migre `org.springframework.lang.Nullable`/`NonNull` para as do JSpecify.
- **Removidos e renomeados:** APIs depreciadas do 3.x foram removidas; Spring Retry saiu do gerenciamento de
  dependências (declare a versão); `management.tracing.enabled` → `management.tracing.export.enabled`;
  `spring.dao.exceptiontranslation.enabled` → `spring.persistence.exceptiontranslation.enabled`.
- **Clientes HTTP.** No 4.2, `RestTemplate` e `TestRestTemplate` foram depreciados em favor de `RestClient` e
  `RestTestClient`: código novo usa os novos; trocar os existentes é refatoração à parte, não carona.
- **Depois do 4.0.** Cada versão menor remove o que foi depreciado antes dela (o 4.1 e o 4.2 removeram APIs e
  propriedades depreciadas no 4.0). Mudanças com impacto comum: no 4.2, `spring-boot-starter-amqp` passou a ser AMQP
  1.0 genérico (RabbitMQ usa `spring-boot-starter-rabbitmq`), `server.forward-headers-strategy` foi depreciada em
  favor de `server.request.header.forwarded.strategy` e propriedades do Tomcat foram para `server.tomcat.servlet.*`;
  no 4.1, `-DskipTests` deixou de pular o processamento AOT dos testes no plugin Maven (só `maven.test.skip` pula).
  Antes de subir de versão menor, leia as notas dela ("Upgrading from Spring Boot 4.x") e o *Configuration
  Changelog* da wiki.
- **Recursos novos (só com pedido):** versionamento de API (`spring.mvc.apiversion.*`/`spring.webflux.apiversion.*`)
  e clientes HTTP declarativos (interfaces `@HttpExchange` com autoconfiguração). Não os introduza de carona
  numa migração.

## 4. Antipadrões a corrigir (quando no escopo)

Field injection (`@Autowired` em campo) · entidades expostas na API · lógica em controller ·
`@Transactional` em controller · `@Value` espalhado · N+1 em JPA (`FetchType.EAGER` indiscriminado) ·
`@SpringBootTest` onde um slice bastaria · mistura de `javax.*` e `jakarta.*` · no Boot 4.x: Jackson 2
(`com.fasterxml.jackson.databind`) em código novo, `@MockBean`/`@SpyBean`, starters `-classic` deixados
depois da migração, `RestTemplate`/`TestRestTemplate` em código novo (4.2+).

## 5. Sensores (feedback)

Use os sensores de `stacks/java-core.md` §4 (`./mvnw clean verify` / `./gradlew check` é o mínimo).
Específico do Spring:
- Se o projeto usa AOT/native (`spring-boot-maven-plugin` com `native`), rode `./mvnw -Pnative native:compile`
  ou `./gradlew nativeCompile` **apenas** se já fizer parte do CI ou for pedido.
