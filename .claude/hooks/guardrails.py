#!/usr/bin/env python3
"""Hook PreToolUse do ai-engineering-hub: impõe os guardrails do AGENTS.md.

Lê o evento do Claude Code no stdin e, quando uma regra se aplica, devolve
`hookSpecificOutput.permissionDecision` ("deny" ou "ask") com o motivo.
Sem regra aplicável, não imprime nada e a ferramenta segue o fluxo normal.

O GitHub Copilot CLI roda o mesmo hook (lê .claude/settings.json), com os mesmos nomes de ferramenta
e outros argumentos nas escritas; copilot.py os traduz. Escrita não reconhecida pede confirmação.

Regras:
  Escrita de arquivos (Edit/Write/MultiEdit/NotebookEdit) — AGENTS.md §1 e §6
    - dentro de workspace/                       -> segue; pede confirmação se acrescentar
      marcadores que desligam sensores (@Disabled, it.skip, # type: ignore, eslint-disable...),
      se mexer em CI, migration/schema de banco ou contrato (OpenAPI, proto, GraphQL, Avro...)
      ou se acrescentar dependência a um manifesto (pom, Gradle, package.json, pyproject, Pipfile,
      requirements); trocar a versão de uma dependência existente segue
    - dentro do Hub, fora de workspace/          -> nega se o Hub estiver na branch protegida
    - .claude/hooks/, .claude/settings*.json, .github/hooks/ e
      .github/copilot/settings*.json do Hub      -> pede confirmação (o hook se protege)
    - outro repositório de $LOCAL_REPOS_DIR      -> nega
    - ~/.claude/, ~/.copilot/session-state/ e scratchpad /tmp/claude-* -> segue
    - qualquer outro caminho                     -> pede confirmação
  Bash — AGENTS.md §4
    - git push --force / -f / +refspec / --mirror -> nega (--force-with-lease é permitido)
    - git push --all                             -> pede confirmação
    - git push para branch protegida             -> nega (HEAD/@ resolvidos para a branch atual)
    - git commit em branch protegida             -> nega
    - git commit com segredo no stage (.env, chave privada, token) -> nega
    - GIT_DIR/GIT_WORK_TREE/--git-dir/--work-tree: as regras valem para o repositório apontado
    - apagar branch remota (--delete, :branch)   -> pede confirmação
    - scripts/cleanup-workspace.sh --force         -> pede confirmação (mesmo no allowlist)
    - gh pr merge, gh release create/delete,
      gh repo delete/archive                     -> pede confirmação
    - gh api com método de escrita equivalente (merge de PR, /merges, git/refs PATCH/DELETE,
      rename de branch, contents PUT/DELETE, releases, PATCH/DELETE do repositório,
      mutation GraphQL)                          -> pede confirmação
    - git que altera repositório de $LOCAL_REPOS_DIR (fora do Hub) -> nega (leitura segue)
    - escrita via Bash em $LOCAL_REPOS_DIR (fora do Hub) -> nega
      (heurística: >, >>, tee, rm, mv, cp, ln, touch, mkdir, chmod, sed -i, perl -i, dd of=,
      curl -o/-O, wget, patch, npm|pnpm|yarn|bun version, npm|pnpm pkg set)
  Branch protegida = main, master e a branch padrão do remoto (<remote>/HEAD, ex.: develop).
  Branch atual = a do repositório, ou a de um git switch/checkout anterior no mesmo comando
  (depois de &&; depois de ; ou |, só se a nova for protegida; depois de ||, nunca).
    - adicionar pacote (npm/pnpm/yarn/bun add|install <pacote>, uv/poetry add) -> pede confirmação
    - scripts/run-sensors.sh num workspace cuja última execução atingiu o limite de
      3 tentativas (limite.tsv)                  -> pede confirmação
    - comandos que pulam testes (-DskipTests, gradle -x test, pytest --deselect/--ignore,
      --passWithNoTests, --testPathIgnorePatterns) e git commit/push --no-verify -> pede confirmação

Limitação: a escrita via Bash é detectada por heurística; scripts, interpretadores
(python -c, node -e) e find -delete não são cobertos. CI, migrations e contratos escritos
via Bash pedem confirmação; escrita via Bash num manifesto também (sem como comparar
antes e depois, até uma troca de versão pede confirmação).
O corpo de heredocs é texto (ex.: corpo de PR) e não é lido como comando, exceto quando um
shell o executa (bash <<EOF, cat <<EOF | sh, ssh...) ou o heredoc não fecha.

Auditoria: cada deny/ask é registrado em workspace/.logs/guardrails.jsonl (data, sessão, ferramenta,
pasta, decisão e motivos; nunca o comando nem o conteúdo). Acima de 1 MiB, vira guardrails.jsonl.1.
HUB_GUARDRAILS_AUDIT=0 desliga o registro (o scripts/doctor.sh usa no evento sintético).

Organização: este arquivo só lê o evento e despacha; as regras ficam em hub_guardrails/:
  core.py            caminhos do Hub, $LOCAL_REPOS_DIR, branches protegidas, decide()/emit()/audit()
  copilot.py         traduz as escritas do Copilot CLI (create, edit, apply_patch)
  files.py           roteamento da escrita de arquivos e proteção do próprio hook
  markers.py         marcadores que desligam sensores
  changes.py         CI, migrations, contratos e dependências novas
  shell.py           segmentos de comando, wrappers e alvos de escrita via Bash
  git.py             git: repositório alvo, push, leitura x escrita
  commit_secrets.py  segredos no commit
  commands.py        gh, cleanup --force, testes pulados, adição de pacotes, limite de tentativas
  bash.py            aplica as regras de Bash a cada segmento
"""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from hub_guardrails.bash import check_bash  # noqa: E402
from hub_guardrails.copilot import file_inputs  # noqa: E402
from hub_guardrails.core import emit  # noqa: E402
from hub_guardrails.files import check_file_write  # noqa: E402


def main():
    try:
        event = json.load(sys.stdin)
    except json.JSONDecodeError:
        return
    tool = event.get("tool_name", "")
    tool_input = event.get("tool_input") or {}
    cwd = event.get("cwd") or os.getcwd()
    if tool in ("Edit", "Write", "MultiEdit", "NotebookEdit"):
        for file_input in file_inputs(event.get("tool_input"), cwd):
            check_file_write(file_input, cwd)
    elif tool == "Bash":
        check_bash(tool_input, cwd)
    emit(event)


if __name__ == "__main__":
    main()
