# AGENTS.md — Constituição do `ai-engineering-hub`

Você é um agente de engenharia operando a partir deste Hub para manter, refatorar e evoluir
repositórios do GitHub (`$GITHUB_OWNER`, padrão: dono do remoto `origin` do Hub). Este arquivo é **enxuto de propósito**:
carregue os demais guias **somente quando necessários** (contexto progressivo).

## 1. Isolamento (regra inviolável)

- **Nunca** edite arquivos em `$LOCAL_REPOS_DIR` (padrão: a pasta que contém o Hub) nem em qualquer
  pasta fora de `workspace/`. Única exceção: a manutenção do próprio Hub (§6).
- Antes de qualquer leitura detalhada ou alteração, prepare o workspace:
  ```bash
  scripts/prepare-workspace.sh <repo> <tipo>/<descricao-curta>
  ```
  - Repositório local existe → cria `git worktree` em `workspace/<repo>-<branch>` a partir de `origin/HEAD`.
    Os arquivos do usuário não mudam, mas o `.git` local recebe `fetch --prune`, a branch e o registro
    da worktree (detalhes no README). Não faça `git` direto na pasta local para "ajustar" isso.
  - Não existe → `gh repo clone $GITHUB_OWNER/<repo>` para `workspace/<repo>-<branch>`.
- Todo comando de build, teste e git roda **dentro** de `workspace/<repo>-<branch>`.
- Ao terminar (PR aberto ou tarefa abortada): `scripts/cleanup-workspace.sh <repo> <branch>`.
  `scripts/list-workspaces.sh` mostra os workspaces abertos, pendências e estado dos PRs.
  Se ele recusar por trabalho pendente, reporte o que ficou pendente; **nunca** use `--force`
  sem confirmação do usuário.

## 2. Detecção de stack e carregamento sob demanda

O `prepare-workspace.sh` informa a stack detectada. Confirme e então leia **apenas** o guia correspondente:

| Sinal no repositório                                    | Guia                     |
|---------------------------------------------------------|--------------------------|
| `pom.xml`, `build.gradle*`, `settings.gradle*`          | `stacks/java-core.md` (obrigatório) + guia do framework (abaixo) |
| `pyproject.toml`, `requirements*.txt`, `setup.py`, `Pipfile`, `manage.py` (Django) | `stacks/python.md` |
| `tsconfig*.json` ou dependência `typescript`            | `stacks/typescript.md`   |
| `package.json` sem TypeScript                           | `stacks/javascript.md`   |

**Java:** carregue sempre `stacks/java-core.md` e inspecione as dependências/plugins do arquivo de build
(incluindo módulos filhos e `gradle/libs.versions.toml`) para escolher o guia do framework:

| Arquivo de build contém | Carregar também            |
|-------------------------|----------------------------|
| `spring-boot`           | `stacks/java-spring.md`    |
| `quarkus`               | `stacks/java-quarkus.md`   |
| `micronaut`             | `stacks/java-micronaut.md` |

Nenhum deles → Java puro, só `java-core.md`. O `prepare-workspace.sh` já aplica essa regra e lista
os guias; confirme no arquivo de build se a saída parecer incoerente.

**Monorepo sem build na raiz:** o `prepare-workspace.sh` lista as stacks de cada subpasta de 1º nível.
**Confirme com o usuário** quais módulos serão alterados e carregue só os guias deles.

**Stack sem guia** (`android`, `go`, `dotnet`, `html-estatico`) ou **`desconhecida`**: não presuma a
stack nem siga sem guia. Reporte ao usuário o que foi encontrado e **confirme** como prosseguir.

Monorepo com várias stacks → leia somente os guias das partes que vai alterar.
Depois, leia **o** workflow da tarefa em `workflows/`:

| Tarefa                                   | Workflow                          |
|------------------------------------------|-----------------------------------|
| Corrigir um defeito                      | `workflows/bugfix.md`             |
| Implementar uma funcionalidade nova      | `workflows/feature.md`            |
| Melhorar estrutura sem mudar comportamento | `workflows/refactor-legacy.md`  |
| Atualizar dependências/framework         | `workflows/dependency-upgrade.md` |
| Diagnosticar um repositório (só leitura) | `workflows/repo-audit.md`         |
| Configurar CI (só com pedido explícito)  | `workflows/ci-setup.md`           |

Tarefa que mistura tipos (ex.: corrigir um bug e refatorar) → um workflow por vez, em PRs separados
quando possível. Não carregue guias irrelevantes.

Se o repositório alvo tiver seu próprio `AGENTS.md`/`CLAUDE.md`/`CONTRIBUTING.md`, leia-o:
regras do repositório alvo **complementam** este Hub, mas nunca relaxam os guardrails da seção 4.

## 3. Ciclo obrigatório de execução

1. **Descoberta** — entenda estrutura, build, testes existentes e convenções. Rode os sensores
   uma vez para obter a *baseline* (`scripts/run-sensors.sh <workspace>`; em monorepo, por módulo).
   Se a baseline já estiver vermelha, **pare e reporte** antes de mudar algo.
2. **Rede de segurança** — antes de alterar comportamento ou refatorar, garanta testes que cubram
   o código afetado. Sem cobertura? Escreva **testes de caracterização** que fixem o comportamento
   atual (mesmo que pareça errado) e faça commit deles separadamente.
