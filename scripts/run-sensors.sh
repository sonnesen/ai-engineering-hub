#!/usr/bin/env bash
# =============================================================================
# run-sensors.sh — roda os sensores da stack de um workspace e resume os resultados.
#
# Implementa as tabelas "Sensores" de stacks/*.md (AGENTS.md §3, passos 1 e 4):
# detecta a stack, monta o plano, roda na ordem dos guias SÓ os sensores que o
# projeto já configurou (os ausentes aparecem como "não configurado") e imprime
# uma tabela pronta para a seção "Evidência dos sensores" de templates/pr-body.md.
#
# Não instala dependências, não roda builds nativos (só se pedidos ou no CI, ver
# guias de framework) e só executa em pastas dentro de workspace/ (--dry-run: qualquer pasta).
#
# Node: sem node_modules (na pasta ou acima, até a raiz do workspace) os sensores de Node não rodam
# e aparecem como "não executado", com o comando de instalação. A versão pedida em .nvmrc ou
# .node-version é usada via nvm quando o node do PATH não bate e a versão está instalada; senão o
# resumo traz um aviso. O resumo sempre registra o Node usado.
#
# Organização: este arquivo trata argumentos, executa o plano e imprime a tabela; o resto fica em lib/:
#   sensors-plan.sh     plano por stack (Java, Python, TypeScript/JavaScript)
#   sensors-metrics.sh  contagem de testes, % de cobertura (logs, JUnit XML, JaCoCo) e trecho de erro
#   sensors-compare.sh  sequência de falhas (limite de 3 tentativas) e regressões x baseline
#
# Uso:
#   scripts/run-sensors.sh [<pasta>] [--baseline <execução>] [--dry-run] [--timeout <min>]
#
#   <pasta>       workspace ou módulo dentro dele (padrão: pasta atual); com --dry-run, qualquer pasta
#   --baseline    pasta (ou resultados.tsv) de uma execução anterior: a tabela
#                 ganha as colunas Baseline e Resultado e marca as regressões
#                 (sensor que era verde e não é mais, mais falhas, menos testes
#                 passando, mais testes pulados, cobertura menor, sensor que deixou
#                 de rodar), também gravadas em regressoes.tsv
#   --dry-run     só mostra o plano, sem executar
#   --timeout     limite por sensor, em minutos (padrão: 30)
#
# Resultados: workspace/.sensors/<workspace>/<módulo>/<data-hora>/
#   resultados.tsv, resumo.md e um .log por sensor (removidos pelo cleanup-workspace.sh).
#   resultados.tsv: sensor, comando, resultado, tempo e métricas
#   ("passando=N falhando=N pulados=N cobertura=N.N", só as encontradas).
#   regressoes.tsv (só com --baseline e regressão): sensor e motivos; o list-workspaces.sh o lê.
#   alterado.txt (só se a primeira execução achou a pasta já alterada): as mudanças encontradas.
#
# Testes: contagem pelo log (Maven, pytest, jest, vitest, node --test); no Gradle, pelos
# relatórios JUnit XML de build/test-results.
#
# Cobertura de linhas em %: relatório XML/CSV do JaCoCo (no Gradle, habilite reports.xml),
# linha TOTAL do pytest-cov e linha "All files" do jest/vitest (com cobertura ligada).
#
# Sensor que não fica verde: um trecho do log (linhas com erro e as últimas, com o número da linha)
# vai para o stderr logo após o resultado, para o agente ver a falha sem abrir o .log; a tabela não muda.
#
# Baseline (AGENTS.md §3, passo 1): a primeira execução de um workspace/módulo deve vir antes de
# qualquer mudança. Se ela já encontra commits (além de origin/HEAD) ou arquivos alterados na pasta,
# o resumo avisa que ela não serve de baseline e a pasta ganha alterado.txt; usar essa execução
# como --baseline repete o aviso. A saída não muda: o aviso é para o agente e para o PR.
#
# Limite de 3 tentativas (AGENTS.md §4): um sensor que não fica verde em 3 execuções seguidas
# do mesmo workspace/módulo é marcado na tabela e em limite.tsv; o hook passa a pedir
# confirmação do usuário para rodar os sensores de novo nesse workspace/módulo.
#
# Saída: 0 se algum sensor rodou e todos ficaram verdes; 1 se algum falhou ou nenhum rodou;
#        2 em erro de uso ou stack sem plano; 3 se todos ficaram verdes, mas há regressão
#        em relação à --baseline; 4 se algum sensor falhou pela 3ª vez seguida.
# =============================================================================
set -uo pipefail

