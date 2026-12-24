# ai-engineering-hub

Torre de controle centralizada para **manter, refatorar e evoluir** repositórios do GitHub
(Java com Spring Boot, Quarkus ou Micronaut, Python, TypeScript e JavaScript) com agentes de IA de forma **determinística, segura e governada**.

## Filosofia: Harness Engineering

Um agente de IA é tão confiável quanto o "arreio" (*harness*) em que opera. Este Hub define esse arreio:

| Elemento | Papel | Onde |
|---|---|---|
| **Guias (feedforward)** | Dizem ao agente *como* trabalhar **antes** de agir: padrões, convenções, procedimentos. | `AGENTS.md`, `stacks/`, `workflows/` |
| **Sensores (feedback)** | Verificam **depois** de agir, de forma determinística: build, testes, lint, tipos, arquitetura, cobertura. Sucesso é silencioso; falha é verbosa (o trecho de erro do log volta ao agente). | `stacks/*.md`, `scripts/run-sensors.sh` |
| **Isolamento** | O agente nunca toca nas suas pastas de trabalho; opera em worktrees/clones descartáveis. | `scripts/`, `workspace/` |
| **Contexto progressivo** | `AGENTS.md` é enxuto (limite de linhas conferido no CI); guias de stack, workflows e `docs/` são carregados só quando relevantes. | `AGENTS.md` §2, `docs/` |
| **Guardrails** | Limites rígidos: nada em `main`/`master`, sem desabilitar sensores, máximo de 3 tentativas. Regras são conselho; o hook as impõe. | `AGENTS.md` §4, `.claude/hooks/` |
| **Catraca** | Cada falha observada vira uma defesa permanente (regra, hook ou teste) ligada a ela; defesas são reavaliadas quando o modelo muda. | `docs/failure-log.md` |
| **Observabilidade** | Cada decisão do hook que nega ou pede confirmação é registrada, sem o comando; os sensores guardam logs e resultados por execução. | `workspace/.logs/`, `workspace/.sensors/` |

Ciclo de toda tarefa: **Descoberta → Rede de segurança (testes de caracterização) → Implementação atômica → Validação pelos sensores → Commit semântico + PR**.

### Alinhamento com as boas práticas

