#!/usr/bin/env python3
"""Hook PreToolUse do ai-engineering-hub: impõe os guardrails do AGENTS.md.

Lê o evento do Claude Code no stdin e, quando uma regra se aplica, devolve
`hookSpecificOutput.permissionDecision` ("deny" ou "ask") com o motivo.
Sem regra aplicável, não imprime nada e a ferramenta segue o fluxo normal.

Regras:
  Escrita de arquivos (Edit/Write/MultiEdit/NotebookEdit) — AGENTS.md §1 e §6
    - dentro de workspace/                       -> segue; pede confirmação se acrescentar
      marcadores que desligam sensores (@Disabled, it.skip, # type: ignore, eslint-disable...)
    - dentro do Hub, fora de workspace/          -> nega se o Hub estiver na branch protegida
    - .claude/hooks/ e .claude/settings*.json do Hub -> pede confirmação (o hook se protege)
    - outro repositório de $LOCAL_REPOS_DIR      -> nega
    - ~/.claude/ e scratchpad /tmp/claude-*      -> segue
    - qualquer outro caminho                     -> pede confirmação
  Bash — AGENTS.md §4
    - git push --force / -f / +refspec / --mirror -> nega (--force-with-lease é permitido)
    - git push --all                             -> pede confirmação
    - git push para branch protegida             -> nega (HEAD/@ resolvidos para a branch atual)
    - git commit em branch protegida             -> nega
    - git commit com segredo no stage (.env, chave privada, token) -> nega
    - GIT_DIR/GIT_WORK_TREE/--git-dir/--work-tree: as regras valem para o repositório apontado
    - apagar branch remota (--delete, :branch)   -> pede confirmação
    - scripts/cleanup-workspace.sh --force         -> pede confirmação (mesmo no allowlist)
    - gh pr merge, gh release create/delete,
      gh repo delete/archive                     -> pede confirmação
    - git que altera repositório de $LOCAL_REPOS_DIR (fora do Hub) -> nega (leitura segue)
    - escrita via Bash em $LOCAL_REPOS_DIR (fora do Hub) -> nega
      (heurística: >, >>, tee, rm, mv, cp, ln, touch, mkdir, chmod, sed -i, perl -i, dd of=)
  Branch protegida = main, master e a branch padrão do remoto (<remote>/HEAD, ex.: develop).
    - comandos que pulam testes (-DskipTests, gradle -x test, pytest --deselect/--ignore,
      --passWithNoTests, --testPathIgnorePatterns) e git commit/push --no-verify -> pede confirmação

Limitação: a escrita via Bash é detectada por heurística; scripts, interpretadores
(python -c, node -e) e find -delete não são cobertos.
"""
import json
import os
import re
import shlex
import subprocess
import sys

PROTECTED_BRANCHES = {"main", "master"}
HUB_ROOT = os.path.realpath(
    os.environ.get("CLAUDE_PROJECT_DIR")
    or os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
)
WORKSPACE = os.path.join(HUB_ROOT, "workspace")

# Maven (no comando todo, para pegar também MAVEN_OPTS):
#   -DskipTests, -DskipTests=true, -Dmaven.test.skip(=true), -Dmaven.test.skip.exec, -DskipITs
MAVEN_SKIP_TESTS = re.compile(
    r"-D(skipTests|maven\.test\.skip(\.exec)?|skipITs)(=(?!false\b)\S*)?(?=\s|$|['\"])")
# Gradle (só em comandos gradle/gradlew): -x test / --exclude-task check / -x :modulo:integrationTest
GRADLE_EXCLUDED_TASK = re.compile(r"(test|check)", re.IGNORECASE)


ENV_LINE = re.compile(r"^(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$")
QUOTED = re.compile(r"""^(["'])(.*?)\1\s*(?:#.*)?$""")  # aspas, com comentário opcional depois


def read_env_file(path):
    """Lê o .env do Hub com as mesmas regras do prepare-workspace.sh: `export` opcional,
    espaços ao redor de `=`, aspas simples ou duplas, comentários (linha própria ou após o
    valor, fora de aspas), `~/` -> $HOME, CRLF. Chave repetida: vale a última."""
    values = {}
    with open(path, encoding="utf-8") as fh:
        for raw in fh:
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            match = ENV_LINE.match(line)
            if not match:
                continue
            key, value = match.group(1), match.group(2).strip()
            quoted = QUOTED.match(value)
            if quoted:
                value = quoted.group(2)
            else:
                value = re.split(r"\s#", value, maxsplit=1)[0].strip()
            if value == "~" or value.startswith("~/"):
                value = os.path.expanduser("~") + value[1:]
            values[key] = value
    return values


