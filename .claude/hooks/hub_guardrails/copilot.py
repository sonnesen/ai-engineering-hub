"""Traduz as escritas do GitHub Copilot CLI para o formato do Edit/Write do Claude Code.

O Copilot CLI roda o mesmo hook de .claude/settings.json, com os nomes de ferramenta do Claude, mas
com outros argumentos: create manda path/file_text, edit manda path/old_str/new_str e apply_patch manda
o patch inteiro como string. O que não é reconhecido pede confirmação, nunca passa em silêncio.
"""
import os

from .core import MAX_EXISTING_FILE, decide

BEGIN, END = "*** Begin Patch", "*** End Patch"
ADD, DELETE, UPDATE = "*** Add File: ", "*** Delete File: ", "*** Update File: "
MOVE, EOF = "*** Move to: ", "*** End of File"


def ask_unknown(what):
    decide("ask",
           f"AGENTS.md §4: o hook não conseguiu analisar esta escrita ({what}), então não sabe o que ela "
           f"muda. Confira o conteúdo antes de confirmar.")


def file_inputs(tool_input, cwd):
    """Lista de entradas no formato do Claude, uma por arquivo escrito."""
    if isinstance(tool_input, str):
        return patch_inputs(tool_input, cwd)
    if not isinstance(tool_input, dict):
        ask_unknown("formato desconhecido")
        return []
    if tool_input.get("file_path") or tool_input.get("notebook_path"):
        return [tool_input]
    path = tool_input.get("path")
    if not isinstance(path, str) or not path:
        ask_unknown("sem o caminho do arquivo")
        return []
    if isinstance(tool_input.get("file_text"), str):
        return [{"file_path": path, "content": tool_input["file_text"]}]
    old, new = tool_input.get("old_str"), tool_input.get("new_str")
    if isinstance(old, str) and isinstance(new, str):
        return [{"file_path": path, "old_string": old, "new_string": new}]
    ask_unknown(f"argumentos desconhecidos para {path}")
    return [{"file_path": path}]  # as regras de caminho continuam valendo


def parse_patch(patch):
    """[(operação, caminho, destino, linhas)] ou None se houver algo fora do formato."""
    lines = patch.strip().splitlines()
    if len(lines) < 3 or lines[0].strip() != BEGIN or lines[-1].strip() != END:
        return None
    operations = []
    for line in lines[1:-1]:
        header = next((h for h in (ADD, DELETE, UPDATE) if line.startswith(h)), None)
        if header:
            path = line[len(header):].strip()
            if not path:
                return None
            operations.append([header, path, None, []])
            continue
        if not operations:
            return None
        operation, _, destination, body = operations[-1]
        if operation == UPDATE and line.startswith(MOVE) and not body and destination is None:
            operations[-1][2] = line[len(MOVE):].strip()
        elif operation == ADD and line.startswith("+"):
            body.append(line)
        elif operation == UPDATE and (not line or line[0] in " +-" or line.startswith("@@") or line == EOF):
            body.append(line)
        else:
            return None
    return operations


def split_hunks(body):
    """[(âncoras, linhas antigas, linhas novas, no fim do arquivo)]."""
    hunks, anchors, old, new, at_end = [], [], [], [], False

    def close():
        if old or new:
            hunks.append((list(anchors), list(old), list(new), at_end))
            anchors.clear()
            old.clear()
            new.clear()

    for line in body:
        if line.startswith("@@"):
            close()
            at_end = False
            if line[2:].strip():
                anchors.append(line[2:].strip())
        elif line == EOF:
            at_end = True
        else:
            mark, text = line[:1], line[1:]
            if mark != "+":
                old.append(text)
            if mark != "-":
                new.append(text)
    close()
    return hunks


def find_lines(lines, wanted, start):
    """Índice de <wanted> em <lines> a partir de <start>: exato; senão, ignorando espaços nas pontas."""
    for normalize in (str, str.rstrip, str.strip):
        target = [normalize(w) for w in wanted]
        for i in range(start, len(lines) - len(wanted) + 1):
            if [normalize(x) for x in lines[i:i + len(wanted)]] == target:
                return i
    return None


def apply_hunks(before, body):
    """Arquivo depois do Update; None se algum trecho não for encontrado."""
    lines = before.splitlines()
    cursor = 0
    for anchors, old, new, at_end in split_hunks(body):
        for anchor in anchors:
            found = find_lines(lines, [anchor], cursor)
            if found is None:
                return None
            cursor = found + 1
        if old:
            index = find_lines(lines, old, max(cursor, len(lines) - len(old)) if at_end else cursor)
            if index is None:
                return None
        else:
            index = len(lines)
        lines[index:index + len(old)] = new
        cursor = index + len(new)
    return "".join(line + "\n" for line in lines)


def read_current(path):
    try:
        if os.path.getsize(path) > MAX_EXISTING_FILE:
            return None
        with open(path, encoding="utf-8", errors="replace") as fh:
            return fh.read()
    except OSError:
        return None


def patch_inputs(patch, cwd):
    operations = parse_patch(patch)
    if not operations:
        ask_unknown("patch em formato desconhecido")
        return []
    inputs, contents = [], {}  # contents: o que o próprio patch já escreveu
    for operation, path, destination, body in operations:
        full = os.path.realpath(os.path.join(cwd, os.path.expanduser(path)))
        if operation == DELETE:
            inputs.append({"file_path": path})
            continue
        added = "\n".join(line[1:] for line in body if line.startswith("+"))
        if operation == ADD:
            contents[full] = added + "\n"
            inputs.append({"file_path": path, "content": contents[full]})
            continue
        before = contents[full] if full in contents else read_current(full)
        after = None if before is None else apply_hunks(before, body)
        if destination:
            inputs.append({"file_path": path})  # a origem some: valem as regras de caminho
        target = destination or path
        if after is None:
            ask_unknown(f"o patch não se aplica ao conteúdo atual de {path}")
            inputs.append({"file_path": target, "old_string": "", "new_string": added})
            continue
        contents[os.path.realpath(os.path.join(cwd, os.path.expanduser(target)))] = after
        inputs.append({"file_path": target, "previous_content": before, "content": after})
    return inputs
