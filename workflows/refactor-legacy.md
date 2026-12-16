# Workflow — Refatoração Segura de Código Legado

**Objetivo:** melhorar a estrutura do código **sem alterar o comportamento observável**.
Refatoração e mudança de comportamento nunca ocorrem no mesmo commit.

## Pré-requisitos

- [ ] Workspace criado: `scripts/prepare-workspace.sh <repo> refactor/<N>-<alvo> --issue <N>` (issue aberta em In progress: `docs/issue-flow.md`).
- [ ] Guia da stack lido (`stacks/<stack>.md`; em Java, `java-core.md` + o guia do framework).
- [ ] Escopo definido: quais módulos/classes/funções serão refatorados (e quais **não** serão).

## Passo 1 — Baseline

1. Rode todos os sensores da stack: `scripts/run-sensors.sh workspace/<repo>-<branch>` (em monorepo, por módulo) e guarde a pasta de resultados que ele imprime: é a baseline (testes, tempo, cobertura).
2. Baseline vermelha → **pare**. Reporte ao usuário; não refatore sobre build quebrado.

## Passo 2 — Identificação de code smells

Liste os problemas no escopo, com arquivo/linha e prioridade (impacto × risco):

| Smell                          | Sinais                                                    | Refatoração típica                         |
|--------------------------------|-----------------------------------------------------------|--------------------------------------------|
| Método/função longa            | > ~30 linhas, vários níveis de indentação                  | Extract Method/Function                    |
| Classe deus                    | Muitas responsabilidades e dependências                   | Extract Class, separar por responsabilidade |
| Duplicação                     | Blocos copiados                                           | Extract + reutilizar                       |
| Lista longa de parâmetros      | > 4 parâmetros                                            | Introduce Parameter Object (record/dataclass) |
| Condicionais complexas         | `if/else`/`switch` aninhados por tipo                     | Guard clauses, polimorfismo, pattern matching |
| Obsessão por primitivos        | `String`/`int` representando conceitos de domínio         | Value Objects                              |
| Acoplamento à infraestrutura   | Regra de negócio chamando DB/HTTP diretamente             | Inverter dependência (interface/porta)     |
| Nomes ruins / código morto     | Nomes genéricos, código não referenciado                  | Rename, remover (confirmando com busca)    |

Apresente o plano (ordem dos passos) antes de começar, se a refatoração for grande.

## Passo 3 — Rede de segurança (obrigatório)

1. Verifique a cobertura existente **do código a refatorar** (relatório de cobertura ou leitura dos testes).
2. Se insuficiente, escreva **testes de caracterização**:
   - Exercite o código atual com entradas representativas, inclusive bordas e erros.
   - Asserte a saída **observada**, mesmo que pareça bug (anote suspeitas como `TODO`/no PR — não corrija agora).
   - Prefira testar pela interface pública; evite acoplar a detalhes internos que serão refatorados.
3. Rode os testes novos: devem passar **sem** alteração no código de produção.
4. Commit separado: `test: adiciona testes de caracterização para <alvo>`.

Medição de cobertura sem ferramenta configurada, escolha de alvos e testes determinísticos:
`workflows/test-coverage.md`.

## Passo 4 — Refatoração em passos pequenos

Para **cada** refatoração:

1. Aplique **uma** transformação (ex.: extrair um método, renomear, mover classe).
2. Rode os sensores rápidos (compilação + testes do módulo, com os comandos do guia da stack; o `run-sensors.sh` roda o conjunto completo).
3. Verde → commit `refactor: <o que mudou>`. Vermelho → corrija ou **reverta** (`git restore`/`git reset --hard HEAD`).
4. Repita.

Regras:
- Não altere testes de caracterização para fazê-los passar (exceto ajustes mecânicos de assinatura, justificados).
- Não altere API pública/contratos sem pedido explícito.
- Formatação em massa: commit `style:` isolado, antes ou depois — nunca misturado.

## Passo 5 — Validação final

1. Rode **todos** os sensores da stack (build completo, lint, tipos, arquitetura, cobertura): `scripts/run-sensors.sh workspace/<repo>-<branch> --baseline <pasta da baseline>`; a tabela mostra baseline × resultado.
2. Cobertura das classes alteradas ≥ baseline (o `run-sensors.sh` mostra a % total e marca a queda; por classe, veja o relatório de cobertura).
3. Revise o diff completo (`git diff origin/HEAD...`) procurando mudanças acidentais de comportamento.

## Passo 6 — Entrega

`git push -u origin <branch>` e `gh pr create`. Corpo no formato de `templates/pr-body.md` (seção "Refatoração"), com:
- Smells tratados e refatorações aplicadas.
- Testes de caracterização adicionados.
- Evidência dos sensores (antes × depois): a tabela do `run-sensors.sh --baseline`.
- Suspeitas de bug encontradas (não corrigidas) e próximos passos sugeridos.

## Critérios de parada

- Mesmo sensor falhando 3 vezes (o `run-sensors.sh` marca 🛑 e sai com 4) → pare, reverta o passo atual, reporte.
- Comportamento difícil de caracterizar (não determinístico, dependente de ambiente externo) → reporte antes de prosseguir.
- Escopo crescendo além do combinado → pare e peça confirmação.
