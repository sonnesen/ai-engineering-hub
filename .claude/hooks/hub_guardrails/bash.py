"""Regras de Bash: aplica as verificações a cada segmento do comando."""
import os

from .core import current_branch, decide, protected_branches
from .shell import check_bash_writes, check_inline_guardrail_edit, split_segments_with_separators, strip_heredoc_bodies
from .git import GIT_LOCATION_VARS, check_git_push, check_local_repo_git, parse_git, track_branch_switch
from .commit_secrets import check_commit_secrets
from .commands import MAVEN_SKIP_TESTS, ask_skip_tests, check_attempt_limit, check_cleanup_force, check_gh, check_package_add, gradle_skipped_task, skipped_by_test_runner


def check_bash(tool_input, cwd):
    command = tool_input.get("command") or ""
    directory = cwd
    git_env = {}  # GIT_DIR/GIT_WORK_TREE exportados antes, na mesma linha de comando
    check_inline_guardrail_edit(command)  # o texto todo, com o corpo dos heredocs
    for tokens, separator in split_segments_with_separators(command):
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
        check_package_add(tokens)
        check_attempt_limit(tokens, directory)
        skipped = gradle_skipped_task(tokens) or skipped_by_test_runner(tokens)
        if skipped:
            ask_skip_tests(skipped)
        parsed = parse_git(tokens, directory, git_env)
        if not parsed:
            continue
        sub, args, repo = parsed  # repo: só deste comando (-C não vale para os seguintes)
        check_local_repo_git(sub, args, repo)
        track_branch_switch(sub, args, repo, separator)  # git switch -c x && git commit ...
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

    match = MAVEN_SKIP_TESTS.search(strip_heredoc_bodies(command))
    if match:
        ask_skip_tests(match.group(0).strip())
