# Manutenção do próprio Hub (AGENTS.md §6)

Leia este guia quando a tarefa for evoluir o Hub (guias, workflows, scripts, hook ou o `AGENTS.md`) e não um
repositório alvo.

## Onde e como trabalhar

- Trabalhe direto na pasta do Hub; não use `workspace/` (o `scripts/prepare-workspace.sh` recusa o próprio Hub).
- Antes de editar, a mudança precisa de uma issue no próprio Hub, aberta em **In progress**
  (`docs/issue-flow.md`). Sem `prepare-workspace.sh` aqui, confira o status pelo comando do guia.
- Crie uma branch **antes** de editar (`docs/<N>-...`, `feat/<N>-...`, `fix/<N>-...`); nunca commite em `master`
  (o hook nega escrita no Hub em branch protegida). O PR leva `Closes #<N>`.
- A entrega é por commit semântico e PR, como na §3 do `AGENTS.md`. O merge só acontece com confirmação do
  usuário (§4).
- A exceção vale só para a pasta do Hub: os demais repositórios de `$LOCAL_REPOS_DIR` continuam intocáveis.
- Edite o hook (`.claude/hooks/`) e os settings (`.claude/settings*.json`) só com Write/Edit, que passam pela
  confirmação do usuário. Script (Python, Node...) rodado pelo Bash para editá-los contorna essa confirmação;
  o hook pede confirmação quando o código inline cita esses caminhos, mas não pega todos os casos.

## Validação

- Rode `scripts/test.sh` antes de abrir o PR e mantenha-o verde (o CI roda o mesmo em cada PR).
- Mudança de comportamento em `scripts/` ou no hook exige teste novo ou ajustado em `tests/`.
- Mudanças em `scripts/` também são validadas em modo somente leitura contra repositórios reais.
- Registre a evidência no PR.

## Registro de falhas

- O Hub cresce por catraca: cada falha observada do harness (o agente fez o que não devia, ou uma regra travou
  trabalho legítimo) vira uma defesa permanente. Registre a falha, a defesa e o teste em `docs/failure-log.md`,
  no mesmo PR da correção.
- Não crie regra ou hook sem uma falha que o justifique. Ideias sem falha vão para "Defesas aguardando falha".
- Ao adotar um modelo novo, siga o roteiro de obsolescência do mesmo arquivo.

## Publicação

O Hub é um repositório público, e os PRs e o histórico também são públicos. Em documentos, exemplos, falhas
registradas, commits e corpos de PR:

- não cite repositórios privados do usuário nem detalhes deles (arquivos, achados de auditoria, estrutura).
  Use um repositório público ou uma descrição neutra (ex.: "um monorepo privado");
- não use caminhos ou dados pessoais da máquina (ex.: `/home/<usuário real>`). Use `~/projects` ou
  `/home/usuario`;
- na dúvida sobre a visibilidade de um repositório, confira com `gh repo view <dono>/<repo> --json visibility`.

## Coerência

- Mantenha `AGENTS.md`, `README.md`, `stacks/`, `workflows/`, `docs/` e `scripts/` coerentes entre si.
  O `tests/check-docs.sh` confere parte disso.
- `CLAUDE.md` é symlink para `AGENTS.md`: não o substitua por um arquivo comum.
- O `AGENTS.md` é lido em toda sessão e tem limite de tamanho, conferido pelo `tests/check-docs.sh`.
  Detalhes vão para `stacks/`, `workflows/`, `docs/` ou `README.md`, e o `AGENTS.md` aponta para eles.
- As seções do `AGENTS.md` são citadas pelo hook, pelos scripts e pelos testes (ex.: "AGENTS.md §4").
  Ao renumerar uma seção, atualize todas as citações.