HUB_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORKSPACE_DIR="$HUB_ROOT/workspace"

log()  { printf '\033[1;34m[sensores]\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33m[sensores]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[sensores] ERRO:\033[0m %s\n' "$*" >&2; exit 2; }

usage() {
  sed -n '/^# Uso:/,/^# Saída/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' | sed '$d'
}

# --- Argumentos --------------------------------------------------------------
TARGET="" BASELINE="" DRY_RUN=false TIMEOUT_MIN=30
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --dry-run) DRY_RUN=true ;;
    --baseline) [[ $# -ge 2 ]] || die "--baseline exige um caminho."; BASELINE="$2"; shift ;;
    --timeout) [[ "${2:-}" =~ ^[0-9]+$ ]] || die "--timeout exige minutos (número inteiro)."; TIMEOUT_MIN="$2"; shift ;;
    -*) usage >&2; exit 2 ;;
    *) [[ -z "$TARGET" ]] || { usage >&2; exit 2; }; TARGET="$1" ;;
  esac
  shift
done
TARGET="${TARGET:-$PWD}"

[[ -d "$TARGET" ]] || die "Pasta não encontrada: $TARGET"
DIR="$(realpath "$TARGET")"
WS_REAL="$(realpath -m "$WORKSPACE_DIR")"
# Executar sensores roda código do repositório: só dentro de workspace/. O --dry-run só lê
# arquivos e mostra o plano, então vale para qualquer pasta (ex.: o inventory.sh).
case "$DIR" in
  "$WS_REAL"/*) ;;
  *) $DRY_RUN || die "Recusado: '$DIR' não está dentro de workspace/. Prepare um com scripts/prepare-workspace.sh." ;;
esac
REL="${DIR#"$WS_REAL"/}"
WS_NAME="${REL%%/*}"
MODULE="${REL#"$WS_NAME"}"; MODULE="${MODULE#/}"
# Limite das buscas para cima (node_modules, .nvmrc): a raiz do workspace, ou a própria pasta fora dele.
case "$DIR" in "$WS_REAL"/*) PROJECT_ROOT="$WS_REAL/$WS_NAME" ;; *) PROJECT_ROOT="$DIR" ;; esac
$DRY_RUN || [[ "$WS_NAME" != .* ]] || die "Recusado: '$DIR' não é um workspace."

BASELINE_TSV=""
if [[ -n "$BASELINE" ]]; then
  if [[ -d "$BASELINE" ]]; then BASELINE_TSV="$BASELINE/resultados.tsv"; else BASELINE_TSV="$BASELINE"; fi
  [[ -f "$BASELINE_TSV" ]] || die "Baseline não encontrada: $BASELINE_TSV"
fi

# shellcheck source=lib/detect-stack.sh
source "$HUB_ROOT/scripts/lib/detect-stack.sh"
# shellcheck source=lib/sensors-plan.sh
source "$HUB_ROOT/scripts/lib/sensors-plan.sh"
# shellcheck source=lib/sensors-metrics.sh
source "$HUB_ROOT/scripts/lib/sensors-metrics.sh"
# shellcheck source=lib/sensors-compare.sh
source "$HUB_ROOT/scripts/lib/sensors-compare.sh"

# --- Plano -------------------------------------------------------------------

STACK="$(detect_stack "$DIR")"
if [[ "$STACK" == "desconhecida" ]]; then
  unsupported="$(detect_unsupported "$DIR")"
  [[ -z "$unsupported" ]] || die "Stack sem guia no Hub ($unsupported): não há sensores definidos. Confirme com o usuário."
  modules="$(detect_modules "$DIR" | cut -f1 | tr '\n' ' ')"
  [[ -z "$modules" ]] || die "Nenhuma stack na raiz. Rode por módulo: scripts/run-sensors.sh $DIR/<módulo> (módulos: ${modules% })"
  die "Stack não detectada em $DIR."
fi

read -r -a stacks <<< "$STACK"
java_done=false group_count=0
for s in "${stacks[@]}"; do
  case "$s" in java-core|python|typescript|javascript) group_count=$((group_count + 1)) ;; esac
done
for s in "${stacks[@]}"; do
  case "$s" in
    java-core|java-spring|java-quarkus|java-micronaut)
      $java_done && continue
      java_done=true
      [[ $group_count -gt 1 ]] && GROUP="java"
      plan_java ;;
    python)
      [[ $group_count -gt 1 ]] && GROUP="python"
      plan_python ;;
    typescript|javascript)
      [[ $group_count -gt 1 ]] && GROUP="$s"
      plan_node "$s" ;;
    *) die "Stack '$s' sem plano de sensores em run-sensors.sh." ;;
  esac
  GROUP=""
done

log "Pasta : $DIR"
log "Stack : $STACK"

# --- Execução ----------------------------------------------------------------
slug() {  # "Formatação (java)" -> "formatacao-java"
  sed -e 'y/áàâãéêíóôõúçÁÀÂÃÉÊÍÓÔÕÚÇ/aaaaeeioooucAAAAEEIOOOUC/' -e 's/+/e/g' <<< "$1" \
    | tr '[:upper:] ' '[:lower:]-' | tr -cd 'a-z0-9-' | tr -s '-'
}

if $DRY_RUN; then
  for i in "${!P_NAME[@]}"; do
    if [[ -n "${P_CMD[$i]}" ]]; then printf '%s\t%s\n' "${P_NAME[$i]}" "${P_CMD[$i]}"
    else printf '%s\t— (não configurado: %s)\n' "${P_NAME[$i]}" "${P_SKIP[$i]}"; fi
  done
  exit 0
fi

# --- Runtime do Node (.nvmrc / .node-version) ---------------------------------
# Os sensores rodam com SENSOR_PATH; RUNTIME_NOTE vai para o resumo.
SENSOR_PATH="$PATH" RUNTIME_NOTE=""
node_matches() { [[ "${1#v}" == "$2" || "${1#v}" == "$2".* ]]; }  # <v24.18.0> <24 | 24.18 | 24.18.0>
nvm_node() {  # <versão> -> caminho do node dessa versão instalado pelo nvm (status 1 se não houver)
  local nvm_sh="${NVM_DIR:-$HOME/.nvm}/nvm.sh" bin
  [[ -s "$nvm_sh" ]] || return 1
  bin="$(bash -c 'source "$1" --no-use >/dev/null 2>&1; nvm which "$2" 2>/dev/null' _ "$nvm_sh" "$1" | tail -n 1)"
  [[ -x "$bin" ]] && printf '%s\n' "$bin"
}
if [[ "${NODE_PLAN:-false}" == true ]]; then
  node_now="$(node --version 2>/dev/null)"
  spec="" spec_file=""
  if [[ -n "${NODE_VERSION_FILE:-}" ]]; then
    spec="$(tr -d '[:space:]' < "$NODE_VERSION_FILE")"; spec="${spec#v}"; spec_file="$(basename "$NODE_VERSION_FILE")"
  fi
  if [[ -z "$spec" ]]; then
    RUNTIME_NOTE="Node: ${node_now:-não encontrado} (sem .nvmrc/.node-version)"
  elif [[ ! "$spec" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]]; then
    RUNTIME_NOTE="Node: ${node_now:-não encontrado} ($spec_file: $spec, não comparado)"
  elif [[ -n "$node_now" ]] && node_matches "$node_now" "$spec"; then
    RUNTIME_NOTE="Node: $node_now ($spec_file: $spec)"
  elif chosen="$(nvm_node "$spec")"; then
    SENSOR_PATH="$(dirname "$chosen"):$PATH"
    RUNTIME_NOTE="Node: $("$chosen" --version) ($spec_file: $spec; selecionado via nvm, o PATH tinha ${node_now:-nenhum})"
  else
    RUNTIME_NOTE="**Atenção:** os sensores rodaram com Node ${node_now:-não encontrado}, mas o $spec_file pede $spec"
    RUNTIME_NOTE+=" (sem nvm ou versão não instalada: \`nvm install $spec\`). Os resultados podem divergir do CI."
    warn "Node ${node_now:-não encontrado} no PATH, mas o $spec_file pede $spec e o nvm não tem essa versão: rode \`nvm install $spec\`."
  fi
  log "${RUNTIME_NOTE//\*\*/}"
