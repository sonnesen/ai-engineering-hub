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


REDIRECT_OPERATOR = re.compile(r"[<>]+(?:&(?:\d+|-)?)?")  # >, >>, <, <<, <<<, >&1, <&-


def separate_redirections(part):
    """Separa da palavra anterior os redirecionamentos colados, fora de aspas e escapes.

    O shlex não reconhece operadores: `main>/dev/null` viraria um único token e esconderia do hook
    tanto o refspec `main` quanto o alvo de escrita. Como no bash, o descritor só faz parte do
    operador quando começa a palavra (`2>x`, `&>x`); em `a2>x`, o `2` é da palavra. `<(` e `>(`
    (substituição de processo) ficam como estão.
    """
    out, i, quote = [], 0, None
    while i < len(part):
        char = part[i]
        if quote:
            out.append(char)
            if char == quote:
                quote = None
            elif char == "\\" and quote == '"' and i + 1 < len(part):
                out.append(part[i + 1])
                i += 1
            i += 1
            continue
        if char in "'\"":
            quote = char
        elif char == "\\" and i + 1 < len(part):
            out.append(part[i:i + 2])
            i += 2
            continue
        elif char in "<>" and part[i + 1:i + 2] != "(":
            text = "".join(out)
            prefix = re.search(r"(\d+|&)$", text)
            word_start = prefix.start() if prefix else len(text)
            if word_start > 0 and not text[word_start - 1].isspace():
                if prefix and prefix.group(1) == "&":  # x&>f: o & é do operador
                    text = text[:word_start] + " " + text[word_start:]
                else:
                    text += " "
                out = [text]
            operator = REDIRECT_OPERATOR.match(part, i).group()
            out.append(operator)
            i += len(operator)
            continue
        out.append(char)
        i += 1
    return "".join(out)


def strip_redirections(tokens):
    """Tokens sem os redirecionamentos (`2>&1`, `>x`, `> x`, `< x`): não são argumentos do comando."""
    words, i = [], 0
    while i < len(tokens):
        match = REDIRECT.match(tokens[i])
        if match:
            if not match.group(1):  # alvo no token seguinte
                i += 1
        elif tokens[i] in ("<", "<<", "<<<"):
            i += 1
        elif not (tokens[i].startswith("<") and not tokens[i].startswith("<(")):
            words.append(tokens[i])
        i += 1
    return words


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
            tokens = shlex.split(separate_redirections(part), comments=True)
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


def short_cluster(arg, value_letters):
    """-sSLo -> ("o", None): letra que pede valor e o valor colado (None = vem no próximo token).
    Retorna (letras, letra_com_valor, valor) para um grupo de opções curtas, ou None."""
    if not re.match(r"^-[A-Za-z]", arg) or arg.startswith("--"):
        return None
    letters = arg[1:]
    for k, letter in enumerate(letters):
        if letter in value_letters:
            rest = letters[k + 1:]
            return letters[:k + 1], letter, (rest or None)
    return letters, None, None


def option_values(args, long_options, value_letters):
    """Percorre args devolvendo (opção, valor) das opções que pedem valor e (None, arg) dos posicionais.
    Opções curtas agrupadas (-sSLo arq, -qO-) e longas com = ou no token seguinte."""
    i = 0
    while i < len(args):
        arg = args[i]
        if arg.startswith("--") and len(arg) > 2:
            name, eq, value = arg.partition("=")
            if name in long_options:
                if eq:
                    yield name, value
                elif i + 1 < len(args):
                    yield name, args[i + 1]
                    i += 1
            else:
                yield name, None
        elif (cluster := short_cluster(arg, value_letters)) is not None:
            letters, letter, value = cluster
            for other in letters.replace(letter or "", ""):
                yield "-" + other, None
            if letter:
                if value is None and i + 1 < len(args):
                    value = args[i + 1]
                    i += 1
                yield "-" + letter, value
        else:
            yield None, arg
        i += 1


