"""Marcadores que desligam testes, lint, tipos ou cobertura (AGENTS.md §4)."""
import os
import re

from .core import MAX_EXISTING_FILE, decide


# Marcadores que desligam testes, lint, tipos ou cobertura (AGENTS.md §4).
SENSOR_MARKERS = re.compile(r"""
    @Disabled\w*  |  @Ignore\b  |  @SuppressFBWarnings\b                          # Java
  | @pytest\.mark\.(?:skip|skipif|xfail)\b  |  @unittest\.skip\w*            # Python
  | \bpytest\.skip\(  |  \.skipTest\(
  | \#\s*type:\s*ignore  |  \#\s*noqa\b  |  \#\s*pragma:\s*no\s*cover
  | \#\s*pylint:\s*disable  |  \#\s*mypy:\s*ignore-errors
  | \b(?:it|test|describe|context|suite)\.(?:skip|only)\b                         # JS/TS
  | \bx(?:it|test|describe)\(  |  \bfdescribe\(
  | eslint-disable  |  @ts-(?:ignore|nocheck|expect-error)\b
  | \b(?:istanbul|c8|v8)\s+ignore\b  |  biome-ignore
  | NOSONAR  |  CHECKSTYLE:\s*OFF  |  //\s*NOPMD  |  spotless:off                 # ferramentas
  | <skipTests>\s*true  |  <maven\.test\.skip>\s*true  |  <skipITs>\s*true       # build
  | <testFailureIgnore>\s*true  |  \bignoreFailures\s*=\s*true
""", re.VERBOSE)


def sensor_markers(text):
    counts = {}
    for match in SENSOR_MARKERS.finditer(text or ""):
        key = re.sub(r"\s+", " ", match.group(0))
        counts[key] = counts.get(key, 0) + 1
    return counts


def edit_texts(tool_input, path):
    """(texto antes, texto depois) do trecho que a ferramenta altera."""
    if "edits" in tool_input:  # MultiEdit
        edits = tool_input.get("edits") or []
        return ("\n".join(e.get("old_string", "") for e in edits),
                "\n".join(e.get("new_string", "") for e in edits))
    if "previous_content" in tool_input:  # patch do Copilot: o antes pode estar em outro arquivo (rename)
        return tool_input["previous_content"], tool_input.get("content")
    if "content"in tool_input:  # Write: compara com o arquivo atual
        old = ""
        try:
            if os.path.getsize(path) <= MAX_EXISTING_FILE:
                with open(path, encoding="utf-8", errors="replace") as fh:
                    old = fh.read()
        except OSError:
            pass
        return old, tool_input.get("content")
    if "new_source" in tool_input:  # NotebookEdit: o conteúdo anterior da célula não vem no evento
        return "", tool_input.get("new_source")
    return tool_input.get("old_string"), tool_input.get("new_string")


def check_sensor_markers(tool_input, path):
    """Pede confirmação se a edição acrescenta marcadores que desligam sensores."""
    old, new = edit_texts(tool_input, path)
    before = sensor_markers(old)
    added = [m for m, n in sensor_markers(new).items() if n > before.get(m, 0)]
    if added:
        decide("ask",
               f"AGENTS.md §4: a edição de {path} acrescenta {', '.join(repr(m) for m in added)}, que desliga "
               f"teste, lint, tipos ou cobertura. Isso não pode ser usado para fazer um sensor passar; "
               f"confirme se é legítimo e justifique no PR.")
