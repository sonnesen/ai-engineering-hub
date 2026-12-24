# GitHub Copilot CLI: diagnóstico dos hooks

Diagnóstico de 2026-12-24 com o Copilot CLI 1.0.129 no Linux (issue #72). Refaça-o ao atualizar o Copilot: nada
aqui é conferido pelo CI contra o Copilot real. O uso no dia a dia está no `README.md`.

## Resultado

| Pergunta | Resposta observada |
|---|---|
| Lê `.claude/settings.json`? | Sim, só em pasta confiável; sem confiança, avisa e pula os hooks do repositório |
| Define `CLAUDE_PROJECT_DIR`? | Sim (e `COPILOT_PROJECT_DIR`) |
| Entende `hookSpecificOutput.permissionDecision`? | Sim, `deny` e `ask` |
| `ask` no modo interativo | Abre "Hook permission request" com o motivo |
| `ask` em `-p` e autopilot | Negado: não há quem aprove |
| `cwd` do evento depois de `cd` | Cada chamada de shell começa na raiz da sessão, e o `cwd` acompanha |
| Shell `async` com `write_bash` (envia texto a um processo aberto) | A ferramenta não existia em `-p`; no modo interativo, **não verificado** |
| Carrega o `AGENTS.md`? | Sim |

Não testados (vêm da [referência de hooks](https://docs.github.com/en/copilot/reference/hooks-reference)): erro do
hook nega a chamada; **timeout não nega**.

## Payloads

Evento `PreToolUse`, com `hook_event_name`, `session_id`, `timestamp`, `cwd`, `tool_use_id`, `tool_name` (nomes do
Claude) e `tool_input`:

| Ferramenta do Copilot | `tool_name` | `tool_input` |
|---|---|---|
| shell | `Bash` | `{"command": "echo ok", "description": "..."}` |
| create | `Write` | `{"path": "/caminho/new.txt", "file_text": "hello"}` |
| edit | `Edit` | `{"path": "/caminho/a.txt", "old_str": "um", "new_str": "dois"}` |
| apply_patch (modelos GPT) | `Edit` | a string do patch, de `*** Begin Patch` a `*** End Patch` |

`.claude/hooks/hub_guardrails/copilot.py` traduz os três últimos.
