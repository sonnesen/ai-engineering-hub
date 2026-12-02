# Workflow — Atualização Segura de Dependências e Frameworks

**Objetivo:** atualizar dependências mantendo build verde e **sem quebrar contratos** (APIs, eventos, schemas).

## Pré-requisitos

- [ ] Workspace: `scripts/prepare-workspace.sh <repo> build/upgrade-<alvo>`.
- [ ] Guia da stack lido.
- [ ] Escopo: quais dependências (ou "todas as patch/minor", ou "Spring Boot 2.7 → 3.x").

## Passo 1 — Baseline verde

1. Rode todos os sensores. Baseline vermelha → **pare e reporte**.
2. Registre o estado do contrato público para comparação posterior:
   - OpenAPI gerado (`/v3/api-docs`, arquivo `openapi.yaml`), tipos exportados (`.d.ts`), schemas de eventos, migrations.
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
4. **Framework/runtime** (Spring Boot, Java, Python, Node, TypeScript) — PR próprio, isolado.

Para cada major/framework, leia release notes e guia de migração e liste breaking changes relevantes
(APIs removidas, mudanças de default, `javax.*` → `jakarta.*`, versão mínima de runtime etc.).
Ferramentas de migração automática (OpenRewrite, `ruff --fix`, codemods) são bem-vindas, mas seu resultado
deve ser revisado e validado pelos sensores.

## Passo 3 — Atualização incremental

Para cada item/grupo do plano:

1. Altere a versão (e o lockfile, com o gerenciador oficial — nunca edite lockfile à mão).
2. Rode os sensores completos.
3. Verde → commit `build(deps): atualiza <dep> de X para Y`.
4. Vermelho → aplique as adaptações necessárias no código (commits `refactor:`/`fix:` separados e explicados).
   Mesmo sensor falhando 3 vezes → reverta a atualização daquele item, registre o bloqueio e siga para o próximo.

Regras:
- Não suba versão de runtime/plataforma "de carona" com outra atualização.
- Não use versões pré-release (`-RC`, `-beta`, `-SNAPSHOT`) salvo pedido explícito.
- Não remova pins/constraints existentes sem entender o motivo (procure no `git log -S`).

## Passo 4 — Validação de contrato

- Compare o contrato atual com o registrado no Passo 1 (diff do OpenAPI, tipos exportados, schemas).
- Diferenças não intencionais → corrigir. Intencionais → documentar como **BREAKING CHANGE** no PR.
- Verifique serialização (datas, nulls, enums) e configuração (propriedades renomeadas — ex.: `spring-boot-properties-migrator`).
- Execute a aplicação localmente, se viável, e cheque um smoke test (health check/endpoint principal).

## Passo 5 — Entrega

`gh pr create` com:
- Tabela `dependência | de | para | tipo (patch/minor/major)`.
- Breaking changes tratadas e links de changelog.
- Itens não atualizados e motivo (bloqueios).
- Evidência dos sensores e da validação de contrato.

## Rollback

Cada atualização é um commit isolado: reverter é `git revert <sha>`. Ao identificar regressão
pós-merge, prefira reverter o commit específico a acumular correções emergenciais.
