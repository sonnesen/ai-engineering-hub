"""gh irreversível, cleanup --force, testes pulados, adição de pacotes e limite de tentativas (AGENTS.md §4)."""
import os
import re

from .core import WORKSPACE, decide, is_inside
from .shell import strip_env_assignments, strip_wrappers


# Maven (no comando todo, para pegar também MAVEN_OPTS):
#   -DskipTests, -DskipTests=true, -Dmaven.test.skip(=true), -Dmaven.test.skip.exec, -DskipITs
MAVEN_SKIP_TESTS = re.compile(
    r"-D(skipTests|maven\.test\.skip(\.exec)?|skipITs)(=(?!false\b)\S*)?(?=\s|$|['\"])")


# Gradle (só em comandos gradle/gradlew): -x test / --exclude-task check / -x :modulo:integrationTest
GRADLE_EXCLUDED_TASK = re.compile(r"(test|check)", re.IGNORECASE)


PACKAGE_ADD = {  # gerenciador -> subcomandos que acrescentam pacote ao manifesto
    "npm": {"install", "i", "add", "isntall", "in"},
    "pnpm": {"add", "install", "i"},
    "yarn": {"add"},
    "bun": {"add", "install", "i"},
    "uv": {"add"},
    "poetry": {"add"},
}


def check_package_add(tokens):
    tokens = strip_wrappers(strip_env_assignments(tokens))
    if len(tokens) < 2:
        return
    tool = os.path.basename(tokens[0])
    if tool not in PACKAGE_ADD:
        return
    args = tokens[1:]
    sub_index = next((i for i, a in enumerate(args) if not a.startswith("-")), None)
    if sub_index is None or args[sub_index] not in PACKAGE_ADD[tool]:
        return
    packages = [a for a in args[sub_index + 1:] if not a.startswith("-")]
    if tool == "uv" and args[sub_index] == "add" and not packages and "-r" in args:
        packages = ["(de requirements)"]
    if packages:
        decide("ask",
               f"AGENTS.md §4: '{tool} {args[sub_index]} {' '.join(packages)}' acrescenta dependência. Dependência "
               f"nova só com justificativa no PR; confirme que é necessária.")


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
    elif len(tokens) > 1 and tokens[1] == "api":
        check_gh_api(tokens[2:])


# gh api: o mesmo efeito dos comandos acima (e de push/commit) pela API REST ou GraphQL.
# (padrão do endpoint, métodos de escrita que contam, ação) — o endpoint vem sem "/" inicial nem query.
GH_API_IRREVERSIBLE = [
    (re.compile(r"^repos/[^/]+/[^/]+/pulls/\d+/merge$"), {"PUT"}, "merge de PR"),
    (re.compile(r"^repos/[^/]+/[^/]+/merges$"), {"POST"}, "merge direto entre branches"),
    (re.compile(r"^repos/[^/]+/[^/]+/git/refs/.+"), {"PATCH", "DELETE"}, "alteração ou remoção de branch/tag"),
    (re.compile(r"^repos/[^/]+/[^/]+/branches/[^/]+/rename$"), {"POST"}, "renomeação de branch"),
    (re.compile(r"^repos/[^/]+/[^/]+/contents/.+"), {"PUT", "DELETE"}, "commit direto pela API (sem PR)"),
    (re.compile(r"^repos/[^/]+/[^/]+/releases(?:/.*)?$"), {"POST", "PATCH", "DELETE"}, "criação, alteração ou remoção de release"),
    (re.compile(r"^repos/[^/]+/[^/]+$"), {"PATCH", "DELETE"}, "remoção ou alteração do repositório (ex.: arquivar)"),
]


# Opções do gh api que consomem o próximo token (o valor não é o endpoint).
GH_API_OPTIONS_WITH_VALUE = {"-X", "--method", "-H", "--header", "-f", "--raw-field", "-F", "--field",
                             "--input", "-q", "--jq", "-t", "--template", "--hostname", "--cache", "-p", "--preview"}


