# Modelo de issue — repositórios alvo

Use este modelo no `gh issue create` dos repositórios alvo e do próprio Hub. Como preencher:

- Se o repositório alvo tiver modelo próprio (`.github/ISSUE_TEMPLATE/` ou `.github/issue_template.md`),
  **ele prevalece**: use as seções dele e distribua nelas as informações abaixo.
- Abrir issue é ação externa: mostre título e corpo ao usuário e só crie com a confirmação dele (AGENTS.md §4).
- Escreva no idioma usado nas issues e commits do repositório alvo.
- Título no formato `<tipo>: <resumo>`, com o prefixo do Conventional Commits do PR que resolverá a issue
  (`fix:`, `feat:`, `refactor:`, `build(deps):`, `test:`, `ci:`). Se o repositório tiver labels equivalentes
  (`gh label list`), aplique a do tipo com `--label`.
- Uma intenção por issue: pedido misto (ex.: atualizar o framework e corrigir um bug) vira uma issue por tipo,
  como os PRs. "Melhoria de código" sem mudança de comportamento é refatoração; com mudança, é feature ou bug.
- Copie só o bloco entre as linhas `---`, substitua os `<...>`, inclua a seção específica do tipo
  e **apague** instruções, seções que não se aplicam e as que ficariam vazias.
- Nunca inclua segredos, tokens ou dados pessoais em logs e exemplos; mascare-os.
- Envie sem criar arquivo dentro do workspace:
  ```bash
  gh issue create --repo <dono>/<repo> --title "<tipo>: <resumo>" [--label <label>] --body-file - <<'ISSUE'
  <corpo preenchido>
  ISSUE
  ```
- Logo após criar, defina o status **Draft** (toda issue nova nasce em Backlog) e siga o fluxo de
  `docs/issue-flow.md`: Backlog só com a aprovação do usuário; In progress antes de implementar.

---

## Contexto
<Qual é o problema ou objetivo e por que importa agora. Quem é afetado.>

<Seção específica do tipo (abaixo).>

## Critérios de aceite
- [ ] <condição verificável que indica a issue resolvida (teste, comando, comportamento observável)>

## Fora do escopo
- <O que **não** entra nesta issue, para evitar que o PR cresça.>

## Referências
- <Arquivos e linhas, issues e PRs relacionados, links de documentação, changelogs ou alertas.>

---

## Seções específicas por tipo

**Bug** — `fix:` (resolvida por `workflows/bugfix.md`)
```markdown
## Bug
- Esperado: <...>
- Observado: <...>
- Como reproduzir: <passos ou entrada mínima>
- Ambiente: <versão do app/commit, runtime, SO, configuração relevante>

## Evidência
<Trecho de log, stack trace ou saída, sem segredos.>

## Suspeita de causa (opcional)
<Onde o defeito parece estar e por quê, se já investigado.>
```

**Funcionalidade nova** — `feat:` (resolvida por `workflows/feature.md`)
```markdown
## Comportamento desejado
<O que o usuário ou sistema passa a poder fazer. Exemplos de entrada e saída.>

## Contratos, schema e configuração
- <APIs públicas, eventos, tabelas ou configurações afetadas; se precisa ser retrocompatível>

## Alternativas consideradas (opcional)
- <alternativa e por que foi descartada>
```

**Refatoração / melhoria de código** — `refactor:` (resolvida por `workflows/refactor-legacy.md`)
```markdown
## Problemas no código
| Smell | Onde | Impacto |
|---|---|---|
|  | <arquivo:linha> | <manutenção, legibilidade, acoplamento...> |

## Restrições
- O comportamento observável não muda.
- <APIs públicas e contratos que devem ser preservados>
```

**Atualização de dependências ou framework** — `build(deps):` (resolvida por `workflows/dependency-upgrade.md`)
```markdown
## Dependências
| Dependência | De | Para | Tipo |
|---|---|---|---|
|  |  |  | patch / minor / major |

## Motivo
<CVE (com identificador), fim de suporte, funcionalidade necessária, alinhamento de versões.>

## Breaking changes conhecidas
- <mudança> ([changelog](<link>))
```

**Cobertura de testes** — `test:` (resolvida por `workflows/test-coverage.md`)
```markdown
## Alvos
| Arquivo ou módulo | Cobertura atual | Meta |
|---|---|---|
|  | <N% das linhas ou "não medida"> | <N%> |

## Por que estes alvos
<Risco, frequência de mudança, bugs recorrentes.>
```

**Pipeline / CI** — `ci:` (resolvida por `workflows/ci-setup.md`)
```markdown
## O que o pipeline deve fazer
- Gatilhos: <push, pull_request, agendado...>
- Sensores: <build, testes, cobertura, lint, tipos... (ver `scripts/run-sensors.sh --dry-run`)>

## Ambiente
- Runtime: <versão e arquivo de origem>
- Serviços e segredos: <nenhum / quais e por quê>
```