def url_basename(url):
    path = re.sub(r"^[a-z][a-z0-9+.-]*://[^/]*", "", url).split("?", 1)[0].split("#", 1)[0]
    return path.rstrip("/").rsplit("/", 1)[-1] if "/" in path.rstrip("/") else ""


# Opções que pedem valor, para não confundir o valor com URL/arquivo.
CURL_VALUE_LETTERS = set("oDcHdXuAeFbTwmrEKxyYzCPQtUv") - {"v"}
CURL_LONG_VALUES = {"--output", "--dump-header", "--cookie-jar", "--output-dir", "--header", "--data", "--data-raw",
                    "--data-binary", "--data-urlencode", "--request", "--user", "--user-agent", "--referer",
                    "--form", "--cookie", "--upload-file", "--write-out", "--max-time", "--range", "--config",
                    "--proxy", "--connect-timeout", "--retry", "--json"}
WGET_VALUE_LETTERS = set("OoaPeitTUwlAR")
WGET_LONG_VALUES = {"--output-document", "--output-file", "--append-output", "--directory-prefix", "--execute",
                    "--input-file", "--tries", "--timeout", "--user-agent", "--wait", "--level", "--accept",
                    "--reject", "--header", "--user", "--password"}
PATCH_VALUE_LETTERS = set("dorpiFBDVzY")
PATCH_LONG_VALUES = {"--directory", "--output", "--reject-file", "--strip", "--input", "--fuzz", "--prefix",
                     "--ifdef", "--version-control", "--suffix", "--basename-prefix"}


def curl_targets(args):
    targets, out_dir, remote_name, urls = [], None, False, []
    for option, value in option_values(args, CURL_LONG_VALUES, CURL_VALUE_LETTERS):
        if option in ("-o", "--output", "-D", "--dump-header", "-c", "--cookie-jar") and value and value != "-":
            targets.append(value)
        elif option == "--output-dir" and value:
            out_dir = value
        elif option in ("-O", "--remote-name", "--remote-name-all"):
            remote_name = True
        elif option is None and "://" in value:
            urls.append(value)
    if out_dir and not remote_name:  # --output-dir também vale para -o relativo
        targets = [t if os.path.isabs(t) else os.path.join(out_dir, t) for t in targets]
    if remote_name:
        targets += [os.path.join(out_dir or ".", url_basename(u)) for u in urls] or [out_dir or "."]
    return targets


def wget_targets(args):
    targets, prefix, document, urls = [], None, None, []
    for option, value in option_values(args, WGET_LONG_VALUES, WGET_VALUE_LETTERS):
        if option in ("-O", "--output-document"):
            document = value
        elif option in ("-o", "--output-file", "-a", "--append-output") and value:
            targets.append(value)
        elif option in ("-P", "--directory-prefix") and value:
            prefix = value
        elif option is None and "://" in value:
            urls.append(value)
    if document is not None:
        if document != "-":
            targets.append(document)
    elif urls:  # sem -O, grava cada URL na pasta atual (ou em -P) com o nome do fim da URL
        targets += [os.path.join(prefix or ".", url_basename(u) or "index.html") for u in urls]
    return targets


def patch_targets(args):
    """patch altera arquivos da pasta atual (ou de -d): o alvo mínimo é essa pasta."""
    directory, targets, positional = ".", [], []
    for option, value in option_values(args, PATCH_LONG_VALUES, PATCH_VALUE_LETTERS):
        if option in ("-d", "--directory") and value:
            directory = value
        elif option in ("-o", "--output", "-r", "--reject-file") and value and value != "-":
            targets.append(value)
        elif option is None:
            positional.append(value)
    targets.append(directory)
    if positional:  # patch [opções] [arquivo-original [patch]]
        targets.append(os.path.join(directory, positional[0]))
    return targets


PACKAGE_MANAGER_DIR_OPTIONS = {"--prefix", "-C", "--dir", "--cwd"}


