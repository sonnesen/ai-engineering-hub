# Guia de Stack — TypeScript

Carregue este guia quando o repositório tiver `tsconfig*.json` na raiz ou a dependência `typescript` no
`package.json`. Em workspaces (npm/yarn `workspaces`, `pnpm-workspace.yaml`), vale também o TypeScript só
nos pacotes (ex.: `server/tsconfig.json`). `package.json` sem TypeScript → `stacks/javascript.md`.

## 1. Descoberta rápida

- Gerenciador de pacotes pelo lockfile: `pnpm-lock.yaml` → **pnpm**; `yarn.lock` → **yarn**;
  `bun.lockb`/`bun.lock` → **bun**; `package-lock.json` → **npm**. Nunca misture gerenciadores.
- Instale de forma reprodutível: `npm ci` / `pnpm install --frozen-lockfile` / `yarn install --immutable`.
- Leia `scripts` do `package.json` — prefira os scripts do projeto (`lint`, `test`, `typecheck`, `build`).
- Verifique `tsconfig.json` (`strict`, `target`, `module`), runtime (Node, browser, Deno) e framework
  (NestJS, Express, Next.js, React, Angular...). Versão do Node: `.nvmrc`/`engines`.

## 2. Padrões (feedforward)

- **`strict: true`** (inclui `noImplicitAny`, `strictNullChecks`). Desejável: `noUncheckedIndexedAccess`.
- **Tipagem explícita** em fronteiras: parâmetros e retorno de funções exportadas, props de componentes,
  respostas de API. Inferência é ok para variáveis locais.
- **Proibido `any`**; use `unknown` + narrowing. Sem `as` para "calar" o compilador; sem `!` (non-null assertion) gratuito.
- Validação de dados externos em runtime (Zod/Valibot) e derive o tipo do schema (`z.infer`).
- `type`/`interface` consistentes com o projeto; unions discriminadas para estados.
- **Separação de responsabilidades**: rotas/controllers finos → serviços (regras) → repositórios/clients (I/O).
  Em front-end: componentes de apresentação separados de hooks/lógica de dados.
- `async/await` com tratamento explícito de erros; nunca promessas soltas (`no-floating-promises`).
  Erros tipados (classes que estendem `Error`) ou `Result` quando for o padrão do projeto.
- `const` por padrão; imutabilidade (`readonly`, `as const`).
- ES Modules; sem dependências circulares.

### Testes
- `vitest` ou `jest` (o que o projeto usar). Testes ao lado do código ou em `__tests__`, seguindo o padrão.
- Mocks mínimos; prefira injetar dependências.
- Testes de caracterização: snapshot/asserções da saída atual antes de refatorar.

## 3. Antipadrões a corrigir (quando no escopo)

`any` disseminado · `// @ts-ignore` · lógica de negócio em componentes/rotas · promessas sem `await`/`catch` ·
`console.log` como logging · mutação de parâmetros · `==` em vez de `===`.

## 4. Sensores (feedback) — executar nesta ordem

| # | Sensor      | Comando (ajuste ao gerenciador)                         |
|---|-------------|---------------------------------------------------------|
| 1 | Tipos       | `npx tsc --noEmit` (ou `npm run typecheck`)             |
| 2 | Lint        | `npx eslint .` (ou `npm run lint`)                      |
| 3 | Formatação  | `npx prettier --check .`; com Biome, `npx biome format .` |
| 4 | Testes      | `npx vitest run` ou `npx jest` (ou `npm test`)          |
| 5 | Build       | `npm run build` (se existir)                            |

- O `scripts/run-sensors.sh` executa esta tabela (só os sensores configurados) e gera a evidência para o PR.
  Se você mudar a tabela, atualize o plano no script.
- Use `npx vitest run` (não o modo watch).
- Falha de formatação → `prettier --write` (ou `biome format --write`) em commit separado (`style:`).
- Sensor ausente: não introduza configuração nova no mesmo PR sem pedido; registre como recomendação.
- Proibido `eslint-disable`/`@ts-expect-error` sem justificativa em comentário e no PR.
