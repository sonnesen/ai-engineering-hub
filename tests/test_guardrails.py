"""Testes do hook .claude/hooks/guardrails.py.

Executar: python3 -m unittest discover -s tests -p 'test_*.py'

Cada teste envia um evento PreToolUse ao script (como o Claude Code faz) e confere a
decisão: "segue" (sem saída), "deny" ou "ask". O ambiente é isolado: um Hub e uma pasta
$LOCAL_REPOS_DIR temporários, e HOME temporário.
"""
import importlib.util
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

# Segredos falsos montados por concatenação: se o literal aparecesse neste arquivo, o próprio hook
# barraria os commits do Hub que tocam estas linhas.
FAKE_AWS_KEY = "AKIA" + "ABCDEFGHIJKLMNOP"
FAKE_PRIVATE_KEY_HEADER = "-----BEGIN OPENSSH " + "PRIVATE KEY-----"
HAS_TOMLLIB = importlib.util.find_spec("tomllib") is not None  # Python >= 3.11
HOOK = Path(__file__).resolve().parent.parent / ".claude" / "hooks" / "guardrails.py"
GIT_ENV = {
    "GIT_AUTHOR_NAME": "test", "GIT_AUTHOR_EMAIL": "test@example.com",
    "GIT_COMMITTER_NAME": "test", "GIT_COMMITTER_EMAIL": "test@example.com",
    "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1",
}


def git_init(path, branch, default_branch=None):
    """Cria um repositório na branch dada; com default_branch, origin/HEAD aponta para ela."""
    path.mkdir(parents=True, exist_ok=True)
    env = {**os.environ, **GIT_ENV}
    subprocess.run(["git", "init", "-q", "-b", branch, str(path)], check=True, env=env)
    if default_branch:
        subprocess.run(["git", "-C", str(path), "symbolic-ref", "refs/remotes/origin/HEAD",
                        f"refs/remotes/origin/{default_branch}"], check=True, env=env)


