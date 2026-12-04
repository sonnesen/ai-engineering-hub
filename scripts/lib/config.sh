#!/usr/bin/env bash
# =============================================================================
# config.sh — configuração local do Hub: LOCAL_REPOS_DIR e GITHUB_OWNER.
#
# Requer bash. Carregue com `source` depois de definir HUB_ROOT e warn(); define as
# variáveis ao ser carregada. Uso:
#   source scripts/lib/config.sh
#   echo "$LOCAL_REPOS_DIR $GITHUB_OWNER"
#
# Precedência: variável de ambiente > .env do Hub > padrão (pasta que contém o Hub;
# dono do remoto origin do Hub). Usada pelo prepare-workspace.sh e pelo inventory.sh.
# O hook .claude/hooks/guardrails.py lê o .env com as mesmas regras.
# Testes em tests/prepare_test.sh (formatos do .env) e tests/inventory_test.sh.
# =============================================================================

# Carregada fora do bash (ex.: `source` no zsh), pararia adiante com erros confusos.
if [ -z "${BASH_VERSION:-}" ]; then
  echo "scripts/lib/config.sh requer bash: carregue-a de um script bash (ex.: bash -c 'source scripts/lib/config.sh; ...')." >&2
  return 1 2>/dev/null || exit 1
fi

# Lê o .env do Hub para ENVFILE_<CHAVE>. Formato (mesmas regras do hook de guardrails):
#   CHAVE=valor · `export CHAVE=valor` · espaços ao redor de `=` · aspas simples ou duplas
#   `# comentário` em linha própria ou após o valor (fora de aspas) · `~/` vira $HOME · CRLF
# Chave repetida: vale a última. Chave desconhecida ou linha inválida: aviso, e a linha é ignorada.
ENV_LINE_RE='^(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=[[:space:]]*(.*)$'
DOUBLE_QUOTED_RE='^"([^"]*)"[[:space:]]*(#.*)?$'   # aspas, com comentário opcional depois
SINGLE_QUOTED_RE="^'([^']*)'[[:space:]]*(#.*)?\$"
load_env_file() {
  local file="$1" line key value n=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    n=$((n + 1))
    line="${line%$'\r'}"
    line="${line#"${line%%[![:space:]]*}"}"   # remove espaços à esquerda
    line="${line%"${line##*[![:space:]]}"}"   # e à direita
    [[ -z "$line" || "$line" == \#* ]] && continue
    if [[ ! "$line" =~ $ENV_LINE_RE ]]; then
      warn ".env linha $n ignorada (formato esperado: CHAVE=valor): $line"
      continue
    fi
    key="${BASH_REMATCH[2]}"; value="${BASH_REMATCH[3]}"
    if [[ "$value" =~ $DOUBLE_QUOTED_RE || "$value" =~ $SINGLE_QUOTED_RE ]]; then
      value="${BASH_REMATCH[1]}"
    else
      value="${value%%[[:space:]]#*}"           # comentário no fim da linha
      value="${value%"${value##*[![:space:]]}"}"
    fi
    # shellcheck disable=SC2088  # compara o til literal do arquivo, para expandi-lo aqui
    if [[ "$value" == "~" || "$value" == "~/"* ]]; then
      value="$HOME${value:1}"
    fi
    case "$key" in
      LOCAL_REPOS_DIR|GITHUB_OWNER) printf -v "ENVFILE_$key" '%s' "$value" ;;
      *) warn ".env linha $n: chave desconhecida '$key' ignorada (use LOCAL_REPOS_DIR ou GITHUB_OWNER)." ;;
    esac
  done < "$file"
}

ENVFILE_LOCAL_REPOS_DIR="" ENVFILE_GITHUB_OWNER=""
if [[ -f "$HUB_ROOT/.env" ]]; then
  load_env_file "$HUB_ROOT/.env"
fi

# Valores padrão portáveis: a pasta que contém o Hub e o dono do remoto origin do Hub.
default_github_owner() {
  local url
  url="$(git -C "$HUB_ROOT" remote get-url origin 2>/dev/null)" || return 0
  if [[ "$url" =~ github\.com[:/]([^/]+)/ ]]; then
    printf '%s' "${BASH_REMATCH[1]}"
  fi
  return 0
}
# Precedência: variável de ambiente > .env do Hub > padrão.
LOCAL_REPOS_DIR="${LOCAL_REPOS_DIR:-${ENVFILE_LOCAL_REPOS_DIR:-$(dirname "$HUB_ROOT")}}"
GITHUB_OWNER="${GITHUB_OWNER:-${ENVFILE_GITHUB_OWNER:-$(default_github_owner)}}"
