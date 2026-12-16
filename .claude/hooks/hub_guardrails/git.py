"""Comandos git: repositório alvo, push, leitura x escrita em repositórios locais (AGENTS.md §1/§4)."""
import os
import re

import subprocess

from .core import current_branch, decide, is_local_repo, protected_branches, set_branch_override
from .shell import strip_redirections


# --- Troca de branch dentro do mesmo comando ----------------------------------
SWITCH_CREATE = {"-c", "-C", "--create", "--force-create", "--orphan"}
CHECKOUT_CREATE = {"-b", "-B", "--orphan"}
SWITCH_OPTIONS_WITH_VALUE = {"--conflict", "--recurse-submodules"}  # só na forma --opção=valor


def ref_exists(directory, ref):
    try:
        out = subprocess.run(["git", "-C", directory, "rev-parse", "--verify", "--quiet", ref],
                             capture_output=True, text=True, timeout=5)
        return out.returncode == 0
    except (OSError, subprocess.SubprocessError):
        return False


def previous_branch(directory):
    """Branch de `git switch -`/`git checkout -` (a anterior), ou None se não der para saber."""
    try:
        out = subprocess.run(["git", "-C", directory, "rev-parse", "--abbrev-ref", "@{-1}"],
                             capture_output=True, text=True, timeout=5)
        return out.stdout.strip() if out.returncode == 0 and out.stdout.strip() else None
    except (OSError, subprocess.SubprocessError):
        return None


def branch_after_switch(sub, args, directory):
    """Branch em que `git switch`/`git checkout` deixa o repositório: "" se destaca o HEAD,
    None se não troca de branch (ex.: `git checkout -- arquivo`) ou não dá para saber."""
    if sub not in ("switch", "checkout"):
        return None
    create = SWITCH_CREATE if sub == "switch" else CHECKOUT_CREATE
    positional = []
    for i, arg in enumerate(args):
        if arg == "--":
            break
        if arg in create:
            return args[i + 1] if i + 1 < len(args) else None
        if arg == "--detach" or (sub == "switch" and arg == "-d"):
            return ""
        if not arg.startswith("-") or arg == "-":
            positional.append(arg)
    if not positional:
        return None
    target = positional[0]
    if target == "-":
        return previous_branch(directory)
    if sub == "switch":
        return target.removeprefix("refs/heads/")
    # checkout <x>: só é troca de branch se <x> for uma branch (local ou do origin, que o git cria).
    if ref_exists(directory, f"refs/heads/{target}") or ref_exists(directory, f"refs/remotes/origin/{target}"):
        return target
    if ref_exists(directory, f"{target}^{{commit}}"):
        return ""  # commit, tag ou branch remota com prefixo: HEAD destacado
    return None


def track_branch_switch(sub, args, directory, separator):
    """Registra a branch para os comandos seguintes do mesmo comando Bash.

    Depois de `&&`, a troca vale (o seguinte só roda se ela der certo). Depois de `;`, `|` ou quebra
    de linha ela pode ter falhado: só vale se a branch nova for protegida, para nunca liberar o que
    a branch atual negaria. Depois de `||`, o seguinte só roda se a troca falhou: nada muda.
    """
    branch = branch_after_switch(sub, args, directory)
    if branch is None or separator == "||":
        return
    if separator == "&&" or branch in protected_branches(directory):
        set_branch_override(directory, branch)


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

    `env` traz GIT_DIR/GIT_WORK_TREE exportados antes na mesma linha de comando.
    Redirecionamentos (`2>&1`, `>log`) não são argumentos e ficam de fora."""
    tokens = strip_redirections(tokens)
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


def github_slug(directory, remote):
    """<dono>/<repo> do remoto no GitHub, ou "<dono>/<repo>" quando não dá para saber."""
    try:
        out = subprocess.run(["git", "-C", directory, "remote", "get-url", remote],
                             capture_output=True, text=True, timeout=5)
        url = out.stdout.strip() if out.returncode == 0 else ""
    except (OSError, subprocess.SubprocessError):
        url = ""
    match = re.search(r"github\.com[:/]+([^/\s]+)/([^/\s]+?)(?:\.git)?/?$", url)
    return f"{match.group(1)}/{match.group(2)}" if match else "<dono>/<repo>"


def remote_delete_hint(args, directory):
    """Para 'git push --delete' (ou ':<branch>') num repositório local: o caminho que o Hub permite."""
    positional = [a for a in args if not a.startswith("-")]
    deleting = any(a in ("--delete", "-d") for a in args)
    branches = [r.removeprefix(":").removeprefix("refs/heads/") for r in positional[1:]
                if deleting or r.startswith(":")]
    if not branches:
        return ""
    slug = github_slug(directory, positional[0] if positional else "origin")
    commands = "; ".join(f"gh api -X DELETE repos/{slug}/git/refs/heads/{b}" for b in branches)
    return (f" Para apagar a branch remota, rode da pasta do Hub (fora dos repositórios locais) "
            f"'{commands}': o hook pede a confirmação do usuário (AGENTS.md §4).")


def check_local_repo_git(sub, args, directory):
    if is_local_repo(directory) and not git_is_read_only(sub, args):
        hint = remote_delete_hint(args, directory) if sub == "push" else ""
        decide("deny",
               f"AGENTS.md §1: 'git {sub}' alteraria o repositório local {os.path.realpath(directory)}. "
               f"Trabalhe numa worktree em workspace/ (scripts/prepare-workspace.sh <repo> <branch>); "
               f"nos repositórios locais só comandos de leitura (status, log, diff...) são permitidos.{hint}")
