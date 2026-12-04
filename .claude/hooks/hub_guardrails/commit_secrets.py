"""Segredos no que vai entrar num commit (AGENTS.md §4)."""
import re
import subprocess

from .core import decide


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
