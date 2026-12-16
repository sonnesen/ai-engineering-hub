# Workflow — Atualização Segura de Dependências e Frameworks

**Objetivo:** atualizar dependências mantendo build verde e **sem quebrar contratos** (APIs, eventos, schemas).

## Pré-requisitos

- [ ] Workspace: `scripts/prepare-workspace.sh <repo> build/<N>-upgrade-<alvo> --issue <N>` (issue aberta em In progress: `docs/issue-flow.md`).
- [ ] Guia da stack lido (`stacks/<stack>.md`; em Java, `java-core.md` + o guia do framework).
- [ ] Escopo: quais dependências (ou "todas as patch/minor", ou um framework: "Spring Boot 2.7 → 3.x",
      "Spring Boot 3.x → 4.x", "Quarkus 2 → 3", "Micronaut 3 → 4").

## Passo 1 — Baseline verde

1. Rode todos os sensores: `scripts/run-sensors.sh workspace/<repo>-<branch>` (em monorepo, por módulo) e guarde a pasta de resultados que ele imprime: é a baseline. Baseline vermelha → **pare e reporte**.
2. Registre o estado do contrato público para comparação posterior:
   - OpenAPI gerado (arquivo `openapi.yaml` ou endpoint do framework: Spring/springdoc `/v3/api-docs`,
     Quarkus `/q/openapi`, Micronaut `META-INF/swagger/*.yml` gerado na compilação em `target/` ou `build/`),
     tipos exportados (`.d.ts`), schemas de eventos, migrations.
3. Inventário de dependências desatualizadas:
   - Maven: `./mvnw versions:display-dependency-updates versions:display-plugin-updates`
   - Gradle: `./gradlew dependencyUpdates` (se o plugin `ben-manes` existir) ou inspeção manual
   - Python: `uv pip list --outdated` / `poetry show --outdated` / `pip list --outdated`
   - Node: `npm outdated` / `pnpm outdated`

## Passo 2 — Planejamento

Classifique cada atualização e defina a ordem:

1. **Patch** (correções/segurança) — agrupáveis.
2. **Minor** — por grupo coeso (ex.: família `jackson-*`, `@types/*`).
3. **Major** — **uma por vez**, cada uma com leitura do changelog/guia de migração.
4. **Framework/runtime** (Spring Boot, Quarkus, Micronaut, Java, Python, Node, TypeScript) — PR próprio, isolado.

Para cada major/framework, leia release notes e guia de migração e liste breaking changes relevantes
(APIs removidas, mudanças de default, `javax.*` → `jakarta.*`, versão mínima de runtime etc.).
Ferramentas de migração automática são bem-vindas, mas seu resultado deve ser revisado e validado pelos sensores:
- Spring Boot: receitas OpenRewrite de migração do Spring Boot;
- Quarkus: `quarkus update` (`./mvnw quarkus:update` ou `./gradlew quarkusUpdate`), que aplica receitas OpenRewrite;
- Micronaut: receitas OpenRewrite de migração para o Micronaut 4;
- demais stacks: `ruff --fix`, codemods.

### Roteiro: Spring Boot 3.x → 4.x

Uma etapa por commit (ou PR), cada uma com os sensores verdes antes da seguinte. Não pule direto da 3.5.x para a
última 4.x: passe pela 4.0.x e depois por cada versão menor. Detalhes em
`stacks/java-spring.md` §3.

1. **Última 3.5.x primeiro**, removendo o uso de APIs depreciadas (o 4.0 as remove). Projeto em Boot < 3.5:
   suba para a 3.5.x num PR anterior.
2. **Pré-requisitos de plataforma**, se faltarem: Java 17+, Kotlin 2.2+, Gradle 8.14+; servidor Undertow trocado.
3. **Versão do Boot para a 4.0.x mais recente**, com `spring-boot-properties-migrator` (escopo `runtime`) para
   apontar propriedades renomeadas. Para o build voltar a compilar rápido, os starters `spring-boot-starter-classic`
   e `spring-boot-starter-test-classic` podem entrar como passo intermediário.