fi

ran_any=false
for c in "${P_CMD[@]}"; do [[ -n "$c" ]] && ran_any=true; done

RUNS_DIR="$WORKSPACE_DIR/.sensors/$WS_NAME/${MODULE:-_raiz}"

# --- Baseline com o workspace já alterado (AGENTS.md §3, passo 1) -------------
# Medido antes de rodar os sensores, para que saídas do build não contem como mudança.
BASELINE_NOTE="" CHANGED=""
if [[ -n "$BASELINE_TSV" ]]; then
  if [[ -f "$(dirname "$BASELINE_TSV")/alterado.txt" ]]; then
    BASELINE_NOTE="**Atenção:** a baseline informada foi tirada com o workspace já alterado"
    BASELINE_NOTE+=" ($(cat "$(dirname "$BASELINE_TSV")/alterado.txt")): a comparação não mostra o efeito"
    BASELINE_NOTE+=" de todas as mudanças. Registre isso no PR."
  fi
elif ! compgen -G "$RUNS_DIR/*/resultados.tsv" >/dev/null; then
  read -r ch_commits ch_files <<< "$(workspace_changes "$DIR")"
  if (( ch_commits + ch_files > 0 )); then
    CHANGED="$ch_commits commit(s) e $ch_files arquivo(s) não commitado(s) em relação a origin/HEAD"
    BASELINE_NOTE="**Atenção: esta execução não serve de baseline.** É a primeira deste workspace/módulo,"
    BASELINE_NOTE+=" mas a pasta já tinha mudanças ($CHANGED). A baseline vem antes de qualquer mudança"
    BASELINE_NOTE+=" (AGENTS.md §3, passo 1). Para ter uma, rode os sensores num workspace novo criado da"
    BASELINE_NOTE+=" branch padrão e use essa execução com --baseline; registre no PR."
    warn "Primeira execução aqui, mas a pasta já tinha mudanças ($CHANGED): não serve de baseline."
  fi
