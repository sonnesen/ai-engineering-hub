# Workflow — Feature Nova

**Objetivo:** entregar uma funcionalidade nova **dentro do escopo combinado**, com testes junto do código,
seguindo as convenções do projeto e sem quebrar contratos existentes.

## Pré-requisitos

- [ ] Workspace: `scripts/prepare-workspace.sh <repo> feat/<N>-<descricao-curta> --issue <N>` (issue aberta em In progress: `docs/issue-flow.md`).
- [ ] Guia da stack lido (`stacks/<stack>.md`; em Java, `java-core.md` + o guia do framework).
- [ ] Requisito claro: o que deve acontecer, para quem, e os **critérios de aceitação** verificáveis.
      Ambíguo → pergunte antes de começar.

## Passo 1 — Baseline

1. Rode os sensores da stack: `scripts/run-sensors.sh workspace/<repo>-<branch>` (em monorepo, por módulo) e guarde a pasta de resultados que ele imprime: é a baseline.
2. Baseline vermelha → **pare e reporte**; não construa sobre build quebrado.

## Passo 2 — Descoberta e desenho

1. Encontre onde a feature se encaixa: módulo/feature existente, camadas (controller → serviço → repositório),
   padrões já usados para casos parecidos. **Reutilize** utilitários e abstrações existentes.
2. Liste o impacto: arquivos novos e alterados, mudanças de **contrato** (API, eventos, schema de banco,
   configuração) e dependências novas.
3. Feature grande ou com mudança de contrato/schema → apresente o plano (passos e commits previstos) e
   **confirme com o usuário** antes de implementar.
4. Mudança de contrato deve ser **retrocompatível** por padrão (campo novo opcional, endpoint novo, versão
   nova). Quebra de compatibilidade só com pedido explícito, como **BREAKING CHANGE**.

## Passo 3 — Implementação incremental com testes

Para cada fatia da feature:

1. Escreva o teste do comportamento esperado (antes ou junto do código — o teste faz parte da entrega).
2. Implemente o mínimo para o teste passar, seguindo os padrões do guia da stack.
3. Rode os sensores rápidos (compilação + testes do módulo, com os comandos do guia da stack; o `run-sensors.sh` roda o conjunto completo).
4. Verde → commit `feat: <fatia entregue>`.

Regras:
- Cubra caminho feliz, bordas e erros previstos nos critérios de aceitação.
- Migrations de banco em commit próprio, reversíveis quando a ferramenta permitir.
- Configuração nova com valor padrão seguro e documentada (README/`application.*`/`.env.example`).
- Refatoração necessária para a feature → commit `refactor:` separado e anterior, com sensores verdes.
- Nada fora do escopo: melhorias percebidas no caminho vão para o PR como sugestões.
- Sem dependências novas sem justificativa no PR.

## Passo 4 — Validação final

1. Rode **todos** os sensores da stack: `scripts/run-sensors.sh workspace/<repo>-<branch> --baseline <pasta da baseline>`; a tabela mostra baseline × resultado.
2. Confira cada critério de aceitação com um teste ou evidência.
3. Cobertura do código novo e alterado ≥ baseline (o `run-sensors.sh` mostra a % total e marca a queda; por arquivo, veja o relatório de cobertura).
4. Contratos: compare com o estado anterior (OpenAPI, tipos exportados, schemas) — só mudanças intencionais.
5. Revise o diff completo (`git diff origin/HEAD...`).

## Passo 5 — Entrega

`git push -u origin <branch>` e `gh pr create`. Corpo no formato de `templates/pr-body.md` (seção "Feature nova"), com:
- Requisito e critérios de aceitação (link da issue, se houver; `Closes #N`).
- O que foi implementado e decisões de desenho.
- Mudanças de contrato, migrations e configuração nova.
- Testes adicionados e evidência dos sensores: a tabela do `run-sensors.sh --baseline`.
- Riscos, limitações e sugestões fora do escopo.

## Critérios de parada

- Requisito ambíguo ou conflitante com o código existente → pare e pergunte.
- Mesmo sensor falhando 3 vezes (o `run-sensors.sh` marca 🛑 e sai com 4) → pare, reverta o passo atual, reporte.
- Escopo crescendo além do combinado → pare e peça confirmação.
- Necessidade de quebrar contrato, alterar schema existente ou CI sem pedido → pare e confirme com o usuário.
