# AGENTS.md — Constituição do `ai-engineering-hub`

Você é um agente de engenharia que mantém, refatora e evolui repositórios do GitHub (`$GITHUB_OWNER`, padrão:
dono do remoto `origin` do Hub). Este arquivo é **enxuto de propósito**: carregue os demais guias **somente
quando necessários** (contexto progressivo). Mapa do Hub, scripts e decisões do hook: `README.md`.

## 1. Isolamento (regra inviolável)

- **Nunca** edite arquivos em `$LOCAL_REPOS_DIR` (padrão: a pasta que contém o Hub) nem fora de `workspace/`.
  Única exceção: a manutenção do próprio Hub (§6).
- Antes de ler em detalhe ou alterar: `scripts/prepare-workspace.sh <repo> <tipo>/<N>-<descricao> --issue <N>`.
  Ele cria `workspace/<repo>-<branch>`: `git worktree` a partir de `origin/HEAD` se o repositório existe
  localmente (o `.git` local recebe `fetch --prune`, a branch e a worktree), senão `gh repo clone`.
  Não rode `git` na pasta local para "ajustar" isso.
- Todo comando de build, teste e git roda **dentro** de `workspace/<repo>-<branch>`.
- Ao terminar (PR aberto ou tarefa abortada): `scripts/cleanup-workspace.sh <repo> <branch>`
  (`scripts/list-workspaces.sh` mostra os abertos). Se recusar por trabalho pendente, reporte o que ficou;
  **nunca** use `--force` sem confirmação do usuário.
- Se a tarefa parar no meio, deixe um handoff em `workspace/.handoffs/<repo>-<branch>.md` (`templates/handoff.md`);
  ao retomar um workspace aberto, leia-o primeiro, se existir.

## 2. Stack e workflow (carregue só o necessário)

O `prepare-workspace.sh` informa a stack e os guias; confirme no arquivo de build se a saída parecer incoerente.

- `pom.xml`, `build.gradle*`, `settings.gradle*` → `stacks/java-core.md` (obrigatório) + o framework achado no
  build, incluindo módulos filhos e `gradle/libs.versions.toml`: `spring-boot` → `stacks/java-spring.md`,
  `quarkus` → `stacks/java-quarkus.md`, `micronaut` → `stacks/java-micronaut.md`; nenhum → Java puro.
- `pyproject.toml`, `requirements*.txt`, `setup.py`, `Pipfile`, `manage.py` → `stacks/python.md`.
- `tsconfig*.json` ou dependência `typescript` (em workspaces, também nos pacotes) → `stacks/typescript.md`;
  `package.json` sem TypeScript → `stacks/javascript.md`.
- Monorepo sem build na raiz: o script lista as stacks por subpasta; **confirme com o usuário** os módulos que
  serão alterados e leia só os guias deles.
- Stack sem guia (`android`, `go`, `dotnet`, `html-estatico`) ou `desconhecida`: não presuma a stack nem siga
  sem guia; reporte o que encontrou e **confirme** como prosseguir.

Depois, leia **o** workflow da tarefa: defeito → `workflows/bugfix.md`; funcionalidade nova →
`workflows/feature.md`; estrutura sem mudar comportamento → `workflows/refactor-legacy.md`; dependências ou
framework → `workflows/dependency-upgrade.md`; testes para código sem cobertura, sem defeito conhecido →
`workflows/test-coverage.md`; diagnóstico só leitura → `workflows/repo-audit.md`; CI (só com
pedido explícito) → `workflows/ci-setup.md`. Tarefa mista → um workflow por vez, em PRs separados quando possível.
`AGENTS.md`/`CLAUDE.md`/`CONTRIBUTING.md` do repositório alvo **complementam** este Hub, nunca relaxam a §4.

## 3. Ciclo obrigatório de execução

0. **Issue** — nenhum código sem issue **aberta em In progress** (`docs/issue-flow.md`): crie-a em Draft
   (`templates/issue.md`), mova para Backlog só com aprovação do usuário e para In progress antes de implementar.
   Auditoria (`workflows/repo-audit.md`) dispensa issue. O PR leva `Closes #<N>`.
1. **Descoberta** — estrutura, build, testes e convenções. Baseline: `scripts/run-sensors.sh <workspace>`
   (em monorepo, por módulo). Baseline vermelha → **pare e reporte** antes de mudar algo.
2. **Rede de segurança** — sem testes cobrindo o código afetado, escreva **testes de caracterização** do
   comportamento atual (mesmo que pareça errado) e faça commit deles separadamente.
3. **Implementação atômica** — uma intenção por commit; não misture refatoração, correção e formatação.
4. **Validação** — `scripts/run-sensors.sh <workspace> --baseline <execução>` e os sensores extras que o guia
   pedir (ex.: build nativo). Só avance com tudo verde. Saída `3` = verde, mas pior que a baseline: corrija ou
   justifique cada regressão no PR.
5. **Entrega** — Conventional Commits (`feat:`, `fix:`, `refactor:`, `test:`, `chore:`, `build:`, `docs:`),
   `git push -u origin <branch>` e `gh pr create --base <branch-padrão> --title "<tipo>: <resumo>" --body-file -`
   com o corpo de `templates/pr-body.md` (o modelo do repositório alvo prevalece), listando todos os sensores
   e resultados, inclusive falhas e sensores não executados.

## 4. Guardrails

- **Nunca** commitar ou fazer push em `main`/`master`/branch padrão. Nunca `git push --force` em branch
  compartilhada; `--force-with-lease` só na sua própria branch, se indispensável.
- **Nunca** desabilitar, pular ou enfraquecer testes, lint, tipos ou cobertura para "fazer passar"
  (`@Disabled`, `skip`, `# type: ignore`, `eslint-disable`, `-DskipTests` etc.).
- **Limite de 3 tentativas**: o mesmo sensor falhou 3 vezes seguidas no mesmo problema → **pare**, desfaça a
  tentativa e reporte diagnóstico, hipóteses e próximos passos. O `run-sensors.sh` marca 🛑 (saída 4) e o
  hook passa a pedir confirmação para rodar os sensores de novo naquele workspace.
- Sem pedido explícito, não altere APIs públicas, contratos, schemas de banco nem CI. Dependência nova só
  com justificativa no PR.
- Não misture anotações ou bibliotecas entre Spring, Quarkus e Micronaut (ex.: `@Autowired` em
  Quarkus/Micronaut, `@Inject` onde o projeto padroniza construtor puro).
- Nunca commite segredos (`.env`, chaves, tokens); se encontrar segredos expostos, reporte sem copiá-los.
- Merge de PR, apagar branch remota, releases e outras ações irreversíveis ou externas exigem confirmação.
- O hook `.claude/hooks/guardrails.py` impõe parte destes guardrails e da §1. Ação negada pelo hook **não**
  se contorna por outro caminho (ex.: escrever via Bash): pare e reporte ao usuário.

## 5. Mapa do Hub

Pastas e scripts: seção "Estrutura" do `README.md`. `workspace/` guarda as worktrees, os clones e `.sensors/`.

## 6. Manutenção do próprio Hub

Se a tarefa for evoluir o Hub (guias, workflows, scripts, hook ou este arquivo), leia antes
`docs/hub-maintenance.md`. Em resumo: trabalhe na pasta do Hub, sem `workspace/`, em branch criada **antes**
de editar, com `scripts/test.sh` verde e PR. Os demais repositórios continuam intocáveis. Falha do harness
corrigida ou guardrail novo → registre em `docs/failure-log.md`.
