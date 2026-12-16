# Workflow — Configuração de CI

**Objetivo:** criar um CI (GitHub Actions) que rode **os mesmos sensores** que o projeto já tem configurados, em
cada PR e em cada push na branch padrão. O CI automatiza o que já existe: não acrescenta sensores, deploy,
release nem publicação de artefatos.

## Pré-requisitos

- [ ] **Pedido explícito do usuário** para configurar o CI (AGENTS.md §4). O hook pede confirmação ao editar
      `.github/workflows/`: é esperado, e o pedido do usuário é o que autoriza.
- [ ] Workspace: `scripts/prepare-workspace.sh <repo> ci/<N>-<descricao-curta> --issue <N>` (issue aberta em In progress: `docs/issue-flow.md`).
- [ ] Guia da stack lido (`stacks/<stack>.md`; em Java, `java-core.md` + o guia do framework).
- [ ] Para escolher entre vários repositórios, `scripts/inventory.sh` lista em "Pontos de atenção" os ativos sem CI.

## Passo 1 — Baseline e plano

1. Rode os sensores: `scripts/run-sensors.sh workspace/<repo>-<branch>` (em monorepo, por módulo). Baseline
   vermelha → **pare e reporte**: CI vermelho desde o primeiro PR não é entrega.
2. Guarde o plano: `scripts/run-sensors.sh workspace/<repo>-<branch> --dry-run`. As linhas com comando são os
   passos do CI, **na mesma ordem**; as "não configurado" ficam de fora e vão para o PR como recomendação.
3. Verifique o que já existe:
   - outro CI (`.gitlab-ci.yml`, `Jenkinsfile`, `.circleci/`, `azure-pipelines.yml`, `.travis.yml`) → pare e
     pergunte se é para substituir, complementar ou desistir;
   - `.github/workflows/` com outros arquivos (deploy, release) → não os altere; crie um arquivo próprio (`ci.yml`);
   - Actions habilitadas no repositório: `gh api repos/<owner>/<repo>/actions/permissions --jq .enabled`.
4. Versões do runtime a partir do projeto, nunca "a mais nova":
   - Java: `maven.compiler.release`/`<java.version>`, `toolchain`/`JavaLanguageVersion.of(...)`, `.java-version`, `.sdkmanrc`;
   - Python: `.python-version`, `requires-python` do `pyproject.toml`;
   - Node: `.nvmrc`, `.node-version`, `engines.node` do `package.json`.
   Sem nenhuma referência → pergunte ao usuário.
5. Dependências externas nos testes (banco, fila, cache): Testcontainers funciona direto no runner `ubuntu-latest`
   (tem Docker). Testes que esperam um serviço já rodando exigem `services:` no job → confirme com o usuário
   antes, com a imagem e a versão usadas pelo projeto (`docker-compose.yml`, README).

## Passo 2 — O workflow

Um arquivo `.github/workflows/ci.yml`, um job por stack (em monorepo, um job por módulo, com
`defaults.run.working-directory`). Regras:

- **Actions fixadas por SHA completo**, com a versão em comentário (`uses: actions/checkout@<sha> # vX.Y.Z`).
  Resolva o SHA da última versão estável com o `gh`:
  ```bash
  tag=$(gh api repos/actions/checkout/releases/latest --jq .tag_name)
  gh api "repos/actions/checkout/commits/$tag" --jq .sha
  ```
- `permissions: contents: read` (o CI não escreve no repositório) e nenhum segredo.
- Gatilhos: `pull_request` e `push` na branch padrão do repositório (`main`, `master` ou `develop`).
- `concurrency` com `cancel-in-progress` (cancela execuções antigas da mesma branch) e `timeout-minutes` no job.
- Cache do gerenciador pelos próprios `setup-*` (sem `actions/cache` manual).
- Dependências instaladas pelo **lockfile** (`npm ci`, `uv sync --locked`, `poetry install --no-root` se o projeto
  não for pacote, `pnpm install --frozen-lockfile`); sem lockfile, registre como dívida no PR.
- Comandos dos passos = linhas do `--dry-run`, sem acrescentar flags que pulem ou relaxem verificações.

Esqueleto (troque `<sha>` pelos SHAs resolvidos e `<branch-padrão>` pela branch padrão):

