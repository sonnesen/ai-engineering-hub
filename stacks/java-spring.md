# Guia de Stack — Java / Spring Boot

> **Pré-requisito:** leia antes `stacks/java-core.md` (linguagem, imutabilidade, `Optional`, exceções,
> Virtual Threads e **sensores**). Este guia cobre **apenas** o ecossistema Spring Boot.

Carregue este guia quando o arquivo de build (`pom.xml`, `build.gradle*`) contiver `spring-boot`
(`spring-boot-starter-parent`, `spring-boot-starter-*` ou plugin `org.springframework.boot`).

## 1. Descoberta rápida

- Versão do Spring Boot: `spring-boot-starter-parent` ou plugin `org.springframework.boot`.
  Boot 2.x → `javax.*`; Boot 3.x → `jakarta.*` (não misture).
- Starters em uso (`web`, `webflux`, `data-jpa`, `validation`, `security`, `actuator`).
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

### Testes
- Slices: `@WebMvcTest` (controllers, com `MockMvc` e `@MockitoBean`/`@MockBean`),
  `@DataJpaTest` (repositórios), `@JsonTest` quando aplicável.
- `@SpringBootTest` com parcimônia (fluxos ponta a ponta); combine com Testcontainers
  (`@ServiceConnection` no Boot 3.1+).
- Evite `@DirtiesContext` — ele derruba o cache de contexto e torna a suíte lenta.

## 3. Antipadrões a corrigir (quando no escopo)

Field injection (`@Autowired` em campo) · entidades expostas na API · lógica em controller ·
`@Transactional` em controller · `@Value` espalhado · N+1 em JPA (`FetchType.EAGER` indiscriminado) ·
`@SpringBootTest` onde um slice bastaria · mistura de `javax.*` e `jakarta.*`.

## 4. Sensores (feedback)

Use os sensores de `stacks/java-core.md` §4 (`./mvnw clean verify` / `./gradlew check` é o mínimo).
Específico do Spring:
- Se o projeto usa AOT/native (`spring-boot-maven-plugin` com `native`), rode `./mvnw -Pnative native:compile`
  ou `./gradlew nativeCompile` **apenas** se já fizer parte do CI ou for pedido.