class GuardrailsTest(unittest.TestCase):
    def setUp(self):
        # addCleanup (e não tearDown): os testes que chamam self.setUp() de novo, para um
        # repositório limpo por subTest, também têm o diretório anterior removido.
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self._tmp = tmp
        root = Path(self._tmp.name).resolve()
        self.projects = root / "projects"           # $LOCAL_REPOS_DIR
        self.hub = self.projects / "hub"            # Hub (dentro de LOCAL_REPOS_DIR, como no uso real)
        self.home = root / "home"
        self.home.mkdir()
        git_init(self.hub, "feat/trabalho")
        git_init(self.projects / "outro-repo", "main")
        # Repositórios de trabalho ficam em workspace/, como os criados pelo prepare-workspace.sh.
        self.ws_main = self.hub / "workspace" / "repo-main"
        self.ws_feat = self.hub / "workspace" / "repo-feat"
        git_init(self.ws_main, "main")
        git_init(self.ws_feat, "feat/x", default_branch="main")
        self.ws_develop = self.hub / "workspace" / "repo-develop"  # branch padrão: develop
        git_init(self.ws_develop, "develop", default_branch="develop")

    # --- auxiliares ---------------------------------------------------------
    def decide(self, tool, tool_input, cwd=None, env_extra=None, **extra):
        event = {"tool_name": tool, "tool_input": tool_input, "cwd": str(cwd or self.hub), **extra}
        env = {**os.environ, **GIT_ENV, "CLAUDE_PROJECT_DIR": str(self.hub),
               "LOCAL_REPOS_DIR": str(self.projects), "HOME": str(self.home), **(env_extra or {})}
        result = subprocess.run(["python3", str(HOOK)], input=json.dumps(event),
                                capture_output=True, text=True, env=env, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr)
        if not result.stdout.strip():
            return "segue"
        return json.loads(result.stdout)["hookSpecificOutput"]["permissionDecision"]

    def bash_reason(self, command, cwd=None):
        event = {"tool_name": "Bash", "tool_input": {"command": command}, "cwd": str(cwd or self.hub)}
        env = {**os.environ, **GIT_ENV, "CLAUDE_PROJECT_DIR": str(self.hub),
               "LOCAL_REPOS_DIR": str(self.projects), "HOME": str(self.home)}
        result = subprocess.run(["python3", str(HOOK)], input=json.dumps(event),
                                capture_output=True, text=True, env=env, timeout=30)
        return json.loads(result.stdout)["hookSpecificOutput"]["permissionDecisionReason"]

    def write(self, path, cwd=None):
        return self.decide("Write", {"file_path": str(path)}, cwd)

    def bash(self, command, cwd=None):
        return self.decide("Bash", {"command": command}, cwd)

    # --- escrita de arquivos ------------------------------------------------
    def test_escrita_em_workspace_segue(self):
        self.assertEqual(self.write(self.hub / "workspace" / "r-x" / "A.java"), "segue")

    # --- marcadores que desligam sensores (§4) -------------------------------
    def edit(self, old, new, name="A.java"):
        path = self.ws_feat / name
        return self.decide("Edit", {"file_path": str(path), "old_string": old, "new_string": new})

    def test_edicao_que_acrescenta_marcador_pede_confirmacao(self):
        casos = [
            ("@Test", "@Disabled(\"flaky\")\n@Test"), ("@Test", "@Ignore @Test"),
            ("def test_a():", "@pytest.mark.skip\ndef test_a():"),
            ("def test_a():", "@pytest.mark.xfail(reason='x')\ndef test_a():"),
            ("x = f()", "x = f()  # type: ignore"), ("import os", "import os  # noqa: F401"),
            ("it('a', () => {", "it.skip('a', () => {"), ("describe('a'", "describe.only('a'"),
            ("it('a'", "xit('a'"), ("const x = y;", "// eslint-disable-next-line\nconst x = y;"),
            ("const x = y;", "// @ts-ignore\nconst x = y;"), ("if (a) {", "/* istanbul ignore next */\nif (a) {"),
            ("<properties>", "<properties><skipTests>true</skipTests>"),
            ("test {", "test { ignoreFailures = true"),
        ]
        for old, new in casos:
            with self.subTest(new=new):
                self.assertEqual(self.edit(old, new), "ask")

    def test_edicao_que_mantem_ou_remove_marcador_segue(self):
        self.assertEqual(self.edit("@Disabled\n@Test void a() {}", "@Disabled\n@Test void b() {}"), "segue")
        self.assertEqual(self.edit("@Disabled\n@Test", "@Test"), "segue")
        self.assertEqual(self.edit("model.fit(x)", "model.fit(x, y)"), "segue")
        self.assertEqual(self.edit("it('a'", "it('b'"), "segue")

    def test_multiedit_com_marcador_pede_confirmacao(self):
        decision = self.decide("MultiEdit", {"file_path": str(self.ws_feat / "a.py"), "edits": [
            {"old_string": "a = 1", "new_string": "a = 2"},
            {"old_string": "def test_x():", "new_string": "@unittest.skip('x')\ndef test_x():"}]})
        self.assertEqual(decision, "ask")

    def test_write_compara_com_o_arquivo_atual(self):
        path = self.ws_feat / "a.ts"
        path.write_text("// @ts-ignore\nconst a = 1;\n")
        mesmo = self.decide("Write", {"file_path": str(path), "content": "// @ts-ignore\nconst a = 2;\n"})
        novo = self.decide("Write", {"file_path": str(path),
                                     "content": "// @ts-ignore\nconst a = 2;\n// @ts-ignore\nconst b = 3;\n"})
        self.assertEqual((mesmo, novo), ("segue", "ask"))

    def test_write_de_arquivo_novo_com_marcador_pede_confirmacao(self):
        decision = self.decide("Write", {"file_path": str(self.ws_feat / "n.py"),
                                         "content": "import x  # type: ignore\n"})
        self.assertEqual(decision, "ask")

    def test_marcador_no_proprio_hub_segue(self):
        # Guias e testes do Hub citam os marcadores; a regra vale só para os repositórios alvo.
        decision = self.decide("Edit", {"file_path": str(self.hub / "stacks" / "java.md"),
                                        "old_string": "x", "new_string": "@Disabled"})
        self.assertEqual(decision, "segue")

    def test_escrita_no_hub_em_branch_de_trabalho_segue(self):
        self.assertEqual(self.write(self.hub / "AGENTS.md"), "segue")

    def test_escrita_no_hub_em_master_e_negada(self):
        subprocess.run(["git", "-C", str(self.hub), "switch", "-q", "-c", "master"], check=True,
                       env={**os.environ, **GIT_ENV})
        self.assertEqual(self.write(self.hub / "AGENTS.md"), "deny")

    def test_workspace_com_hub_em_master_segue(self):
        subprocess.run(["git", "-C", str(self.hub), "switch", "-q", "-c", "master"], check=True,
                       env={**os.environ, **GIT_ENV})
        self.assertEqual(self.write(self.hub / "workspace" / "r" / "a.txt"), "segue")

    def test_escrita_em_outro_repo_local_e_negada(self):
        self.assertEqual(self.write(self.projects / "outro-repo" / "x.md"), "deny")

    def test_escrita_com_caminho_relativo_para_outro_repo_e_negada(self):
        self.assertEqual(self.write("../outro-repo/pom.xml"), "deny")

    def test_notebook_em_outro_repo_e_negado(self):
        decision = self.decide("NotebookEdit",
                               {"notebook_path": str(self.projects / "outro-repo" / "n.ipynb")})
        self.assertEqual(decision, "deny")

    def test_local_repos_dir_padrao_e_a_pasta_que_contem_o_hub(self):
        # Sem LOCAL_REPOS_DIR no ambiente: o padrão é a pasta-pai do Hub (self.projects).
        event = {"tool_name": "Write", "cwd": str(self.hub),
                 "tool_input": {"file_path": str(self.projects / "outro-repo" / "x.md")}}
        env = {k: v for k, v in os.environ.items() if k != "LOCAL_REPOS_DIR"}
        env.update(GIT_ENV, CLAUDE_PROJECT_DIR=str(self.hub), HOME=str(self.home))
        result = subprocess.run(["python3", str(HOOK)], input=json.dumps(event),
                                capture_output=True, text=True, env=env, timeout=30)
        decision = json.loads(result.stdout)["hookSpecificOutput"]["permissionDecision"]
        self.assertEqual(decision, "deny")

    def test_local_repos_dir_lido_do_env_com_export_aspas_e_comentario(self):
        # .env no formato que o prepare-workspace.sh também aceita.
        (self.hub / ".env").write_text(
            "# config\n"
            f"export LOCAL_REPOS_DIR='{self.projects / 'outro-repo'}'  # comentário\n")
        event = {"tool_name": "Write", "cwd": str(self.hub),
                 "tool_input": {"file_path": str(self.projects / "outro-repo" / "x.md")}}
        env = {k: v for k, v in os.environ.items() if k != "LOCAL_REPOS_DIR"}
        env.update(GIT_ENV, CLAUDE_PROJECT_DIR=str(self.hub), HOME=str(self.home))
        result = subprocess.run(["python3", str(HOOK)], input=json.dumps(event),
                                capture_output=True, text=True, env=env, timeout=30)
        decision = json.loads(result.stdout)["hookSpecificOutput"]["permissionDecision"]
        self.assertEqual(decision, "deny")
        # Com o .env apontando para outro-repo, uma pasta irmã fora dele só pede confirmação.
        event["tool_input"]["file_path"] = str(self.projects / "outra-pasta" / "x.md")
        result = subprocess.run(["python3", str(HOOK)], input=json.dumps(event),
                                capture_output=True, text=True, env=env, timeout=30)
        decision = json.loads(result.stdout)["hookSpecificOutput"]["permissionDecision"]
        self.assertEqual(decision, "ask")

    def test_escrita_em_home_claude_segue(self):
        self.assertEqual(self.write(self.home / ".claude" / "plans" / "p.md"), "segue")

    def test_escrita_no_scratchpad_segue(self):
        self.assertEqual(self.write("/tmp/claude-1000/sessao/scratchpad/a.sh"), "segue")

    def test_escrita_em_outro_caminho_pede_confirmacao(self):
        self.assertEqual(self.write(self.home / "Documentos" / "a.md"), "ask")

    # --- git ----------------------------------------------------------------
    def test_push_normal_segue(self):
        self.assertEqual(self.bash("git push -u origin feat/x"), "segue")

    def test_push_force_with_lease_segue(self):
        self.assertEqual(self.bash("git push --force-with-lease origin feat/x"), "segue")

    def test_push_force_e_negado(self):
        self.assertEqual(self.bash("git push --force origin feat/x"), "deny")

    def test_push_f_e_negado(self):
        self.assertEqual(self.bash("git push -f"), "deny")

    def test_push_refspec_forcado_e_negado(self):
        self.assertEqual(self.bash("git push origin +feat/x"), "deny")

    def test_push_para_main_e_negado(self):
        self.assertEqual(self.bash("git push origin main"), "deny")

    def test_push_head_para_master_e_negado(self):
        self.assertEqual(self.bash("git push origin HEAD:master"), "deny")

    def test_push_de_head_estando_em_main_e_negado(self):
        self.assertEqual(self.bash("git push origin HEAD", cwd=self.ws_main), "deny")

    def test_push_de_arroba_estando_em_main_e_negado(self):
        self.assertEqual(self.bash("git push -u origin @", cwd=self.ws_main), "deny")

    def test_push_de_head_em_branch_de_trabalho_segue(self):
        self.assertEqual(self.bash("git push -u origin HEAD", cwd=self.ws_feat), "segue")

    def test_push_refs_heads_main_e_negado(self):
        self.assertEqual(self.bash("git push origin HEAD:refs/heads/main", cwd=self.ws_feat), "deny")

    def test_push_mirror_e_negado(self):
        self.assertEqual(self.bash("git push --mirror origin", cwd=self.ws_feat), "deny")

    def test_push_all_pede_confirmacao(self):
        self.assertEqual(self.bash("git push --all origin", cwd=self.ws_feat), "ask")

    def test_push_sem_refspec_a_partir_de_main_e_negado(self):
        self.assertEqual(self.bash("git push", cwd=self.ws_main), "deny")

    def test_push_com_git_c_para_repo_em_main_e_negado(self):
        self.assertEqual(self.bash(f"git -C {self.ws_main} push"), "deny")

    def test_cd_e_push_em_repo_em_main_e_negado(self):
        self.assertEqual(self.bash(f"cd {self.ws_main} && git push"), "deny")

    def test_commit_em_main_e_negado(self):
        self.assertEqual(self.bash(f"cd {self.ws_main} && git commit -m x"), "deny")

    def test_commit_em_branch_de_trabalho_segue(self):
        self.assertEqual(self.bash("git commit -m x", cwd=self.ws_feat), "segue")

    def test_texto_com_git_push_force_em_echo_segue(self):
        self.assertEqual(self.bash('echo "git push --force"'), "segue")

    def test_commit_na_branch_padrao_develop_e_negado(self):
        self.assertEqual(self.bash("git commit -m x", cwd=self.ws_develop), "deny")

    # --- troca de branch no mesmo comando -------------------------------------
    def git(self, repo, *args):
        subprocess.run(["git", "-C", str(repo), *args], check=True, capture_output=True,
                       env={**os.environ, **GIT_ENV})

    def with_commit(self, repo, *branches):
        """Primeiro commit em <repo> e as branches dadas apontando para ele."""
        (repo / "README.md").write_text("x\n")
        self.git(repo, "add", "README.md")
        self.git(repo, "commit", "-q", "-m", "inicial")
        for branch in branches:
            self.git(repo, "branch", branch)

    def test_criar_branch_e_commitar_no_mesmo_comando_segue(self):
        self.with_commit(self.ws_main, "feat/z")
        casos = [
            ("git switch -c feat/y && git commit -m x", self.ws_main),
            ("git checkout -b feat/y && git add . && git commit -m x && git push -u origin HEAD", self.ws_main),
            ("git switch -c feat/y && git push -u origin", self.ws_main),
            ("git switch --create feat/y && git commit -m x", self.ws_develop),
            ("git checkout feat/z && git commit -m x", self.ws_main),           # branch existente
            ("git switch --detach && git commit -m x", self.ws_main),
            (f"git -C {self.ws_main} switch -c feat/y && git -C {self.ws_main} commit -m x", self.hub),
        ]
        for command, cwd in casos:
            with self.subTest(command=command):
                self.assertEqual(self.bash(command, cwd=cwd), "segue")

    def test_troca_de_branch_que_nao_libera_continua_negada(self):
        self.with_commit(self.ws_main, "feat/z")
        self.with_commit(self.ws_feat, "main")
        self.git(self.ws_feat, "switch", "-q", "main")
        self.git(self.ws_feat, "switch", "-q", "feat/x")  # @{-1} = main
        casos = [
            ("git switch main && git commit -m x", self.ws_feat),            # para a protegida
            ("git switch main; git commit -m x", self.ws_feat),
            ("git checkout main && git push", self.ws_feat),
            ("git switch - && git commit -m x", self.ws_feat),               # volta para main
            ("git switch -c feat/y; git commit -m x", self.ws_main),         # ; : a troca pode ter falhado
            ("git switch -c feat/y || git commit -m x", self.ws_main),       # || : só roda se falhou
            ("git checkout README.md && git commit -m x", self.ws_main),     # arquivo, não branch
            ("git checkout -- feat/z && git commit -m x", self.ws_main),
            (f"git -C {self.ws_feat} switch -c y && git commit -m x", self.ws_main),  # outro repositório
        ]
        for command, cwd in casos:
            with self.subTest(command=command):
                self.assertEqual(self.bash(command, cwd=cwd), "deny")

    def test_push_sem_refspec_na_branch_padrao_develop_e_negado(self):
        self.assertEqual(self.bash("git push", cwd=self.ws_develop), "deny")

    def test_push_para_a_branch_padrao_develop_e_negado(self):
        subprocess.run(["git", "-C", str(self.ws_develop), "switch", "-q", "-c", "feat/y"], check=True,
                       env={**os.environ, **GIT_ENV})
        self.assertEqual(self.bash("git push origin HEAD:develop", cwd=self.ws_develop), "deny")
        self.assertEqual(self.bash("git push -u origin HEAD", cwd=self.ws_develop), "segue")

    def test_develop_sem_ser_padrao_segue(self):
        # ws_feat tem main como padrão: develop é uma branch comum.
        self.assertEqual(self.bash("git push origin develop", cwd=self.ws_feat), "segue")

    # --- git nos repositórios locais (§1) ---------------------------------
    def test_git_de_escrita_em_repo_local_e_negado(self):
        local = self.projects / "outro-repo"
        for command in (f"git -C {local} reset --hard", f"git -C {local} checkout -b x",
                        f"git -C {local} switch feat/x", f"git -C {local} stash",
                        f"git -C {local} fetch origin", f"git -C {local} branch nova",
                        f"git -C {local} branch -D velha", f"git -C {local} tag v1",
                        f"git -C {local} config user.name x", f"git -C {local} worktree add ../w",
                        f"cd {local} && git pull", f"git -C {local} remote add up u"):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command), "deny")

    def test_download_patch_e_version_em_repo_local_sao_negados(self):
        r = self.projects / "outro-repo"
        url = "https://example.com/dl/tool.tar.gz?v=1"
        for command in (
                f"curl -o {r}/x.sh {url}", f"curl -sSLo {r}/x {url}", f"curl --output={r}/a {url}",
                f"cd {r} && curl -fsSLO {url}", f"curl --output-dir {r} -O {url}",
                f"curl -D {r}/headers.txt {url}",
                f"cd {r} && wget {url}", f"wget -qO {r}/x {url}", f"wget -P {r} {url}",
                f"wget --output-document={r}/y {url}",
                f"patch -d {r} -p1 < /tmp/x.patch", f"cd {r} && patch -p1 < /tmp/x.patch",
                f"patch {r}/README.md /tmp/x.patch",
                f"cd {r} && npm version patch", f"npm --prefix {r} version 1.2.3",
                f"pnpm -C {r} pkg set name=x", f"cd {r} && yarn version", f"cd {r} && bun version minor",
        ):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command), "deny")

    def test_download_e_npm_sem_escrita_no_repo_local_seguem(self):
        r = self.projects / "outro-repo"
        url = "https://example.com/dl/tool.tar.gz"
        for command in (
                f"cd {r} && curl -fsSL {url}", f"cd {r} && curl -o - {url}", f"cd {r} && wget -qO- {url}",
                f"cd {r} && curl -o /tmp/claude-x/a {url}", f"cd {r} && wget -O /tmp/claude-x/b {url}",
                f"curl -H 'Content-Type: application/json' -d @{r}/payload.json {url}",  # só lê do repo
                f"patch -d /tmp/claude-x -p1 < {r}/fix.patch",                           # lê o patch do repo
                f"cd {r} && npm version", f"cd {r} && npm pkg get name", f"cd {r} && npm view react version",
        ):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command), "segue")

    def test_download_e_version_no_workspace_seguem_as_regras_do_workspace(self):
        url = "https://example.com/ci.yml"
        self.assertEqual(self.bash(f"curl -o .github/workflows/ci.yml {url}", cwd=self.ws_feat), "ask")
        self.assertEqual(self.bash("npm version patch", cwd=self.ws_feat), "ask")  # manifesto
        self.assertEqual(self.bash(f"curl -sSLo docs/x.txt {url}", cwd=self.ws_feat), "segue")
        self.assertEqual(self.bash(f"wget {url}", cwd=self.ws_feat / "src"), "segue")

    def test_git_de_escrita_com_cwd_no_repo_local_e_negado(self):
        self.assertEqual(self.bash("git restore .", cwd=self.projects / "outro-repo"), "deny")

    def test_push_delete_em_repo_local_e_negado_e_aponta_o_gh_api(self):
        local = self.projects / "outro-repo"
        subprocess.run(["git", "-C", str(local), "remote", "add", "origin", "https://github.com/dono/repo.git"],
                       check=True, env={**os.environ, **GIT_ENV})
        subprocess.run(["git", "-C", str(local), "remote", "add", "up", "git@github.com:outro/proj"],
                       check=True, env={**os.environ, **GIT_ENV})
        casos = [
            (f"git -C {local} push origin --delete feat/x 2>&1 | tail -2",
             "gh api -X DELETE repos/dono/repo/git/refs/heads/feat/x"),
            (f"cd {local} && git push up :refs/heads/fix/y", "gh api -X DELETE repos/outro/proj/git/refs/heads/fix/y"),
        ]
        for command, esperado in casos:
            with self.subTest(command=command):
                self.assertEqual(self.bash(command), "deny")
                self.assertIn(esperado, self.bash_reason(command))
                self.assertIn("confirmação", self.bash_reason(command))

    def test_push_delete_em_repo_local_sem_remoto_github_usa_marcadores(self):
        local = self.projects / "outro-repo"
        reason = self.bash_reason(f"git -C {local} push origin -d feat/x")
        self.assertIn("gh api -X DELETE repos/<dono>/<repo>/git/refs/heads/feat/x", reason)

    def test_push_comum_em_repo_local_nao_sugere_gh_api(self):
        local = self.projects / "outro-repo"
        self.assertEqual(self.bash(f"git -C {local} push origin feat/x"), "deny")
        self.assertNotIn("gh api", self.bash_reason(f"git -C {local} push origin feat/x"))

    def test_git_de_leitura_em_repo_local_segue(self):
        local = self.projects / "outro-repo"
        for command in (f"git -C {local} status -sb", f"git -C {local} log --oneline -5",
                        f"git -C {local} diff HEAD~1", f"git -C {local} branch -a",
                        f"git -C {local} branch --show-current", f"git -C {local} branch --list 'feat/*'",
                        f"git -C {local} tag -l", f"git -C {local} remote -v",
                        f"git -C {local} remote get-url origin", f"git -C {local} worktree list",
                        f"git -C {local} stash list", f"git -C {local} config --get user.name",
                        f"cd {local} && git rev-parse HEAD"):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command), "segue")

    def test_git_de_escrita_no_hub_e_em_workspace_segue(self):
        self.assertEqual(self.bash("git switch -c feat/z && git add -A"), "segue")
        self.assertEqual(self.bash("git fetch origin && git rebase origin/main", cwd=self.ws_feat), "segue")

    # --- escrita via Bash nos repositórios locais (§1) ----------------------
    def test_escrita_via_bash_em_repo_local_e_negada(self):
        local = self.projects / "outro-repo"
        for command in (f"echo x > {local}/README.md", f"echo x >> {local}/a.txt",
                        f"cat a 2>{local}/err.log", f"ls &> {local}/out",
                        f"echo x | tee -a {local}/a.txt", f"sed -i 's/a/b/' {local}/a.txt",
                        f"sed -i.bak -e 's/a/b/' {local}/a.txt", f"sed --in-place s/a/b/ {local}/a.txt",
                        f"perl -pi -e 's/a/b/' {local}/a.txt", f"rm -rf {local}/target",
                        f"rm -f {local}/a.txt", f"mv {local}/a.txt /tmp/a.txt", f"cp /tmp/a.txt {local}/",
                        f"cp -t {local} /tmp/a.txt", f"touch {local}/novo", f"mkdir -p {local}/x/y",
                        f"chmod +x {local}/run.sh", f"ln -s /tmp/a {local}/link",
                        f"dd if=/dev/zero of={local}/z bs=1 count=1", f"sudo rm {local}/a",
                        f"find . -name '*.class' | xargs -0 -I {{}} rm {local}/{{}}",
                        f"cd {local} && echo x > a.txt", f"rm {self.projects}/novo-repo",
                        f"echo x>{local}/colado.txt", f"echo x>>{local}/colado.txt",
                        f"cat a 2>{local}/err.log", f"ls x&>{local}/out", f"cat<{local}/a>{local}/b"):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command), "deny")

    def test_escrita_via_bash_com_cwd_no_repo_local_e_negada(self):
        self.assertEqual(self.bash("rm -rf target", cwd=self.projects / "outro-repo"), "deny")

    def test_escrita_via_bash_fora_dos_repos_locais_segue(self):
        local = self.projects / "outro-repo"
        for command in (f"cat {local}/a.txt > /tmp/claude-1/copia.txt", f"cp {local}/a.txt /tmp/a.txt",
                        f"grep x {local}/a.txt 2>/dev/null", "ls 2>&1 | tee /tmp/log.txt",
                        f"sed 's/a/b/' {local}/a.txt", f"sed -n 1,5p {local}/a.txt",
                        f"echo x > {self.hub / 'workspace' / 'repo-feat' / 'a.txt'}",
                        f"rm -rf {self.hub / 'workspace' / 'repo-feat' / 'target'}",
                        "echo x > notas.md", f"diff {local}/a {local}/b",
                        f"echo 'rm -rf {local}'", "echo 'a > b'", f"echo 'a>{local}/x'",
                        f"echo \"a>{local}/x\"", f"echo a\\>{local}/x", f"diff <(ls {local}) <(ls /tmp)"):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command), "segue")

    # --- o hook se protege (§4) ------------------------------------------------
    def test_editar_hook_ou_settings_pede_confirmacao(self):
        for path in (self.hub / ".claude" / "hooks" / "guardrails.py",
                     self.hub / ".claude" / "settings.json", self.hub / ".claude" / "settings.local.json"):
            with self.subTest(path=path):
                self.assertEqual(self.write(path), "ask")

    def test_outros_arquivos_do_hub_seguem(self):
        self.assertEqual(self.write(self.hub / ".claude" / "README.md"), "segue")
        self.assertEqual(self.write(self.hub / "scripts" / "x.sh"), "segue")

    def test_escrever_no_hook_via_bash_pede_confirmacao(self):
        for command in ("echo '{}' > .claude/settings.json", "sed -i 's/deny/allow/' .claude/hooks/guardrails.py",
                        f"rm {self.hub}/.claude/hooks/guardrails.py"):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command), "ask")

    def test_interpretador_com_codigo_inline_citando_hook_ou_settings_pede_confirmacao(self):
        for command in (
                "python3 - <<'EOF'\np='.claude/hooks/hub_guardrails/git.py'\nopen(p,'w').write('')\nEOF",
                "python3 <<EOF\nopen('.claude/settings.json','w').write('{}')\nEOF",
                "python3 -c \"open('.claude/hooks/guardrails.py','a').write('#')\"",
                "cd /tmp && node -e \"require('fs').writeFileSync('.claude/settings.local.json','{}')\"",
                "echo \"open('.claude/hooks/x.py','w')\" | python3",
                "env A=1 ruby -e \"File.write('.claude/hooks/x.py','')\"",
        ):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command), "ask")
                self.assertIn("Write/Edit", self.bash_reason(command))

    def test_interpretador_sem_codigo_inline_ou_sem_citar_o_hook_segue(self):
        for command in (
                "python3 .claude/hooks/guardrails.py < /tmp/claude-x/evento.json",  # roda o hook, não o edita
                "python3 -m unittest tests.test_guardrails",
                "python3 - <<'EOF'\nprint('docs/failure-log.md')\nEOF",
                "grep -n deny .claude/hooks/hub_guardrails/git.py",
                "gh pr create --body-file - <<'PR'\nCorrige .claude/hooks/hub_guardrails/git.py\nPR",
        ):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command), "segue")

    def test_editar_hook_com_hub_em_master_e_negado(self):
        subprocess.run(["git", "-C", str(self.hub), "switch", "-q", "-c", "master"], check=True,
                       env={**os.environ, **GIT_ENV})
        self.assertEqual(self.write(self.hub / ".claude" / "hooks" / "guardrails.py"), "deny")

    # --- segredos no commit (§4) ------------------------------------------------
    def stage(self, name, content, repo=None):
        repo = repo or self.ws_feat
        (repo / name).parent.mkdir(parents=True, exist_ok=True)
        (repo / name).write_text(content)
        subprocess.run(["git", "-C", str(repo), "add", "-f", name], check=True, env={**os.environ, **GIT_ENV})

    def commit(self, args="-m x"):
        result = subprocess.run(["python3", str(HOOK)], capture_output=True, text=True, timeout=30,
                                input=json.dumps({"tool_name": "Bash", "cwd": str(self.ws_feat),
                                                  "tool_input": {"command": f"git commit {args}"}}),
                                env={**os.environ, **GIT_ENV, "CLAUDE_PROJECT_DIR": str(self.hub),
                                     "LOCAL_REPOS_DIR": str(self.projects), "HOME": str(self.home)})
        if not result.stdout.strip():
            return "segue", ""
        out = json.loads(result.stdout)["hookSpecificOutput"]
        return out["permissionDecision"], out["permissionDecisionReason"]

    def test_commit_com_arquivo_de_segredo_e_negado(self):
        for name in (".env", "config/.env.local", "certs/server.pem", "id_ed25519", "credentials.json"):
            with self.subTest(name=name):
                self.setUp()
                self.stage(name, "x\n")
                decision, reason = self.commit()
                self.assertEqual(decision, "deny")
                self.assertIn(name, reason)

    def test_commit_com_env_example_segue(self):
        self.stage(".env.example", "API_KEY=\n")
        self.stage("src/app.py", "print('ok')\n")
        self.assertEqual(self.commit()[0], "segue")

    def test_commit_com_segredo_no_conteudo_e_negado_sem_repetir_o_valor(self):
        token = "ghp_" + "a1B2" * 9
        casos = [("k.txt", f"{FAKE_PRIVATE_KEY_HEADER}\nabc\n", "chave privada"),
                 ("src/aws.py", f"KEY = '{FAKE_AWS_KEY}'\n", "chave de acesso AWS"),
                 ("src/gh.ts", f"const t = '{token}';\n", "token do GitHub")]
        for name, content, label in casos:
            with self.subTest(name=name):
                self.setUp()
                self.stage(name, content)
                decision, reason = self.commit()
                self.assertEqual(decision, "deny")
                self.assertIn(f"{name}: {label}", reason)
                self.assertNotIn(token, reason)

    def test_commit_a_considera_arquivos_rastreados_modificados(self):
        self.stage("src/app.py", "x = 1\n")
        subprocess.run(["git", "-C", str(self.ws_feat), "commit", "-qm", "base"], check=True,
                       env={**os.environ, **GIT_ENV})
        (self.ws_feat / "src" / "app.py").write_text(f"x = '{FAKE_AWS_KEY}'\n")  # não está no stage
        self.assertEqual(self.commit("-m y")[0], "segue")
        self.assertEqual(self.commit("-am y")[0], "deny")

    def test_commit_limpo_segue(self):
        self.stage("README.md", "# projeto\n")
        self.assertEqual(self.commit()[0], "segue")

    # --- GIT_DIR / --git-dir / --work-tree (§1) ---------------------------------
    def test_git_com_git_dir_de_repo_local_e_negado(self):
        local = self.projects / "outro-repo"
        for command in (f"GIT_DIR={local}/.git git reset --hard",
                        f"git --git-dir={local}/.git checkout -b x",
                        f"git --git-dir {local}/.git --work-tree {local} stash",
                        f"git --work-tree={local} restore .",
                        f"export GIT_DIR={local}/.git; git reset --hard",
                        f"env GIT_WORK_TREE={local} git checkout .",
                        f"GIT_DIR={local}/.git git commit -m x"):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command), "deny")

    def test_git_dir_so_leitura_e_workspace_seguem(self):
        local = self.projects / "outro-repo"
        self.assertEqual(self.bash(f"GIT_DIR={local}/.git git log --oneline -3"), "segue")
        self.assertEqual(self.bash(f"git --git-dir={self.ws_feat}/.git commit -m x"), "segue")

    def test_git_c_nao_vaza_para_os_comandos_seguintes(self):
        local = self.projects / "outro-repo"
        self.assertEqual(self.bash(f"git -C {local} status && rm -rf build"), "segue")

    # --- CI, migrations, contratos e dependências (§4) --------------------------
    def test_arquivos_de_ci_migration_e_contrato_pedem_confirmacao(self):
        for rel in (".github/workflows/ci.yml", ".gitlab-ci.yml", "Jenkinsfile",
                    "src/main/resources/db/migration/V2__add_col.sql", "db/changelog/changes/001.xml",
                    "app/migrations/0003_auto.py", "alembic/versions/abc_add.py", "prisma/schema.prisma",
                    "api/openapi.yaml", "docs/swagger.json", "proto/order.proto", "src/schema.graphqls",
                    "avro/Order.avsc", "svc/sub/.github/workflows/x.yaml"):
            with self.subTest(rel=rel):
                self.assertEqual(self.write(self.ws_feat / rel), "ask")

    def test_arquivos_parecidos_seguem(self):
        for rel in ("src/main/java/Migration.java", "docs/ci.md", "node_modules/x/openapi.yaml",
                    "target/classes/db/migration/V1__x.sql",
                    "out/production/resources/config/liquibase/changelog/x.xml", "src/OpenApiConfig.java", ".github/dependabot.yml"):
            with self.subTest(rel=rel):
                self.assertEqual(self.write(self.ws_feat / rel), "segue")

    def test_escrita_via_bash_em_ci_pede_confirmacao(self):
        self.assertEqual(self.bash("sed -i 's/17/21/' .github/workflows/ci.yml", cwd=self.ws_feat), "ask")
        self.assertEqual(self.bash("echo x > notas.txt", cwd=self.ws_feat), "segue")

    def manifest(self, name, before, after):
        path = self.ws_feat / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(before)
        return self.decide("Write", {"file_path": str(path), "content": after})

    def test_dependencia_nova_pede_confirmacao(self):
        casos = [
            ("pom.xml", "<dependencies><dependency><groupId>a</groupId><artifactId>b</artifactId>"
                        "<version>1</version></dependency></dependencies>",
             "<dependencies><dependency><groupId>a</groupId><artifactId>b</artifactId><version>1</version>"
             "</dependency><dependency><groupId>com.x</groupId><artifactId>novo</artifactId></dependency>"
             "</dependencies>", "com.x:novo"),
            ("build.gradle.kts", 'dependencies {\n    implementation("a:b:1")\n}\n',
             'dependencies {\n    implementation("a:b:1")\n    testImplementation(libs.mockk)\n}\n', "libs.mockk"),
            ("core/build.gradle", "dependencies {\n  implementation 'a:b:1'\n}\n",
             "dependencies {\n  implementation 'a:b:1'\n  runtimeOnly 'org.postgresql:postgresql:42'\n}\n",
             "org.postgresql:postgresql"),
            ("gradle/profile_dev.gradle", 'dependencies {\n    compile "a:b"\n}\n',
             'dependencies {\n    compile "a:b"\n    testCompile "junit:junit:4.12"\n}\n', "junit:junit"),
            ("gradle/libs.versions.toml", '[libraries]\na = "x:a:1"\n', '[libraries]\na = "x:a:1"\nb = "x:b:1"\n',
             "libraries.b"),
            ("package.json", '{"dependencies": {"react": "^18"}}',
             '{"dependencies": {"react": "^18"}, "devDependencies": {"left-pad": "1"}}', "left-pad"),
            ("pyproject.toml", '[project]\nname = "x"\ndependencies = ["flask>=3"]\n',
             '[project]\nname = "x"\ndependencies = ["flask>=3", "Requests[socks]>=2"]\n', "requests"),
            ("pyproject.toml", '[tool.poetry.dependencies]\npython = "^3.12"\n',
             '[tool.poetry.dependencies]\npython = "^3.12"\n\n[tool.poetry.group.dev.dependencies]\npytest = "*"\n',
             "pytest"),
            ("requirements-dev.txt", "pytest==8\n", "pytest==8\nhypothesis>=6\n", "hypothesis"),
            ("Pipfile", '[packages]\nflask = "*"\n', '[packages]\nflask = "*"\n\n[dev-packages]\npytest = "*"\n',
             "dev-packages pytest"),
            ("api/Pipfile", '[packages]\nflask = "*"\n', '[packages]\nflask = "*"\nRequests = "*"\n', "packages requests"),
        ]
        for name, before, after, dep in casos:
            with self.subTest(name=name, dep=dep):
                decision = self.manifest(name, before, after)
                # Sem tomllib (Python < 3.11), arquivos TOML (inclusive o Pipfile) não são verificados (README).
                esperado = "segue" if name.endswith((".toml", "Pipfile")) and not HAS_TOMLLIB else "ask"
                self.assertEqual(decision, esperado)

    def test_trocar_versao_ou_editar_outra_parte_do_manifesto_segue(self):
        casos = [
            ("pom.xml", "<dependency><groupId>a</groupId><artifactId>b</artifactId><version>1</version></dependency>",
             "<dependency><groupId>a</groupId><artifactId>b</artifactId><version>2</version></dependency>"),
            ("build.gradle", "dependencies {\n  implementation 'a:b:1'\n}\n",
             "dependencies {\n  implementation 'a:b:2'\n}\n"),
            ("package.json", '{"scripts": {}, "dependencies": {"react": "^18"}}',
             '{"scripts": {"lint": "eslint ."}, "dependencies": {"react": "^19"}}'),
            ("pyproject.toml", '[project]\nname = "x"\ndependencies = ["flask>=3"]\n',
             '[project]\nname = "x"\ndependencies = ["Flask>=3.1"]\n'),
            ("requirements.txt", "pytest==8\n# hypothesis\n", "pytest==8.1\n"),
            ("pom.xml", "<dependency><groupId>a</groupId><artifactId>b</artifactId></dependency>",
             "<!-- <dependency><groupId>c</groupId><artifactId>d</artifactId></dependency> -->"
             "<dependency><groupId>a</groupId><artifactId>b</artifactId></dependency>"),
        ]
        for name, before, after in casos:
            with self.subTest(name=name, after=after):
                self.assertEqual(self.manifest(name, before, after), "segue")

    def test_trocar_versao_no_pipfile_segue(self):
        before = '[[source]]\nurl = "https://pypi.org/simple"\nname = "pypi"\n\n[packages]\nflask = "==2.0"\n' \
                 '\n[requires]\npython_version = "3.12"\n'
        after = before.replace('"==2.0"', '"==3.0"').replace('"3.12"', '"3.13"')
        self.assertEqual(self.manifest("Pipfile", before, after), "segue")

    def test_escrita_via_bash_em_manifesto_pede_confirmacao(self):
        for command in ("sed -i 's/<\\/dependencies>/<dependency>x<\\/dependency>&/' pom.xml",
                        "echo 'requests' >> requirements.txt", "tee -a api/Pipfile < extra.toml",
                        "sed -i 's/18/19/' package.json", "perl -i -pe 's/a/b/' build.gradle.kts"):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command, cwd=self.ws_feat), "ask")

    def test_escrita_via_bash_fora_de_manifesto_segue(self):
        for command in ("echo x > notas.txt", "sed -i 's/a/b/' src/pom.xml.bak", "touch node_modules/x/package.json"):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command, cwd=self.ws_feat), "segue")

    def test_edit_parcial_do_manifesto_compara_o_arquivo_inteiro(self):
        (self.ws_feat / "package.json").write_text('{\n  "dependencies": {\n    "react": "^18"\n  }\n}\n')
        self.assertEqual(self.edit('"react": "^18"', '"react": "^18",\n    "lodash": "^4"', "package.json"), "ask")
        self.assertEqual(self.edit('"react": "^18"', '"react": "^19"', "package.json"), "segue")

    def test_comando_que_adiciona_pacote_pede_confirmacao(self):
        for command in ("npm install lodash", "npm i -D vitest", "pnpm add zod", "yarn add react-query",
                        "uv add httpx", "poetry add --group dev pytest", "bun add hono"):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command, cwd=self.ws_feat), "ask")

    def test_instalar_dependencias_existentes_segue(self):
        for command in ("npm install", "npm ci", "pnpm install --frozen-lockfile", "yarn", "uv sync",
                        "poetry install", "npm run build"):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command, cwd=self.ws_feat), "segue")

    # --- organização do hook -----------------------------------------------------
    def test_sem_claude_project_dir_o_hub_vem_do_caminho_do_hook(self):
        """O HUB_ROOT de reserva (hub_guardrails/core.py, três níveis acima) acha a raiz do Hub."""
        shutil.copytree(HOOK.parent, self.hub / ".claude" / "hooks",
                        ignore=shutil.ignore_patterns("__pycache__"))
        subprocess.run(["git", "-C", str(self.hub), "switch", "-q", "-c", "master"], check=True,
                       env={**os.environ, **GIT_ENV})
        event = {"tool_name": "Write", "tool_input": {"file_path": str(self.hub / "README.md")}, "cwd": str(self.hub)}
        env = {k: v for k, v in os.environ.items() if k != "CLAUDE_PROJECT_DIR"}
        env.update(GIT_ENV, LOCAL_REPOS_DIR=str(self.projects), HOME=str(self.home))
        result = subprocess.run(["python3", str(self.hub / ".claude" / "hooks" / "guardrails.py")],
                                input=json.dumps(event), capture_output=True, text=True, env=env, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr)
        out = json.loads(result.stdout)["hookSpecificOutput"]
        self.assertEqual(out["permissionDecision"], "deny")
        # §6 (Hub em master), e não §1: com o HUB_ROOT errado, o Hub pareceria um repositório local.
        self.assertIn("AGENTS.md §6", out["permissionDecisionReason"])

    # --- limite de 3 tentativas (§4) -------------------------------------------------
    def sensors_run(self, stamp, limit=False, module="_raiz"):
        run = self.hub / "workspace" / ".sensors" / "repo-feat" / module / stamp
        run.mkdir(parents=True)
        (run / "resultados.tsv").write_text("Estilo\tx\tvermelho (saída 1)\t1s\t\n")
        if limit:
            (run / "limite.tsv").write_text("Estilo\t3\n")

    def test_rodar_sensores_depois_do_limite_pede_confirmacao(self):
        self.sensors_run("20260101-000000")
        self.sensors_run("20260101-000100", limit=True)
        for command, cwd in (("scripts/run-sensors.sh workspace/repo-feat", self.hub),
                             ("scripts/run-sensors.sh workspace/repo-feat --baseline x --timeout 5", self.hub),
                             (f"{self.hub}/scripts/run-sensors.sh .", self.ws_feat),
                             (f"{self.hub}/scripts/run-sensors.sh", self.ws_feat)):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command, cwd=cwd), "ask")

    def test_sensores_seguem_sem_limite_na_ultima_execucao_ou_em_dry_run(self):
        self.sensors_run("20260101-000000", limit=True)
        self.sensors_run("20260101-000100")  # a última execução não atingiu o limite
        self.assertEqual(self.bash("scripts/run-sensors.sh workspace/repo-feat"), "segue")
        self.sensors_run("20260101-000200", limit=True)
        self.assertEqual(self.bash("scripts/run-sensors.sh workspace/repo-feat --dry-run"), "segue")
        self.assertEqual(self.bash("scripts/run-sensors.sh workspace/repo-main"), "segue")

    def test_limite_vale_por_modulo(self):
        self.sensors_run("20260101-000000", limit=True, module="api")
        self.assertEqual(self.bash("scripts/run-sensors.sh workspace/repo-feat/api"), "ask")
        self.assertEqual(self.bash("scripts/run-sensors.sh workspace/repo-feat/web"), "segue")
        self.assertEqual(self.bash("scripts/run-sensors.sh workspace/repo-feat"), "segue")

    # --- heredocs: o corpo é texto, não comando ------------------------------
    def test_corpo_de_heredoc_nao_e_lido_como_comando(self):
        casos = [
            ("gh pr create --title t --body-file - <<'PR'\n## Uso\ngit push origin main\ngit push --force origin x\nPR",
             self.ws_main),
            ("cat > notas.md <<'EOF'\ngit commit -m exemplo\n-DskipTests\nEOF", self.ws_main),
            ("git commit -m \"$(cat <<'EOF'\nfix: corrige x\n\ngit push --force origin feat/x\nEOF\n)\"", self.ws_feat),
            ("cat > notas.md <<-EOF\n\tgit push --force origin x\n\tEOF", self.ws_feat),
            ("cat > a.md <<A && cat > b.md <<\"B\"\ngit push --force origin x\nA\ngit commit -m y\nB", self.ws_main),
        ]
        for command, cwd in casos:
            with self.subTest(command=command):
                self.assertEqual(self.bash(command, cwd=cwd), "segue")

    def test_heredoc_executado_por_shell_ou_sem_fim_continua_verificado(self):
        for command in (
                "bash <<'EOF'\ngit push --force origin x\nEOF",
                "cat <<'EOF' | sh\ngit push --force origin x\nEOF",
                "ssh host <<EOF\ngit push --force origin x\nEOF",
                "gh pr create --body-file - <<'PR'\ntexto\nPR\ngit push --force origin x",  # depois do fim
                "cat > notas.md <<EOF\ngit push --force origin x",                          # sem fim
                "echo \"a <<X\"\ngit push --force origin x\nX",                              # << entre aspas
                "cat <<< texto\ngit push --force origin x",                                  # here-string
                "echo $((1<<2))\ngit push --force origin x\n2",                               # aritmética
                "echo x # <<X\ngit push --force origin x\nX",                                 # comentário
        ):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command, cwd=self.ws_feat), "deny")

    # --- ações irreversíveis ----------------------------------------------
    def test_gh_pr_merge_pede_confirmacao(self):
        self.assertEqual(self.bash("gh pr merge 12 --squash --delete-branch"), "ask")

    def test_gh_release_create_pede_confirmacao(self):
        self.assertEqual(self.bash("GH_REPO=x/y gh release create v1.0.0"), "ask")

    def test_gh_repo_delete_pede_confirmacao(self):
        self.assertEqual(self.bash("gh repo delete x/y --yes"), "ask")

    def test_gh_pr_create_e_view_seguem(self):
        self.assertEqual(self.bash("gh pr create --fill && gh pr view 12 && gh release list"), "segue")

    def test_gh_api_com_efeito_irreversivel_pede_confirmacao(self):
        for command in (
                "gh api -X PUT repos/o/r/pulls/12/merge",
                "gh api --method PUT /repos/o/r/pulls/12/merge -f merge_method=squash",
                "gh api --method=put https://api.github.com/repos/o/r/pulls/12/merge",
                "gh api -XPUT repos/o/r/pulls/12/merge",
                "gh api repos/o/r/merges -f base=master -f head=feat/x",  # -f sem -X: POST
                "gh api -X DELETE repos/o/r/git/refs/heads/feat/x",
                "gh api -X PATCH repos/o/r/git/refs/heads/master -f sha=abc -F force=true",
                "gh api -X POST repos/o/r/branches/master/rename -f new_name=old",
                "gh api -X PUT repos/o/r/contents/README.md -f message=x -f content=eA==",
                "gh api -X DELETE repos/o/r/contents/src/app.py?ref=master",
                "gh api repos/o/r/releases -f tag_name=v1",
                "gh api -X DELETE repos/o/r/releases/123",
                "gh api -X DELETE repos/o/r",
                "gh api -X PATCH repos/o/r -F archived=true",
                "GH_TOKEN=x gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"x\"}) { clientMutationId } }'",
        ):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command), "ask")

    def test_gh_api_de_leitura_ou_sem_efeito_irreversivel_segue(self):
        for command in (
                "gh api repos/o/r/pulls/12/merge",                   # GET: o PR já foi mergeado?
                "gh api repos/o/r/git/refs/heads/master --jq .object.sha",
                "gh api repos/o/r/contents/README.md -q .content",
                "gh api repos/o/r/releases/latest",
                "gh api -X GET repos/o/r/merges",
                "gh api -X POST repos/o/r/git/refs -f ref=refs/heads/feat/y -f sha=abc",  # criar branch
                "gh api repos/o/r/issues/12/comments -f body='feito: -X DELETE repos/o/r'",
                "gh api repos/o/r/pulls/12/reviews -f event=COMMENT -f body=ok",
                "gh api graphql -f query='query { viewer { login } }'",
                "gh api -H 'Accept: application/vnd.github+json' repos/o/r",
        ):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command), "segue")

    def test_apagar_branch_remota_com_delete_pede_confirmacao(self):
        self.assertEqual(self.bash("git push origin --delete feat/x", cwd=self.ws_feat), "ask")

    def test_apagar_branch_remota_com_dois_pontos_pede_confirmacao(self):
        self.assertEqual(self.bash("git push origin :feat/x", cwd=self.ws_feat), "ask")

    def test_push_com_redirecionamento_colado_continua_verificado(self):
        for command in ("git push origin main>/dev/null", "git push origin main>>log.txt",
                        "git push origin HEAD:master 2>/dev/null", "git push origin main&>/dev/null"):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command, cwd=self.ws_feat), "deny")

    def test_redirecionamento_nao_e_lido_como_branch_no_push(self):
        for command in ("git push origin --delete feat/x 2>&1 | grep -v remote",
                        "git push origin --delete feat/x 2> /dev/null", "git push origin --delete feat/x>log"):
            with self.subTest(command=command):
                reason = self.bash_reason(command, cwd=self.ws_feat)
                self.assertIn("'feat/x'", reason)
                self.assertNotIn("2>&1", reason)
                self.assertNotIn("dev/null", reason)
                self.assertNotIn("log", reason)
        self.assertEqual(self.bash("git push -u origin feat/x 2>&1 | tail -1", cwd=self.ws_feat), "segue")

    def test_apagar_branch_padrao_e_negado(self):
        self.assertEqual(self.bash("git push origin --delete main", cwd=self.ws_feat), "deny")

    def test_cleanup_force_pede_confirmacao(self):
        for command in ("scripts/cleanup-workspace.sh app feat/x --force",
                        "scripts/cleanup-workspace.sh workspace/app-feat-x --yes --force",
                        f"{self.hub}/scripts/cleanup-workspace.sh app feat/x --force"):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command), "ask")

    def test_cleanup_sem_force_segue(self):
        self.assertEqual(self.bash("scripts/cleanup-workspace.sh app feat/x --yes"), "segue")

    # --- pular testes -------------------------------------------------------
    def test_maven_sem_pular_testes_segue(self):
        self.assertEqual(self.bash("./mvnw clean verify"), "segue")

    def test_skip_tests_pede_confirmacao(self):
        self.assertEqual(self.bash("./mvnw verify -DskipTests"), "ask")

    def test_skip_tests_false_segue(self):
        self.assertEqual(self.bash("./mvnw verify -DskipTests=false"), "segue")

    def test_maven_test_skip_pede_confirmacao(self):
        self.assertEqual(self.bash("mvn package -Dmaven.test.skip=true"), "ask")

    def test_skip_its_em_maven_opts_pede_confirmacao(self):
        self.assertEqual(self.bash('MAVEN_OPTS="-DskipITs" ./mvnw verify'), "ask")

    def test_gradle_x_test_pede_confirmacao(self):
        self.assertEqual(self.bash("./gradlew build -x test"), "ask")

    def test_gradle_exclude_task_check_pede_confirmacao(self):
        self.assertEqual(self.bash("./gradlew build --exclude-task=check"), "ask")

    def test_gradle_x_javadoc_segue(self):
        self.assertEqual(self.bash("./gradlew build -x javadoc"), "segue")

    def test_grep_x_test_segue(self):
        self.assertEqual(self.bash("grep -x test arquivo.txt"), "segue")

    def test_test_runners_que_pulam_testes_pedem_confirmacao(self):
        for command in ("pytest --deselect tests/test_a.py::test_x", "uv run pytest --ignore=tests/e2e",
                        "python -m pytest --ignore-glob='*slow*'", "npm test -- --passWithNoTests",
                        "npx jest --testPathIgnorePatterns=e2e", "npx vitest run --passWithNoTests"):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command), "ask")

    def test_test_runners_normais_seguem(self):
        for command in ("pytest -q tests/test_a.py", "uv run pytest -k parse", "npm test",
                        "npx vitest run src/a.test.ts", "ls --ignore=x"):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command), "segue")

    def test_no_verify_pede_confirmacao(self):
        for command in ("git commit --no-verify -m x", "git commit -n -m x",
                        "git push --no-verify -u origin feat/x"):
            with self.subTest(command=command):
                self.assertEqual(self.bash(command, cwd=self.ws_feat), "ask")

    def test_deny_prevalece_sobre_ask(self):
        self.assertEqual(self.bash("./mvnw install -DskipTests && git push --force"), "deny")

    # --- auditoria (workspace/.logs/guardrails.jsonl) ------------------------
    def audit_records(self):
        log = self.hub / "workspace" / ".logs" / "guardrails.jsonl"
        if not log.exists():
            return []
        return [json.loads(line) for line in log.read_text(encoding="utf-8").splitlines()]

    def test_deny_e_ask_sao_registrados_sem_o_comando(self):
        self.assertEqual(self.decide("Bash", {"command": "git push --mirror origin"}, self.ws_feat,
                                     session_id="sessao-1"), "deny")
        self.assertEqual(self.bash("gh pr merge 12 --squash", cwd=self.ws_feat), "ask")
        records = self.audit_records()
        self.assertEqual([r["decision"] for r in records], ["deny", "ask"])
        first = records[0]
        self.assertEqual((first["session"], first["tool"], first["cwd"]), ("sessao-1", "Bash", str(self.ws_feat)))
        self.assertTrue(first["reasons"] and first["reasons"][0].startswith("AGENTS.md §4"))
        self.assertRegex(first["ts"], r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\+00:00$")
        self.assertNotIn("--mirror origin", json.dumps(records))

    def test_comando_permitido_nao_e_registrado(self):
        self.assertEqual(self.bash("git status", cwd=self.ws_feat), "segue")
        self.assertEqual(self.audit_records(), [])

    def test_segredo_negado_nao_vai_para_o_registro(self):
        token = "ghp_" + "c3D4" * 9
        self.stage("src/gh.ts", f"const t = '{token}';\n")
        self.assertEqual(self.commit()[0], "deny")
        self.assertNotIn(token, json.dumps(self.audit_records()))

    def test_registro_grande_e_rotacionado(self):
        log = self.hub / "workspace" / ".logs" / "guardrails.jsonl"
        log.parent.mkdir(parents=True)
        log.write_text("x" * (1024 * 1024 + 1))
        self.assertEqual(self.bash("git push --mirror origin", cwd=self.ws_feat), "deny")
        self.assertTrue((log.parent / "guardrails.jsonl.1").exists())
        self.assertEqual(len(self.audit_records()), 1)

    def test_registro_pode_ser_desligado(self):
        self.assertEqual(self.decide("Bash", {"command": "git push --mirror origin"}, self.ws_feat,
                                     env_extra={"HUB_GUARDRAILS_AUDIT": "0"}), "deny")
        self.assertEqual(self.audit_records(), [])

    def test_falha_ao_gravar_o_registro_nao_muda_a_decisao(self):
        (self.hub / "workspace" / ".logs").write_text("arquivo no lugar da pasta")
        self.assertEqual(self.bash("git push --mirror origin", cwd=self.ws_feat), "deny")

    # --- robustez -----------------------------------------------------------
    def test_json_invalido_segue(self):
        result = subprocess.run(["python3", str(HOOK)], input="nao-json",
                                capture_output=True, text=True, timeout=30)
        self.assertEqual((result.returncode, result.stdout), (0, ""))

    def test_comando_comum_segue(self):
        self.assertEqual(self.bash("ls -la"), "segue")


    # --- formatos do GitHub Copilot CLI ---------------------------------------
    # Capturados do Copilot CLI 1.0.129 com o hook PreToolUse de .claude/settings.json.
    def patch(self, *lines):
        return self.decide("Edit", "\n".join(["*** Begin Patch", *lines, "*** End Patch", ""]))

    def test_copilot_create_e_edit_seguem_as_regras_de_caminho(self):
        fora = str(self.projects / "outro-repo" / "x.md")
        self.assertEqual(self.decide("Write", {"path": fora, "file_text": "x"}), "deny")
        self.assertEqual(self.decide("Edit", {"path": fora, "old_str": "a", "new_str": "b"}), "deny")
        dentro = str(self.ws_feat / "a.txt")
        self.assertEqual(self.decide("Write", {"path": dentro, "file_text": "x"}), "segue")

    def test_copilot_create_e_edit_detectam_marcador_e_dependencia(self):
        teste = str(self.ws_feat / "A.java")
        self.assertEqual(self.decide("Write", {"path": teste, "file_text": "@Disabled\nclass A {}"}), "ask")
        self.assertEqual(self.decide("Edit", {"path": teste, "old_str": "@Test", "new_str": "@Ignore @Test"}),
                         "ask")
        manifesto = self.ws_feat / "package.json"
        manifesto.write_text('{"dependencies": {"a": "1"}}\n')
        self.assertEqual(self.decide("Edit", {"path": str(manifesto), "old_str": '"a": "1"',
                                              "new_str": '"a": "1", "b": "1"'}), "ask")

    def test_patch_segue_as_regras_de_caminho(self):
        fora = self.projects / "outro-repo" / "x.md"
        dentro = self.ws_feat / "n.txt"
        self.assertEqual(self.patch(f"*** Add File: {dentro}", "+ok"), "segue")
        self.assertEqual(self.patch(f"*** Add File: {dentro}", "+ok", f"*** Add File: {fora}", "+x"), "deny")
        self.assertEqual(self.patch(f"*** Delete File: {fora}"), "deny")
        self.assertEqual(self.patch("*** Add File: ../outro-repo/y", "+x"), "deny")

    def test_patch_que_move_para_fora_do_workspace_e_negado(self):
        origem = self.ws_feat / "m.txt"
        origem.write_text("a\n")
        destino = self.projects / "outro-repo" / "m.txt"
        self.assertEqual(self.patch(f"*** Update File: {origem}", f"*** Move to: {destino}", "@@", "-a", "+b"),
                         "deny")

    def test_patch_detecta_marcador(self):
        arquivo = self.ws_feat / "T.java"
        arquivo.write_text("class T {\n  @Test void a() {}\n}\n")
        self.assertEqual(self.patch(f"*** Update File: {arquivo}", "@@ class T {",
                                    "+  @Disabled", "   @Test void a() {}"), "ask")
        self.assertEqual(self.patch(f"*** Add File: {self.ws_feat / 'n.py'}", "+import x  # noqa"), "ask")

    def test_patch_detecta_dependencia_nova_e_libera_troca_de_versao(self):
        manifesto = self.ws_feat / "requirements.txt"
        manifesto.write_text("flask==1\n")
        self.assertEqual(self.patch(f"*** Update File: {manifesto}", "@@", "-flask==1", "+flask==2"), "segue")
        self.assertEqual(self.patch(f"*** Update File: {manifesto}", "@@", " flask==1", "+requests==2"), "ask")
        self.assertEqual(self.patch(f"*** Update File: {manifesto}", "@@", "+requests==2"), "ask")

    def test_patch_que_move_arquivo_com_marcador_existente_segue(self):
        origem = self.ws_feat / "old.py"
        origem.write_text("import x  # noqa\ny = 1\n")
        self.assertEqual(self.patch(f"*** Update File: {origem}", f"*** Move to: {self.ws_feat / 'new.py'}",
                                    "@@", "-y = 1", "+y = 2"), "segue")

    def test_escrita_que_o_hook_nao_entende_pede_confirmacao(self):
        arquivo = self.ws_feat / "a.txt"
        arquivo.write_text("a\n")
        for tool_input in ("qualquer texto", {}, {"path": str(arquivo)}, None, ["x"],
                           "*** Begin Patch\n*** Rename: x\n*** End Patch",
                           f"*** Begin Patch\n*** Update File: {arquivo}\n@@\n-nao existe\n+b\n*** End Patch"):
            with self.subTest(tool_input=tool_input):
                self.assertEqual(self.decide("Edit", tool_input), "ask")

    def test_configuracao_de_hooks_do_copilot_pede_confirmacao(self):
        for rel in (".github/hooks/x.json", ".github/copilot/settings.json",
                    ".github/copilot/settings.local.json"):
            with self.subTest(rel=rel):
                self.assertEqual(self.write(self.hub / rel), "ask")
                self.assertEqual(self.bash(f"echo x > {rel}"), "ask")
                self.assertEqual(self.bash(f"python3 -c \"open('{rel}','w')\""), "ask")
        self.assertEqual(self.write(self.hub / ".github" / "workflows" / "ci.yml"), "segue")

    def test_estado_de_sessao_do_copilot_segue(self):
        self.assertEqual(self.write(self.home / ".copilot" / "session-state" / "s" / "plan.md"), "segue")
        self.assertEqual(self.write(self.home / ".copilot" / "settings.json"), "ask")

if __name__ == "__main__":
    unittest.main()