GH_API_BODY_OPTIONS = ("-f", "--raw-field", "-F", "--field", "--input")  # sem -X, o gh api usa POST


def gh_api_request(args):
    """(método, endpoint, valores dos campos) de um `gh api ...`."""
    method, endpoint, fields, i = None, None, [], 0
    while i < len(args):
        arg = args[i]
        name, eq, inline = arg.partition("=")
        if arg.startswith("-X") and len(arg) > 2:            # -XPUT
            method = arg[2:]
        elif name == "--method" and eq:
            method = inline
        elif arg in ("-X", "--method") and i + 1 < len(args):
            method = args[i + 1]
        elif name in GH_API_BODY_OPTIONS and eq and name.startswith("--"):
            fields.append(inline)
            method = method or "POST"
        elif arg in GH_API_BODY_OPTIONS:
            if i + 1 < len(args):
                fields.append(args[i + 1])
            method = method or "POST"
        if arg in GH_API_OPTIONS_WITH_VALUE:
            i += 2
            continue
        if not arg.startswith("-") and endpoint is None:
            endpoint = arg
        i += 1
    return (method or "GET").upper(), endpoint or "", fields


def check_gh_api(args):
    method, endpoint, fields = gh_api_request(args)
    path = re.sub(r"^(?:https?://[^/]+)?/+", "", endpoint).split("?", 1)[0].rstrip("/")
    if path == "graphql":
        if any(re.search(r"\bmutation\b", f) for f in fields):
            decide("ask", "AGENTS.md §4: 'gh api graphql' com mutation pode fazer merge, apagar branch ou "
                          "alterar o repositório; confirme a ação com o usuário.")
        return
    for pattern, methods, action in GH_API_IRREVERSIBLE:
        if method in methods and pattern.search(path):
            decide("ask", f"AGENTS.md §4: {action} via 'gh api -X {method} {endpoint}' é irreversível ou "
                          f"externo e exige confirmação do usuário (o mesmo vale para 'gh pr merge', "
                          f"'git push --delete' etc.).")
            return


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


def attempt_limit(target):
    """Sensores da última execução do run-sensors.sh em <target> que atingiram o limite de 3 tentativas."""
    workspace = os.path.realpath(WORKSPACE)
    target = os.path.realpath(target)
    if not is_inside(target, workspace) or target == workspace:
        return []
    parts = os.path.relpath(target, workspace).split(os.sep)
    runs_dir = os.path.join(workspace, ".sensors", parts[0], "/".join(parts[1:]) or "_raiz")
    try:
        last = max(d for d in os.listdir(runs_dir) if os.path.isdir(os.path.join(runs_dir, d)))
        with open(os.path.join(runs_dir, last, "limite.tsv"), encoding="utf-8") as fh:
            return [line.rstrip("\n").split("\t") for line in fh if line.strip()]
    except (OSError, ValueError):
        return []


def check_attempt_limit(tokens, directory):
    """Pede confirmação para rodar os sensores de novo depois de atingir o limite de 3 tentativas."""
    tokens = strip_wrappers(strip_env_assignments(tokens))
    if not tokens or os.path.basename(tokens[0]) != "run-sensors.sh":
        return
    args = tokens[1:]
    if "--dry-run" in args or "-h" in args or "--help" in args:
        return
    positional, skip_next = [], False
    for arg in args:
        if skip_next:
            skip_next = False
        elif arg in ("--baseline", "--timeout"):
            skip_next = True
        elif not arg.startswith("-"):
            positional.append(arg)
    target = os.path.join(directory, os.path.expanduser(positional[0])) if positional else directory
    hits = attempt_limit(target)
    if hits:
        shown = ", ".join(f"{h[0]} ({h[1]} falhas seguidas)" if len(h) > 1 else h[0] for h in hits)
        decide("ask",
               f"AGENTS.md §4: limite de 3 tentativas atingido em {target}: {shown}. Pare, desfaça a tentativa "
               f"em andamento e reporte diagnóstico, hipóteses e próximos passos; rodar os sensores de novo "
               f"só com a confirmação do usuário.")
