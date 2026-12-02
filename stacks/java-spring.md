# Guia de Stack — Java / Spring Boot

Carregue este guia quando o repositório tiver `pom.xml`, `build.gradle` ou `build.gradle.kts`.

## 1. Descoberta rápida

- Versão do Java: `<java.version>`/`maven.compiler.release` (Maven) ou `toolchain`/`sourceCompatibility` (Gradle).
- Versão do Spring Boot: `spring-boot-starter-parent` ou plugin `org.springframework.boot`.
- Use **sempre o wrapper** (`./mvnw`, `./gradlew`). Sem wrapper → use `mvn`/`gradle` e registre como dívida.
- Verifique plugins de qualidade já configurados (Spotless, Checkstyle, ArchUnit, JaCoCo, PMD, SpotBugs).
- Respeite a versão de Java do projeto: não use recursos de Java 21 em projeto Java 17.

## 2. Padrões (feedforward)

### Linguagem (Java 17/21+)
- `record` para DTOs, comandos, eventos e value objects imutáveis.
- `sealed` interfaces + `switch` com pattern matching para hierarquias fechadas (Java 21).
- `var` apenas quando o tipo é óbvio no lado direito.
- `Optional` só como **retorno**; nunca como campo, parâmetro ou em coleções.
- Coleções imutáveis (`List.of`, `stream().toList()`).
- Text blocks para SQL/JSON multilinha.

### Spring Boot
- **Injeção via construtor** com campos `private final`. Proibido `@Autowired` em campo.
  Construtor único dispensa `@Autowired`.
- **Controllers finos**: apenas mapeamento HTTP, validação (`@Valid`) e delegação ao serviço.
  Nenhuma regra de negócio ou acesso a repositório no controller.
- **DTOs nas bordas**: nunca expor entidades JPA na API; mapeie entidade ↔ record.
- **Tratamento explícito de exceções**: exceções de domínio específicas + `@RestControllerAdvice`
  retornando `ProblemDetail` (RFC 9457). Nunca `catch (Exception e)` genérico que engula erro;
  nunca `e.printStackTrace()`.
- `@Transactional` na camada de serviço, não no controller; `readOnly = true` em consultas.
- Configuração tipada com `@ConfigurationProperties` (+ records) em vez de `@Value` espalhado.
- Logging com SLF4J e placeholders (`log.info("Pedido {} criado", id)`), sem concatenação.
- Organização por feature/domínio (`pedido/`, `cliente/`) é preferível a camadas globais.

### Testes
- JUnit 5 + AssertJ + Mockito.
- Slices: `@WebMvcTest` (controllers), `@DataJpaTest` (repositórios), `@SpringBootTest` com parcimônia.
- Testcontainers para integração com banco/mensageria reais quando disponível.
- Nome descritivo: `deveRetornar404QuandoPedidoNaoExiste()` ou `@DisplayName`.
- Testes de caracterização: chame o código legado com entradas reais e fixe a saída observada.

## 3. Antipadrões a corrigir (quando no escopo)

Field injection · entidades expostas na API · lógica em controller · `catch (Exception)` silencioso ·
`static` utilitários com estado · `Optional.get()` sem checagem · N+1 em JPA (`FetchType.EAGER` indiscriminado) ·
SQL concatenado com input do usuário.

## 4. Sensores (feedback) — executar nesta ordem

| # | Sensor           | Maven                                      | Gradle                                  |
|---|------------------|--------------------------------------------|-----------------------------------------|
| 1 | Formatação       | `./mvnw spotless:check`                     | `./gradlew spotlessCheck`               |
| 2 | Estilo           | `./mvnw checkstyle:check`                   | `./gradlew checkstyleMain checkstyleTest` |
| 3 | Build + testes   | `./mvnw clean verify`                       | `./gradlew check`                       |
| 4 | Arquitetura      | testes ArchUnit (rodam no passo 3)          | idem                                    |
| 5 | Cobertura        | `./mvnw jacoco:report` → `target/site/jacoco/` | `./gradlew jacocoTestReport` → `build/reports/jacoco/` |

- `./mvnw clean verify` / `./gradlew check` é o **sensor mínimo obrigatório**; os demais rodam se configurados.
- Formatação falhou? Rode `spotless:apply`/`spotlessApply` em **commit separado** (`style:`).
- Sensor ausente (ex.: sem Spotless/ArchUnit/JaCoCo): **não** adicione no mesmo PR sem pedido;
  registre como recomendação no PR ou no relatório de auditoria.
- Cobertura não pode cair em relação à baseline nas classes alteradas.
