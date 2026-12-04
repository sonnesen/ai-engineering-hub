"""Leitura de comandos Bash: segmentos, wrappers e alvos de escrita (AGENTS.md §1)."""
import os
import re
import shlex

from .core import decide, is_local_repo
from .files import ask_guardrail_change, is_guardrail_config
from .changes import check_manifest_bash_write, check_sensitive_file


# --- Bash --------------------------------------------------------------------
def split_segments(command):
    """Divide em comandos simples (;, &&, ||, |, quebras de linha) e tokeniza cada um."""
    for part in re.split(r"\|\||&&|[;|\n]", command):
        try:
            tokens = shlex.split(part, comments=True)
        except ValueError:
            tokens = part.split()
        if tokens:
            yield tokens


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
