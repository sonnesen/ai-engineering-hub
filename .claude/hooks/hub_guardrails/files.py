"""Escrita de arquivos (Edit/Write/MultiEdit/NotebookEdit): AGENTS.md §1, §4 e §6."""
import os
import re

from .core import HUB_ROOT, WORKSPACE, current_branch, decide, is_inside, load_local_repos_dir, protected_branches
from .markers import check_sensor_markers
from .changes import check_new_dependencies, check_sensitive_file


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
        check_sensitive_file(path)
        check_new_dependencies(tool_input, path)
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
