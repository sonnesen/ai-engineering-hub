#!/usr/bin/env bash
# =============================================================================
# doctor.sh — confere se o ambiente atende aos pré-requisitos do Hub.
#
# Somente leitura. Verifica:
#   - bash >= 4 (mapfile, declare -A), timeout e realpath (usados pelos scripts);
#   - git >= 2.31 (scripts/lib/require-git.sh);
#   - gh instalado e autenticado (clone sob demanda, PRs; --no-gh pula a autenticação);
#   - python3 >= 3.9 e se o hook de guardrails responde: sem ele, o Claude Code segue
#     SEM os guardrails, em silêncio (o hook é fail-open). Abaixo de 3.11, avisa que
#     pyproject.toml, Pipfile e *.versions.toml não são verificados (sem tomllib);
#   - LOCAL_REPOS_DIR e GITHUB_OWNER (scripts/lib/config.sh, inclusive avisos do .env);
#   - com o copilot instalado: se o hook entende as escritas dele e se o Hub é pasta confiável;
#   - shellcheck (só para manter o Hub: scripts/test.sh).
#
# Uso:
#   scripts/doctor.sh [--no-gh]
#
# Saída: 0 sem erros (avisos não contam); 1 se algum pré-requisito falhou.
# =============================================================================
set -uo pipefail

HUB_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOK="$HUB_ROOT/.claude/hooks/guardrails.py"
PYTHON_MIN="3.9" PYTHON_TOMLLIB="3.11" BASH_MIN=4

CHECK_GH_AUTH=true
case "${1:-}" in
  "") ;;
  --no-gh) CHECK_GH_AUTH=false ;;
  -h|--help) sed -n '/^# Uso:/,/^# Saída/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' | sed '$d'; exit 0 ;;
  *) echo "Uso: $(basename "$0") [--no-gh]" >&2; exit 2 ;;
esac

errors=0 warnings=0
ok()   { printf '  \033[1;32mok\033[0m     %s\n' "$*"; }
avisa() { printf '  \033[1;33maviso\033[0m  %s\n' "$*"; warnings=$((warnings + 1)); }
erro() { printf '  \033[1;31mERRO\033[0m   %s\n' "$*"; errors=$((errors + 1)); }
section() { printf '\n\033[1;34m%s\033[0m\n' "$*"; }

# As libs avisam e encerram por estas funções; aqui viram linhas do relatório.
warn() { avisa "$*"; }
die()  { erro "$*"; return 1; }

# shellcheck source=lib/require-git.sh
source "$HUB_ROOT/scripts/lib/require-git.sh"

# --- Shell e utilitários ------------------------------------------------------
section "Shell e utilitários"
if (( BASH_VERSINFO[0] >= BASH_MIN )); then
  ok "bash $BASH_VERSION"
else
  erro "bash $BASH_VERSION é antigo demais: os scripts usam mapfile e declare -A (bash >= $BASH_MIN). No macOS: brew install bash."
fi
for tool in timeout realpath; do
  if command -v "$tool" >/dev/null 2>&1; then
    ok "$tool"
  else
    erro "$tool não encontrado (coreutils): o run-sensors.sh e o cleanup-workspace.sh dependem dele."
  fi
done

# --- git ----------------------------------------------------------------------
section "git"
if command -v git >/dev/null 2>&1; then
  before=$errors
  require_git
  [[ $errors -eq $before ]] && ok "$(git --version)"
else
  erro "git não encontrado. Instale o git >= $GIT_MIN_VERSION."
fi

# --- GitHub CLI ---------------------------------------------------------------
section "GitHub CLI"
if ! command -v gh >/dev/null 2>&1; then
  erro "gh não encontrado: necessário para o clone sob demanda e para abrir PRs (https://cli.github.com/)."
elif ! $CHECK_GH_AUTH; then
  ok "gh instalado (autenticação não verificada: --no-gh)"
elif gh auth status >/dev/null 2>&1; then
  ok "gh autenticado"
else
  erro "gh não está autenticado: rode 'gh auth login'."
fi

# --- Python e hook de guardrails ------------------------------------------------
section "Python e hook de guardrails"
python_version=""
if command -v python3 >/dev/null 2>&1; then
  python_version="$(python3 -c 'import sys; print("%d.%d" % sys.version_info[:2])' 2>/dev/null || true)"
fi
if [[ -z "$python_version" ]]; then
  erro "python3 não encontrado: o hook não roda e o Claude Code segue SEM os guardrails do AGENTS.md (§1, §4)."
elif ! version_at_least "$python_version" "$PYTHON_MIN"; then
  erro "python3 $python_version é antigo demais para o hook (>= $PYTHON_MIN): os guardrails podem não valer."
