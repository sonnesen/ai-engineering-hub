#!/usr/bin/env bash
# =============================================================================
# check-docs.sh — confere a coerência entre AGENTS.md, README.md, stacks/,
# workflows/ e scripts/ (AGENTS.md §6).
#
#   1. CLAUDE.md é symlink para AGENTS.md.
#   2. Todo caminho stacks/*.md, workflows/*.md, scripts/*.sh e .claude/*
#      citado nos documentos existe.
#   3. Todo guia em stacks/ aparece no AGENTS.md e no README.md.
#   4. Todo workflow em workflows/ aparece no AGENTS.md.
#   5. Toda stack que o detect-stack.sh pode emitir tem um guia em stacks/.
#   6. Todo workflow que abre PR (gh pr create) cita templates/pr-body.md, e todo
#      workflow citado no modelo existe.
#   7. Toda stack sem guia que o detect-stack.sh pode emitir é citada no AGENTS.md e no README.md.
#   8. Toda stack com guia que o detect-stack.sh pode emitir tem plano no run-sensors.sh.
#   9. Toda action dos workflows do CI está fixada por SHA completo (o Dependabot atualiza).
#  10. Todo script no allowlist de .claude/settings.json existe e é executável.
#  11. Todo workflow que manda rodar sensores, e o modelo de PR, citam scripts/run-sensors.sh.
#  12. O AGENTS.md (lido em toda sessão) não passa de AGENTS_MAX_LINES linhas.
#  13. Todo módulo do hook aparece em docs/failure-log.md, e todo teste citado lá existe.
# =============================================================================
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
errors=0
err() { printf '  ERRO: %s\n' "$*" >&2; errors=$((errors + 1)); }

# 1. CLAUDE.md -> AGENTS.md
if [[ ! -L CLAUDE.md || "$(readlink CLAUDE.md)" != "AGENTS.md" ]]; then
  err "CLAUDE.md deve ser um symlink para AGENTS.md"
fi

# 2. Caminhos citados existem
docs=(AGENTS.md README.md stacks/*.md workflows/*.md templates/*.md docs/*.md)
while IFS= read -r path; do
  [[ -e "$path" ]] || err "caminho citado não existe: $path"
done < <(grep -ohE '(stacks|workflows|templates|docs)/[a-z0-9-]+\.md|scripts/[a-z0-9/_-]+\.sh|\.claude/[a-z0-9/_.-]+\.(json|py)' \
           "${docs[@]}" | sort -u)

# 3. Guias de stack citados no AGENTS.md e no README.md
for guide in stacks/*.md; do
  name="$(basename "$guide")"
  grep -q "$name" AGENTS.md || err "$guide não aparece no AGENTS.md"
  grep -q "$name" README.md || err "$guide não aparece no README.md"
done

# 4. Workflows citados no AGENTS.md
for wf in workflows/*.md; do
  grep -q "$(basename "$wf")" AGENTS.md || err "$wf não aparece no AGENTS.md"
done

# 5. Stacks emitidas pela detecção têm guia
while IFS= read -r stack; do
  [[ -f "stacks/$stack.md" ]] || err "detect-stack.sh emite '$stack', mas stacks/$stack.md não existe"
done < <(grep -ohE '(stacks\+=|stacks=)\("[a-z-]+"\)' scripts/lib/detect-stack.sh | grep -oE '"[a-z-]+"' | tr -d '"' | sort -u)

# 6. Workflows que abrem PR seguem o modelo de corpo de PR
for wf in workflows/*.md; do
  if grep -q 'gh pr create' "$wf" && ! grep -q 'templates/pr-body.md' "$wf"; then
    err "$wf abre PR, mas não cita templates/pr-body.md"
  fi
done

# 7. Stacks sem guia documentadas (o agente precisa saber que não deve seguir sem confirmar)
while IFS= read -r stack; do
  grep -q "\`$stack\`" AGENTS.md || err "detect-stack.sh emite '$stack' (sem guia), mas o AGENTS.md não o cita"
  grep -q "\`$stack\`" README.md || err "detect-stack.sh emite '$stack' (sem guia), mas o README.md não o cita"
done < <(grep -ohE 'others\+=\("[a-z-]+"\)' scripts/lib/detect-stack.sh | grep -oE '"[a-z-]+"' | tr -d '"' | sort -u)

# 8. Stacks com guia têm plano de sensores (rótulos do case em run-sensors.sh)
while IFS= read -r stack; do
  grep -qE "^[[:space:]]+([a-z|-]+\|)?$stack(\|[a-z|-]+)?\)" scripts/run-sensors.sh \
    || err "detect-stack.sh emite '$stack', mas scripts/run-sensors.sh não tem plano para ela"
done < <(grep -ohE '(stacks\+=|stacks=)\("[a-z-]+"\)' scripts/lib/detect-stack.sh | grep -oE '"[a-z-]+"' | tr -d '"' | sort -u)

# 9. Actions fixadas por SHA (tag é mutável; supply chain)
while IFS= read -r line; do
  [[ "$line" =~ uses:[[:space:]]*[^@[:space:]]+@[0-9a-f]{40}([[:space:]]|$) ]] \
    || err "action não fixada por SHA completo: ${line#*uses:}"
done < <(grep -hE '^[[:space:]]*-?[[:space:]]*uses:' .github/workflows/*.yml | grep -v 'uses:[[:space:]]*\./')

# 10. Allowlist de permissões aponta para scripts reais
while IFS= read -r script; do
  [[ -x "$script" ]] || err ".claude/settings.json libera '$script', que não existe ou não é executável"
done < <(python3 -c 'import json
for rule in json.load(open(".claude/settings.json")).get("permissions", {}).get("allow", []):
    if rule.startswith("Bash(") and rule.endswith(")"):
        print(rule[5:-1].split(":")[0].split(" ")[0])')

# 11. Workflows e modelo de PR usam o run-sensors.sh (não comandos montados à mão)
for doc in workflows/*.md templates/pr-body.md; do
  if grep -qi 'sensores' "$doc" && ! grep -q 'run-sensors.sh' "$doc"; then
    err "$doc fala de sensores, mas não cita scripts/run-sensors.sh"
  fi
done

# 12. AGENTS.md curto: detalhes vão para stacks/, workflows/, docs/ ou README.md
AGENTS_MAX_LINES=120
agents_lines="$(wc -l < AGENTS.md)"
if [[ $agents_lines -gt $AGENTS_MAX_LINES ]]; then
  err "AGENTS.md tem $agents_lines linhas (máximo $AGENTS_MAX_LINES): mova detalhes para docs/, stacks/ ou workflows/"
fi

# 13. Registro de falhas: cada defesa do hook tem origem registrada e cada teste citado existe
for module in .claude/hooks/hub_guardrails/*.py; do
  name="$(basename "$module")"
  [[ "$name" == __init__.py ]] && continue
  grep -q "\`$name\`" docs/failure-log.md || err "módulo $name do hook não aparece em docs/failure-log.md"
done
while IFS= read -r test_name; do
  grep -qE "(def |^)$test_name\(" tests/*_test.sh tests/test_*.py \
    || err "docs/failure-log.md cita $test_name, que não existe em tests/"
done < <(grep -oE '`test_[a-z0-9_]+`' docs/failure-log.md | tr -d '`' | sort -u)

if [[ $errors -gt 0 ]]; then
  printf '%d problema(s) de coerência na documentação.\n' "$errors" >&2
  exit 1
fi
echo "Documentação coerente."
