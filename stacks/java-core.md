# Guia de Stack — Java (núcleo)

Carregue este guia **sempre** que o repositório tiver `pom.xml`, `build.gradle` ou `build.gradle.kts`.
Ele contém as regras universais de Java moderno e os sensores de build. Em seguida, carregue o guia do
framework detectado (ver `AGENTS.md` §2): `java-spring.md`, `java-quarkus.md` ou `java-micronaut.md`.

## 1. Descoberta rápida

- Versão do Java: `<java.version>`/`maven.compiler.release` (Maven) ou `toolchain`/`sourceCompatibility` (Gradle).
- Framework: inspecione as dependências/plugins do arquivo de build (`spring-boot`, `quarkus`, `micronaut`).
  Projeto Java "puro" (biblioteca, CLI) → este guia basta.
- Use **sempre o wrapper** (`./mvnw`, `./gradlew`). Sem wrapper → use `mvn`/`gradle` e registre como dívida.
- Verifique plugins de qualidade já configurados (Spotless, Checkstyle, ArchUnit, JaCoCo, PMD, SpotBugs).
- Respeite a versão de Java do projeto: não use recursos de Java 21 em projeto Java 17, nem de Java 25 em
  projeto Java 21. Versões LTS: 17, 21 e 25 (a 25 saiu em setembro de 2025). Recursos em *preview* (exigem `--enable-preview`)
  não entram em código de produção, nem quando o JDK do projeto os oferece.
- Multi-módulo: identifique o módulo afetado e rode sensores com `-pl <modulo> -am` (Maven) ou
  `:<modulo>:check` (Gradle) durante a iteração; rode o build completo antes de entregar.

## 2. Padrões (feedforward)

### Linguagem (Java 17/21/25)
- `record` para DTOs, comandos, eventos e value objects imutáveis. Validação de invariantes no
  construtor compacto.
- `sealed` interfaces + `switch` com pattern matching para hierarquias fechadas (Java 21).
- `var` apenas quando o tipo é óbvio no lado direito.
- Text blocks para SQL/JSON multilinha.
- Java 25: *Flexible Constructor Bodies* (JEP 513) permite validar argumentos antes do `super(...)`/`this(...)`;
  use só em projeto Java 25+. *Compact Source Files* (JEP 512) serve a scripts e exemplos, não a código de aplicação.
  *Module Import Declarations* (JEP 511, `import module`) também é final no 25, mas siga o estilo de imports do projeto.

### Imutabilidade
- Campos `private final` por padrão; sem setters em objetos de domínio sem necessidade real.
- Coleções imutáveis (`List.of`, `Map.of`, `stream().toList()`); cópias defensivas
  (`List.copyOf`) ao receber/expor coleções mutáveis.
- Nada de estado estático mutável; utilitários `static` devem ser puros.

### `Optional`
- `Optional` só como **retorno** de métodos que podem não ter resultado.
- Nunca como campo, parâmetro, em coleções ou em DTOs serializados.
- Proibido `Optional.get()` sem checagem; prefira `orElseThrow(() -> new XNaoEncontradoException(id))`,
  `map`, `orElse`, `ifPresentOrElse`.

### Tratamento explícito de exceções
- Exceções de domínio específicas (ex.: `PedidoNaoEncontradoException`), preferencialmente unchecked.
- Nunca `catch (Exception e)`/`catch (Throwable t)` genérico que engula o erro; nunca `e.printStackTrace()`.
- Ao reempacotar, preserve a causa (`new XException("contexto", e)`).
- try-with-resources para todo `AutoCloseable`.
- A tradução de exceção → resposta HTTP fica no mecanismo do framework (ver guia do framework).

### Concorrência e Virtual Threads (Java 21+)
- Para I/O bloqueante de alta concorrência, prefira Virtual Threads
  (`Executors.newVirtualThreadPerTaskExecutor()` ou o suporte nativo do framework) a pools grandes de threads.
- Não use pool de Virtual Threads (crie uma por tarefa); não use `ThreadLocal` como cache pesado
  (Java 25: *Scoped Values*, JEP 506, para compartilhar dados imutáveis dentro de uma tarefa).
- *Pinning* em Java 21–23: `synchronized` que faz I/O prende a virtual thread à thread de plataforma → use
  `ReentrantLock` nesses trechos. Em Java 24+ (JEP 491, *Synchronize Virtual Threads without Pinning*) isso deixou
  de ocorrer com `synchronized`: não troque `synchronized` por `ReentrantLock` só por isso.
- Só habilite Virtual Threads se o projeto estiver em Java 21+ e a mudança estiver no escopo.

### Logging e estrutura
- SLF4J (ou a fachada adotada pelo projeto) com placeholders (`log.info("Pedido {} criado", id)`), sem concatenação.
- Organização por feature/domínio (`pedido/`, `cliente/`) é preferível a camadas globais.
- DTOs nas bordas: nunca exponha entidades de persistência na API; mapeie entidade ↔ record.

### Testes
- JUnit 5 ou 6 (o Spring Boot 4.x gerencia o JUnit 6) + AssertJ + Mockito, ou o que o projeto já usa. Não misture
  JUnit 4 com Jupiter no mesmo teste; testes JUnit 4 rodam pelo *vintage engine* até serem migrados.
- Testcontainers para integração com banco/mensageria reais quando disponível.
- Nome descritivo: `deveRetornar404QuandoPedidoNaoExiste()` ou `@DisplayName`.
- Testes de caracterização: chame o código legado com entradas reais e fixe a saída observada.

## 3. Antipadrões a corrigir (quando no escopo)

`catch (Exception)` silencioso · `Optional.get()` sem checagem · `Optional` como campo/parâmetro ·
`static` utilitários com estado · entidades expostas na API · coleções mutáveis expostas ·
SQL concatenado com input do usuário · `e.printStackTrace()`/`System.out` como logging.

## 4. Sensores (feedback) — executar nesta ordem

| # | Sensor           | Maven                                      | Gradle                                  |
|---|------------------|--------------------------------------------|-----------------------------------------|
| 1 | Formatação       | `./mvnw spotless:check`                     | `./gradlew spotlessCheck`               |
| 2 | Estilo           | `./mvnw checkstyle:check`                   | `./gradlew checkstyleMain checkstyleTest` |
| 3 | Build + testes   | `./mvnw clean verify`                       | `./gradlew check`                       |
| 4 | Arquitetura      | testes ArchUnit (rodam no passo 3)          | idem                                    |
| 5 | Cobertura        | `./mvnw jacoco:report` → `target/site/jacoco/` | `./gradlew jacocoTestReport` → `build/reports/jacoco/` |

- O `scripts/run-sensors.sh` executa esta tabela (só os sensores configurados) e gera a evidência para o PR.
  Se você mudar a tabela, atualize o plano no script.
- `./mvnw clean verify` / `./gradlew check` é o **sensor mínimo obrigatório**; os demais rodam se configurados.
- Os guias de framework podem acrescentar sensores (ex.: build nativo no Quarkus/Micronaut) — nunca removem estes.
- Formatação falhou? Rode `spotless:apply`/`spotlessApply` em **commit separado** (`style:`).
- Sensor ausente (ex.: sem Spotless/ArchUnit/JaCoCo): **não** adicione no mesmo PR sem pedido;
  registre como recomendação no PR ou no relatório de auditoria.
- Cobertura não pode cair em relação à baseline nas classes alteradas.
