# Fluxo de issues (AGENTS.md §3)

**Regra:** nenhum código é implementado sem uma issue **aberta e com status In progress**. Vale para todos os
workflows que alteram código e para a manutenção do próprio Hub (§6). A exceção é a auditoria
(`workflows/repo-audit.md`), que é só leitura: ela dispensa issue, e cada achado que o usuário quiser tratar
vira uma issue nova, que segue este fluxo.

O fluxo usa o **status nativo de issue** do GitHub (public preview), não o GitHub Projects. Referência:
[About issue statuses](https://docs.github.com/en/issues/tracking-your-work-with-issues/learning-about-issues/about-issue-statuses).

## Status e quem move

| Status | Quem move | Quando |
|---|---|---|
| Draft | agente | cria a issue com `templates/issue.md` para o usuário revisar |
| Backlog | agente | **só** depois da aprovação do usuário |
| Todo | GitHub / usuário | ao atribuir alguém ou priorizar (opcional) |
| In progress | agente | **antes** de começar a implementar: só aqui o código começa |
| In review | GitHub | PR pronto para revisão ligado por `Closes #<N>` |
| Done | GitHub | merge do PR (fecha a issue como concluída) |
| Not planned | agente, com confirmação | tarefa abortada e descartada pelo usuário |

O GitHub só muda status sozinho para a frente, em issue aberta: atribuir uma pessoa leva a Todo; ligar um PR
em rascunho, a In progress; ligar um PR pronto, a In review. Toda issue nova nasce em **Backlog**: o agente
define Draft logo após criar.

Tarefa interrompida e retomável: a issue fica em In progress, com o handoff (§1). Tarefa abortada: volte a
issue para Todo, ou para Not planned se o usuário decidir descartá-la.

## Passo a passo

1. Crie a issue com `templates/issue.md`, mostre o texto ao usuário e, com a confirmação dele, publique-a e
   defina **Draft**.
2. O usuário revisa. Ajustes pedidos → edite a issue (`gh issue edit`). Aprovada → mova para **Backlog**.
3. Com o pedido para começar, mova para **In progress** e prepare o workspace com a issue:
   `scripts/prepare-workspace.sh <repo> <tipo>/<N>-<descricao-curta> --issue <N>`. O script consulta a issue
   e recusa se ela não estiver aberta em In progress (ou se a consulta falhar). Branches `audit/...` dispensam.
4. O corpo do PR leva `Closes #<N>` (`templates/pr-body.md`): o GitHub move a issue para In review e, no
   merge, para Done.

Na manutenção do Hub não há `prepare-workspace.sh`: confira o status com o comando da seção abaixo antes de
criar a branch `<tipo>/<N>-<descricao-curta>`.

## Comandos

O `gh` ainda não tem comando para status de issue; use a API GraphQL. Os status disponíveis e seus IDs são
por repositório:

```bash
# Status do repositório (nome e ID)
gh api graphql -f query='query($o:String!,$r:String!){repository(owner:$o,name:$r){planningStatuses(first:20){nodes{id name}}}}' \
  -f o=<dono> -f r=<repo> --jq '.data.repository.planningStatuses.nodes[] | "\(.id)\t\(.name)"'

# Estado e status de uma issue, e o ID dela
gh api graphql -f query='query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){issue(number:$n){id state status{name}}}}' \
  -f o=<dono> -f r=<repo> -F n=<N> --jq '.data.repository.issue'

# Mudar o status
gh api graphql -f query='mutation($i:ID!,$s:ID!){setIssueStatus(input:{issueId:$i,statusId:$s}){issue{number status{name}}}}' \
  -f i=<ID da issue> -f s=<ID do status> --jq '.data.setIssueStatus.issue'
```

Confira o resultado de cada mudança (o comando devolve o status novo).

## Exceções e casos especiais

- **Repositório alvo com fluxo próprio** (modelos em `.github/ISSUE_TEMPLATE/`, labels ou status combinados no
  `CONTRIBUTING.md`): ele prevalece sobre `templates/issue.md`, mas a regra de issue em In progress continua.
- **Repositório sem status de issue** (lista de `planningStatuses` vazia, repositório arquivado ou sem
  permissão de alterar status): não presuma; reporte ao usuário e confirme como seguir.
- **Issue de outro repositório** (ex.: a tarefa nasce numa issue central): o `prepare-workspace.sh` só consulta
  issues do próprio repositório alvo. Proponha ao usuário uma issue no repositório alvo que cite a central.
