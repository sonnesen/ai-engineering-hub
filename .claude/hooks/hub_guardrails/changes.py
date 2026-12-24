"""CI, migrations, contratos e dependências novas nos workspaces (AGENTS.md §4)."""
import json
import os
import re

from .core import MAX_EXISTING_FILE, WORKSPACE, decide, is_inside


# --- CI, migrations, contratos e dependências (AGENTS.md §4) ----------------
GENERATED_DIRS = {"node_modules", ".venv", "venv", "target", "build", "out", "dist", ".git", ".gradle", "__pycache__"}


SENSITIVE_FILES = [
    ("configuração de CI", re.compile(
        r"(?:^|/)(?:\.github/workflows/[^/]+\.ya?ml|\.gitlab-ci\.yml|\.gitlab/ci/.+|Jenkinsfile[^/]*|\.circleci/.+"
        r"|azure-pipelines[^/]*\.ya?ml|\.travis\.yml|bitbucket-pipelines\.yml|\.buildkite/.+)$")),
    ("migration/schema de banco", re.compile(
        r"(?:^|/)(?:(?:db|database)/(?:migration|migrations|changelog)/.+|migrations/.+|alembic/versions/.+"
        r"|liquibase/.+|flyway/.+|schema\.prisma|schema\.sql)$")),
    ("contrato (API/eventos)", re.compile(
        r"(?:^|/)(?:(?:openapi|swagger|asyncapi)[^/]*\.(?:ya?ml|json)|[^/]+\.(?:proto|avsc|avdl|graphqls?|wsdl))$",
        re.IGNORECASE)),
]


def workspace_relative(path):
    """Caminho dentro do repositório do workspace (sem workspace/<repo>-<branch>/), ou None."""
    if not is_inside(path, WORKSPACE):
        return None
    parts = os.path.relpath(path, WORKSPACE).split(os.sep)[1:]
    if not parts or any(p in GENERATED_DIRS for p in parts[:-1]):
        return None
    return "/".join(parts)


def sensitive_kind(path):
    rel = workspace_relative(path)
    if rel:
        for kind, pattern in SENSITIVE_FILES:
            if pattern.search(rel):
                return kind
    return None


def check_sensitive_file(path):
    kind = sensitive_kind(path)
    if kind:
        decide("ask",
               f"AGENTS.md §4: {path} é {kind}. CI, schemas de banco e contratos só mudam com pedido "
               f"explícito do usuário; confirme e registre no PR (contrato: retrocompatível ou BREAKING CHANGE).")


def file_versions(tool_input, path):
    """(arquivo antes, arquivo depois) inteiros, simulando a edição; None se não der para saber."""
    if "previous_content" in tool_input:  # patch do Copilot, já simulado em copilot.py
        return tool_input["previous_content"], tool_input.get("content") or ""
    try:
        if os.path.getsize(path) > MAX_EXISTING_FILE:
            return None
        with open(path, encoding="utf-8", errors="replace") as fh:
            before = fh.read()
    except OSError:
        before = ""
    if "content" in tool_input:
        return before, tool_input.get("content") or ""
    edits = tool_input.get("edits") if "edits" in tool_input else [tool_input]
    after = before
    for e in edits or []:
        old, new = e.get("old_string"), e.get("new_string")
        if old is None or new is None or old not in after:
            return None  # a edição vai falhar: o Edit não aplica nada
        after = after.replace(old, new) if e.get("replace_all") else after.replace(old, new, 1)
    return before, after


def normalize_py(name):
    return re.sub(r"[-_.]+", "-", name).lower()


PY_REQUIREMENT = re.compile(r"^\s*([A-Za-z0-9][A-Za-z0-9._-]*)")


def py_names(requirements):
    names = set()
    for req in requirements or []:
        m = PY_REQUIREMENT.match(req) if isinstance(req, str) else None
        if m:
            names.add(normalize_py(m.group(1)))
    return names


def deps_pyproject(text):
    try:
        import tomllib
        data = tomllib.loads(text)
    except Exception:  # sem tomllib (< 3.11) ou TOML inválido no meio da edição
        return None
    names = py_names(data.get("project", {}).get("dependencies"))
    for group in list(data.get("project", {}).get("optional-dependencies", {}).values()) + \
            list(data.get("dependency-groups", {}).values()):
        names |= py_names(group)
    poetry = data.get("tool", {}).get("poetry", {})
    tables = [poetry.get("dependencies", {}), poetry.get("dev-dependencies", {})] + \
        [g.get("dependencies", {}) for g in poetry.get("group", {}).values() if isinstance(g, dict)]
    for table in tables:
        names |= {normalize_py(n) for n in table if n.lower() != "python"}
    return names


def deps_requirements(text):
    return py_names(line for line in text.splitlines() if not line.strip().startswith(("#", "-")))


def deps_package_json(text):
    try:
        data = json.loads(text)
    except ValueError:
        return None
    names = set()
    for key in ("dependencies", "devDependencies", "peerDependencies", "optionalDependencies"):
        if isinstance(data.get(key), dict):
            names |= set(data[key])
    return names


