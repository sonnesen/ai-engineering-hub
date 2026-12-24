# Registro de falhas do harness

O Hub evolui como uma catraca: cada falha observada vira uma defesa permanente (regra, hook, checagem de script
ou teste), e cada defesa aponta a falha que a justifica. Este registro guarda esse vínculo. Ele serve para:

- saber por que cada guardrail existe antes de mudá-lo ou removê-lo;
- reavaliar as defesas quando o modelo ou o Claude Code mudam (roteiro no fim);
- evitar defesas especulativas: uma regra nova entra quando há uma falha que a motive.

## Como registrar

Ao corrigir uma falha do harness (o agente fez algo que não devia, ou uma regra travou trabalho legítimo),
acrescente uma linha em **Falhas observadas**, no mesmo PR da correção. Use a data da observação, a falha em uma
frase, a defesa criada e o teste que a fixa. Correções de estilo (ex.: avisos do shellcheck) não entram.

Ao criar um módulo novo em `.claude/hooks/hub_guardrails/`, acrescente-o em **Defesas por módulo do hook**.
O `tests/check-docs.sh` confere que todo módulo aparece aqui.

## Falhas observadas

| Data | Falha observada | Defesa | Coberta por |
|---|---|---|---|
| 2026-12-03 | Com `--yes`, o `cleanup-workspace.sh` removia o workspace com alterações e commits não enviados, e o trabalho se perdia | Cleanup recusa trabalho pendente; descarte só com `--force` (que o hook faz pedir confirmação) | `tests/cleanup_test.sh`: `test_worktree_com_alteracao_e_recusada_mesmo_com_yes`, `test_clone_com_stash_e_recusado` |
| 2026-12-04 | O hook e o prepare ignoravam em silêncio linhas do `.env` com `export`, aspas simples ou comentário no fim | Leitura única do `.env` com aviso do que é ignorado | `tests/prepare_test.sh`: `test_env_aceita_export_aspas_simples_e_espacos`, `test_env_avisa_chave_desconhecida_e_linha_invalida` |
| 2026-12-04 | `git push origin HEAD` (ou `@`) estando em `main` passava pelo hook; `--mirror` também | `HEAD`/`@` resolvidos para a branch atual; `--mirror` negado; `--all` pede confirmação | `tests/test_guardrails.py`: `test_push_de_head_estando_em_main_e_negado`, `test_push_mirror_e_negado` |
| 2026-12-04 | Em repositórios cuja branch padrão é `develop`, commit e push nela passavam | Branch protegida inclui a padrão do remoto (`<remote>/HEAD`) | `tests/test_guardrails.py`: `test_commit_na_branch_padrao_develop_e_negado` |
| 2026-12-04 | `source` de uma lib em zsh quebrava adiante com erro obscuro | Libs param com mensagem clara fora do bash | `tests/detect_stack_test.sh`: `test_detect_stack_fora_do_bash_para_com_mensagem` |
| 2026-12-04 | O hook não protegia a si mesmo, não barrava segredos no commit e `GIT_DIR`/`--work-tree` escapavam da regra dos repositórios locais | Editar hook/settings pede confirmação; commit com segredo é negado sem mostrar o valor; regras de git valem para o repositório apontado | `tests/test_guardrails.py`: `test_editar_hook_ou_settings_pede_confirmacao`, `test_commit_com_segredo_no_conteudo_e_negado_sem_repetir_o_valor`, `test_git_com_git_dir_de_repo_local_e_negado` |
| 2026-12-04 | O `-C` de um `git` vazava para os comandos seguintes da mesma linha | Contexto de diretório por segmento de comando | `tests/test_guardrails.py`: `test_git_c_nao_vaza_para_os_comandos_seguintes` |
| 2026-12-04 | Corpo de PR enviado por heredoc com a linha `git push origin master` era negado como push, travando a entrega | Corpo de heredoc é texto, salvo quando um shell o executa | `tests/test_guardrails.py`: `test_corpo_de_heredoc_nao_e_lido_como_comando`, `test_heredoc_executado_por_shell_ou_sem_fim_continua_verificado` |
| 2026-12-04 | `git switch -c feat/x && git commit` partindo da `master` era negado; `git switch main && git commit` passava | Troca de branch anterior no mesmo comando é considerada | `tests/test_guardrails.py`: `test_criar_branch_e_commitar_no_mesmo_comando_segue`, `test_troca_de_branch_que_nao_libera_continua_negada` |
| 2026-12-05 | O prepare criava workspace na branch padrão do remoto (ex.: `develop`); o erro só aparecia no commit | Prepare recusa a branch padrão nos dois modos | `tests/prepare_test.sh`: `test_worktree_recusa_a_branch_padrao_do_remoto`, `test_clone_recusa_a_branch_padrao_e_descarta_o_clone` |
| 2026-12-05 | `feat/a-b` e `feat-a/b` geravam a mesma pasta, e o prepare sugeria um cleanup que apagaria o workspace da outra branch | Prepare recusa a colisão; cleanup só remove o workspace da branch informada | `tests/prepare_test.sh`: `test_worktree_recusa_branch_que_colide_com_workspace_existente`; `tests/cleanup_test.sh`: `test_repo_branch_recusa_workspace_de_outra_branch_com_mesma_pasta` |
| 2026-12-05 | O pedido de confirmação de `git push origin --delete <branch> 2>&1 \| grep ...` dizia "apagar a branch remota '2>&1'" (visto no registro de auditoria) | Redirecionamentos não são argumentos do git | `tests/test_guardrails.py`: `test_redirecionamento_nao_e_lido_como_branch_no_push` |
| 2026-12-05 | Ao investigar a falha acima: redirecionamento colado escondia o alvo, e `git push origin main>/dev/null` e `echo x>/outro-repo/arq` passavam pelo hook | Redirecionamentos colados são separados antes de ler o comando | `tests/test_guardrails.py`: `test_push_com_redirecionamento_colado_continua_verificado`, `test_escrita_via_bash_em_repo_local_e_negada` |
| 2026-12-05 | Na auditoria de um monorepo privado (npm workspaces com TypeScript só em `server/` e `web/`), o `prepare` detectou `javascript` e indicou o guia errado; o agente percebeu ao conferir os manifestos | Em workspaces, a detecção procura TypeScript nos pacotes; o plano não roda `tsc --noEmit` sem `tsconfig.json` na raiz | `tests/detect_stack_test.sh`: `test_typescript_em_npm_workspaces_pela_dependencia_dos_pacotes`, `test_typescript_em_pnpm_workspace_pelo_tsconfig_dos_pacotes`; `tests/run_sensors_test.sh`: `test_plano_typescript_sem_typecheck_nem_tsconfig_na_raiz` |
| 2026-12-05 | A auditoria de um monorepo privado recomendou cobrir um módulo do front-end com testes, mas nenhum workflow atendia esse trabalho: o pedido "corrija seguindo `workflows/bugfix.md`" exigiria um bug e um teste vermelho que não existiam, e o agente parou em vez de forjar uma correção | `workflows/test-coverage.md` (lacuna de testes sem defeito, sem mudar produção); o `bugfix.md` manda para ele quando não há defeito; o `repo-audit.md` aponta os achados de teste para ele | `tests/check-docs.sh`: verificações 2, 4 e 6 (coerência dos documentos; não há teste de comportamento) |
| 2026-12-05 | Na auditoria de um monorepo privado (worktree nova, `.nvmrc` = 24, shell no Node 26), o `run-sensors.sh` rodou sem `node_modules` e com o Node do PATH: a tabela dizia "indisponível (comando não encontrado)" nos 5 sensores, e nas execuções seguintes o agente precisou de `nvm use` manual para não validar no Node errado | Sem `node_modules` (procurado até a raiz do workspace), os sensores de Node ficam "não executado" com o comando de instalação e não contam no limite de tentativas; a versão de `.nvmrc`/`.node-version` é usada via nvm, ou o resumo avisa; o resumo registra o Node usado | `tests/run_sensors_test.sh`: `test_sem_node_modules_nao_executa_e_indica_a_instalacao`, `test_nao_executado_nao_conta_para_o_limite`, `test_modulo_usa_node_modules_e_nvmrc_da_raiz_do_workspace`, `test_usa_a_versao_do_nvmrc_via_nvm`, `test_versao_divergente_sem_nvm_avisa_no_resumo` |
| 2026-12-06 | Rodado via `! comando` no Claude Code (sem terminal), o `cleanup-workspace.sh` dizia só "Cancelado." e saía com 0; o usuário repetiu o comando sem saber por que não removia | Sem entrada para a confirmação, o cleanup falha (saída 1) e indica o `--yes` | `tests/cleanup_test.sh`: `test_sem_entrada_para_confirmar_falha_e_indica_yes` |
| 2026-12-07 | Na auditoria do `ai-immersive-reader`, o `run-sensors.sh` marcou Formatação como "não configurado (sem Prettier configurado)" num projeto que formata com Biome, e o relatório apontaria um sensor ausente que existe | Biome (`biome.json[c]` ou `@biomejs/biome`) vira o sensor `biome format .`; formatter desligado é registrado como tal | `tests/run_sensors_test.sh`: `test_biome_conta_como_formatacao`, `test_biome_so_na_dependencia_ou_so_em_jsonc`, `test_biome_com_formatter_desligado_nao_e_sensor` |
| 2026-12-09 | Na auditoria do `core-trade-app`, o `prepare` classificou o módulo `keycloak-user-storage` (SPI Java pura do Keycloak) como `java-quarkus` porque o `pom.xml` cita "quarkus" só em comentários, e indicou o guia errado; o agente percebeu ao ler o POM | A detecção de framework ignora comentários dos arquivos de build (`<!-- -->`, `/* */`, `//`, `#`) | `tests/detect_stack_test.sh`: `test_framework_so_em_comentario_xml_nao_conta`, `test_framework_so_em_comentario_gradle_toml_ou_properties_nao_conta`, `test_framework_fora_do_comentario_continua_detectado` |
| 2026-12-07 | Depois da auditoria do `ai-immersive-reader`, o usuário pediu para apagar a branch `audit/2026-12-07`; o `cleanup-workspace.sh` a preservou e sugeriu `git -C <repo local> branch -d`, que o hook nega ao agente (AGENTS.md §1), e a branch ficou para o usuário apagar à mão | `cleanup-workspace.sh --delete-branch`: apaga a branch local só se todos os commits dela estão em algum remoto e ela não é protegida, inclusive com `<repo> <branch>` depois que o workspace já foi removido; `repo-audit.md` e `list-workspaces.sh` passam a usá-lo | `tests/cleanup_test.sh`: `test_delete_branch_*`, `test_sem_delete_branch_preserva_e_sugere_a_flag`; `tests/list_workspaces_test.sh`: `test_worktree_limpa_com_pr_mergeado_e_removivel`, `test_pr_fechado_sem_merge_preserva_a_branch_na_sugestao` |
| 2026-12-09 | Na revisão para tornar o Hub público, o agente achou o nome de um repositório privado do usuário e detalhes da auditoria dele (arquivo, número do achado, estrutura) no README, no failure-log, no `workflows/test-coverage.md` e em 5 descrições de PR; ele mesmo os tinha escrito ao registrar falhas e exemplos. Os PRs antigos também traziam o caminho pessoal da máquina (`/home/<usuário>`). Não havia segredos | Menções trocadas por exemplos públicos ou neutros (#59); descrições de PR editadas e versões antigas apagadas pelo usuário; regra "Publicação" em `docs/hub-maintenance.md`; o GitHub passou a exigir PR e os 3 jobs do CI na `master` (inclusive para administradores) e a bloquear push com segredo (secret scanning com push protection) | `docs/hub-maintenance.md` (regra de revisão; não há teste automatizado: a visibilidade dos repositórios só se confere no GitHub). O histórico de commits ainda cita o repositório |
| 2026-12-10 | Num bugfix do `core-trade-app`, o agente criou o workspace, emendou a investigação (ambiente descartável, leitura do código) e escreveu testes e correção sem rodar a baseline; só percebeu ao validar, quando o `run-sensors.sh` não tinha execução anterior. O PR usou baselines do mesmo commit medidas em outros workspaces, declarando isso | A primeira execução de um workspace/módulo que já encontra commits além de `origin/HEAD` ou arquivos não commitados na pasta avisa no stderr e no resumo (que vai para o PR) que não serve de baseline e grava `alterado.txt`; usar essa execução como `--baseline` repete o aviso | `tests/run_sensors_test.sh`: `test_primeira_execucao_com_commit_avisa_que_nao_serve_de_baseline`, `test_primeira_execucao_com_arquivo_nao_commitado_avisa`, `test_primeira_execucao_sem_mudancas_nao_avisa`, `test_execucoes_seguintes_com_mudancas_nao_avisam`, `test_mudanca_em_outro_modulo_nao_conta`, `test_usar_execucao_alterada_como_baseline_repete_o_aviso` |
| 2026-12-15 | Depois do merge de um bugfix no `hexagonal-live` (público), o usuário pediu para apagar a branch remota. O workspace já tinha sido removido no fim da entrega, e o agente rodou `git push origin --delete <branch>` na pasta local do repositório; o hook negou por AGENTS.md §1, o agente parou (§4: não contornar negação) e a branch ficou para o usuário apagar à mão. O caminho previsto existia (`gh api -X DELETE repos/<dono>/<repo>/git/refs/heads/<branch>` fora das pastas locais, que o hook só faz pedir confirmação), mas nem a mensagem de negação nem os workflows o indicam | A negação de `git push --delete` (ou `:<branch>`) num repositório local mostra o `gh api -X DELETE repos/<dono>/<repo>/git/refs/heads/<branch>` a rodar da pasta do Hub, com o dono e o repositório lidos do remoto, e avisa que o hook pede confirmação. A opção no `cleanup-workspace.sh` ficou de fora: a mensagem basta para a falha observada | `tests/test_guardrails.py`: `test_push_delete_em_repo_local_e_negado_e_aponta_o_gh_api`, `test_push_delete_em_repo_local_sem_remoto_github_usa_marcadores`, `test_push_comum_em_repo_local_nao_sugere_gh_api`, `test_gh_api_com_efeito_irreversivel_pede_confirmacao` |
| 2026-12-15 | Ao implementar uma defesa no hook a pedido do usuário, o agente editou `.claude/hooks/hub_guardrails/git.py` com um script Python (heredoc) rodado pelo Bash, e o hook não pediu a confirmação que exige para mudanças em si mesmo: a autoproteção só vê Write/Edit, `sed -i` e redirecionamentos. A edição era a pedida e ficou visível no diff do PR; o agente só notou depois e avisou o usuário | Comando Bash que roda um interpretador (`python`, `node`, `perl`, `ruby`, `php`, `deno`, `bun`) com código inline (`-c`, `-e`, `-`, heredoc ou pipe) e cita `.claude/hooks/` ou `.claude/settings` pede confirmação; rodar um script ou módulo do hook segue. Regra em `docs/hub-maintenance.md`: hook e settings só com Write/Edit. Limite: caminho montado em partes (`os.path.join`) ou vindo de variável escapa | `tests/test_guardrails.py`: `test_interpretador_com_codigo_inline_citando_hook_ou_settings_pede_confirmacao`, `test_interpretador_sem_codigo_inline_ou_sem_citar_o_hook_segue` |
| 2026-12-24 | No diagnóstico do Copilot CLI (issue #72), o hook rodava, mas lia só `file_path`: `create` e `edit` (`path`) passavam em silêncio, inclusive para repositórios locais, e `apply_patch` (string) quebrava o hook | Escritas do Copilot traduzidas para o formato do Claude; o que não é reconhecido pede confirmação; `doctor.sh` confere | `tests/test_guardrails.py`: `test_copilot_create_e_edit_seguem_as_regras_de_caminho`, `test_patch_segue_as_regras_de_caminho`, `test_escrita_que_o_hook_nao_entende_pede_confirmacao`; `tests/doctor_test.sh`: `test_copilot_com_hook_que_ignora_o_patch_e_erro` |

## Defesas por módulo do hook

Origem "preventiva" significa que a regra veio do desenho inicial do Hub, sem falha registrada. Essas são as
primeiras candidatas a revisão no roteiro de obsolescência.

| Módulo (`.claude/hooks/hub_guardrails/`) | O que impõe | Origem |
|---|---|---|
| `core.py` | Caminhos, branches protegidas, `decide()`/`emit()` | Preventiva; branch padrão do remoto em 2026-12-04 |
| `copilot.py` | Traduz as escritas do Copilot CLI (`create`, `edit`, `apply_patch`) para as mesmas regras | 2026-12-24 |
| `files.py` | Escrita de arquivos: Hub em branch protegida, repositórios locais, hook e settings | Preventiva; autoproteção em 2026-12-04 |
| `markers.py` | Marcadores que desligam sensores pedem confirmação (§4) | Preventiva |
| `changes.py` | CI, migrations, contratos e dependências novas pedem confirmação (§4) | Preventiva |
| `shell.py` | Leitura de segmentos, heredocs e redirecionamentos | Heredoc em 2026-12-04; redirecionamento colado em 2026-12-05; código inline citando o hook em 2026-12-15 |
| `git.py` | Push/commit em branch protegida, `--force`, `--mirror`, git em repositórios locais | Preventiva; `HEAD`/`@`, `GIT_DIR`, troca de branch em 2026-12-04; redirecionamento nos argumentos em 2026-12-05; caminho do `gh api` na negação de `push --delete` em 2026-12-15 |
| `commit_secrets.py` | Commit com segredos | 2026-12-04 |
| `commands.py` | `gh` com efeito externo, cleanup `--force`, pular testes, pacotes novos, limite de tentativas | Preventiva |
| `bash.py` | Aplica as regras a cada segmento de comando | Preventiva |

## Defesas aguardando falha

Defesas consideradas e **não** adotadas por falta de falha observada. Elas entram quando a falha acontecer.

- **Hook `Stop` que confere sensores verdes antes de encerrar.** Entra se um PR for aberto com sensor vermelho
  sem a falha estar declarada no corpo.
- **Hook que exige issue em In progress antes de editar.** Hoje a regra está no `AGENTS.md` §3 e no
  `prepare-workspace.sh` (`--issue`), que não cobre a manutenção do Hub. Entra se o agente editar código sem
  issue ativa.
- **Hook `PostToolUse` que roda testes após cada edição.** Os sensores levam minutos, e a validação já é exigida
  pela §3. Entra se o agente acumular várias edições quebradas antes de rodar os sensores.

## Roteiro de obsolescência

Rode este roteiro ao adotar um modelo novo ou uma versão do Claude Code que muda hooks ou permissões, ou a cada
trimestre:

1. Para cada linha das tabelas acima, confirme que a falha ainda é possível (o modelo ainda tenta? o Claude Code
   já bloqueia sozinho?).
2. Para cada defesa preventiva, procure algum caso que ela pegou. A fonte principal é o registro de auditoria
   do hook, `workspace/.logs/guardrails.jsonl` (mais `guardrails.jsonl.1`, se houver), com uma linha por decisão
   `deny`/`ask`. Para contar as decisões por motivo:

   ```bash
   cat workspace/.logs/guardrails.jsonl* | python3 -c 'import collections, json, sys
   c = collections.Counter((r["decision"], m) for r in map(json.loads, sys.stdin) for m in r["reasons"])
   for (d, m), n in c.most_common(): print(n, d, m)'
   ```

   Complemente com os PRs e as sessões recentes. Uma regra que nunca aparece no registro nem em incidente é
   candidata a remoção. Um `ask` muito frequente indica atrito. O registro não diz se o usuário aprovou a
   confirmação, então confirme com ele antes de afrouxar a regra.
3. Remova uma defesa de cada vez, em PR próprio, com a justificativa e o teste ajustado. Registre a remoção aqui.