4. **Starters modulares**: troque os renomeados (`web` → `webmvc`, `aop` → `aspectj`, `oauth2-*` →
   `security-oauth2-*`...), acrescente os de teste por tecnologia e retire os `-classic`.
5. **Jackson 3**: imports `tools.jackson`, anotações e customizadores renomeados, propriedades
   `spring.jackson.json.*`. Verifique a serialização (datas, nulls, enums) contra o contrato do Passo 1.
6. **Testes**: `@MockBean`/`@SpyBean` → `@MockitoBean`/`@MockitoSpyBean` (pode ser feito ainda no 3.5.x, num
   commit anterior); `@AutoConfigureMockMvc`/`@AutoConfigureRestTestClient` onde o `@SpringBootTest` usa um
   cliente de teste.
7. **Versões menores seguintes (4.1, 4.2...)**, uma por vez: cada uma remove o que a anterior depreciou. Zere os
   avisos de depreciação antes de subir e leia a seção "Upgrading from Spring Boot 4.x" das notas da versão e o
   *Configuration Changelog* (ex.: no 4.2, RabbitMQ passa a exigir `spring-boot-starter-rabbitmq`).
8. **Limpeza**: retire o `spring-boot-properties-migrator`; JSpecify e recursos novos (versionamento de API,
   clientes `@HttpExchange`, troca de `RestTemplate` por `RestClient`) só com pedido.

## Passo 3 — Atualização incremental

Para cada item/grupo do plano:

1. Altere a versão (e o lockfile, com o gerenciador oficial — nunca edite lockfile à mão).
2. Rode os sensores completos: `scripts/run-sensors.sh workspace/<repo>-<branch> --baseline <pasta da baseline>`.
3. Verde → commit `build(deps): atualiza <dep> de X para Y`.
4. Vermelho → aplique as adaptações necessárias no código (commits `refactor:`/`fix:` separados e explicados).
   Mesmo sensor falhando 3 vezes (o `run-sensors.sh` marca 🛑 e sai com 4) → reverta a atualização daquele item,
   registre o bloqueio e reporte ao usuário: o hook pede a confirmação dele para rodar os sensores de novo e
   seguir para o próximo item.

Regras:
- Não suba versão de runtime/plataforma "de carona" com outra atualização.
- Não use versões pré-release (`-RC`, `-beta`, `-SNAPSHOT`) salvo pedido explícito.
- Não remova pins/constraints existentes sem entender o motivo (procure no `git log -S`).

## Passo 4 — Validação de contrato

- Compare o contrato atual com o registrado no Passo 1 (diff do OpenAPI, tipos exportados, schemas).
- Diferenças não intencionais → corrigir. Intencionais → documentar como **BREAKING CHANGE** no PR.
- Verifique serialização (datas, nulls, enums) e configuração (propriedades renomeadas ou removidas):
  - Spring Boot: `spring-boot-properties-migrator` (temporário; remova antes do merge);
  - Quarkus: propriedades ajustadas pelo `quarkus update` e avisos de configuração desconhecida no startup;
  - Micronaut 4: Micronaut Serialization no lugar de Jackson (`@Serdeable`), validação em módulo próprio
    (`micronaut-validation`) e annotation processors atualizados.
- Projeto que entrega build nativo (Quarkus, Micronaut, Spring AOT): rode o sensor nativo do guia da stack
  (o `run-sensors.sh` não roda builds nativos) — atualização de framework costuma quebrar reflection e
  serialização só no nativo.
- Execute a aplicação localmente, se viável, e cheque um smoke test (health check/endpoint principal).

## Passo 5 — Entrega

`gh pr create`. Corpo no formato de `templates/pr-body.md` (seção "Atualização de dependências"), com:
- Tabela `dependência | de | para | tipo (patch/minor/major)`.
- Breaking changes tratadas e links de changelog.
- Itens não atualizados e motivo (bloqueios).
- Evidência dos sensores (a tabela do `run-sensors.sh --baseline`) e da validação de contrato.

## Rollback

Cada atualização é um commit isolado: reverter é `git revert <sha>`. Ao identificar regressão
pós-merge, prefira reverter o commit específico a acumular correções emergenciais.
