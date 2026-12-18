# 📱 Rakazo ARMv7 / Termux — Setup Guide

**Repo:** https://github.com/bageltrade/rakazo-armv7
**What it is:** upstream [elie222/rakazo](https://github.com/elie222/rakazo) ≈99% intact + a 32-bit ARMv7/Termux port: arm prebuild selection, Termux install/run scripts, arm/v7 Docker path, and docs. Full engineering notes: [`docs/termux-armv7.md`](docs/termux-armv7.md).

## 0. Prerequisites

- A **32-bit ARMv7 Android** device (or any Android — arm64 works the same way)
- **Termux from F-Droid** *(the Play Store build is abandoned and breaks native packages)*
- ~4 GB free storage, **3 GB+ RAM** (2 GB works with swap — see troubleshooting)
- In Termux: grant storage access once:
  ```bash
  termux-setup-storage
  ```

## 1. Base packages

```bash
pkg update && pkg upgrade
pkg install git nodejs-lts python make clang postgresql openssl-tool
```
> `nodejs-lts` = Node 20/22; `pkg install nodejs` gives current (24.x). Both work — the port's vendored arm32 natives cover either. Use whichever your Termux repo offers ≥20.

Enable pnpm via corepack (ships with Node):

```bash
corepack enable && corepack prepare pnpm@latest --activate
```

## 2. Clone & install

```bash
git clone https://github.com/bageltrade/rakazo-armv7.git
cd rakazo-armv7
./scripts/termux/install.sh
```

`install.sh` handles the Termux-side work: dependency checks, `pnpm install` (the workspace config pins **linux-arm prebuilds** for sharp/libvips, koffi, esbuild, rolldown, tailwind-oxide, lightningcss, oxc-parser — all verified genuine 32-bit ARM ELF in this project's RE audit), `prisma generate`, and web build prep.

<details>
<summary>Manual equivalent (what the script wraps)</summary>

```bash
pnpm install                          # arm32 prebuilds auto-selected via pnpm-workspace.yaml
pnpm --filter @rakazo/db generate     # Prisma client (WASM engine — no native binary needed)
./scripts/termux/build-web.sh         # vite build of apps/web (unminified is fine on-device)
cd apps/api  && pnpm build
cd ../worker && pnpm build
```
</details>

## 3. PostgreSQL (runs as your Termux user — no root)

```bash
initdb -D ~/.pgdata -U postgres --auth=trust --no-locale -E UTF8
pg_ctl -D ~/.pgdata -l ~/.pgdata/pg.log start
psql -U postgres -c "CREATE ROLE rakazo LOGIN SUPERUSER PASSWORD 'choose-a-password';"
psql -U postgres -c "CREATE DATABASE rakazo OWNER rakazo;"
```

## 4. Configure `.env`

```bash
cp .env.example .env
```

Then edit `.env` (minimum viable):

```env
DATABASE_URL=postgresql://rakazo:choose-a-password@127.0.0.1:5432/rakazo
POSTGRES_URL=postgresql://rakazo:choose-a-password@127.0.0.1:5432/rakazo
BETTER_AUTH_SECRET=<openssl rand -hex 32>
ENCRYPTION_KEY=<openssl rand -hex 32>          # exactly 64 hex chars
```

Generate secrets with `openssl rand -hex 32`. The API self-loads `.env` at boot. Other knobs (`SCREEN_PROXY_SECRET`, `SANDBOX_SUPERVISOR_TOKEN`, …) are documented in `.env.example`.

Apply migrations (includes the `rakazo_app` RLS role):

```bash
pnpm db:migrate
```

## 5. Connect the model (any OpenAI-compatible endpoint)

**Option A — deployment-wide (env):**

```env
RAKAZO_LOCAL_MODELS=nvidia/nemotron-3.5-super-vl-120b-a12b
RAKAZO_LOCAL_MODELS_URL=https://integrate.api.nvidia.com/v1
RAKAZO_LOCAL_MODELS_API_KEY=nvapi-...
RAKAZO_LOCAL_CONTEXT_WINDOW=131072
RAKAZO_LOCAL_MAX_TOKENS=4096
PI_DEFAULT_PROVIDER=local
PI_DEFAULT_MODEL=nvidia/nemotron-3.5-super-vl-120b-a12b
PI_DEFAULT_CREDENTIALS=host
```

**Option B — per user, no env:** sign up in the web UI → **Settings → Models → Connect a model → OpenAI-compatible** → base URL `https://integrate.api.nvidia.com/v1`, model id, API key. Works for Ollama / LM Studio / llama.cpp / vLLM / gateways too.

## 6. Run

```bash
./scripts/termux/run.sh
```

That starts all three services. Manual equivalents:

```bash
# API (port 3100)
cd apps/api    && node --enable-source-maps dist/index.js
# Worker (background jobs — routines, messaging, agent runs)
cd apps/worker && node --enable-source-maps --max-semi-space-size=64 dist/index.js
# Web UI (port 5173 → proxies /api + /rpc to the API)
cd apps/web    && npx vite preview --host 0.0.0.0 --port 5173
#   with API_PROXY_TARGET=http://127.0.0.1:3100 in .env
```

Open **http://localhost:5173**, create your account, and chat with your bot.

## 7. Troubleshooting (32-bit realities)

| Symptom | Fix |
|---|---|
| `pnpm install` OOM-killed | `pkg install util-linux`, add 2 GB swap/zram, `export NODE_OPTIONS=--max-old-space-size=768` |
| Service dies on large chats | Keep the worker's `--max-semi-space-size=64` flag (run.sh does), lower `RAKAZO_LOCAL_MAX_TOKENS` |
| Web build fails low on RAM | `./scripts/termux/build-web.sh` (uses `--minify false --sourcemap false`; ~22 MB output is fine) |
| Postgres won't start | Check `~/.pgdata/pg.log`; port clash → change the port in both `postgresql.conf` and `DATABASE_URL` |
| Slow first boot | Normal on phones — Node JIT warms up; first model call ≈60 s |

**Docker route (arm/v7 with proot-docker):** `infra/compose/build-armv7.sh` builds a source-compiled Node 24 base (`Dockerfile.node-armv7`) then the app image — rationale in `docs/termux-armv7.md`.

---

License: Apache 2.0 (see `LICENSE` + `NOTICE`) — © the upstream authors; the ARMv7/Termux port is contributed under the same license.