fi

OUT_DIR="$RUNS_DIR/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT_DIR"
[[ -z "$CHANGED" ]] || printf '%s\n' "$CHANGED" > "$OUT_DIR/alterado.txt"
TSV="$OUT_DIR/resultados.tsv"
: > "$TSV"
any_red=false
MARKER="$OUT_DIR/.inicio"; : > "$MARKER"  # relatórios mais novos que isto são desta execução
TIMEOUT_CMD=()
command -v timeout >/dev/null 2>&1 && TIMEOUT_CMD=(timeout "${TIMEOUT_MIN}m")

for i in "${!P_NAME[@]}"; do
  name="${P_NAME[$i]}" cmd="${P_CMD[$i]}"
  if [[ -z "$cmd" ]]; then
    printf '%s\t%s\t%s\t%s\t\n' "$name" "—" "não configurado (${P_SKIP[$i]})" "-" >> "$TSV"
    continue
  fi
  if [[ -n "${P_BLOCK[$i]}" ]]; then
    printf '%s\t%s\t%s\t%s\t\n' "$name" "$cmd" "${P_BLOCK[$i]}" "-" >> "$TSV"
    log "$name: ${P_BLOCK[$i]}"
    any_red=true
    continue
  fi
  log_file="$OUT_DIR/$((i + 1))-$(slug "$name").log"
  log "Rodando $name: $cmd"
  start=$SECONDS
  (cd "$DIR" && PATH="$SENSOR_PATH" CI=true "${TIMEOUT_CMD[@]}" bash -c "$cmd") > "$log_file" 2>&1
  code=$?
  elapsed=$((SECONDS - start))
  case $code in
    0)   result="verde" ;;
    124) result="tempo esgotado (${TIMEOUT_MIN} min)"; any_red=true ;;
    127) result="indisponível (comando não encontrado)"; any_red=true ;;
    *)   result="vermelho (saída $code)"; any_red=true ;;
  esac
  details=() metrics=() coverage=""
  if [[ "$name" == Testes* || "$name" == "Build + testes"* ]]; then
    counts="$(test_counts "$log_file")" from_cache=0
    [[ -n "$counts" || "$cmd" != *gradle* ]] || counts="$(junit_counts "$DIR" "$MARKER" "$code")"
    if [[ -n "$counts" ]]; then
      read -r n_pass n_fail n_skip from_cache <<< "$counts"
      text="$n_pass passando"
      [[ $n_fail -gt 0 ]] && text+=", $n_fail falhando"
      [[ $n_skip -gt 0 ]] && text+=", $n_skip pulados"
      [[ "${from_cache:-0}" == 1 ]] && text+=" (inclui resultados do cache do Gradle)"
      details+=("$text"); metrics+=("passando=$n_pass" "falhando=$n_fail" "pulados=$n_skip")
    fi
    coverage="$(coverage_from_log "$log_file")"
  fi
  if [[ "$name" == Cobertura* ]]; then
    coverage="$(coverage_from_jacoco "$DIR" "$MARKER")"
    [[ -n "$coverage" || $code -ne 0 ]] || warn "  $name: sem relatório XML/CSV do JaCoCo, a % não aparece (no Gradle, habilite reports.xml)."
  fi
  if [[ -n "$coverage" ]]; then
    details+=("$(pt_pct "$coverage") das linhas cobertas"); metrics+=("cobertura=$coverage")
  fi
  if [[ ${#details[@]} -gt 0 ]]; then
    joined="$(printf '%s; ' "${details[@]}")"; result+=": ${joined%; }"
  fi
  printf '%s\t%s\t%s\t%s\t%s\n' "$name" "$cmd" "$result" "${elapsed}s" "${metrics[*]}" >> "$TSV"
  log "  → $result (${elapsed}s)"
  if [[ "$result" != verde* && -s "$log_file" ]]; then
    log "  Trecho de $log_file:"
    log_excerpt "$log_file" >&2
  fi
done

# --- Limite de 3 tentativas (AGENTS.md §4) ------------------------------------
declare -A LIMIT=()
while IFS=$'\t' read -r name cmd result _; do
  [[ "$cmd" == "—" || "$result" == verde* ]] && continue
  streak="$(failure_streak "$(dirname "$OUT_DIR")" "$name")"
  [[ $streak -ge 3 ]] && LIMIT["$name"]="$streak"
done < "$TSV"
if [[ ${#LIMIT[@]} -gt 0 ]]; then
  for name in "${!LIMIT[@]}"; do printf '%s\t%s\n' "$name" "${LIMIT[$name]}"; done > "$OUT_DIR/limite.tsv"
fi
limit_mark() { [[ -n "${LIMIT[$1]:-}" ]] && printf ' 🛑 **%sª falha seguida**' "${LIMIT[$1]}"; }

# --- Resumo ------------------------------------------------------------------
baseline_of() {  # <sensor> -> resultado da baseline
  [[ -n "$BASELINE_TSV" ]] || return 0
  awk -F'\t' -v s="$1" '$1 == s { print $3; found = 1 } END { if (!found) print "—" }' "$BASELINE_TSV"
}

declare -A REGRESSION=()
if [[ -n "$BASELINE_TSV" ]]; then
  while IFS=$'\t' read -r name why; do
    [[ -n "$name" ]] && REGRESSION["$name"]="$why"
  done < <(regressions "$BASELINE_TSV" "$TSV")
fi
if [[ ${#REGRESSION[@]} -gt 0 ]]; then
  for name in "${!REGRESSION[@]}"; do printf '%s\t%s\n' "$name" "${REGRESSION[$name]}"; done > "$OUT_DIR/regressoes.tsv"
fi
regression_mark() { [[ -n "${REGRESSION[$1]:-}" ]] && printf ' ⚠️ **regressão** (%s)' "${REGRESSION[$1]}"; }

{
  if [[ -n "$BASELINE_TSV" ]]; then
    echo "| Sensor | Comando | Baseline | Resultado |"
    echo "|---|---|---|---|"
  else
    echo "| Sensor | Comando | Resultado | Tempo |"
    echo "|---|---|---|---|"
  fi
  while IFS=$'\t' read -r name cmd result elapsed _; do
    [[ "$cmd" != "—" ]] && cmd="\`$cmd\`"
    if [[ -n "$BASELINE_TSV" ]]; then
      printf '| %s | %s | %s | %s%s%s |\n' "$name" "$cmd" "$(baseline_of "$name")" "$result" \
        "$(regression_mark "$name")" "$(limit_mark "$name")"
    else
      printf '| %s | %s | %s%s | %s |\n' "$name" "$cmd" "$result" "$(limit_mark "$name")" "$elapsed"
    fi
  done < "$TSV"
  if [[ -n "$BASELINE_TSV" ]]; then  # sensores da baseline que sumiram do plano
    while IFS=$'\t' read -r name _; do
      grep -q "^$(printf '%s' "$name" | sed 's/[][\.*^$/]/\\&/g')"$'\t' "$TSV" && continue
      printf '| %s | — | %s | ausente%s |\n' "$name" "$(baseline_of "$name")" "$(regression_mark "$name")"
    done < "$BASELINE_TSV"
  fi
  if [[ -n "$RUNTIME_NOTE" ]]; then
    echo
    echo "$RUNTIME_NOTE"
  fi
  if [[ -n "$BASELINE_NOTE" ]]; then
    echo
    echo "$BASELINE_NOTE"
  fi
  if [[ ${#REGRESSION[@]} -gt 0 ]]; then
    echo
    echo "**Regressões em relação à baseline: ${#REGRESSION[@]}** (motivo na coluna Resultado)."
  fi
  if [[ ${#LIMIT[@]} -gt 0 ]]; then
    echo
    echo "**Limite de 3 tentativas atingido** (🛑): pare, desfaça a tentativa em andamento e reporte"
    echo "diagnóstico, hipóteses e próximos passos (AGENTS.md §4)."
  fi
} > "$OUT_DIR/resumo.md"

echo
cat "$OUT_DIR/resumo.md"
echo
log "Logs e resultados: $OUT_DIR"
log "Para comparar depois das mudanças: scripts/run-sensors.sh $DIR --baseline $OUT_DIR"
if ! $ran_any; then
  warn "Nenhum sensor configurado no projeto: nada foi verificado. Registre a ausência no PR (não é verde)."
  exit 1
fi
if [[ ${#LIMIT[@]} -gt 0 ]]; then
  for name in "${!LIMIT[@]}"; do warn "$name falhou ${LIMIT[$name]} vezes seguidas (limite de 3 tentativas)."; done
  warn "PARE (AGENTS.md §4): desfaça a tentativa em andamento e reporte diagnóstico, hipóteses e próximos passos."
  warn "Rodar os sensores de novo aqui passa a pedir confirmação do usuário (saída 4)."
  exit 4
fi
$any_red && exit 1
if [[ ${#REGRESSION[@]} -gt 0 ]]; then
  for name in "${!REGRESSION[@]}"; do warn "Regressão em $name: ${REGRESSION[$name]}"; done
  warn "Todos verdes, mas pior que a baseline: corrija ou justifique no PR (saída 3)."
  exit 3
fi
exit 0
