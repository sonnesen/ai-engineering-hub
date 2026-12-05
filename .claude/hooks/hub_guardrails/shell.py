"""Leitura de comandos Bash: segmentos, wrappers e alvos de escrita (AGENTS.md §1)."""
import os
import re
import shlex

from .core import decide, is_local_repo
from .files import ask_guardrail_change, is_guardrail_config
from .changes import check_manifest_bash_write, check_sensitive_file


# --- Bash --------------------------------------------------------------------
# Comandos que executam o corpo de um heredoc como comandos: o corpo continua sendo analisado.
HEREDOC_SHELLS = re.compile(r"(?:^|[\s|;&(`])(?:sudo\s+)?(?:bash|sh|zsh|dash|ksh|eval|source|ssh|xargs)(?=\s|$|[|;&)])")


HEREDOC_DELIMITER = re.compile(r"""\s*(?:'([^'\n]*)'|"([^"\n]*)"|((?:\\.|[^\s;&|<>()'"])+))""")


def heredoc_operators(command):
    """Heredocs de <command>: lista de (início do corpo, delimitador, <<-?, linha do operador).

    Lê o texto como o bash: ignora << dentro de aspas simples, de aspas duplas (exceto dentro de
    $( ) nelas), de comentários e de $(( )); <<< (here-string) não é heredoc. Retorna None se o
    texto não puder ser lido com segurança (aspas sem fechar).
    """
    found, pending, stack, i, line_start = [], [], ["top"], 0, 0
    n = len(command)
    while i < n:
        ctx, ch = stack[-1], command[i]
        if ch == "\n":
            if pending and ctx in ("top", "sub"):
                body_start = i + 1
                for delim, strip_tabs in pending:
                    found.append((body_start, delim, strip_tabs, command[line_start:i]))
                    body_start = heredoc_end(command, body_start, delim, strip_tabs)
                    if body_start is None:
                        return found  # sem delimitador de fim: o resto fica para a análise normal
                pending = []
                i = line_start = body_start
                continue
            line_start = i + 1
            i += 1
            continue
        if ctx == "sq":
            if ch == "'":
                stack.pop()
        elif ch == "\\":
            i += 1
        elif ctx == "dq":
            if ch == '"':
                stack.pop()
            elif command.startswith("$((", i):
                stack.append("arith"); i += 2
            elif command.startswith("$(", i):
                stack.append("sub"); i += 1
        elif ctx == "arith":
            if command.startswith("))", i):
                stack.pop(); i += 1
        else:  # top ou sub
            if ch == "'":
                stack.append("sq")
            elif ch == '"':
                stack.append("dq")
            elif command.startswith("$((", i):
                stack.append("arith"); i += 2
            elif command.startswith("$(", i):
                stack.append("sub"); i += 1
            elif ch == ")" and ctx == "sub":
                stack.pop()
            elif ch == "#" and (i == 0 or command[i - 1] in " \t\n;&|("):
                while i + 1 < n and command[i + 1] != "\n":
                    i += 1
            elif command.startswith("<<<", i):
                i += 2
            elif command.startswith("<<", i):
                strip_tabs = command.startswith("<<-", i)
                m = HEREDOC_DELIMITER.match(command, i + (3 if strip_tabs else 2))
                if not m:
                    return None
                delim = m.group(1) if m.group(1) is not None else m.group(2)
                if delim is None:
                    delim = re.sub(r"\\(.)", r"\1", m.group(3))
                pending.append((delim, strip_tabs))
                i = m.end()
                continue
        i += 1
    return None if len(stack) > 1 or pending else found


def heredoc_end(command, start, delim, strip_tabs):
    """Posição logo depois da linha que fecha o heredoc, ou None se ela não existir."""
    pos = start
    while pos <= len(command):
        end = command.find("\n", pos)
        line = command[pos:] if end == -1 else command[pos:end]
        if (line.lstrip("\t") if strip_tabs else line) == delim:
            return len(command) if end == -1 else end + 1
        if end == -1:
            return None
        pos = end + 1
    return None


def strip_heredoc_bodies(command):
    """Remove o corpo dos heredocs (texto, não comandos), exceto quando um shell o executa.

    Assim um PR com `gh pr create --body-file - <<'PR'` cujo corpo cita "git push origin master"
    não é lido como push. Na dúvida (texto ilegível, sem delimitador de fim), não remove nada.
    """
    operators = heredoc_operators(command)
    if not operators:
        return command
    out, pos = [], 0
    for body_start, delim, strip_tabs, operator_line in operators:
        end = heredoc_end(command, body_start, delim, strip_tabs)
        if end is None or body_start < pos:
            continue
        if HEREDOC_SHELLS.search(operator_line):
            continue
        out.append(command[pos:body_start])
        pos = end
    out.append(command[pos:])
    return "".join(out)


def split_segments(command):
    """Divide em comandos simples (;, &&, ||, |, quebras de linha) e tokeniza cada um."""
    for tokens, _ in split_segments_with_separators(command):
        yield tokens


def split_segments_with_separators(command):
    """Como split_segments, mas com o separador que vem depois de cada comando (None no último).

    O corpo dos heredocs é texto (ex.: corpo de PR) e não entra, salvo se um shell o executa.
    """
    pieces = re.split(r"(\|\||&&|[;|\n])", strip_heredoc_bodies(command))
    for index in range(0, len(pieces), 2):
        part = pieces[index]
        separator = pieces[index + 1] if index + 1 < len(pieces) else None
        try:
            tokens = shlex.split(part, comments=True)
        except ValueError:
            tokens = part.split()
        if tokens:
            yield tokens, separator


