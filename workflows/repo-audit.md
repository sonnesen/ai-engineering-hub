# Workflow — Auditoria de Repositório

**Objetivo:** produzir um diagnóstico estruturado de um repositório desconhecido **sem alterar código**.

## Regras

- Dispensa issue (`docs/issue-flow.md`). Cada achado que o usuário quiser tratar vira uma issue em Draft
  (`templates/issue.md`), que segue o fluxo antes de qualquer código.
- Somente leitura: nenhum commit, push ou PR. Pode-se executar build/testes/linters (geram artefatos
  locais no workspace, que é descartável).
- Workspace: `scripts/prepare-workspace.sh <repo> audit/<aaaa-mm-dd>`.
- Ao final, remova o workspace com `scripts/cleanup-workspace.sh <repo> audit/<aaaa-mm-dd> --delete-branch` (salve o
  relatório antes, fora de `workspace/`, se for mantê-lo; o cleanup também apaga os resultados do `run-sensors.sh`,
  e o `--delete-branch` apaga a branch de auditoria, que não tem commits, do repositório local).
- Para escolher o que auditar entre vários repositórios, `scripts/inventory.sh` dá a visão geral (stack, atividade, CI, testes).
- Fatos com evidência (arquivo, linha, saída de comando). Suposições marcadas como tal.

## Checklist

### 1. Visão geral e estrutura
- [ ] Propósito do projeto (README), stack(s), versões de linguagem/framework.
- [ ] Organização de pastas (por camada, por feature, monorepo?) e pontos de entrada.
- [ ] Tamanho aproximado (`git ls-files | wc -l`, linhas por linguagem) e atividade (`git log --since="1 year ago" --oneline | wc -l`).
- [ ] Documentação: README, como rodar, `CONTRIBUTING`, ADRs, `AGENTS.md`/`CLAUDE.md`.

### 2. Build e execução
- [ ] O build funciona do zero? Rode `scripts/run-sensors.sh workspace/<repo>-<branch>` (em monorepo, por módulo):
      roda os sensores configurados e mostra os ausentes; a tabela entra no relatório.
- [ ] Wrapper/lockfile presentes (`mvnw`, `gradlew`, `uv.lock`, `package-lock.json`...)?
- [ ] CI configurado (`.github/workflows/`)? O que ele executa?
- [ ] Containerização (`Dockerfile`, `docker-compose`)?

### 3. Testes e cobertura
- [ ] Existem testes? Quantos, de que tipo (unitário/integração/e2e)?
- [ ] Todos passam? Tempo de execução?
- [ ] Cobertura (se mensurável) e módulos críticos sem testes. Sem ferramenta de cobertura no projeto, meça
      sem salvar dependência (veja `workflows/test-coverage.md`, Passo 1).

### 4. Sensores ausentes
`scripts/run-sensors.sh <pasta> --dry-run` lista o plano da stack: o que aparece como "não configurado" é sensor ausente.
Complete com os que o script não cobre (arquitetura, dependências vulneráveis):

| Sensor                   | Java               | Python          | TypeScript/JS    | Presente? |
|--------------------------|--------------------|-----------------|------------------|-----------|
| Formatação               | Spotless           | ruff format     | Prettier/Biome   |           |
| Lint/estilo              | Checkstyle/PMD     | ruff check      | ESLint           |           |
| Tipos                    | (compilador)       | mypy/pyright    | tsc strict (JS: checkJs, se já usado) | |
| Arquitetura              | ArchUnit           | import-linter   | dependency-cruiser |         |
| Cobertura                | JaCoCo             | pytest-cov      | vitest/jest cov  |           |
| Dependências vulneráveis | OWASP dep-check / Dependabot | pip-audit | npm audit   |           |

### 5. Dívida técnica
- [ ] Versões desatualizadas/EOL (Java < 17, Spring Boot 2.x, Quarkus 2.x, Micronaut 3.x, Python < 3.10, Node sem LTS).
  Spring Boot 3.x já tem sucessor (4.x): registre a migração como dívida e confira o suporte da linha em uso
  em spring.io/projects/spring-boot (não presuma a data de fim).
  Framework Java ainda em `javax.*` indica migração pendente para `jakarta.*`.
- [ ] Code smells recorrentes (ver `workflows/refactor-legacy.md`): classes deus, duplicação, lógica em controllers.
- [ ] `TODO`/`FIXME`/`@Deprecated` (`git grep -nE "TODO|FIXME|HACK"`).
- [ ] Antipadrões listados no guia da stack.

### 6. Segurança (vulnerabilidades óbvias)
- [ ] Segredos versionados: `git grep -nIiE "(password|secret|api[_-]?key|token)\s*[:=]"`, arquivos `.env`, chaves privadas.
  **Não copie valores de segredos para o relatório** — cite apenas arquivo/linha.
- [ ] Dependências vulneráveis: `./mvnw org.owasp:dependency-check-maven:check`, `pip-audit`, `npm audit --omit=dev`.
- [ ] SQL/comandos concatenados com input externo, desserialização insegura, CORS `*`, endpoints sem autenticação.
- [ ] Endpoints de gerenciamento expostos sem autenticação em produção:
  - Spring: `actuator` (`/actuator/env`, `/actuator/heapdump`...);
  - Quarkus: `/q/*` (`/q/health`, `/q/metrics`, Dev UI habilitada fora de `%dev`);
  - Micronaut: endpoints de gerenciamento (`/env`, `/beans`, `/loggers`) com `sensitive=false`.

## Template do relatório

```markdown
# Auditoria — <owner>/<repo> (<data>)

## Resumo executivo
<3–5 linhas: estado geral, maiores riscos, recomendação principal>

## Notas (0–5)
| Dimensão     | Nota | Comentário |
|--------------|------|------------|
| Estrutura    |      |            |
| Build/CI     |      |            |
| Testes       |      |            |
| Sensores     |      |            |
| Dívida       |      |            |
| Segurança    |      |            |

## Achados
| # | Severidade (alta/média/baixa) | Categoria | Evidência (arquivo:linha / comando) | Recomendação |
|---|-------------------------------|-----------|-------------------------------------|--------------|

## Sensores ausentes
<lista>

## Plano de ação sugerido
1. <quick wins — ex.: workflows/test-coverage.md em <módulo crítico sem testes>>
2. <médio prazo — ex.: workflows/refactor-legacy.md em X>
3. <longo prazo — ex.: workflows/dependency-upgrade.md para Spring Boot 4>
```

Entregue o relatório ao usuário (na conversa ou em arquivo fora de `workspace/`, se solicitado).
