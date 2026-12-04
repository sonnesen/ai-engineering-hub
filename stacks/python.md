# Guia de Stack — Python

Carregue este guia quando o repositório tiver `pyproject.toml`, `requirements*.txt`, `setup.py` ou `setup.cfg`.

## 1. Descoberta rápida

- Versão do Python: `requires-python` no `pyproject.toml`, `.python-version` ou `runtime.txt`.
- Gerenciador: `uv.lock` → **uv**; `poetry.lock` → **Poetry**; `Pipfile.lock` → Pipenv; senão `pip` + venv.
- Ferramentas configuradas: seções `[tool.ruff]`, `[tool.mypy]`, `[tool.pytest.ini_options]`, `setup.cfg`, `.pre-commit-config.yaml`.
- Ambiente isolado obrigatório dentro do workspace:
  ```bash
  uv sync                        # uv
  poetry install                 # Poetry
  python -m venv .venv && . .venv/bin/activate && pip install -e ".[dev]"  # pip
  ```
  Prefixe os comandos com `uv run` / `poetry run` conforme o gerenciador.

## 2. Padrões (feedforward)

- **Type hints obrigatórios** em todas as funções/métodos públicos (parâmetros e retorno).
  Use sintaxe moderna: `list[str]`, `dict[str, int]`, `X | None` (3.10+).
- **Modelagem de dados**: Pydantic v2 (`BaseModel`) para dados de fronteira (API, config, I/O);
  `@dataclass(frozen=True, slots=True)` para objetos internos. Evite `dict` "solto" entre camadas.
- **Exceções**: hierarquia própria (`class DominioError(Exception)`), capture exceções **específicas**;
  nunca `except:` ou `except Exception: pass`. Use `raise ... from e` para preservar a causa.
- `pathlib.Path` em vez de `os.path`; `logging` em vez de `print`; f-strings (exceto em logs: `log.info("x=%s", x)`).
- Funções pequenas e puras; I/O nas bordas. Sem estado global mutável.
- Gerenciadores de contexto (`with`) para recursos.
- Imports absolutos; sem `import *`.
- Configuração via variáveis de ambiente tipadas (`pydantic-settings`).

### Testes
- `pytest` com fixtures; `pytest.mark.parametrize` para tabelas de casos.
- `tmp_path`, `monkeypatch` em vez de mexer em arquivos/ambiente reais.
- Testes de caracterização: capture a saída atual (snapshot) antes de refatorar.

## 3. Antipadrões a corrigir (quando no escopo)

Argumentos default mutáveis (`def f(x=[])`) · `except:` genérico · ausência de type hints ·
`print` como logging · SQL concatenado · `eval`/`exec` com entrada externa · `subprocess(..., shell=True)` com input do usuário.

## 4. Sensores (feedback) — executar nesta ordem

| # | Sensor        | Comando                        |
|---|---------------|--------------------------------|
| 1 | Lint          | `ruff check .`                 |
| 2 | Formatação    | `ruff format --check .`        |
| 3 | Tipos         | `mypy .` (ou o alvo configurado, ex.: `mypy src`) |
| 4 | Testes        | `pytest`; sem pytest: `python manage.py test` (Django) ou `python -m unittest discover` |
| 5 | Cobertura     | `pytest --cov --cov-report=term-missing` (se `pytest-cov` disponível); sem pytest: `coverage run manage.py test` / `coverage run -m unittest discover` + `coverage report` (se `coverage` disponível) |

- O `scripts/run-sensors.sh` executa esta tabela (só os sensores configurados) e gera a evidência para o PR.
  Se você mudar a tabela, atualize o plano no script.
- Execute via gerenciador (`uv run ruff check .`, `poetry run pytest`...).
- Formatação falhou? `ruff format .` em commit separado (`style:`). Correções automáticas
  de lint (`ruff check --fix`) também em commit separado e revisadas.
- Ferramenta ausente: não adicione configuração no mesmo PR sem pedido; registre como recomendação.
- Proibido silenciar erros com `# type: ignore`/`# noqa` sem código específico e justificativa.
