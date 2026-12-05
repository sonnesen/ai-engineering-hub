"""Base: caminhos do Hub, $LOCAL_REPOS_DIR, branches protegidas e o registro das decisões."""
import json
import os
import re
import subprocess


PROTECTED_BRANCHES = {"main", "master"}


HUB_ROOT = os.path.realpath(
    os.environ.get("CLAUDE_PROJECT_DIR")
    or os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..")
)


WORKSPACE = os.path.join(HUB_ROOT, "workspace")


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


# Branch para onde um `git switch`/`checkout` anterior, no mesmo comando, leva cada repositório
# (raiz do repositório -> branch; "" = HEAD destacado). Preenchida por git.track_branch_switch.
BRANCH_OVERRIDES = {}


def repo_toplevel(directory):
    try:
        out = subprocess.run(["git", "-C", directory, "rev-parse", "--show-toplevel"],
                             capture_output=True, text=True, timeout=5)
        return os.path.realpath(out.stdout.strip()) if out.returncode == 0 and out.stdout.strip() else None
    except (OSError, subprocess.SubprocessError):
        return None


def set_branch_override(directory, branch):
    top = repo_toplevel(directory)
    if top:
        BRANCH_OVERRIDES[top] = branch


def current_branch(directory):
    """Branch atual de <directory>, considerando trocas de branch anteriores no mesmo comando."""
    if BRANCH_OVERRIDES:
        top = repo_toplevel(directory)
        if top in BRANCH_OVERRIDES:
            return BRANCH_OVERRIDES[top]
    return checked_out_branch(directory)


def checked_out_branch(directory):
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


MAX_EXISTING_FILE = 2 * 1024 * 1024  # bytes lidos do arquivo atual num Write


def is_local_repo(directory):
    """Diretório em $LOCAL_REPOS_DIR, fora do Hub (e, portanto, de workspace/)."""
    path = os.path.realpath(directory)
    return is_inside(path, load_local_repos_dir()) and not is_inside(path, HUB_ROOT)
