#!/usr/bin/env bash
# =============================================================================
# sensors-compare.sh — limite de tentativas e regressões em relação à baseline.
#
# Parte do scripts/run-sensors.sh, que a carrega com `source`; não executa nada sozinha.
# Testes em tests/run_sensors_test.sh.
# =============================================================================

# --- Baseline com o workspace já alterado (AGENTS.md §3, passo 1) --------------
# Mudanças da pasta em relação ao ponto de partida do workspace: "<commits> <arquivos>".
# Commits: os de HEAD que não estão em origin/HEAD e tocam a pasta (0 sem origin/HEAD).
# Arquivos: alterados, novos ou removidos e ainda não commitados na pasta. Fora do git: "0 0".
workspace_changes() {  # <pasta>
  local commits=0 files=0
  git -C "$1" rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "0 0"; return; }
  if git -C "$1" rev-parse --verify -q origin/HEAD >/dev/null; then
    commits="$(git -C "$1" rev-list --count origin/HEAD..HEAD -- . 2>/dev/null)" || commits=0
  fi
  files="$(git -C "$1" status --porcelain --untracked-files=all -- . 2>/dev/null | wc -l)"
  echo "${commits:-0} ${files// /}"
}

# --- Limite de 3 tentativas (AGENTS.md §4) ------------------------------------
# Execuções seguidas, da mais nova para a mais antiga, em que o sensor rodou e não ficou verde.
# "não executado" (ex.: dependências não instaladas) não é tentativa: nem conta nem zera a sequência.
failure_streak() {  # <pasta das execuções do workspace/módulo> <sensor>
  local runs run tsv result streak=0
  mapfile -t runs < <(find "$1" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort -r)
  for run in "${runs[@]}"; do
    tsv="$1/$run/resultados.tsv"
    result="$(awk -F'\t' -v s="$2" '$1 == s && $2 != "—" { print $3 }' "$tsv" 2>/dev/null)"
    [[ "$result" == "não executado"* ]] && continue
    [[ -n "$result" && "$result" != verde* ]] || break
    streak=$((streak + 1))
  done
  echo "$streak"
}

# Regressões em relação à baseline: uma linha "<sensor>\t<motivos>" por sensor que piorou.
# Baselines antigas (sem a coluna de métricas): as contagens saem do texto do resultado.
regressions() {  # <baseline.tsv> <atual.tsv>
  python3 - "$1" "$2" <<'PY'
import re, sys

def load(path):
    rows = {}
    for line in open(path, encoding="utf-8"):
        cols = line.rstrip("\n").split("\t")
        if len(cols) < 4:
            continue
        metrics = dict(kv.split("=", 1) for kv in (cols[4].split() if len(cols) > 4 else []) if "=" in kv)
        for key, word in (("passando", "passando"), ("falhando", "falhando"), ("pulados", "pulados")):
            m = re.search(r"(\d+) " + word, cols[2])
            if key not in metrics and m:
                metrics[key] = m.group(1)
        if "passando" in metrics:  # resumo de testes no texto sem "N pulados" = 0 pulados
            metrics.setdefault("pulados", "0")
        rows[cols[0]] = {"ran": cols[1] != "—", "green": cols[2].startswith("verde"), "m": metrics}
    return rows

def pct(v):
    return f"{float(v):.1f}".replace(".", ",") + "%"

base, cur = load(sys.argv[1]), load(sys.argv[2])
for name, b in base.items():
    c = cur.get(name)
    if b["ran"] and (c is None or not c["ran"]):
        print(f"{name}\tsensor deixou de rodar")
        continue
    if c is None:
        continue
    notes = []
    if b["green"] and not c["green"]:
        notes.append("estava verde")
    bm, cm = b["m"], c["m"]
    if "falhando" in bm and "falhando" in cm and int(cm["falhando"]) > int(bm["falhando"]):
        notes.append(f"falhas {bm['falhando']} → {cm['falhando']}")
    if "passando" in bm and "passando" in cm and int(cm["passando"]) < int(bm["passando"]):
        notes.append(f"passando {bm['passando']} → {cm['passando']}")
    if "pulados" in bm and "pulados" in cm and int(cm["pulados"]) > int(bm["pulados"]):
        notes.append(f"pulados {bm['pulados']} → {cm['pulados']}")
    if "cobertura" in bm and "cobertura" in cm and float(cm["cobertura"]) < float(bm["cobertura"]) - 0.05:
        notes.append(f"cobertura {pct(bm['cobertura'])} → {pct(cm['cobertura'])}")
    elif "cobertura" in bm and "cobertura" not in cm and c["ran"]:
        notes.append("cobertura deixou de ser medida")
    if notes:
        print(f"{name}\t{'; '.join(notes)}")
PY
}