Em dezembro de 2026 o Hub foi auditado contra o tutorial
[Agent harness engineering](https://www.datacamp.com/pt/tutorial/agent-harness-engineering) (DataCamp).
Isolamento, git como rede de segurança, hooks impondo as regras, sensores determinísticos com baseline,
teto de tentativas, timeouts e testes do próprio harness já estavam de acordo. As lacunas viraram estas melhorias:

| Prática | Melhoria | PR |
|---|---|---|
| `AGENTS.md` curto, como checklist | 148 → 82 linhas; manutenção do Hub em `docs/hub-maintenance.md`; `tests/check-docs.sh` limita o tamanho | #45 |
| Cada regra ligada à falha que a motivou | `docs/failure-log.md`: falha → defesa → teste, origem de cada módulo do hook, defesas aguardando falha e roteiro de obsolescência | #46, #49 |
| Falha verbosa devolvida ao loop | `run-sensors.sh` mostra as linhas de erro e o fim do log de cada sensor que falha | #47 |
| Observabilidade do harness | Log de auditoria do hook (`workspace/.logs/guardrails.jsonl`), resumido pelo `list-workspaces.sh` | #48 |

Os hooks `Stop` e `PostToolUse` ficaram de fora por falta de falha que os justifique; o critério de entrada
deles está em `docs/failure-log.md`.

## Estrutura

```
ai-engineering-hub/
├── AGENTS.md                 # constituição mestre (lida por qualquer agente)
├── CLAUDE.md -> AGENTS.md    # symlink para o Claude Code
├── .env.example              # modelo de configuração local (copie para .env)
├── .claude/
│   ├── settings.json         # registra o hook de guardrails e pré-aprova os scripts do Hub
│   └── hooks/
│       ├── guardrails.py     # hook: lê o evento e despacha para as regras
│       └── hub_guardrails/   # regras por assunto (core, files, markers, changes, shell, git,
│                             #   commit_secrets, commands, bash, copilot)
├── .github/workflows/ci.yml  # CI: roda scripts/test.sh em cada PR (actions fixadas por SHA)
├── .github/dependabot.yml    # atualiza os SHAs das actions
├── scripts/
│   ├── prepare-workspace.sh  # cria worktree/clone isolado
│   ├── cleanup-workspace.sh  # remove o workspace com segurança
│   ├── run-sensors.sh        # roda os sensores da stack e resume para o PR
│   ├── list-workspaces.sh    # lista os workspaces: pendências, PR, sensores
│   ├── inventory.sh          # inventário dos repositórios locais (somente leitura)
│   ├── doctor.sh             # confere os pré-requisitos e se o hook de guardrails responde
│   ├── test.sh               # roda todas as verificações do Hub
│   └── lib/
│       ├── config.sh         # LOCAL_REPOS_DIR/GITHUB_OWNER (.env e padrões)
│       ├── detect-stack.sh   # detecção de stack (usada pelo prepare)
│       ├── require-git.sh    # exige git >= 2.31 (usada pelo prepare e pelo cleanup)
│       ├── sensors-plan.sh   # run-sensors.sh: plano de sensores por stack
│       ├── sensors-metrics.sh # run-sensors.sh: contagem de testes e cobertura
│       └── sensors-compare.sh # run-sensors.sh: regressões e limite de tentativas
├── templates/
│   ├── pr-body.md            # modelo de corpo de PR para os repositórios alvo
│   ├── issue.md              # modelo de issue para os repositórios alvo (por tipo)
│   └── handoff.md            # modelo para passar adiante uma tarefa interrompida
├── docs/
│   ├── hub-maintenance.md    # como evoluir o próprio Hub (AGENTS.md §6, carregado sob demanda)
│   ├── copilot-cli.md        # suporte ao GitHub Copilot CLI: diagnóstico e limitações
│   ├── issue-flow.md         # fluxo de issues: nenhum código sem issue em In progress (AGENTS.md §3)
│   └── failure-log.md        # falha observada -> defesa -> teste; roteiro de obsolescência
├── tests/                    # testes dos scripts, do hook e da documentação
├── stacks/                   # guias por linguagem/framework (padrões + sensores)
│   ├── java-core.md          # base obrigatória para qualquer projeto Java
│   ├── java-spring.md
│   ├── java-quarkus.md
│   ├── java-micronaut.md
│   ├── javascript.md
│   ├── python.md
│   └── typescript.md
├── workflows/                # procedimentos por tipo de tarefa
│   ├── bugfix.md
│   ├── feature.md
│   ├── refactor-legacy.md
│   ├── repo-audit.md
│   ├── dependency-upgrade.md
│   ├── test-coverage.md
│   └── ci-setup.md
└── workspace/                # gerado sob demanda; ignorado pelo git
```

## Stacks suportadas

| Stack | Detecção | Guias carregados |
|---|---|---|
| Java (puro) | `pom.xml` / `build.gradle*` / `settings.gradle*` | `stacks/java-core.md` |
| Java + Spring Boot | build contém `spring-boot` | `java-core.md` + `stacks/java-spring.md` |
| Java + Quarkus | build contém `quarkus` | `java-core.md` + `stacks/java-quarkus.md` |
| Java + Micronaut | build contém `micronaut` | `java-core.md` + `stacks/java-micronaut.md` |
| Python | `pyproject.toml`, `requirements*.txt`, `setup.py`, `setup.cfg`, `Pipfile`, `manage.py` com `DJANGO_SETTINGS_MODULE` | `stacks/python.md` |
| TypeScript | `tsconfig*.json` na raiz ou dependência `typescript` no `package.json`; em workspaces (npm/yarn `workspaces`, `pnpm-workspace.yaml`), também nos pacotes, até 3 níveis | `stacks/typescript.md` |
| JavaScript | `package.json` sem TypeScript | `stacks/javascript.md` |

Stacks **reconhecidas, mas sem guia** (o agente não segue sem confirmar com o usuário):

| Stack | Detecção |
|---|---|
| `android` | build Gradle + `AndroidManifest.xml` em `app/src/main/` ou `src/main/` |
| `go` | `go.mod` |
| `dotnet` | `*.csproj`, `*.sln` ou `*.fsproj` |
| `html-estatico` | `index.html` na raiz e nenhuma outra stack |

O guia do framework Java **complementa** o `java-core.md` (que define os sensores base) e nunca o substitui.
Anotações e bibliotecas de Spring, Quarkus e Micronaut não se misturam (guardrail em `AGENTS.md` §4).

### Como a detecção funciona (`scripts/lib/detect-stack.sh`)

Ao final do `prepare-workspace.sh`, as funções `detect_stack()`, `detect_unsupported()` e `detect_modules()`
inspecionam o workspace e listam as stacks e os guias:

```
  Stack(s)    : java-core java-quarkus
  Guias       :
                .../stacks/java-core.md
                .../stacks/java-quarkus.md
```

Em um monorepo sem build na raiz, cada subpasta de 1º nível é detectada separadamente:

```
  Stack(s)    : desconhecida na raiz; módulos detectados:
                crud-angular/            typescript
                crud-spring/             java-core java-spring
                wallet/                  go (sem guia)
  Guias       :
                .../stacks/typescript.md
                .../stacks/java-core.md
                .../stacks/java-spring.md
[prepare] Monorepo: confirme com o usuário quais módulos serão alterados e carregue só os guias deles (AGENTS.md §2).
[prepare] Stack sem guia no Hub (go): não siga sem guia; confirme com o usuário como prosseguir (AGENTS.md §2).
```

- **Sinal na raiz:** a stack é reconhecida pelos arquivos da tabela acima **na raiz** do repositório.
- **Java:** com `pom.xml`/`build.gradle*`/`settings.gradle*` na raiz, sempre lista `java-core` e procura `spring-boot`, `quarkus`
  e `micronaut` nos arquivos de build de todos os módulos (`pom.xml`, `build.gradle*`, `settings.gradle*`,
  `gradle.properties`, `gradle/libs.versions.toml`), ignorando `target/`, `build/`, `.gradle/`, `.mvn/`,
  `node_modules/` e `.git/`. Cada framework encontrado entra na lista.
- **Várias stacks:** todas são listadas (ex.: `java-core java-spring typescript`); o agente lê só os guias
  das partes que vai alterar.
- **Android:** um app Android (manifesto em `app/src/main/` ou `src/main/`) não recebe `java-core`, cujos
  sensores não se aplicam; sai como `android` (sem guia). Biblioteca Java com módulos Android continua Java.
- **Stack sem guia** (`android`, `go`, `dotnet`, `html-estatico`): é nomeada na saída, com um aviso.
- **Nenhum sinal na raiz:** cada subpasta de 1º nível é detectada (ignorando pastas ocultas, `docs/`,
  `node_modules/`, `target/`, `build/`, `dist/`, `out/`, `vendor/`, `bin/` e `obj/`) e listada com suas stacks.
  Sem nada também nas subpastas, imprime `desconhecida` e um aviso. Em nenhum caso o script é interrompido:
  o agente segue a regra do `AGENTS.md` §2 e confirma com o usuário.
- A saída é uma **sugestão**: o agente confirma no arquivo de build se ela parecer incoerente.

## Guardrails automáticos (Claude Code e Copilot CLI)

Com o agente aberto **na raiz do Hub**, o hook `PreToolUse` em `.claude/hooks/guardrails.py` (registrado em
`.claude/settings.json`) verifica cada escrita de arquivo e cada comando Bash antes de rodar:

| Situação | Decisão | Regra |
|---|---|---|
| Escrita em `workspace/` | permitida | §1 |
| Escrita em `workspace/` que **acrescenta** marcador que desliga sensor (`@Disabled`, `@Ignore`, `@pytest.mark.skip`/`xfail`, `# type: ignore`, `# noqa`, `it.skip`/`.only`, `xit`, `eslint-disable`, `@ts-ignore`, `istanbul ignore`, `NOSONAR`, `<skipTests>true`, `ignoreFailures = true`...) | pede confirmação | §4 |
| Escrita (Edit/Write ou via Bash) em `workspace/` em **CI** (`.github/workflows/`, `.gitlab-ci.yml`, `Jenkinsfile`, `.circleci/`, `azure-pipelines*.yml`...), **migration/schema** (`db/migration/`, `db/changelog/`, `migrations/`, `alembic/versions/`, Liquibase, Flyway, `schema.prisma`, `schema.sql`) ou **contrato** (`openapi*`/`swagger*`/`asyncapi*`, `*.proto`, `*.avsc`/`.avdl`, `*.graphql(s)`, `*.wsdl`); ignora `target/`, `build/`, `out/`, `node_modules/` | pede confirmação | §4 |
| Edit/Write em `workspace/` que **acrescenta dependência** a `pom.xml`, `*.gradle(.kts)`, `*.versions.toml`, `package.json`, `pyproject.toml` (PEP 621, grupos, Poetry), `Pipfile` ou `requirements*.txt`. O hook compara o arquivo inteiro antes e depois; trocar a versão de uma dependência existente segue | pede confirmação | §4 |
| Escrita via Bash (`sed -i`, `>>`, `tee`...) em `workspace/` num desses manifestos: o hook não consegue comparar antes e depois, então pede confirmação mesmo para trocar versão (prefira Edit/Write) | pede confirmação | §4 |
| Adicionar pacote: `npm`/`pnpm`/`bun install` ou `add <pacote>`, `yarn add`, `uv add`, `poetry add` (instalar o que já está no manifesto segue) | pede confirmação | §4 |
| `scripts/run-sensors.sh` num workspace (ou módulo) cuja última execução atingiu o limite de 3 tentativas (`limite.tsv`), mesmo no allowlist; `--dry-run` segue | pede confirmação | §4 |
| Escrita em arquivo do Hub com o Hub numa branch protegida | **negada** | §6 |
| Escrita (Edit/Write ou via Bash) no próprio hook (`.claude/hooks/`), em `.claude/settings*.json`, `.github/hooks/` ou `.github/copilot/settings*.json` do Hub: a mudança vale na hora | pede confirmação | §4 |
| Escrita em outro repositório de `$LOCAL_REPOS_DIR` | **negada** | §1 |
| Escrita em `~/.claude/`, `~/.copilot/session-state/` ou no scratchpad `/tmp/claude-*` | permitida | — |
| Escrita em qualquer outro caminho | pede confirmação | §1 |
| `git` que altera um repositório de `$LOCAL_REPOS_DIR` fora do Hub (via `-C`, `cd`, pasta atual, `--git-dir`/`--work-tree` ou `GIT_DIR`/`GIT_WORK_TREE`, inclusive com `export`/`env`) | **negada** | §1 |
| Escrita via Bash nesses repositórios (`>`, `>>`, `tee`, `rm`, `mv`, `cp`, `ln`, `touch`, `mkdir`, `chmod`, `sed -i`, `perl -i`, `dd of=`, `curl -o`/`-O`, `wget`, `patch`, `npm`/`pnpm`/`yarn`/`bun version`, `npm`/`pnpm pkg set`) | **negada** | §1 |
| `git` só de leitura nesses repositórios (`status`, `log`, `diff`, `show`, `branch -a`, `remote -v`, `worktree list`...) | permitida | §1 |
| `git push --force`, `-f`, refspec `+branch` ou `--mirror` (`--force-with-lease` é permitido) | **negada** | §4 |
| `git push` para branch protegida (explícito, `HEAD`/`@` ou sem refspec a partir dela) | **negada** | §4 |
| `git push --all` | pede confirmação | §4 |
| `git commit` em branch protegida | **negada** | §4/§6 |
| `git commit` (inclusive `-a`) que levaria segredos: arquivos `.env*` (exceto `.env.example`/`.sample`/`.template`), `*.pem`, `*.key`, `id_rsa`..., `credentials.json`, `.npmrc`; ou conteúdo adicionado com chave privada, chave AWS, token do GitHub/Slack, `sk-...` ou chave do Google. O motivo cita o arquivo e o tipo, nunca o valor | **negada** | §4 |
| Apagar branch remota (`git push --delete`, `-d` ou `:branch`) | pede confirmação | §4 |
| `gh pr merge`, `gh release create/delete`, `gh repo delete/archive` | pede confirmação | §4 |
| `gh api` com o mesmo efeito: método de escrita (`-X`/`--method`, ou POST implícito com `-f`/`-F`/`--input`) em merge de PR (`pulls/N/merge`), `merges`, `git/refs` (PATCH/DELETE), rename de branch, `contents` (PUT/DELETE: commit sem PR), `releases` ou no próprio repositório (PATCH/DELETE); `gh api graphql` com `mutation`. Leitura (GET), comentários e criação de branch seguem | pede confirmação | §4 |
| `scripts/cleanup-workspace.sh --force` (descarta trabalho pendente), mesmo no allowlist abaixo | pede confirmação | §1 |
| Pular testes: `-DskipTests`, `-Dmaven.test.skip`, `-DskipITs`, `gradle -x test/check`, `pytest --deselect`/`--ignore`, `--passWithNoTests`, `--testPathIgnorePatterns` | pede confirmação | §4 |
| Pular hooks do repositório: `git commit`/`push --no-verify` (ou `commit -n`) | pede confirmação | §4 |

**Branch protegida** = `main`, `master` e a branch padrão do remoto (para onde `origin/HEAD` aponta, ex.: `develop`).

**Troca de branch no mesmo comando.** Em `git switch -c feat/x && git commit ...` (ou `checkout -b`), o commit e o
push seguintes são avaliados na branch nova, não na atual. Só depois de `&&`: com `;` ou `|` a troca pode ter
falhado, e ela só conta se levar a uma branch protegida (`git switch main; git commit` é negado); com `||`, não conta.
`git checkout <x>` só é troca se `<x>` for uma branch (senão é arquivo) e `git switch -` volta para a anterior.

Quando uma ação é negada e também pede confirmação no mesmo comando, a negação prevalece.

**Permissões pré-aprovadas.** O `.claude/settings.json` libera sem pedido de permissão os scripts do Hub, quando
chamados pelo caminho relativo à raiz: `scripts/test.sh`, `tests/run.sh`, `scripts/prepare-workspace.sh`,
`scripts/run-sensors.sh`, `scripts/cleanup-workspace.sh`, `scripts/list-workspaces.sh`, `scripts/inventory.sh` e `scripts/doctor.sh`. O hook continua valendo para eles (ex.: `--force` no
cleanup pede confirmação). Atenção: o `run-sensors.sh` executa o build e os testes do repositório alvo, ou seja,
código desse repositório. O `tests/check-docs.sh` confere que todo script liberado existe.

**Auditoria.** Cada decisão `deny` ou `ask` é registrada em `workspace/.logs/guardrails.jsonl` (ignorado pelo
git e preservado pelo `cleanup-workspace.sh`). Cada linha traz data UTC, sessão, ferramenta, pasta, decisão e
motivos. O comando e o conteúdo **nunca** são gravados, porque podem conter segredos. Os motivos citam no
máximo caminhos, branches, refspecs ou os primeiros termos de um comando `gh`. Acima de 1 MiB, o arquivo vira
`guardrails.jsonl.1` (só um antigo é mantido). Falha ao gravar não muda a decisão. `HUB_GUARDRAILS_AUDIT=0`
desliga o registro (o evento sintético do `scripts/doctor.sh` usa). O registro serve para
reavaliar os guardrails: qual regra ainda pega algo, qual pede confirmação demais.
O `scripts/list-workspaces.sh` resume as contagens.

Limitações:
- A escrita via Bash é detectada por heurística, nos comandos listados acima. Scripts, interpretadores
  (`python -c`, `node -e`) e `find -delete` não são verificados, nem builds e instalações rodados num repositório
  local (`mvn package`, `npm install` gravam `target/`, `node_modules/`, lockfiles): rode-os só em `workspace/`.
- O corpo de um heredoc (ex.: o corpo do PR em `gh pr create --body-file - <<'PR'`) é texto e não é lido como
  comando, para que um PR que cite `git push origin master` não seja negado. Continua verificado quando um shell
  o executa (`bash <<EOF`, `cat <<EOF | sh`, `ssh`, `xargs`, `eval`, `source`), quando falta a linha de fim ou
  quando as aspas não fecham.
- Os marcadores são procurados só nos repositórios alvo (`workspace/`), e só em texto novo: mover ou remover
  um marcador que já existia não pede confirmação. Formas não listadas (ex.: `enabled = false` numa task do
  Gradle, `exclude` no Surefire) só aparecem na revisão do diff ou no CI.
- CI, migrations e contratos são reconhecidos pelo caminho. Mudança de API pública no código (assinatura de
  controller, DTO, tipo exportado) não é detectada: fica para a revisão do diff e para a validação de contrato
  do workflow.
- Dependência nova é detectada em Edit/Write, nos comandos de "add" listados e na escrita via Bash num manifesto
  (pelos comandos da heurística acima; um script que reescreve o manifesto não é visto).
  Em `pyproject.toml`, `Pipfile` e `*.versions.toml`, a comparação usa `tomllib` (Python ≥ 3.11); com Python
  mais antigo, o Edit/Write desses arquivos não é verificado.
- Vale para o Claude Code e o GitHub Copilot CLI abertos na raiz do Hub (ver abaixo); outros agentes seguem
  apenas o `AGENTS.md`.
- Se o hook falhar (ex.: sem `python3`), a ferramenta segue sem verificação: requer `python3` ≥ 3.9.
  O `scripts/doctor.sh` confere isso enviando ao hook um `git push --force` sintético, que deve ser negado.
- Novas configurações em `.claude/` passam a valer ao reiniciar a sessão ou abrir `/hooks`.

### GitHub Copilot CLI

O Copilot CLI lê os hooks de `.claude/settings.json`, então usa o mesmo hook, sem configuração extra. Diferenças
(detalhes e versão testada em `docs/copilot-cli.md`):

- **Confie na pasta do Hub.** Sem isso o Copilot pula os hooks do repositório e **não há guardrails**. No modo
  interativo, responda à pergunta de confiança; com `-p`, passe `--trust-folder`.
- **`ask` sem ninguém para responder vira bloqueio** (`-p` e autopilot). No modo interativo ele abre o pedido
  "Hook permission request".
- **Timeout é falha aberta:** pela documentação do Copilot, se o hook passar do tempo limite (10 s), a ação
  segue pelo fluxo normal de permissões.
- A lista de scripts pré-aprovados do `settings.json` é do Claude Code; no Copilot, use as permissões dele.
- Fora do suporte: Copilot cloud agent, extensões de IDE e Windows.

## Pré-requisitos

- `git` ≥ 2.31 (`rev-parse --path-format`, `switch`, `worktree`). O `prepare-workspace.sh` e o
  `cleanup-workspace.sh` checam a versão antes de agir e param com uma mensagem clara se ela for antiga.
- [GitHub CLI](https://cli.github.com/) autenticado: `gh auth login`
- `python3` ≥ 3.9 (hook de guardrails do Claude Code)
- `bash` ≥ 4 e `timeout`/`realpath` (coreutils; no macOS, `brew install bash coreutils`)
- Toolchains das stacks que for manipular (JDK, Python/uv, Node)

Para conferir tudo de uma vez (somente leitura): `scripts/doctor.sh` (`--no-gh` pula a checagem do login no
GitHub). Ele sai com `1` se algum pré-requisito falhar; avisos (ex.: Python < 3.11, sem `shellcheck`) não contam.

## Configuração

| Variável | Padrão | Descrição |
|---|---|---|
| `LOCAL_REPOS_DIR` | a pasta que contém o Hub | Onde ficam seus clones locais. Se o repo existir aqui, o Hub cria uma *worktree* a partir dele. Também define quais pastas o hook de guardrails protege. |
| `GITHUB_OWNER` | o dono do remoto `origin` do Hub | Usuário/organização usado no fallback `gh repo clone <owner>/<repo>`. |

Com o Hub clonado ao lado dos seus repositórios (ex.: `~/projects/ai-engineering-hub`, a partir de
`github.com/<seu-usuario>/ai-engineering-hub`), os padrões já servem e nenhuma configuração é necessária.
Sem `GITHUB_OWNER` definido nem `origin` no GitHub, o clone sob demanda para com uma mensagem pedindo o valor.

Formas de sobrescrever (ordem de precedência):

1. Variável de ambiente: `GITHUB_OWNER=minha-org scripts/prepare-workspace.sh repo branch`
2. Arquivo `.env` na raiz do Hub (ignorado pelo git), criado a partir do modelo:
   ```bash
   cp .env.example .env   # e ajuste os valores
   ```
3. Valores padrão (acima).

O `.env` aceita `export CHAVE=valor`, espaços ao redor de `=`, aspas simples ou duplas, `~/` e comentários
com `#`; chave repetida vale a última. Chaves desconhecidas (ex.: erro de digitação) e linhas inválidas são
ignoradas **com aviso**. O `prepare-workspace.sh` e o hook de guardrails leem o arquivo com as mesmas regras.

Para conferir os valores em uso: `scripts/prepare-workspace.sh --help`.

## Uso dos scripts

```bash
# Confere os pré-requisitos (git, gh, python3, hook de guardrails, .env, Copilot CLI se houver) — somente leitura
scripts/doctor.sh

# Cria workspace isolado (worktree se o repo existir localmente; clone via gh caso contrário)
# Exige a issue da tarefa aberta em In progress (docs/issue-flow.md); branch audit/... dispensa
scripts/prepare-workspace.sh <repo> <branch> --issue <N>
scripts/prepare-workspace.sh bookstore refactor/42-order-service --issue 42

# Remove o workspace (pede confirmação; use --yes para pular)
scripts/cleanup-workspace.sh bookstore refactor/42-order-service
scripts/cleanup-workspace.sh workspace/bookstore-refactor-42-order-service --yes

# Remove o workspace e apaga a branch local, se todos os commits dela estão no remoto (auditoria, PR mergeado);
# com <repo> <branch>, funciona também depois que o workspace já foi removido
scripts/cleanup-workspace.sh bookstore refactor/order-service --delete-branch

# Descarta de propósito trabalho pendente (alterações, commits não enviados, stash)
scripts/cleanup-workspace.sh bookstore refactor/order-service --force

# Roda os sensores da stack (baseline) e, depois das mudanças, compara com ela
scripts/run-sensors.sh workspace/bookstore-refactor-order-service
scripts/run-sensors.sh workspace/bookstore-refactor-order-service --baseline workspace/.sensors/<...>
scripts/run-sensors.sh workspace/<monorepo>-<branch>/<módulo> --dry-run   # só mostra o plano

# Revisa os workspaces: pendências, estado do PR, sensores; sugere o cleanup dos já mergeados
scripts/list-workspaces.sh            # --no-pr para não consultar o GitHub

# Inventário dos repositórios de $LOCAL_REPOS_DIR, em Markdown (somente leitura, sem rede)
scripts/inventory.sh > inventario.md
```

- Branches com `/` viram `-` no nome da pasta: `workspace/bookstore-refactor-order-service`. Por isso branches
  distintas podem gerar a mesma pasta (`feat/a-b` e `feat-a/b`): o `prepare` recusa a segunda branch com "Colisão de
  nomes", e o `cleanup <repo> <branch>` só remove a pasta se ela for mesmo o workspace daquela branch.
- `main`/`master` e a branch padrão do remoto (para onde `origin/HEAD` aponta, ex.: `develop`) são recusadas como
  branch de trabalho, como no hook. No modo clone a branch padrão só é conhecida depois do clone: ele é descartado.
- Se o repositório tiver `.gitmodules`, os submódulos são inicializados (`git submodule update --init --recursive`)
  nos dois modos; uma falha (acesso, rede) só gera aviso, e o resumo mostra o estado em "Submódulos".

**O que o modo *worktree* muda no seu repositório local.** A worktree compartilha o `.git` do seu
clone, então o `prepare-workspace.sh` mexe nele, mas **não** nos seus arquivos:

| Não muda | Muda no `.git` do repositório local |
|---|---|
| Arquivos da pasta, inclusive alterações não commitadas | `git fetch origin --prune`: atualiza `origin/*` e **remove** referências de branches apagadas no remoto |
| A branch em uso (o `HEAD` da sua pasta) | `origin/HEAD` é definido (`remote set-head --auto`) se estiver ausente |
| O stash e as suas branches locais existentes | A branch de trabalho é criada (nova: sem upstream; já existente no remoto: rastreando `origin/<branch>`) |
| | A worktree é registrada (aparece em `git worktree list` e em `.git/worktrees/`) |
| | Com submódulos, os repositórios deles ficam em `.git/worktrees/<workspace>/modules/` (removidos com a worktree) |

Consequências práticas: enquanto o workspace existir, a branch de trabalho não pode ser usada em outra
worktree nem receber `git switch` na sua pasta; e, depois do cleanup, a branch continua no repositório
local (apague com `scripts/cleanup-workspace.sh <repo> <branch> --delete-branch` quando o PR for mergeado:
o hook não deixa o agente rodar `git branch -d` no repositório local). No modo *clone* nada fora de
`workspace/` é alterado.
- O cleanup de *worktree* preserva a branch no repositório local (pode haver PR aberto). Com `--delete-branch`
  ele a apaga, só se todos os commits dela estiverem em algum remoto (depois de `git fetch --prune`) e ela não for
  protegida (`main`, `master`, branch padrão do remoto); senão recusa e não remove nada. PR mergeado com squash
  cai na recusa (os commits originais não estão no remoto): confira no GitHub e apague à mão.
- O cleanup **recusa** a remoção quando há trabalho que seria perdido, mesmo com `--yes`:
  - worktree: alterações não commitadas, inclusive arquivos novos;
  - clone: alterações não commitadas, commits que não estão em nenhum remoto e entradas de stash;
  - ambos: commits feitos dentro de submódulos e não enviados (o repositório do submódulo some com o workspace).

  Salve o trabalho (commit + push) ou use `--force` para descartá-lo. O `--yes` só pula a confirmação.

## Exemplos de prompts

Abra o agente (ex.: `claude`) **na raiz deste Hub** e peça:

**Auditoria**
> Audite o repositório `customer-grpc` seguindo `workflows/repo-audit.md` e me entregue o relatório. Não altere código.

**Refatoração de legado**
> Refatore o `OrderService` do repositório `bookstore` seguindo `workflows/refactor-legacy.md`.
> Use a branch `refactor/order-service`. Crie testes de caracterização antes de mexer e abra um PR no final.

**Atualização de dependências**
> No repositório `cloud-parking`, atualize o Spring Boot para a última 3.x seguindo `workflows/dependency-upgrade.md`.
> Branch `build/spring-boot-3`. Valide contratos da API e abra um PR.

**Configuração de CI**
> Configure o CI do repositório `academia-digital` seguindo `workflows/ci-setup.md`: rode os mesmos sensores
> que o projeto já tem, em cada PR. Branch `ci/github-actions`.

**Correção de bug**
> No repositório `bookstore`, o total do pedido ignora o desconto quando há mais de um cupom. Corrija seguindo
> `workflows/bugfix.md`, branch `fix/desconto-multiplos-cupons`. Escreva o teste que reproduz o bug antes da correção.

**Cobertura de testes**
> No repositório `bookstore`, cubra com testes o `CouponParser` (achado da auditoria) seguindo
> `workflows/test-coverage.md`, branch `test/cobre-export`. Não altere código de produção.

**Feature nova**
> No repositório `cloud-parking`, adicione o endpoint de consulta de vagas livres por andar seguindo
> `workflows/feature.md`, branch `feat/vagas-por-andar`. Critério de aceitação: retorna 404 para andar inexistente.

**Refatoração pontual**
> No repositório `alura-rh`, substitua injeção por campo por injeção via construtor em todo o projeto,
> seguindo `workflows/refactor-legacy.md`. Branch `refactor/constructor-injection`.

**Revisão dos workspaces**
> Liste os workspaces abertos e remova os que já tiveram o PR mergeado.

**Interromper e retomar uma tarefa**
> Vou parar por aqui. Escreva o handoff desta tarefa seguindo `templates/handoff.md`.

> Retome a tarefa do workspace `bookstore-refactor-order-service` a partir do handoff.

**Priorização**
> Gere o inventário dos meus repositórios e sugira os três primeiros para auditoria.

O agente deve: rodar `prepare-workspace.sh` → detectar a stack → ler o guia de `stacks/` e o workflow →
registrar a baseline com `run-sensors.sh` → executar o ciclo → validar com `run-sensors.sh --baseline` →
abrir PR com `gh pr create` (tabela dos sensores no corpo) → rodar `cleanup-workspace.sh`.

### Sensores (`scripts/run-sensors.sh`)

Implementa as tabelas "Sensores" dos guias em `stacks/`: detecta a stack, monta o plano e roda **na ordem dos
guias só os sensores que o projeto já configurou**. Os demais aparecem como "não configurado", para o PR
registrar a ausência (os guias proíbem adicioná-los no mesmo PR sem pedido).

| Stack | Plano |
|---|---|
| Java | Spotless, Checkstyle (se no build) → `clean verify` / `check` (mínimo) → JaCoCo (se no build). Wrapper (`./mvnw`, `./gradlew`) quando houver. |
| Python | `ruff check`, `ruff format --check` (ou `black --check`), `mypy`, `pytest` (com `--cov` se houver `pytest-cov`); sem pytest, `manage.py test` (Django) ou `python -m unittest discover` (com `coverage run` + `coverage report` se houver `coverage`); via `uv run`/`poetry run`/`pipenv run` se houver lockfile |
| TypeScript/JavaScript | tipos (`typecheck` ou `tsc --noEmit`; em JS só com `checkJs` ou script `typecheck`), lint, formatação (`format:check`, `prettier --check` ou `biome format`), testes (`test`, `vitest run`, `jest`), `build`; pelo gerenciador do lockfile (npm, pnpm, yarn, bun) |

```
| Sensor | Comando | Baseline | Resultado |
|---|---|---|---|
| Formatação | — | não configurado (sem Spotless no build) | não configurado (sem Spotless no build) |
| Build + testes | `./mvnw -B clean verify` | verde: 36 passando | verde: 38 passando |
| Cobertura | `./mvnw -B jacoco:report` | verde: 81,4% das linhas cobertas | verde: 79,0% das linhas cobertas ⚠️ **regressão** (cobertura 81,4% → 79,0%) |

**Regressões em relação à baseline: 1** (motivo na coluna Resultado).
```

- A tabela sai no formato da seção "Evidência dos sensores" do `templates/pr-body.md`. Com `--baseline <execução>`,
  ganha as colunas Baseline e Resultado. Sem `--baseline`, mostra Resultado e Tempo.
- Resultados por sensor: `verde`, `vermelho (saída N)`, `indisponível (comando não encontrado)`, `tempo esgotado`
  (`--timeout`, padrão 30 min), `não executado (...)` (configurado, mas impedido de rodar: dependências não
  instaladas) ou `não configurado (...)`. Nos testes, conta passando/falhando/pulados a partir da
  saída do Maven (Surefire/Failsafe), pytest, unittest/Django, jest, vitest e `node --test`. No Gradle, que não imprime contagem, lê
  os relatórios JUnit XML de `build/test-results/<tarefa>/`. Valem os desta execução e, com o build verde, os de
  tarefas `UP-TO-DATE`/do cache, sinalizados como "(inclui resultados do cache do Gradle)". Com o build vermelho,
  XML antigo é ignorado, porque pode ser de outra versão do código.
- Cobertura de linhas em %: dos relatórios XML/CSV do JaCoCo gerados na execução (agregado, se houver; senão, soma
  dos módulos; no Gradle o XML vem desligado, habilite `reports.xml.required`), da linha `TOTAL` do pytest-cov e da
  linha "All files" do jest/vitest (coluna `% Lines`, quando o script de teste liga a cobertura).
- Com `--baseline`, marca **regressão** quando um sensor era verde e não é mais, há mais testes falhando, menos
  passando ou mais pulados (um `@Disabled`/`skip` mantém tudo verde, mas é proibido pelo AGENTS §4), a cobertura
  caiu (mais de 0,05 ponto) ou um sensor da baseline deixou de rodar (saiu do build ou do plano). Regressão não é
  proibida (ex.: testes mortos removidos), mas precisa de justificativa no PR. As regressões ficam também em
  `regressoes.tsv`, e o `list-workspaces.sh` as mostra na coluna SENSORES (ex.: `verde 2/2, 1 regressão`).
- A baseline é a primeira execução do workspace/módulo e vem antes de qualquer mudança (AGENTS §3, passo 1).
  Se essa primeira execução já encontra commits além de `origin/HEAD` ou arquivos não commitados na pasta, o
  resumo avisa que ela **não serve de baseline** e grava `alterado.txt`; usá-la depois como `--baseline` repete o
  aviso. A saída não muda: o aviso vai para o PR. Mudanças em outros módulos do monorepo não contam.
- O `resultados.tsv` guarda, além do texto, as métricas (`passando=N falhando=N pulados=N cobertura=N.N`) usadas na
  comparação; baselines antigas, sem essa coluna, são comparadas pelas contagens do texto.
- Logs e resultados ficam em `workspace/.sensors/<workspace>/<módulo>/<data-hora>/`, fora do repositório alvo;
  o `cleanup-workspace.sh` os remove junto com o workspace.
- Sensor que não fica verde ganha, no stderr e logo após o resultado, um **trecho do log**: até 20 linhas com
  cara de erro (`ERROR`, `FAIL`, `Exception`, `Traceback`, `error:`...; linhas `[INFO]` do Maven não contam) e as
  10 últimas, com o número da linha no `.log`. Assim o agente vê a falha sem abrir o arquivo. A tabela do PR
  não muda.
- Saída `0` só se algum sensor rodou e todos ficaram verdes; `1` se algum falhou ou se nenhum está configurado;
  `2` em erro de uso, stack sem guia ou monorepo sem módulo (ele pede o caminho do módulo); `3` se todos ficaram
  verdes, mas há regressão em relação à `--baseline`; `4` se algum sensor atingiu o limite de 3 tentativas.
- **Limite de 3 tentativas** (AGENTS §4): o script conta, nas execuções do mesmo workspace/módulo, quantas vezes
  seguidas cada sensor rodou e não ficou verde. Na 3ª, marca "🛑 3ª falha seguida", grava `limite.tsv` e sai
  com `4`; o `list-workspaces.sh` mostra "limite de tentativas atingido", e o hook pede confirmação do usuário
  para rodar os sensores de novo ali. Um verde zera a contagem. "Mesmo problema" é aproximado por "mesmo
  sensor": uma falha diferente no mesmo sensor também conta. Sensor `não executado` não é tentativa: não conta
  nem zera a sequência.
- Não instala dependências, não roda builds nativos (só se pedidos ou no CI, ver guias de framework) e roda com
  `CI=true` (evita modo *watch*). Só aceita pastas dentro de `workspace/`.
- **Node:** sem `node_modules/` (na pasta ou acima, até a raiz do workspace, como em npm workspaces), os sensores de
  Node não rodam e aparecem como ``não executado (dependências não instaladas: rode `npm ci`)``, com o comando do
  gerenciador (`npm ci`/`npm install`, `pnpm install --frozen-lockfile`, `yarn install --immutable`,
  `bun install --frozen-lockfile`). A versão de `.nvmrc`/`.node-version` vale para os sensores: se o `node` do PATH
  não bate e o nvm tem a versão, ela é usada só nos comandos dos sensores; senão, o resumo traz um aviso
  (**Atenção**). O resumo sempre registra o Node usado (ex.: `Node: v24.18.0 (.nvmrc: 24; selecionado via nvm,
  o PATH tinha v26.13.1)`).

### Workspaces abertos (`scripts/list-workspaces.sh`)

Somente leitura. Lista cada `workspace/<repo>-<branch>` com modo (worktree/clone), branch, pendências que o
cleanup recusaria perder (alterações, commits fora de qualquer remoto e, em clone, stash), estado do PR da branch
(via `gh`; `--no-pr` pula) e a última execução do `run-sensors.sh`. No fim, sugere
`scripts/cleanup-workspace.sh workspace/<x> --yes` para os workspaces com PR mergeado ou fechado e sem pendências
(PR mergeado em worktree: com `--delete-branch`, que apaga também a branch local).
Se houver registro de auditoria do hook, termina com as contagens (ex.: `Guardrails desde 2026-12-01: 1 negada,
2 confirmações pedidas`).

```
WORKSPACE                 MODO      BRANCH            PENDÊNCIAS    PR           SENSORES
bookstore-refactor-order  worktree  refactor/order    nenhuma       #42 mergeado verde 2/2 (20261204-101500)
fiap-product-api-fix-x    clone     fix/x             1 alteração   #7 aberto    vermelho 1/3 (20261204-110200)
```

### Inventário dos repositórios (`scripts/inventory.sh`)

Ajuda a decidir onde aplicar `repo-audit` e `dependency-upgrade` primeiro. Para cada repositório Git de
`$LOCAL_REPOS_DIR` (exceto o Hub), levanta stack (por módulo em monorepo), último commit, commits nos últimos 12 meses,
CI, arquivos de teste, sensores configurados/previstos (plano do `run-sensors.sh --dry-run`) e observações
(sem `origin`, sem wrapper, sem lockfile, alterações locais). Imprime em Markdown:

- resumo por stack;
- pontos de atenção: ativos sem CI, ativos sem testes, com plano mas nenhum sensor, alterações locais;
- tabela completa, do commit mais recente para o mais antigo.

Não altera nenhum repositório nem o `.git` deles (o `git status` usa `--no-optional-locks`) e não acessa a rede:
o estado reflete o último `fetch` de cada repositório.

## Testes e CI

`scripts/test.sh` roda todas as verificações do Hub — as mesmas que o CI (`.github/workflows/ci.yml`) roda em
cada PR e em cada push na `master`, com Python 3.9 (mínimo do hook), 3.11 (primeira com `tomllib`) e a mais recente:

| Verificação | O que cobre |
|---|---|
| `shellcheck` | scripts e testes de shell (obrigatório no CI; local, roda se instalado) |
| `tests/run.sh` | detecção de stack, `cleanup-workspace.sh`, `prepare-workspace.sh`, `run-sensors.sh`, `list-workspaces.sh` e `doctor.sh` (com ferramentas falsas) e `inventory.sh` |
| `tests/test_guardrails.py` | decisões do hook de guardrails (permitida, negada, pede confirmação) |
| `tests/check-docs.sh` | caminhos citados existem, todo guia/workflow aparece no `AGENTS.md`/`README.md`, `CLAUDE.md` é symlink, actions do CI fixadas por SHA, scripts do allowlist existem, `AGENTS.md` dentro do limite de linhas, todo módulo do hook e teste citado em `docs/failure-log.md` existe |

Os testes de shell usam um executor próprio em bash puro (`tests/run.sh`), sem dependências externas: cada
função `test_*` de um arquivo `tests/*_test.sh` roda isolada, com diretório temporário em `$TEST_TMP`.
Dependências: `bash`, `git`, `python3` e, opcionalmente, `shellcheck` (`sudo apt install shellcheck`).

## Estendendo o Hub

- **Nova stack:** crie `stacks/<stack>.md` (descoberta, padrões, antipadrões, sensores), adicione o sinal de detecção
  em `AGENTS.md` §2 e em `detect_stack()` de `scripts/lib/detect-stack.sh`, o plano de sensores em
  `scripts/lib/sensors-plan.sh` e o rótulo da stack no `case` do `scripts/run-sensors.sh` (o `tests/check-docs.sh` confere).
- **Sensor novo ou alterado num guia:** atualize o plano correspondente em `scripts/lib/sensors-plan.sh` e
  `tests/run_sensors_test.sh`. Leitura de contagens e cobertura de uma ferramenta nova: `scripts/lib/sensors-metrics.sh`.
- **Novo framework Java:** crie `stacks/java-<framework>.md` com `java-core.md` como pré-requisito, adicione a linha
  na lista Java do `AGENTS.md` §2 e o termo de busca em `detect_java_stacks()` de `scripts/lib/detect-stack.sh`.
- **Nova regra de detecção:** ajuste `scripts/lib/detect-stack.sh` e adicione o caso em `tests/detect_stack_test.sh`.
- **Nova regra do hook:** coloque-a no módulo do assunto em `.claude/hooks/hub_guardrails/` (o mapa está na
  docstring do `guardrails.py`), registre a decisão com `decide()` de `core.py`, chame-a de `files.py` (escrita
  de arquivos) ou `bash.py` (comandos), atualize a docstring do `guardrails.py` e a tabela acima, e cubra com
  casos em `tests/test_guardrails.py`. Registre a falha que motivou a regra em `docs/failure-log.md`.
- **Novo workflow:** crie `workflows/<nome>.md` com pré-requisitos, passos, critérios de parada e formato de entrega.
  Se ele abrir PR, cite `templates/pr-body.md` e acrescente lá a seção específica (o `tests/check-docs.sh` confere).
  Se ele resolver um tipo novo de issue, acrescente a seção específica em `templates/issue.md`.
- Mantenha o `AGENTS.md` curto (o `tests/check-docs.sh` limita o número de linhas): detalhes vão para `stacks/`,
  `workflows/` ou `docs/`.
- Mudanças no próprio Hub seguem o `AGENTS.md` §6 e `docs/hub-maintenance.md`: direto na pasta do Hub, sempre em
  branch e com PR.

## Licença

[MIT](LICENSE).
