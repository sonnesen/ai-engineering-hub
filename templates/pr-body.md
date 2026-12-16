# Modelo de corpo de PR — repositórios alvo

Use este modelo no `gh pr create` dos repositórios alvo (AGENTS.md §3). Como preencher:

- Se o repositório alvo tiver modelo próprio (`.github/pull_request_template.md`, `.github/PULL_REQUEST_TEMPLATE/`
  ou `docs/pull_request_template.md`), **ele prevalece**: use as seções dele e distribua nelas as
  informações abaixo, sem omitir a evidência dos sensores.
- Escreva no idioma usado nos PRs e commits do repositório alvo.
- `Closes #<N>` é obrigatório: liga o PR à issue da tarefa (`docs/issue-flow.md`), que vai para In review e,
  no merge, para Done.
- Copie só o bloco entre as linhas `---`, substitua os `<...>`, inclua a seção específica do workflow
  e **apague** instruções, seções que não se aplicam e as que ficariam vazias.
- Envie sem criar arquivo dentro do workspace (ele seria commitado por engano):
  ```bash
  gh pr create --base <branch-padrão> --title "<tipo>: <resumo>" --body-file - <<'PR'
  <corpo preenchido>
  PR
  ```

---

## Contexto
<Por que a mudança existe: problema, pedido ou objetivo.>

Closes #<N>

## Mudanças
- <O que mudou, agrupado por commit ou área. Uma linha por item.>

<Seção específica do workflow (abaixo).>

## Evidência dos sensores
<Cole a tabela de `scripts/run-sensors.sh workspace/<repo>-<branch> --baseline <pasta da baseline>`; ela já
sai neste formato, com os sensores não configurados e as regressões marcadas (⚠️). Justifique cada regressão.
Acrescente linhas para sensores rodados à parte (ex.: build nativo).>

| Sensor | Comando | Baseline | Resultado |
|---|---|---|---|
| Build | `<comando>` | <verde / vermelho> | <verde> |
| Testes | `<comando>` | <N passando> | <N passando, M novos> |
| Cobertura | `<comando>` | <N% das linhas cobertas> | <N% das linhas cobertas> |
| <Lint / formatação / tipos / arquitetura> | `<comando>` | <...> | <...> |

<Sensor não executado ou indisponível: diga qual e por quê. Nunca omita uma falha.>

## Riscos e pontos de atenção
- <Impacto em contratos, migrations, configuração, desempenho; o que o revisor deve olhar com cuidado.>

## Fora do escopo
- <Problemas ou melhorias percebidos e **não** tratados neste PR, como sugestões.>

---

## Seções específicas por workflow

**Correção de bug** (`workflows/bugfix.md`)
```markdown
## Bug
- Esperado: <...>
- Observado: <...>
- Como reproduzir: <passos ou entrada>

## Causa raiz
<Onde está, por que acontece e, se encontrado, o commit que introduziu o defeito.>

## Teste que reproduz o bug
`<nome do teste>`: falhava antes da correção (<trecho da saída>) e passa depois.
```

**Feature nova** (`workflows/feature.md`)
```markdown
## Critérios de aceitação
- [x] <critério> — <teste ou evidência>

## Decisões de desenho
- <decisão e alternativa descartada>

## Contratos, migrations e configuração
- <mudança retrocompatível; nova configuração com valor padrão>
```

**Refatoração** (`workflows/refactor-legacy.md`)
```markdown
## Refatorações aplicadas
| Smell | Refatoração | Commit |
|---|---|---|

## Testes de caracterização
- <testes adicionados para fixar o comportamento antes de refatorar>

## Suspeitas de bug (não corrigidas)
- <comportamento estranho preservado de propósito>
```

**Atualização de dependências** (`workflows/dependency-upgrade.md`)
```markdown
## Dependências
| Dependência | De | Para | Tipo |
|---|---|---|---|
|  |  |  | patch / minor / major |

## Breaking changes tratadas
- <mudança> — <como foi tratada> ([changelog](<link>))

## Não atualizadas
- <dependência>: <motivo do bloqueio>
```

**Cobertura de testes** (`workflows/test-coverage.md`)
```markdown
## Cobertura dos alvos
| Arquivo | Antes | Depois |
|---|---|---|
|  | <N% das linhas> | <N% das linhas> |

Medida com: `<comando>` (<ferramenta do projeto / instalada sem salvar>)

## Fora do alvo
- <arquivo>: <por que ficou sem testes>

## Suspeitas de bug (não corrigidas)
- <comportamento fixado pelo teste que parece errado> — sugerido bugfix separado
```

**Configuração de CI** (`workflows/ci-setup.md`)
```markdown
## Plano × workflow
| Sensor (run-sensors.sh --dry-run) | Passo no CI | Observação |
|---|---|---|
|  |  | <entrou / não configurado: fica como recomendação> |

## Ambiente
- Runtime: <versão> (de <arquivo de origem>)
- Actions: <action> <versão> (`<sha>`)
- Serviços/segredos: <nenhum / quais e por quê, confirmados com o usuário>

## Execução do CI
- <link da execução no PR>: <verde; contagens iguais às da baseline local>
```