def load_local_repos_dir():
    """Precedência: variável de ambiente > .env do Hub > pasta que contém o Hub."""
    value = os.environ.get("LOCAL_REPOS_DIR")
    env_file = os.path.join(HUB_ROOT, ".env")
    if not value and os.path.isfile(env_file):
        value = read_env_file(env_file).get("LOCAL_REPOS_DIR")
    return os.path.realpath(value or os.path.dirname(HUB_ROOT))


def is_inside(path, root):
    return path == root or path.startswith(root.rstrip(os.sep) + os.sep)


def current_branch(directory):
    try:
        out = subprocess.run(
            ["git", "-C", directory, "branch", "--show-current"],
            capture_output=True, text=True, timeout=5,
        )
        return out.stdout.strip() if out.returncode == 0 else ""
    except (OSError, subprocess.SubprocessError):
        return ""


def protected_branches(directory, remote="origin"):
    """main, master e a branch padrão do remoto (para onde <remote>/HEAD aponta, ex.: develop)."""
    protected = set(PROTECTED_BRANCHES)
    try:
        out = subprocess.run(
            ["git", "-C", directory, "symbolic-ref", "--quiet", "--short", f"refs/remotes/{remote}/HEAD"],
            capture_output=True, text=True, timeout=5,
        )
        if out.returncode == 0 and out.stdout.strip():
            protected.add(out.stdout.strip().removeprefix(f"{remote}/"))
    except (OSError, subprocess.SubprocessError):
        pass
    return protected


FINDINGS = []  # (decisão, motivo); "deny" prevalece sobre "ask"


def decide(decision, reason):
    FINDINGS.append((decision, reason))


def emit():
    if not FINDINGS:
        return
    denies = [r for d, r in FINDINGS if d == "deny"]
    decision = "deny" if denies else "ask"
    reasons = denies or [r for _, r in FINDINGS]
    print(json.dumps({
        "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": decision,
            "permissionDecisionReason": " | ".join(dict.fromkeys(reasons)),
        }
    }, ensure_ascii=False))


# --- Escrita de arquivos -----------------------------------------------------
def is_guardrail_config(path):
    """O próprio hook e os settings que o registram: mudá-los altera os guardrails na hora
    (o hook é relido a cada chamada)."""
    claude_dir = os.path.join(HUB_ROOT, ".claude")
    return is_inside(path, os.path.join(claude_dir, "hooks")) or (
        os.path.dirname(path) == claude_dir and re.match(r"^settings(\.local)?\.json$", os.path.basename(path)))


def ask_guardrail_change(path):
    decide("ask",
           f"AGENTS.md §4: {path} define os guardrails do Hub (hook ou settings). Uma mudança aqui vale "
           f"imediatamente e pode enfraquecê-los; confirme que é a manutenção pedida.")


def check_file_write(tool_input, cwd):
    raw = tool_input.get("file_path") or tool_input.get("notebook_path")
    if not raw:
        return
    path = os.path.realpath(os.path.join(cwd, os.path.expanduser(raw)))

    if is_inside(path, WORKSPACE):
        check_sensor_markers(tool_input, path)
        return
    if is_inside(path, HUB_ROOT):
        branch = current_branch(HUB_ROOT)
        if branch in protected_branches(HUB_ROOT):
            decide("deny",
                   f"AGENTS.md §6: o Hub está na branch '{branch}'. Crie uma branch "
                   f"(ex.: git switch -c docs/<descricao>) antes de editar {path}.")
        if is_guardrail_config(path):
            ask_guardrail_change(path)
        return

    home = os.path.expanduser("~")
    if is_inside(path, os.path.join(home, ".claude")) or re.match(r"^/tmp/claude-[^/]+/", path):
        return

    local_repos = load_local_repos_dir()
    if is_inside(path, local_repos):
        decide("deny",
               f"AGENTS.md §1: {path} fica em $LOCAL_REPOS_DIR ({local_repos}). Repositórios alvo só "
               f"são alterados dentro de workspace/ (scripts/prepare-workspace.sh <repo> <branch>).")
        return
    decide("ask", f"Escrita fora do Hub e de workspace/: {path}. Confirme se é intencional.")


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
MAX_EXISTING_FILE = 2 * 1024 * 1024  # bytes lidos do arquivo atual num Write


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
    if "content" in tool_input:  # Write: compara com o arquivo atual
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


