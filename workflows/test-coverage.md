# Workflow — Cobertura de Testes

**Objetivo:** cobrir com testes um código que não os tem, **sem alterar o código de produção**. Use quando há
uma lacuna de testes sem defeito conhecido (ex.: achado de auditoria, módulo crítico sem testes). Defeito
observado → `workflows/bugfix.md`; rede de segurança para refatorar → `workflows/refactor-legacy.md`.

## Pré-requisitos

- [ ] Workspace: `scripts/prepare-workspace.sh <repo> test/<N>-<descricao-curta> --issue <N>` (issue aberta em In progress: `docs/issue-flow.md`).
- [ ] Guia da stack lido (`stacks/<stack>.md`): framework de testes, local dos testes e mocks seguem o projeto.
- [ ] Alvos combinados: quais módulos/arquivos (ex.: "achado 3 da auditoria: `src/coupon_parser.py`").

## Passo 1 — Baseline e medição

1. Rode os sensores: `scripts/run-sensors.sh workspace/<repo>-<branch>` e guarde a pasta de resultados.
   Baseline vermelha → **pare e reporte**.
2. Meça a cobertura **por arquivo** dos alvos. Sem ferramenta de cobertura no projeto, meça sem salvar
   (ex.: `npm install --no-save @vitest/coverage-v8@<versão do vitest>`, `pip install pytest-cov` no ambiente
   do workspace) e registre o comando no PR. Adicionar a ferramenta ao projeto é dependência nova (§4):
   só com pedido, em commit `build:` separado.

## Passo 2 — Escolha dos alvos

- Priorize **risco**, não porcentagem: regras de negócio, I/O com efeito (arquivos, rede, área de
  transferência), dinheiro, autenticação, parsing de entrada externa.
- Bootstrap e cola (ex.: `index.ts` que só sobe o servidor) podem ficar de fora: diga no PR o que ficou e por quê.
- Liste os comportamentos a cobrir por alvo (caminho feliz, bordas, erros) antes de escrever.

## Passo 3 — Testes

1. Teste pela **interface pública** e asserte o comportamento **observado** (o código atual é a referência).
2. Testes **determinísticos**: sem tempo real, rede ou aleatoriedade. Controle o relógio, injete ou espione a
   fonte de aleatoriedade e meça esforço contando chamadas, não cronometrando.
3. Mocks mínimos, nas fronteiras (APIs do navegador, rede, disco); não mocke o próprio código testado.
4. Um alvo por commit: `test: cobre <alvo>`. Os testes passam **sem** alteração no código de produção.

Regras:
- Código de produção intocado. Se testar exigir mudá-lo (ex.: dependência impossível de substituir),
  **pare e confirme**: é caso de `workflows/refactor-legacy.md`.
- Teste que revela comportamento errado: **não corrija aqui** nem commite teste vermelho. Fixe o comportamento
  atual, registre a suspeita no PR e proponha um `workflows/bugfix.md` separado (o teste vira a reprodução).
- Nunca enfraqueça asserções nem pule testes para fechar a cobertura (§4).

## Passo 4 — Validação

1. `scripts/run-sensors.sh workspace/<repo>-<branch> --baseline <pasta da baseline>`: tudo verde.
2. Cobertura por arquivo dos alvos, antes × depois, medida do mesmo jeito do Passo 1.
3. Rode os testes novos algumas vezes seguidas: resultado diferente entre execuções é teste instável; corrija.

## Passo 5 — Entrega

`git push -u origin <branch>` e `gh pr create`. Corpo no formato de `templates/pr-body.md` (seção "Cobertura de
testes"), com a cobertura antes × depois, os alvos deixados de fora e as suspeitas de bug encontradas.

## Critérios de parada

- Testar exige alterar código de produção → pare e confirme com o usuário.
- Medir cobertura exige dependência nova no projeto e não há pedido → meça sem salvar ou reporte.
- Mesmo sensor falhando 3 vezes (o `run-sensors.sh` marca 🛑 e sai com 4) → pare, reverta o passo atual, reporte.
