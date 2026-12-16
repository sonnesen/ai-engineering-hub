# Workflow — Correção de Bug

**Objetivo:** corrigir um defeito com a **menor mudança possível**, provando a correção com um teste
que falhava antes e passa depois. Nada de refatoração "de carona".

## Pré-requisitos

- [ ] Workspace: `scripts/prepare-workspace.sh <repo> fix/<N>-<descricao-curta> --issue <N>` (issue aberta em In progress: `docs/issue-flow.md`).
- [ ] Guia da stack lido (`stacks/<stack>.md`; em Java, `java-core.md` + o guia do framework).
- [ ] Descrição do bug: comportamento **esperado** × **observado**, como reproduzir, ambiente/versão,
      issue ou log de referência. Faltou algo essencial → pergunte antes de começar.

## Passo 1 — Baseline

1. Rode os sensores da stack: `scripts/run-sensors.sh workspace/<repo>-<branch>` (em monorepo, por módulo) e guarde a pasta de resultados que ele imprime: é a baseline.
2. Baseline vermelha **por outro motivo** que não o bug → **pare e reporte**; não corrija sobre build quebrado.

## Passo 2 — Reprodução

1. Reproduza o bug do jeito mais direto possível (teste existente, chamada à API, script, entrada específica).
2. Não reproduziu → **pare e reporte** o que foi tentado. Não "corrija" um bug que não foi observado.
3. Registre a causa raiz provável **antes** de alterar código: onde está, por que acontece e desde quando
   (`git log -S`/`git blame` ajudam a achar a mudança que introduziu o defeito).

## Passo 3 — Teste que falha (obrigatório)

1. Escreva um teste que reproduza o bug **no nível mais baixo que o capture** (unitário, se possível;
   integração, se o defeito estiver na integração).
2. Rode-o: ele **deve falhar**, e pelo motivo certo (a asserção do bug, não um erro de compilação ou setup).
3. Commit separado: `test: reproduz <bug>` — o histórico mostra que o teste falhava antes da correção.
   Se o projeto exige build verde em todo commit, junte teste e correção num único commit `fix:` e
   registre no PR a saída do teste falhando antes da correção.

## Passo 4 — Correção mínima

1. Corrija a **causa raiz**, não o sintoma (ex.: não engula a exceção que expôs o bug).
2. Mude só o necessário. Refatoração que facilitaria a correção → commit `refactor:` **separado e anterior**,
   com os sensores verdes, ou registre como sugestão no PR.
3. Procure o **mesmo defeito em outros pontos** (mesmo padrão de código); corrija no escopo combinado ou
   liste no PR.
4. O teste do Passo 3 passa; commit `fix: <o que foi corrigido>`.

Regras:
- Não altere o teste do Passo 3 para fazê-lo passar, salvo se ele estiver errado — e explique no PR.
- Não altere API pública/contratos sem pedido explícito. Se a correção exigir, pare e confirme com o usuário
  (é um **BREAKING CHANGE**).
- Sem dependências novas sem justificativa no PR.

## Passo 5 — Validação final

1. Rode **todos** os sensores da stack: `scripts/run-sensors.sh workspace/<repo>-<branch> --baseline <pasta da baseline>`; a tabela mostra baseline × resultado.
2. Cobertura das classes alteradas ≥ baseline (o `run-sensors.sh` mostra a % total e marca a queda; por classe, veja o relatório de cobertura).
3. Revise o diff completo (`git diff origin/HEAD...`) procurando mudanças não relacionadas ao bug.

## Passo 6 — Entrega

`git push -u origin <branch>` e `gh pr create`. Corpo no formato de `templates/pr-body.md` (seção "Correção de bug"), com:
- Bug: esperado × observado e como reproduzir (link da issue, se houver; `Closes #N`).
- Causa raiz e a correção aplicada.
- Teste que reproduz o bug: nome e evidência de que falhava antes e passa depois.
- Evidência dos sensores: a tabela do `run-sensors.sh --baseline`.
- Riscos e outros pontos com o mesmo padrão (corrigidos ou só listados).

## Critérios de parada

- Bug não reproduzível → pare e reporte o que foi tentado.
- Não há defeito, só falta de testes (ex.: achado de cobertura de uma auditoria) → este workflow não se aplica:
  use `workflows/test-coverage.md`.
- Mesmo sensor falhando 3 vezes (o `run-sensors.sh` marca 🛑 e sai com 4) → pare, reverta o passo atual, reporte.
- Correção exige mudar contrato público, schema de banco ou CI → pare e confirme com o usuário.
- A causa está em uma dependência externa → reporte; não aplique patch na dependência sem pedido
  (contorno local só com aprovação e comentário apontando a issue upstream).