GIT_LOCATION_VARS = ("GIT_DIR", "GIT_WORK_TREE")


def repo_from_git_location(directory, git_dir, work_tree):
    """Pasta do repositório em que o git vai agir, considerando --git-dir/--work-tree (ou GIT_DIR/
    GIT_WORK_TREE). A work tree prevalece; um git dir `.../repo/.git` aponta para `.../repo`."""
    if work_tree:
        return os.path.join(directory, os.path.expanduser(work_tree))
    if git_dir:
        path = os.path.normpath(os.path.join(directory, os.path.expanduser(git_dir)))
        return os.path.dirname(path) if os.path.basename(path) == ".git" else path
    return directory


def parse_git(tokens, cwd, env=None):
    """Retorna (subcomando, args, diretório do repositório) se o comando for git; senão None.

    `env` traz GIT_DIR/GIT_WORK_TREE exportados antes na mesma linha de comando."""
    location = dict(env or {})
    if tokens and os.path.basename(tokens[0]) == "env":  # env [-opções] VAR=x git ...
        tokens = tokens[1:]
        while tokens and tokens[0].startswith("-"):
            tokens = tokens[1:]
    while tokens and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", tokens[0]):  # VAR=x git ...
        key, value = tokens[0].split("=", 1)
        if key in GIT_LOCATION_VARS:
            location[key] = value
        tokens = tokens[1:]
    if not tokens or os.path.basename(tokens[0]) != "git":
        return None
    i, directory = 1, cwd
    while i < len(tokens) and tokens[i].startswith("-"):
        opt = tokens[i]
        if opt == "-C" and i + 1 < len(tokens):
            directory = os.path.join(directory, os.path.expanduser(tokens[i + 1]))
            i += 2
        elif opt in ("--git-dir", "--work-tree") and i + 1 < len(tokens):
            location["GIT_DIR" if opt == "--git-dir" else "GIT_WORK_TREE"] = tokens[i + 1]
            i += 2
        elif opt.startswith(("--git-dir=", "--work-tree=")):
            name, value = opt.split("=", 1)
            location["GIT_DIR" if name == "--git-dir" else "GIT_WORK_TREE"] = value
            i += 1
        elif opt in ("-c", "--namespace") and i + 1 < len(tokens):
            i += 2
        else:
            i += 1
    if i >= len(tokens):
        return None
    repo = repo_from_git_location(directory, location.get("GIT_DIR"), location.get("GIT_WORK_TREE"))
    return tokens[i], tokens[i + 1:], repo


def push_target(ref, directory):
    """Branch remota que um refspec atualiza. `HEAD`/`@` sem `:` é a branch atual."""
    ref = ref.removeprefix("+")
    src, sep, dst = ref.partition(":")
    if not sep:
        dst = current_branch(directory) if src in ("HEAD", "@") else src
    return dst.removeprefix("refs/heads/")


def check_git_push(args, directory):
    for arg in args:
        if arg in ("--force", "-f") or (re.match(r"^-[a-zA-Z]*f[a-zA-Z]*$", arg) and not arg.startswith("--")):
            decide("deny",
                   "AGENTS.md §4: git push --force é proibido. Na sua própria branch, se indispensável, "
                   "use --force-with-lease.")
    if "--mirror" in args:
        decide("deny", "AGENTS.md §4: git push --mirror reescreve todas as refs do remoto (equivale a --force).")
    if "--all" in args or "--branches" in args:
        decide("ask", "AGENTS.md §4: git push --all envia todas as branches locais, inclusive a padrão. "
                      "Envie só a branch de trabalho.")
    positional = [a for a in args if not a.startswith("-")]
    refspecs = positional[1:]  # o primeiro posicional é o remoto
    protected = protected_branches(directory, positional[0] if positional else "origin")
    deleting = any(a in ("--delete", "-d") for a in args)
    for ref in refspecs:
        if deleting or ref.startswith(":"):
            decide("ask", f"AGENTS.md §4: apagar a branch remota '{push_target(ref, directory)}' é "
                          f"irreversível e exige confirmação do usuário.")
        if ref.startswith("+"):
            decide("deny", f"AGENTS.md §4: refspec forçado '{ref}' equivale a git push --force.")
        target = push_target(ref, directory)
        if target in protected:
            decide("deny", f"AGENTS.md §4: push para '{target}' (branch protegida/padrão) é proibido. "
                           f"Entregue por branch + PR.")
    if not refspecs:
        branch = current_branch(directory)
        if branch in protected:
            decide("deny", f"AGENTS.md §4: a branch atual é '{branch}'; push para ela é proibido.")