def package_json_targets(tool, args):
    """npm/pnpm/yarn/bun version <x> (altera package.json; o npm ainda faz commit e tag) e
    npm/pnpm pkg set/delete."""
    directory, positional, skip = ".", [], False
    for i, arg in enumerate(args):
        if skip:
            skip = False
            continue
        name, eq, value = arg.partition("=")
        if name in PACKAGE_MANAGER_DIR_OPTIONS:
            if eq:
                directory = value
            elif i + 1 < len(args):
                directory, skip = args[i + 1], True
        elif not arg.startswith("-"):
            positional.append(arg)
    writes = (positional[:1] == ["version"] and (len(positional) > 1 or tool == "yarn")) or \
             (positional[:1] == ["pkg"] and positional[1:2] in (["set"], ["delete"]) and tool in ("npm", "pnpm"))
    return [os.path.join(directory, "package.json")] if writes else []


def bash_write_targets(tokens):
    """Caminhos que um comando simples provavelmente cria, altera, move ou apaga.

    Heurística: cobre redirecionamentos (>, >>, 2>, &>), tee, rm/mv/cp/ln/touch/mkdir/chmod...,
    `sed -i`/`perl -i`, `dd of=`, downloads (`curl -o/-O`, `wget`), `patch` e `npm|pnpm|yarn|bun version`/
    `npm pkg set` (package.json). Não cobre scripts, interpretadores (`python -c`) nem `find -delete`.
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
        elif tokens[i] in ("<", "<<", "<<<"):  # entrada (patch -p1 < x.patch): não é escrita nem argumento
            i += 1
        elif tokens[i].startswith("<") and not tokens[i].startswith("<("):
            pass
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
    elif cmd == "curl":
        targets += curl_targets(args)
    elif cmd == "wget":
        targets += wget_targets(args)
    elif cmd == "patch":
        targets += patch_targets(args)
    elif cmd in ("npm", "pnpm", "yarn", "bun"):
        targets += package_json_targets(cmd, args)
    return targets


# --- Código inline de interpretador citando o hook ---------------------------
INTERPRETER = re.compile(r"^(?:python[0-9.]*|pypy[0-9.]*|node|nodejs|deno|bun|perl|ruby|php)$")


INLINE_CODE_FLAGS = {"-c", "-e", "-E", "--eval", "-p", "--print", "-r"}


GUARDRAIL_PATH_MENTION = re.compile(
    r"\.claude/(?:hooks/|settings(?:\.local)?\.json)|\.github/(?:hooks/|copilot/settings(?:\.local)?\.json)")


def runs_inline_code(tokens):
    """python3 -c '...', node -e '...', python3 - <<EOF, ... | python3: código que não vem de um arquivo."""
    tokens = strip_redirections(strip_wrappers(tokens))
    if not tokens or not INTERPRETER.match(os.path.basename(tokens[0])):
        return False
    for arg in tokens[1:]:
        if arg in INLINE_CODE_FLAGS or arg == "-":
            return True
        if arg == "-m" or not arg.startswith("-"):
            return False  # módulo ou script: o código está num arquivo
    return True  # sem script: lê o código da entrada (heredoc ou pipe)


def check_inline_guardrail_edit(command):
    """Interpretador com código inline que cita o hook ou os settings: a escrita não aparece como alvo
    de um comando (Write/Edit, sed -i, >), então a autoproteção não a veria."""
    if not GUARDRAIL_PATH_MENTION.search(command):
        return
    if any(runs_inline_code(tokens) for tokens in split_segments(command)):
        decide("ask",
               "AGENTS.md §4: o comando roda código inline (python -c, heredoc, node -e...) que cita "
               ".claude/hooks/, .claude/settings ou a configuração de hooks em .github/; ele pode mudar os guardrails do Hub sem passar pela "
               "confirmação. Edite o hook e os settings com Write/Edit (docs/hub-maintenance.md) ou confirme "
               "que é a manutenção pedida.")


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
