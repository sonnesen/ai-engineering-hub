# Guia de Stack — JavaScript

Carregue este guia quando o repositório tiver `package.json` **sem** TypeScript: nenhum `tsconfig*.json`
na raiz e nenhuma dependência `typescript` no `package.json` (em workspaces, nem nos pacotes). Projeto com
TypeScript → `stacks/typescript.md`.

## 1. Descoberta rápida

- Gerenciador de pacotes pelo lockfile: `pnpm-lock.yaml` → **pnpm**; `yarn.lock` → **yarn**;
  `bun.lockb`/`bun.lock` → **bun**; `package-lock.json` → **npm**. Nunca misture gerenciadores.
- Instale de forma reprodutível: `npm ci` / `pnpm install --frozen-lockfile` / `yarn install --immutable`.
- Leia `scripts` do `package.json` — prefira os scripts do projeto (`lint`, `test`, `build`).
- Sistema de módulos: `"type": "module"` no `package.json` (ou `.mjs`) → **ESM**; senão **CommonJS** (`require`).
  Siga o que o projeto usa; não converta no mesmo PR de outra mudança.
- Runtime e framework (Node + Express/Fastify, React, Vue, Angular.js...). Versão do Node: `.nvmrc`/`engines`.
- Verifique se já existe checagem de tipos leve: `jsconfig.json` com `checkJs`, `// @ts-check` ou JSDoc com tipos.

## 2. Padrões (feedforward)

- **Não migre para TypeScript** sem pedido explícito — é uma mudança de stack, não uma refatoração.
- `const` por padrão, `let` quando precisar reatribuir; **nunca `var`**. `===`/`!==` sempre.
- Valide dados externos (requisições, arquivos, variáveis de ambiente) na borda (ex.: Zod, Joi ou
  validação manual explícita) — sem tipos estáticos, a validação em runtime é a principal defesa.
- JSDoc nas funções exportadas (parâmetros e retorno). Se o projeto já usa `// @ts-check`/`checkJs`,
  mantenha o código sem erros de tipo.
- **Separação de responsabilidades**: rotas/controllers finos → serviços (regras) → repositórios/clients (I/O).
  Em front-end: componentes de apresentação separados da lógica de dados.
- `async/await` com tratamento explícito de erros; nunca promessas soltas (sem `await`/`.catch`).
  Erros como classes que estendem `Error`; nunca `throw "string"`.
- Imutabilidade: não mute parâmetros; prefira spread/`map`/`filter` a mutação in place.
- Sem dependências circulares; imports no topo do arquivo.

### Testes
- `vitest`, `jest`, `mocha` ou `node --test` (o que o projeto usar), seguindo o padrão de pastas existente.
- Mocks mínimos; prefira injetar dependências.
- Testes de caracterização: snapshot/asserções da saída atual antes de refatorar.

## 3. Antipadrões a corrigir (quando no escopo)

`var` · `==` em vez de `===` · callbacks aninhados (callback hell) onde cabe `async/await` ·
promessas sem `await`/`catch` · `console.log` como logging · mutação de parâmetros ·
lógica de negócio em rotas/componentes · `eval`/`new Function` com entrada externa ·
dados externos usados sem validação · mistura de `require` e `import` no mesmo módulo.

## 4. Sensores (feedback) — executar nesta ordem

| # | Sensor      | Comando (ajuste ao gerenciador)                         |
|---|-------------|---------------------------------------------------------|
| 1 | Lint        | `npx eslint .` (ou `npm run lint`)                      |
| 2 | Formatação  | `npx prettier --check .`; com Biome, `npx biome format .` |
| 3 | Tipos       | `npm run typecheck`, se existir; senão `npx tsc --noEmit -p jsconfig.json` **só** se o projeto já usa `checkJs` |
| 4 | Testes      | `npx vitest run`, `npx jest`, `node --test` (ou `npm test`) |
| 5 | Build       | `npm run build` (se existir)                            |

- O `scripts/run-sensors.sh` executa esta tabela (só os sensores configurados) e gera a evidência para o PR.
  Se você mudar a tabela, atualize o plano no script.
- Sem ESLint e sem testes, o mínimo é `npm test` (se existir) e `npm run build` (se existir); registre a
  ausência dos demais sensores como recomendação.
- Use `npx vitest run` (não o modo watch).
- Falha de formatação → `prettier --write` (ou `biome format --write`) em commit separado (`style:`).
- Sensor ausente: não introduza configuração nova no mesmo PR sem pedido; registre como recomendação.
- Proibido `eslint-disable` sem justificativa em comentário e no PR.
