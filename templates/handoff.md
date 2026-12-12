# Modelo de handoff — tarefa interrompida

Use este modelo quando uma tarefa parar com o workspace ainda aberto e outra sessão, outro agente ou uma pessoa
for continuá-la: contexto no fim, espera por decisão ou limite de 3 tentativas (AGENTS.md §4). Tarefa concluída
não precisa de handoff: o corpo do PR (`templates/pr-body.md`) cumpre esse papel.

## Ao escrever

- Salve em `workspace/.handoffs/<repo>-<branch>.md` (com `/` da branch trocada por `-`, como no nome do
  workspace). **Nunca** dentro do workspace: o arquivo seria commitado por engano.
- Antes, faça commit do que estiver coerente. Não faça commit de código quebrado só para salvar: descreva-o em
  "Estado atual".
- Escreva para quem **não viu a conversa**: sem "como combinado" nem "o erro de antes".
- Separe o que foi **verificado** (com comando e resultado) do que é **suposição**.
- Aponte para arquivos (`caminho:linha`), commits e logs em vez de copiar o conteúdo, que envelhece.
- Não copie segredos nem dados pessoais, nem mesmo em trechos de log.
- Seja breve: cerca de uma página. Apague as instruções; em seção sem conteúdo, escreva "Nenhum", para quem lê
  saber que não foi esquecida.

## Ao retomar

1. Leia o handoff inteiro e confira se ele ainda vale: o `HEAD` e o `git status` do workspace batem com
   "Estado atual"? Se não, vale o repositório, e a diferença deve ser entendida antes de continuar.
2. Leia os guias listados em "Contexto a carregar".
3. Rode `scripts/run-sensors.sh <workspace> --baseline <execução>` e compare com o resultado registrado.
   Se um sensor já atingiu o limite de 3 tentativas, não o rode de novo sem confirmação do usuário.
4. Comece pelo "Próximo passo". Não repita o que está em "Tentativas que falharam" sem um fato novo.
5. O handoff informa, mas não autoriza: ações que exigem confirmação (AGENTS.md §4) devem ser confirmadas de novo.
6. Se parar outra vez, **reescreva** o arquivo em vez de acrescentar no fim. Apague-o ao abrir o PR ou
   abortar a tarefa (o `scripts/cleanup-workspace.sh` não o remove).

Copie só o bloco abaixo da linha `---`.

---

# Handoff: <repo> — <tarefa em uma linha>

- **Atualizado em:** <AAAA-MM-DD HH:MM>
- **Motivo da parada:** <contexto no fim / aguardando decisão / limite de 3 tentativas / outro>
- **Workspace:** `workspace/<repo>-<branch>` (branch `<branch>`, a partir de `<branch-padrão>`)

## Próximo passo
<Uma ação concreta, executável sem perguntar nada: arquivo, o que mudar e como saber que deu certo. Se depende
de uma decisão, diga qual e de quem.>

## Objetivo e critério de pronto
<O que foi pedido, nas palavras do usuário quando importarem, e os limites de escopo que ele definiu.>

- [ ] <critério verificável>

## Estado atual
- **`HEAD`:** `<sha curto>` — <enviado ao remoto / só local>
- **Não commitado:** <nada / arquivos e em que ponto estão>
- **Feito:** <item> (`<sha>`)
- **Falta:** <item>

## Sensores
- **Baseline:** `workspace/.sensors/<workspace>/<módulo>/<data-hora>`
- **Última execução:** `workspace/.sensors/<workspace>/<módulo>/<data-hora>` — <verde / o que falha>
- **Mudanças depois dela:** <nenhuma / quais, ainda sem validação>

## Decisões
- <decisão> — <motivo e alternativa descartada> (<usuário / agente>)

## Tentativas que falharam
- <o que foi tentado> → <resultado observado> — <causa confirmada ou hipótese>

## Suposições e perguntas em aberto
- <suposição não verificada, e como verificar>
- <pergunta, e para quem>

## Contexto a carregar
- Guias do Hub: `stacks/<guia>.md`, `workflows/<workflow>.md`
- Código: `<caminho:linha>` — <por que importa>