```yaml
name: CI

on:
  pull_request:
  push:
    branches: [<branch-padrão>]

permissions:
  contents: read

concurrency:
  group: ci-${{ github.ref }}
  cancel-in-progress: true

jobs:
  sensores:
    runs-on: ubuntu-latest
    timeout-minutes: 30
    steps:
      - uses: actions/checkout@<sha> # vX.Y.Z
      # <setup da stack, abaixo>
      # <um passo por linha do run-sensors.sh --dry-run>
```

Setup e passos por stack (exemplos; use os comandos do plano do projeto):

```yaml
      # Java + Maven
      - uses: actions/setup-java@<sha> # vX.Y.Z
        with: { distribution: temurin, java-version: "21", cache: maven }
      - name: Build + testes
        run: ./mvnw -B clean verify

      # Java + Gradle
      - uses: actions/setup-java@<sha> # vX.Y.Z
        with: { distribution: temurin, java-version: "21" }
      - uses: gradle/actions/setup-gradle@<sha> # vX.Y.Z
      - name: Build + testes
        run: ./gradlew check

      # Python + uv
      - uses: astral-sh/setup-uv@<sha> # vX.Y.Z
        with: { enable-cache: true }
      - run: uv sync --locked
      - name: Lint
        run: uv run ruff check .
      - name: Testes + cobertura
        run: uv run pytest --cov --cov-report=term-missing

      # Python + pip (sem lockfile)
      - uses: actions/setup-python@<sha> # vX.Y.Z
        with: { python-version: "3.12", cache: pip }
      - run: pip install -r requirements.txt
      - name: Testes
        run: python manage.py test

      # Node + npm (pnpm: pnpm/action-setup antes do setup-node e cache: pnpm)
      - uses: actions/setup-node@<sha> # vX.Y.Z
        with: { node-version-file: .nvmrc, cache: npm }
      - run: npm ci
      - name: Tipos
        run: npm run typecheck
      - name: Testes
        run: npm test
```

Projeto Gradle sem `gradlew` ou Maven sem `mvnw`: use `gradle`/`mvn` do runner e registre a falta do wrapper
como dívida no PR (não gere o wrapper no mesmo PR sem pedido).

## Passo 3 — Validação

1. Valide a sintaxe e os inputs das actions com o [actionlint](https://github.com/rhysd/actionlint):
   `actionlint .github/workflows/ci.yml` ou, sem instalar, `uvx --from actionlint-py actionlint .github/workflows/ci.yml`.
2. Commit `ci: adiciona workflow com os sensores do projeto` e `git push -u origin <branch>`.
3. Abra o PR (Passo 4): o próprio PR dispara o CI. Acompanhe com `gh pr checks <número> --watch`.
4. Vermelho no CI e verde local → diferença de ambiente (versão do runtime, variável, serviço, fuso, locale).
   Corrija **o workflow**, nunca o teste nem o sensor. Mesmo passo falhando 3 vezes → pare, reporte o log
   (`gh run view <id> --log-failed`) e as hipóteses.
5. Compare os resultados do CI com a baseline do `run-sensors.sh`: mesmos testes, mesmas contagens.

## Passo 4 — Entrega

O CI verde no próprio PR é a evidência principal. Corpo no formato de `templates/pr-body.md` (seção
"Configuração de CI"), com:
- Plano do `run-sensors.sh --dry-run` × passos do workflow (o que entrou e o que ficou de fora).
- Versões de runtime escolhidas e de onde vieram.
- Actions usadas, com versão e SHA.
- Link da execução do CI no PR e a tabela do `run-sensors.sh` (baseline local).
- Recomendações fora do escopo: sensores não configurados, Dependabot para as actions, proteção de branch exigindo o CI.

Comandos: `gh pr create --base <branch-padrão> --title "ci: adiciona workflow com os sensores do projeto" --body-file -`.

## Critérios de parada

- Baseline vermelha → pare e reporte.
- Já existe outro CI → pergunte antes de qualquer mudança.
- Testes exigem serviço externo ou segredo → confirme com o usuário (segredo: nunca no YAML; o usuário cadastra).
- Mesmo passo do CI falhando 3 vezes → pare, reporte log e hipóteses.
- Actions desabilitadas no repositório ou na organização → reporte; não tente contornar.