# Subcomandos git que só leem o repositório (permitidos nos repositórios de $LOCAL_REPOS_DIR).
GIT_READ_ONLY = {
    "status", "log", "show", "diff", "blame", "grep", "shortlog", "describe", "whatchanged",
    "ls-files", "ls-tree", "ls-remote", "rev-parse", "rev-list", "cat-file", "show-ref",
    "for-each-ref", "merge-base", "name-rev", "check-ignore", "count-objects", "version", "help",
}
# Subcomandos que só leem quando a ação (primeiro argumento) é de leitura.
GIT_READ_ONLY_ACTIONS = {
    "remote": {"-v", "--verbose", "show", "get-url"},
    "worktree": {"list"},
    "stash": {"list", "show"},
    "reflog": {"show"},
}
GIT_BARE_LISTS = {"remote", "reflog"}  # sem ação, listam (`git stash` sozinho é `stash push`)
GIT_LIST_FLAGS = {"-l", "--list", "--contains", "--no-contains", "--merged", "--no-merged", "--points-at"}
GIT_BRANCH_TAG_WRITE_FLAGS = {
    "-d", "-D", "--delete", "-m", "-M", "--move", "-c", "-C", "--copy", "-f", "--force",
    "-u", "--set-upstream-to", "--unset-upstream", "--edit-description", "-a", "--annotate",
    "-s", "--sign", "-F", "--file", "--track", "--no-track",
}


def git_is_read_only(sub, args):
    if sub in GIT_READ_ONLY:
        return True
    if sub in GIT_READ_ONLY_ACTIONS:
        if not args:
            return sub in GIT_BARE_LISTS
        return args[0] in GIT_READ_ONLY_ACTIONS[sub]
    if sub in ("branch", "tag"):
        flags = {a.split("=", 1)[0] for a in args if a.startswith("-")}
        if sub == "branch":
            flags.discard("-a")  # em branch, -a é --all (listar); em tag, é --annotate
            if "--show-current" in flags:
                return True
        if flags & GIT_BRANCH_TAG_WRITE_FLAGS:
            return False
        has_positional = any(not a.startswith("-") for a in args)
        return not has_positional or bool(flags & GIT_LIST_FLAGS)
    if sub == "config":
        return any(a in ("-l", "--list", "--get", "--get-all", "--get-regexp") for a in args)
    return False


def is_local_repo(directory):
    """Diretório em $LOCAL_REPOS_DIR, fora do Hub (e, portanto, de workspace/)."""
    path = os.path.realpath(directory)
    return is_inside(path, load_local_repos_dir()) and not is_inside(path, HUB_ROOT)


def check_local_repo_git(sub, args, directory):
    if is_local_repo(directory) and not git_is_read_only(sub, args):
        decide("deny",
               f"AGENTS.md §1: 'git {sub}' alteraria o repositório local {os.path.realpath(directory)}. "
               f"Trabalhe numa worktree em workspace/ (scripts/prepare-workspace.sh <repo> <branch>); "
               f"nos repositórios locais só comandos de leitura (status, log, diff...) são permitidos.")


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