else
  if version_at_least "$python_version" "$PYTHON_TOMLLIB"; then
    ok "python3 $python_version"
  else
    avisa "python3 $python_version: sem tomllib (< $PYTHON_TOMLLIB), o hook não verifica dependência nova em pyproject.toml, Pipfile e *.versions.toml."
  fi
  # Evento sintético: um push --force é sempre negado. Sem "deny", o hook não está protegendo.
  # HUB_GUARDRAILS_AUDIT=0: o teste não entra no registro de auditoria.
  event="$(python3 -c 'import json, sys; print(json.dumps({"tool_name": "Bash", "cwd": sys.argv[1],
    "tool_input": {"command": "git push --force origin doctor-check"}}))' "$HUB_ROOT")"
  limit=(); command -v timeout >/dev/null 2>&1 && limit=(timeout 30)
  hook_output="$(printf '%s' "$event" | HUB_GUARDRAILS_AUDIT=0 "${limit[@]}" python3 "$HOOK" 2>&1)"
  if [[ "$hook_output" == *'"permissionDecision": "deny"'* ]]; then
    ok "hook de guardrails responde (git push --force negado)"
  else
    erro "o hook de guardrails não negou um git push --force: os guardrails não estão valendo. Saída: ${hook_output:-<vazia>}"
  fi
fi

# --- Configuração ---------------------------------------------------------------
section "Configuração (.env e padrões)"
# shellcheck source=lib/config.sh
source "$HUB_ROOT/scripts/lib/config.sh"
if [[ -d "$LOCAL_REPOS_DIR" ]]; then
  ok "LOCAL_REPOS_DIR=$LOCAL_REPOS_DIR"
else
  erro "LOCAL_REPOS_DIR=$LOCAL_REPOS_DIR não é uma pasta: ajuste o .env (cp .env.example .env)."
fi
if [[ -n "$GITHUB_OWNER" ]]; then
  ok "GITHUB_OWNER=$GITHUB_OWNER"
else
  avisa "GITHUB_OWNER vazio (sem origin no GitHub e sem .env): o clone sob demanda não funciona; worktrees de repositórios locais sim."
fi

# --- GitHub Copilot CLI (opcional) ----------------------------------------------
# Só quando instalado. O Copilot roda o hook de .claude/settings.json, com outros argumentos nas
# escritas, e pula os hooks do repositório se a pasta não for confiável.
if command -v copilot >/dev/null 2>&1 && [[ -n "$python_version" ]]; then
  section "GitHub Copilot CLI"
  # apply_patch sintético num repositório local: tem de ser negado. Nada é escrito.
  event="$(python3 -c 'import json, sys; print(json.dumps({"tool_name": "Edit", "cwd": sys.argv[1],
    "tool_input": "*** Begin Patch\n*** Add File: %s/doctor-check.txt\n+x\n*** End Patch\n" % sys.argv[2]}))' \
    "$HUB_ROOT" "$LOCAL_REPOS_DIR")"
  hook_output="$(printf '%s' "$event" | HUB_GUARDRAILS_AUDIT=0 python3 "$HOOK" 2>&1)"
  if [[ "$hook_output" == *'"permissionDecision": "deny"'* ]]; then
    ok "hook entende as escritas do Copilot CLI (apply_patch negado)"
  else
    erro "o hook não negou uma escrita no formato do Copilot CLI. Saída: ${hook_output:-<vazia>}"
  fi
  config="${COPILOT_HOME:-$HOME/.copilot}/config.json"
  if python3 -c 'import json, os, sys
text = "".join(l for l in open(sys.argv[1], encoding="utf-8") if not l.lstrip().startswith("//"))
trusted = json.loads(text).get("trustedFolders", [])
sys.exit(os.path.realpath(sys.argv[2]) not in [os.path.realpath(p) for p in trusted])' \
    "$config" "$HUB_ROOT" 2>/dev/null; then
    ok "Hub é pasta confiável para o Copilot CLI"
  else
    avisa "o Hub não está nas pastas confiáveis do Copilot CLI: abra o copilot nele e confirme a confiança. Com -p, use --trust-folder; sem isso os hooks são pulados."
  fi
fi

# --- Manutenção do Hub ----------------------------------------------------------
section "Manutenção do Hub"
if command -v shellcheck >/dev/null 2>&1; then
  ok "shellcheck"
else
  avisa "shellcheck não encontrado: o scripts/test.sh o pula localmente (no CI é obrigatório). sudo apt install shellcheck"
fi

echo
if [[ $errors -gt 0 ]]; then
  printf '\033[1;31m%d erro(s)\033[0m, %d aviso(s).\n' "$errors" "$warnings"
  exit 1
fi
printf '\033[1;32mAmbiente pronto\033[0m (%d aviso(s)).\n' "$warnings"