def strip_env_assignments(tokens):
    """Remove atribuições iniciais (VAR=x comando ...)."""
    while tokens and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", tokens[0]):
        tokens = tokens[1:]
    return tokens


# --- Escrita via Bash (heurística) -------------------------------------------
REDIRECT = re.compile(r"^(?:\d*|&)>>?(.*)$")  # >x, >>x, 2>x, &>x (o alvo pode vir no token seguinte)


COMMAND_WRAPPERS = {"sudo", "command", "nohup", "time", "xargs", "env", "nice"}


WRITES_ALL_ARGS = {"rm", "rmdir", "unlink", "touch", "truncate", "mkdir", "shred", "mv", "tee"}


WRITES_LAST_ARG = {"cp", "ln", "install", "rsync", "scp"}


WRITES_AFTER_FIRST_ARG = {"chmod", "chown", "chgrp"}  # o primeiro posicional é o modo/dono


IN_PLACE_EDITORS = {"sed", "perl"}


# Opções que consomem o próximo token, por comando (para não confundir o valor com um arquivo).
OPTIONS_WITH_VALUE = {
    "sed": {"-e", "-f", "--expression", "--file", "-l"},
    "perl": {"-e", "-E", "-I", "-M"},
    "cp": {"-t", "--target-directory", "-S", "--suffix"},
    "mv": {"-t", "--target-directory", "-S", "--suffix"},
    "ln": {"-t", "--target-directory", "-S", "--suffix"},
    "install": {"-t", "--target-directory", "-S", "--suffix", "-m", "--mode", "-o", "--owner", "-g", "--group"},
    "truncate": {"-s", "--size", "-r", "--reference"},
    "mkdir": {"-m", "--mode"},
    "rsync": {"-e", "--rsh", "--exclude", "--include", "--filter", "-f"},
    "xargs": {"-I", "-n", "-d", "-L", "-P", "-s", "-E", "-a", "--arg-file", "--delimiter",
              "--max-args", "--max-procs", "--replace"},
    "sudo": {"-u", "--user", "-g", "--group"},
    "env": {"-u", "--unset", "-C", "--chdir"},
    "nice": {"-n", "--adjustment"},
}


def positional_args(args, value_options=frozenset()):
    out, skip, only_positional = [], False, False
    for arg in args:
        if skip:
            skip = False
        elif only_positional:
            out.append(arg)
        elif arg == "--":
            only_positional = True
        elif arg.startswith("-") and arg != "-":
            skip = arg in value_options
        else:
            out.append(arg)
    return out


def strip_wrappers(tokens):
    """sudo rm x, xargs -0 rm, env A=1 tee x -> o comando real e seus argumentos."""
    tokens = strip_env_assignments(tokens)
    while tokens and os.path.basename(tokens[0]) in COMMAND_WRAPPERS:
        value_options = OPTIONS_WITH_VALUE.get(os.path.basename(tokens[0]), set())
        tokens = tokens[1:]
        while tokens and tokens[0].startswith("-"):
            tokens = tokens[2:] if tokens[0] in value_options else tokens[1:]
        tokens = strip_env_assignments(tokens)
    return tokens


def bash_write_targets(tokens):
    """Caminhos que um comando simples provavelmente cria, altera, move ou apaga.

    Heurística: cobre redirecionamentos (>, >>, 2>, &>), tee, rm/mv/cp/ln/touch/mkdir/chmod...,
    `sed -i`/`perl -i` e `dd of=`. Não cobre scripts, interpretadores (`python -c`) nem `find -delete`.
    """
    targets, words, i = [], [], 0
    while i < len(tokens):
        match = REDIRECT.match(tokens[i])
        if match:
            target = match.group(1)
            if not target and i + 1 < len(tokens):
                i += 1
                target = tokens[i]
            if target and not target.startswith("&"):  # 2>&1 não é arquivo
                targets.append(target)
        else:
            words.append(tokens[i])
        i += 1

    words = strip_wrappers(words)
    if not words:
        return targets
    cmd, args = os.path.basename(words[0]), words[1:]
    files = positional_args(args, OPTIONS_WITH_VALUE.get(cmd, set()))
    if cmd in WRITES_ALL_ARGS:
        targets += files
    elif cmd in WRITES_LAST_ARG:
        targets += files[-1:]
        for j, arg in enumerate(args):
            if arg in ("-t", "--target-directory") and j + 1 < len(args):
                targets.append(args[j + 1])
            elif arg.startswith("--target-directory="):
                targets.append(arg.split("=", 1)[1])
    elif cmd in WRITES_AFTER_FIRST_ARG:
        targets += files[1:]
    elif cmd in IN_PLACE_EDITORS:
        in_place = any(a.startswith("--in-place") or re.match(r"^-[a-zA-Z]*i", a) for a in args)
        has_script_option = any(a in ("-e", "-f", "--expression", "--file") or a.startswith("--expression=")
                                for a in args)
        if in_place:
            targets += files if has_script_option else files[1:]  # sem -e/-f, o 1º é o script
    elif cmd == "dd":
        targets += [a[3:] for a in args if a.startswith("of=")]
    return targets


def check_bash_writes(tokens, directory):
    for target in bash_write_targets(tokens):
        path = os.path.realpath(os.path.join(directory, os.path.expandvars(os.path.expanduser(target))))
        if is_local_repo(path):
            decide("deny",
                   f"AGENTS.md §1: o comando escreveria em {path}, que fica em $LOCAL_REPOS_DIR. Repositórios "
                   f"alvo só são alterados dentro de workspace/ (scripts/prepare-workspace.sh <repo> <branch>).")
        elif is_guardrail_config(path):
            ask_guardrail_change(path)
        else:
            check_sensitive_file(path)
            check_manifest_bash_write(path)