# --- Segredos no commit (AGENTS.md §4) -------------------------------------
SECRET_FILE = re.compile(r"""(?:^|/)(?:
    \.env(?:\.(?!example$|sample$|template$|dist$|defaults?$)[\w.-]+)?   # .env, .env.local (não .env.example)
  | [^/]*\.(?:pem|key|p12|pfx|jks|keystore)
  | id_(?:rsa|dsa|ecdsa|ed25519)
  | credentials\.json | \.npmrc | \.pypirc | \.netrc
)$""", re.VERBOSE)
SECRET_CONTENT = [
    (re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----"), "chave privada"),
    (re.compile(r"\bAKIA[0-9A-Z]{16}\b"), "chave de acesso AWS"),
    (re.compile(r"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{36}\b|\bgithub_pat_[A-Za-z0-9_]{40,}"), "token do GitHub"),
    (re.compile(r"\bxox[abprs]-[A-Za-z0-9-]{10,}"), "token do Slack"),
    (re.compile(r"\bsk-(?:ant-|proj-)?[A-Za-z0-9_-]{32,}"), "chave de API (sk-...)"),
    (re.compile(r"\bAIza[0-9A-Za-z_-]{35}\b"), "chave de API do Google"),
]
MAX_DIFF_BYTES = 4 * 1024 * 1024


def git_output(directory, *args):
    try:
        out = subprocess.run(["git", "-C", directory, *args], capture_output=True, timeout=5)
        return out.stdout.decode("utf-8", errors="replace") if out.returncode == 0 else ""
    except (OSError, subprocess.SubprocessError):
        return ""


def check_commit_secrets(args, directory):
    """Nega o commit se o que vai entrar nele tem cara de segredo: nome de arquivo (.env, chave
    privada...) ou conteúdo adicionado (chave privada, tokens conhecidos). Não repete o segredo."""
    diff_scope = ["--cached"]
    if any(a in ("-a", "--all") or re.match(r"^-[a-zA-Z]*a[a-zA-Z]*$", a) for a in args if not a.startswith("--")
           or a == "--all"):
        diff_scope = ["HEAD"] if git_output(directory, "rev-parse", "--verify", "-q", "HEAD") else ["--cached"]
    names = git_output(directory, "diff", *diff_scope, "--name-only", "--diff-filter=ACMR").split("\n")
    if diff_scope == ["HEAD"]:  # -a também leva arquivos já rastreados modificados, não os novos
        names += git_output(directory, "diff", "--cached", "--name-only", "--diff-filter=ACMR").split("\n")
    found = sorted({n for n in names if n and SECRET_FILE.search(n)})
    diff = git_output(directory, "diff", *diff_scope, "-U0", "--no-color", "--diff-filter=ACMR")[:MAX_DIFF_BYTES]
    current = None
    for line in diff.split("\n"):
        if line.startswith("+++ b/"):
            current = line[6:]
        elif line.startswith("+") and not line.startswith("+++"):
            for pattern, label in SECRET_CONTENT:
                if pattern.search(line):
                    found.append(f"{current}: {label}")
    if found:
        decide("deny",
               "AGENTS.md §4: o commit levaria possíveis segredos (" + "; ".join(dict.fromkeys(found)) + "). "
               "Tire-os do stage (git restore --staged <arquivo>), use .gitignore/variáveis de ambiente "
               "e reporte ao usuário; não copie o valor.")


# gh <grupo> <ação> irreversíveis ou externos (AGENTS.md §4: exigem confirmação do usuário).
GH_IRREVERSIBLE = {
    ("pr", "merge"): "merge de PR",
    ("release", "create"): "criação de release",
    ("release", "delete"): "remoção de release",
    ("repo", "delete"): "remoção de repositório",
    ("repo", "archive"): "arquivamento de repositório",
}


def check_gh(tokens):
    tokens = strip_env_assignments(tokens)
    if not tokens or os.path.basename(tokens[0]) != "gh":
        return
    action = GH_IRREVERSIBLE.get(tuple(tokens[1:3]))
    if action:
        decide("ask", f"AGENTS.md §4: {action} ('{' '.join(tokens[:3])}') é irreversível ou externo e "
                      f"exige confirmação do usuário.")


def check_cleanup_force(tokens):
    """cleanup-workspace.sh --force descarta trabalho pendente (AGENTS.md §1): sempre confirmar,
    mesmo com o script no allowlist de .claude/settings.json."""
    tokens = strip_env_assignments(tokens)
    if tokens and os.path.basename(tokens[0]) == "cleanup-workspace.sh" and "--force" in tokens:
        decide("ask", "AGENTS.md §1: cleanup-workspace.sh --force DESCARTA trabalho pendente (alterações, "
                      "commits não enviados, stash) e exige confirmação do usuário.")


def gradle_skipped_task(tokens):
    """Retorna a task de teste excluída (-x/--exclude-task) num comando gradle/gradlew, se houver."""
    if not tokens or os.path.basename(tokens[0]) not in ("gradle", "gradlew"):
        return None
    for i, tok in enumerate(tokens):
        task = None
        if tok in ("-x", "--exclude-task") and i + 1 < len(tokens):
            task = tokens[i + 1]
        elif tok.startswith("--exclude-task="):
            task = tok.split("=", 1)[1]
        if task and GRADLE_EXCLUDED_TASK.search(task):
            return f"{tok} {task}" if "=" not in tok else tok
    return None


PYTEST_SKIP_OPTIONS = ("--deselect", "--ignore", "--ignore-glob")
JS_SKIP_OPTIONS = ("--passWithNoTests", "--testPathIgnorePatterns", "--testPathIgnorePattern")


def skipped_by_test_runner(tokens):
    """pytest --deselect/--ignore e jest/vitest --passWithNoTests/--testPathIgnorePatterns."""
    is_pytest = any(os.path.basename(t) in ("pytest", "py.test") for t in tokens)
    for tok in tokens:
        option = tok.split("=", 1)[0]
        if (is_pytest and option in PYTEST_SKIP_OPTIONS) or option in JS_SKIP_OPTIONS:
            return tok
    return None


def ask_skip_tests(found):
    decide("ask",
           f"AGENTS.md §4: o comando pula testes ('{found}'). Isso não pode ser usado para fazer "
           f"um sensor passar. Confirme se é um uso legítimo (ex.: instalar um módulo dependente).")


def check_bash(tool_input, cwd):
    command = tool_input.get("command") or ""
    directory = cwd
    git_env = {}  # GIT_DIR/GIT_WORK_TREE exportados antes, na mesma linha de comando
    for tokens in split_segments(command):
        if tokens[0] == "cd" and len(tokens) > 1:  # cd repo && git push ...
            directory = os.path.join(directory, os.path.expanduser(tokens[1]))
            continue
        if tokens[0] == "export":  # export GIT_DIR=... ; git reset
            for assignment in tokens[1:]:
                key, _, value = assignment.partition("=")
                if key in GIT_LOCATION_VARS and value:
                    git_env[key] = value
            continue
        check_gh(tokens)
        check_cleanup_force(tokens)
        check_bash_writes(tokens, directory)
        skipped = gradle_skipped_task(tokens) or skipped_by_test_runner(tokens)
        if skipped:
            ask_skip_tests(skipped)
        parsed = parse_git(tokens, directory, git_env)
        if not parsed:
            continue
        sub, args, repo = parsed  # repo: só deste comando (-C não vale para os seguintes)
        check_local_repo_git(sub, args, repo)
        if sub in ("commit", "push") and ("--no-verify" in args or (sub == "commit" and "-n" in args)):
            decide("ask",
                   f"AGENTS.md §4: git {sub} --no-verify pula os hooks do repositório (pre-commit/pre-push), "
                   f"que podem ser sensores. Confirme se é legítimo.")
        if sub == "push":
            check_git_push(args, repo)
        elif sub == "commit":
            check_commit_secrets(args, repo)
            branch = current_branch(repo)
            if branch in protected_branches(repo):
                decide("deny",
                       f"AGENTS.md §4/§6: commit em '{branch}' (branch protegida/padrão) é proibido. Crie uma branch antes "
                       f"(git switch -c <tipo>/<descricao>).")

    match = MAVEN_SKIP_TESTS.search(command)
    if match:
        ask_skip_tests(match.group(0).strip())


def main():
    try:
        event = json.load(sys.stdin)
    except json.JSONDecodeError:
        return
    tool = event.get("tool_name", "")
    tool_input = event.get("tool_input") or {}
    cwd = event.get("cwd") or os.getcwd()
    if tool in ("Edit", "Write", "MultiEdit", "NotebookEdit"):
        check_file_write(tool_input, cwd)
    elif tool == "Bash":
        check_bash(tool_input, cwd)
    emit()


if __name__ == "__main__":
    main()