POM_DEPENDENCY = re.compile(r"<(dependency|plugin)>(.*?)</\1>", re.DOTALL)


POM_FIELD = re.compile(r"<(groupId|artifactId)>\s*([^<\s]+)\s*</\1>")


def deps_pom(text):
    text = re.sub(r"<!--.*?-->", "", text, flags=re.DOTALL)
    names = set()
    for _, body in POM_DEPENDENCY.findall(text):
        fields = dict(POM_FIELD.findall(body))
        if "artifactId" in fields:
            names.add(f"{fields.get('groupId', 'org.apache.maven.plugins')}:{fields['artifactId']}")
    return names


GRADLE_DEPENDENCY = re.compile(
    r"""^\s*(\w*(?:[Ii]mplementation|[Aa]pi|[Oo]nly|[Pp]rocessor|classpath)|(?:test)?(?:[Cc]ompile|[Rr]untime))\b\s*\(?\s*
        (?:platform\s*\(\s*|enforcedPlatform\s*\(\s*)?
        (?:["']([^"':]+:[^"':]+)[^"']*["']|(libs(?:\.\w+)+)|project\s*\(\s*["']([^"']+)["'])""",
    re.MULTILINE | re.VERBOSE)


GRADLE_PLUGIN = re.compile(r"""^\s*(?:id\s*\(?\s*["']([^"']+)["']|alias\s*\(\s*(libs\.plugins(?:\.\w+)+))""",
                           re.MULTILINE)


def deps_gradle(text):
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.DOTALL)
    text = re.sub(r"^\s*//.*$", "", text, flags=re.MULTILINE)
    names = {f"{conf} {coord or alias or 'project:' + project}"
             for conf, coord, alias, project in GRADLE_DEPENDENCY.findall(text)}
    names |= {"plugin " + (pid or alias) for pid, alias in GRADLE_PLUGIN.findall(text)}
    return names


def deps_version_catalog(text):
    try:
        import tomllib
        data = tomllib.loads(text)
    except Exception:
        return None
    return {f"{table}.{key}" for table in ("libraries", "plugins", "bundles") for key in data.get(table, {})}


PIPFILE_NON_PACKAGE_TABLES = {"source", "requires", "pipenv", "scripts"}


def deps_pipfile(text):
    """Pipenv: [packages], [dev-packages] e categorias próprias (qualquer outra tabela de pacotes)."""
    try:
        import tomllib
        data = tomllib.loads(text)
    except Exception:  # sem tomllib (< 3.11) ou TOML inválido no meio da edição
        return None
    return {f"{table} {normalize_py(name)}" for table, entries in data.items()
            if table not in PIPFILE_NON_PACKAGE_TABLES and isinstance(entries, dict) for name in entries}


DEPENDENCY_MANIFESTS = [
    (re.compile(r"(?:^|/)pyproject\.toml$"), deps_pyproject),
    (re.compile(r"(?:^|/)Pipfile$"), deps_pipfile),
    (re.compile(r"(?:^|/)requirements[^/]*\.(?:txt|in)$"), deps_requirements),
    (re.compile(r"(?:^|/)package\.json$"), deps_package_json),
    (re.compile(r"(?:^|/)pom\.xml$"), deps_pom),
    (re.compile(r"(?:^|/)[^/]+\.gradle(?:\.kts)?$"), deps_gradle),
    (re.compile(r"(?:^|/)[^/]+\.versions\.toml$"), deps_version_catalog),
]


def check_new_dependencies(tool_input, path):
    """Pede confirmação se a edição acrescenta dependência (não se só troca a versão)."""
    rel = workspace_relative(path)
    if not rel:
        return
    parser = next((fn for pattern, fn in DEPENDENCY_MANIFESTS if pattern.search(rel)), None)
    versions = file_versions(tool_input, path) if parser else None
    if not versions:
        return
    before, after = (parser(v) for v in versions)
    if before is None or after is None:
        return
    added = sorted(after - before)
    if added:
        shown = ", ".join(added[:8]) + (f" e mais {len(added) - 8}" if len(added) > 8 else "")
        decide("ask",
               f"AGENTS.md §4: a edição de {path} acrescenta dependência ({shown}). Dependência nova só com "
               f"justificativa no PR; confirme que é necessária (atualizar versão não pede confirmação).")


def dependency_manifest(path):
    rel = workspace_relative(path)
    return bool(rel) and any(pattern.search(rel) for pattern, _ in DEPENDENCY_MANIFESTS)


def check_manifest_bash_write(path):
    """Escrita via Bash num manifesto: não dá para comparar antes e depois, então pede confirmação."""
    if dependency_manifest(path):
        decide("ask",
               f"AGENTS.md §4: o comando escreve em {path}, manifesto de dependências, sem que o hook possa "
               f"conferir se acrescenta dependência. Prefira Edit/Write (verificados); dependência nova só com "
               f"justificativa no PR.")
