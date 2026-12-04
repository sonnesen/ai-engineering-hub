#!/usr/bin/env python3
"""Hook PreToolUse do ai-engineering-hub: impõe os guardrails do AGENTS.md.

Lê o evento do Claude Code no stdin e, quando uma regra se aplica, devolve
`hookSpecificOutput.permissionDecision` ("deny" ou "ask") com o motivo.
Sem regra aplicável, não imprime nada e a ferramenta segue o fluxo normal.

Regras:
  Escrita de arquivos (Edit/Write/MultiEdit/NotebookEdit) — AGENTS.md §1 e §6
    - dentro de workspace/                       -> segue
    - dentro do Hub, fora de workspace/          -> nega se o Hub estiver na branch protegida
    - outro repositório de $LOCAL_REPOS_DIR      -> nega
    - ~/.claude/ e scratchpad /tmp/claude-*      -> segue
    - qualquer outro caminho                     -> pede confirmação
  Bash — AGENTS.md §4
    - git push --force / -f / +refspec / --mirror -> nega (--force-with-lease é permitido)
    - git push --all                             -> pede confirmação
    - git push para branch protegida             -> nega (HEAD/@ resolvidos para a branch atual)
    - git commit em branch protegida             -> nega
    - apagar branch remota (--delete, :branch)   -> pede confirmação
    - gh pr merge, gh release create/delete,
      gh repo delete/archive                     -> pede confirmação
    - git que altera repositório de $LOCAL_REPOS_DIR (fora do Hub) -> nega (leitura segue)
  Branch protegida = main, master e a branch padrão do remoto (<remote>/HEAD, ex.: develop).
    - comandos que pulam testes                  -> pede confirmação

Limitação: escrita feita por comandos Bash (sed -i, >, tee...) não é coberta.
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
def check_file_write(tool_input, cwd):
    raw = tool_input.get("file_path") or tool_input.get("notebook_path")
    if not raw:
        return
    path = os.path.realpath(os.path.join(cwd, os.path.expanduser(raw)))

    if is_inside(path, WORKSPACE):
        return
    if is_inside(path, HUB_ROOT):
        branch = current_branch(HUB_ROOT)
        if branch in protected_branches(HUB_ROOT):
            decide("deny",
                   f"AGENTS.md §6: o Hub está na branch '{branch}'. Crie uma branch "
                   f"(ex.: git switch -c docs/<descricao>) antes de editar {path}.")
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


def parse_git(tokens, cwd):
    """Retorna (subcomando, args, diretório) se o comando for git; senão None."""
    tokens = strip_env_assignments(tokens)
    if not tokens or os.path.basename(tokens[0]) != "git":
        return None
    i, directory = 1, cwd
    while i < len(tokens) and tokens[i].startswith("-"):
        opt = tokens[i]
        if opt == "-C" and i + 1 < len(tokens):
            directory = os.path.join(directory, os.path.expanduser(tokens[i + 1]))
            i += 2
        elif opt in ("-c", "--git-dir", "--work-tree", "--namespace") and i + 1 < len(tokens):
            i += 2
        else:
            i += 1
    if i >= len(tokens):
        return None
    return tokens[i], tokens[i + 1:], directory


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


def ask_skip_tests(found):
    decide("ask",
           f"AGENTS.md §4: o comando pula testes ('{found}'). Isso não pode ser usado para fazer "
           f"um sensor passar. Confirme se é um uso legítimo (ex.: instalar um módulo dependente).")


def check_bash(tool_input, cwd):
    command = tool_input.get("command") or ""
    directory = cwd
    for tokens in split_segments(command):
        if tokens[0] == "cd" and len(tokens) > 1:  # cd repo && git push ...
            directory = os.path.join(directory, os.path.expanduser(tokens[1]))
            continue
        check_gh(tokens)
        skipped = gradle_skipped_task(tokens)
        if skipped:
            ask_skip_tests(skipped)
        parsed = parse_git(tokens, directory)
        if not parsed:
            continue
        sub, args, directory = parsed
        check_local_repo_git(sub, args, directory)
        if sub == "push":
            check_git_push(args, directory)
        elif sub == "commit":
            branch = current_branch(directory)
            if branch in protected_branches(directory):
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