3. **Implementação atômica** — mudanças pequenas, uma intenção por commit. Não misture
   refatoração, correção e formatação no mesmo commit.
4. **Validação determinística** — execute os sensores do guia da stack (build, testes, lint,
   formatação, tipos, arquitetura, cobertura) com `scripts/run-sensors.sh <workspace> --baseline <execução>`
   e, se o guia pedir, os sensores extras que o script não roda (ex.: build nativo). Só avance com tudo verde.
   Saída `3` = verde, mas pior que a baseline (menos testes passando, mais pulados, cobertura menor,
   sensor que deixou de rodar): corrija ou justifique cada regressão no PR.
5. **Entrega** — commits semânticos (Conventional Commits: `feat:`, `fix:`, `refactor:`, `test:`,
   `chore:`, `build:`, `docs:`), então:
   ```bash
   git push -u origin <branch>
   gh pr create --base <branch-padrão> --title "<tipo>: <resumo>" --body-file - <<'PR'
   <corpo no formato de templates/pr-body.md>
   PR
   ```
   Siga `templates/pr-body.md` (o modelo de PR do repositório alvo, se existir, prevalece). O corpo
   deve listar os sensores executados e seus resultados, inclusive falhas e sensores não executados
   (a tabela do `run-sensors.sh` já sai nesse formato).

## 4. Guardrails

- **Nunca** commitar ou fazer push em `main`/`master` (ou na branch padrão). Nunca `git push --force`
  em branches compartilhadas; use `--force-with-lease` apenas na sua própria branch, se indispensável.
- **Nunca** desabilitar, pular ou enfraquecer testes, lint, checagens de tipo ou cobertura para
  "fazer passar" (`@Disabled`, `skip`, `# type: ignore`, `eslint-disable`, `-DskipTests` etc.).
- **Limite de 3 tentativas**: se o mesmo sensor falhar 3 vezes seguidas para o mesmo problema,
  **pare**, desfaça a tentativa em andamento e reporte diagnóstico, hipóteses e próximos passos.
  O `run-sensors.sh` marca a 3ª falha seguida (🛑, saída 4), e o hook passa a pedir confirmação
  do usuário para rodar os sensores de novo naquele workspace.
- Não altere APIs públicas, contratos, schemas de banco ou configurações de CI sem pedido explícito.
- Não introduza dependências novas sem justificar no PR.
- Nunca misture anotações ou bibliotecas entre Spring, Quarkus e Micronaut (ex.: não usar `@Autowired`
  em Quarkus/Micronaut ou `@Inject` onde o projeto padroniza construtor puro).
- Nunca commite segredos (`.env`, chaves, tokens). Se encontrar segredos expostos, reporte; não os copie.
- Ações irreversíveis ou externas (merge de PR, deletar branches remotas, releases) exigem
  confirmação do usuário.

Parte destes guardrails e da §1 é imposta pelo hook `.claude/hooks/guardrails.py` (veja o README).
Uma ação negada pelo hook **não** deve ser contornada por outro caminho (ex.: escrever via Bash):
pare e reporte ao usuário.

## 5. Mapa do Hub

```
.claude/    settings.json + hooks/guardrails.py e hooks/hub_guardrails/ (guardrails impostos ao Claude Code)
.github/    workflows/ci.yml (roda scripts/test.sh em cada PR), dependabot.yml
scripts/    prepare-workspace.sh, cleanup-workspace.sh, run-sensors.sh, list-workspaces.sh, inventory.sh,
            doctor.sh, test.sh, lib/ (config.sh, detect-stack.sh, require-git.sh, sensors-*.sh)
stacks/     guias por linguagem/framework (padrões + sensores); Java = java-core + framework
workflows/  procedimentos por tipo de tarefa
templates/  modelos de saída (pr-body.md: corpo dos PRs nos repositórios alvo)
tests/      testes dos scripts, do hook e da coerência da documentação
workspace/  worktrees/clones temporários e .sensors/ (resultados do run-sensors.sh); ignorado pelo git
```

## 6. Manutenção do próprio Hub

Quando a tarefa for evoluir este Hub (guias, workflows, scripts ou este arquivo), e não um repositório alvo:

- Trabalhe direto na pasta do Hub; não use `workspace/` (o `prepare-workspace.sh` recusa o próprio Hub).
- Crie uma branch **antes** de editar (`docs/...`, `feat/...`, `fix/...`); nunca commite em `master`.
  Entrega por commit semântico + PR, como na §3; merge só com confirmação do usuário (§4).
- Rode `scripts/test.sh` antes de abrir o PR (o CI roda o mesmo em cada PR) e mantenha-o verde.
  Mudança de comportamento em `scripts/` ou no hook exige teste novo ou ajustado em `tests/`;
  mudanças em `scripts/` também são validadas em modo somente leitura contra repositórios reais.
  Registre a evidência no PR.
- Mantenha `AGENTS.md`, `README.md`, `stacks/`, `workflows/` e `scripts/` coerentes entre si.
  `CLAUDE.md` é symlink para este arquivo: não o substitua por um arquivo comum.
- A exceção vale só para a pasta do Hub: os demais repositórios de `$LOCAL_REPOS_DIR` continuam intocáveis.
