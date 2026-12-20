# Install rakazo-armv7 on a 32-bit Android device (Termux) — one command

## 0. Get Termux

Install **Termux from F-Droid** (the Play Store build is abandoned and broken):
https://f-droid.org/packages/com.termux/

Open it once. That's all the setup it needs.

## 1. Paste this one command

```bash
pkg update -y && pkg install -y git && git clone https://github.com/bageltrade/rakazo-armv7.git && cd rakazo-armv7 && bash scripts/termux/install.sh && bash scripts/termux/run.sh
```

That's it. The chain does everything:

1. `git clone` the fork → `~/rakazo-armv7`
2. `install.sh`:
   - installs all Termux packages (nodejs ≥ 24.24, postgresql, clang/make/cmake,
     python, libvips, openssl, git, …)
   - activates the pinned `pnpm` via corepack
   - installs the workspace with the exact production filters (`--frozen-lockfile`)
   - **rebuilds `sharp` and `koffi` from source** against Termux's bionic/libvips
     (there are no android-arm prebuilds — this is the long step, ~15–40 min on a
     slow 32-bit phone; keep the screen on)
   - generates the Prisma client
   - initializes Postgres, writes `.env` with fresh random secrets
   - builds the API + worker bundles (esbuild) and the web app
3. `run.sh`:
   - starts Postgres, creates role + database, runs migrations
   - starts API (:3100), worker, and web (:5173)
   - prints the URLs and where the logs are

**Open the app:** <http://127.0.0.1:5173> in the phone's browser.

Re-running `bash scripts/termux/install.sh` after an interruption is safe — it
resumes cleanly. Logs: `~/rakazo-armv7/.termux-logs/*.log`.

## 2. (Optional) point it at your AI model

By default the app runs with the local-model slot empty (you can also connect a
model from the in-app settings). To pre-configure an OpenAI-compatible endpoint
(NVIDIA, OpenRouter, Ollama, …), edit `~/rakazo-armv7/.env` — **replace
`YOUR_API_KEY` with your own key** before pasting:

```bash
cd ~/rakazo-armv7
sed -i "s|^RAKAZO_LOCAL_MODELS=.*|RAKAZO_LOCAL_MODELS=nvidia/nemotron-3.5-super-vl-120b-a12b|" .env
sed -i "s|^RAKAZO_LOCAL_MODELS_URL=.*|RAKAZO_LOCAL_MODELS_URL=https://integrate.api.nvidia.com/v1|" .env
sed -i "s|^RAKAZO_LOCAL_MODELS_API_KEY=.*|RAKAZO_LOCAL_MODELS_API_KEY=YOUR_API_KEY|" .env
sed -i "s|^PI_DEFAULT_PROVIDER=.*|PI_DEFAULT_PROVIDER=local|" .env
bash scripts/termux/run.sh
```

Advanced knobs (context window, max tokens, vision models, TPM):
`docs/self-host-models.md`.

## 3. Day-2 commands

```bash
bash ~/rakazo-armv7/scripts/termux/run.sh    # start (or restart) the stack
cat ~/rakazo-armv7/.termux-logs/api.log      # API log (worker.log, web.log too)
```

## Troubleshooting

- **`pnpm is running through Node.js … native binary was skipped`** then
  `Could not download the pnpm … binary … android-arm` → pnpm 10 tried to
  self-manage the pinned pnpm 12 (no 32-bit build). The installer now disables
  `manage-package-manager-versions` (env + `~/.npmrc`). Manual fix:
  `echo 'manage-package-manager-versions=false' >> ~/.npmrc`.

- **`EEXIST … /bin/pnpx`** (npm won't overwrite corepack's shims) →
  `npm i -g pnpm@10 --force`. (Current install.sh does this itself.)
- **`File has unexpected size … Mirror sync in progress?`** → a Termux mirror was
  mid-sync; the installer now retries and continues regardless. If it keeps
  happening: `termux-change-repo` and pick a different mirror.
- **`ERR_PNPM_LOCKFILE_CONFIG_MISMATCH … patchedDependencies`** or
  **`JavaScript heap out of memory` during `pnpm install`** → the lockfile is
  written by pnpm 12 (`name@version: hash` entries + a `pnpmfileChecksum`);
  pnpm 10 — the only pnpm with a 32-bit build — rejects both under
  `--frozen-lockfile`, and re-resolving 2600+ packages with
  `--no-frozen-lockfile` overflows the 32-bit Node heap (~704 MB cap). The
  installer now converts those two lockfile sections to pnpm 10's format first
  (`scripts/termux/lockfile-pnpm10.cjs`), so the frozen install passes in under a
  second without resolving anything, then restores the pristine lockfile. If you
  still see either error: `git pull` and re-run `bash scripts/termux/install.sh`.
- **`Could not download the pnpm … binary … android-arm`** → pnpm 12 publishes
  only 64-bit executables; the installer now falls back to pure-JS `pnpm@10`
  automatically (same lockfile). Manual fix: `npm i -g pnpm@10 --force`, re-run install.
- **`corepack: command not found`** (Node 25+ doesn't bundle it) →
  `pkg install -y corepack || npm i -g corepack`, then re-run
  `bash scripts/termux/install.sh`. (Current install.sh bootstraps this itself.)
- **"Node.js >= 24.24.0 is required"** → `pkg upgrade nodejs` and re-run
  `bash scripts/termux/install.sh`.
- **Build dies midway (OOM)** on 1–2 GB RAM devices → close other apps, keep the
  screen on, re-run the installer; it continues from where it stopped.
- **sharp rebuild warns** → check `pkg-config --modversion vips` prints a version;
  if not: `pkg install libvips` and re-run `pnpm rebuild sharp koffi --build-from-source`
  from `~/rakazo-armv7`.
- **Web build fails on device** (rare on armv7) → the installer tells you how to
  build `apps/web` on a PC and copy `apps/web/dist` over.
- **Port already in use** → `bash scripts/termux/run.sh` restarts everything
  cleanly (it stops old pids first).
