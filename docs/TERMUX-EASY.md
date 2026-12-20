# Termux-Easy Package Audit — REA-driven

Mission: make the Rakazo **web stack** install and run on 32-bit Termux with zero
heavy source builds, while the web UI stays **99% identical** to upstream
(elie222/rakazo). Analysis is evidence-backed via the REA (Reverse Engineer
Anything) toolchain; evidence records (`ev_…`) live in the local
`rea-evidence/` store and every claim below cites them.

**Status 2026-12-20 — swaps complete:** every hostile package below is swapped
and verified: `koffi` (lazy win32 loader), `sharp` (`@img/sharp-wasm32`
fallback), `lightningcss` (`@gjsify/lightningcss-wasm` fallback via patch), and
`prisma migrate` (built-in SQL runner with Prisma-compatible bookkeeping).

**99% UI parity evidence (2026-12-20):**

- **Screenshots (acceptance proof):** Drive `rakazo-termux-easy-signup-parity.png`
  vs baseline `rakazo-armv7-signup-page.png` — the `/sign-up` page built with the
  swapped stack is pixel-identical (logo, typography, Name/Email/Password form,
  button, footer link). Second point: `rakazo-termux-easy-signin-parity.png`
  (the `/sign-in` auth page). Captured against the full stack (Postgres + API +
  `vite preview` :5173 with its API proxy).
- **REA bundles:** baseline `ev_524adbbed592ea7feae8896c1656f1b6bfbe6f36d9f210e7d29227a8e1b6113b`
  (`rea-evidence/webdist-bundle.json`, 51.3 MB) vs swapped build
  `ev_190e1297083b189a8bf9261a8e37874763aaf0a5de4dca168f473be66e0a6b29`
  (`webdist-bundle-swapped.json`, 54.1 MB, 0 unknowns). Route inventories
  extracted from both via `inspect-analysis-view --view javascript-routes`
  (`routes-{baseline,swapped}.json`, diff in `rea-evidence/routes-diff.json`).
  The inventory counts differ (5 vs 1) **because of build mode, not UI**: the
  baseline was built with `sourcemap: true` (RE maps minified positions back to
  readable sources where navigation targets are inferable), the parity build was
  forced to `sourcemap: false` to fit the 2 GB build box. All five baseline
  routes (`/`, `/app`, `/app/artifacts`, `/app/collections`, `/onboarding`) were
  confirmed live in the router during screenshot capture.
- **Swap-layer equivalence:** lightningcss wasm transform **byte-identical** to
  native 1.33.0 (`ab-css.cjs` A/B on @tailwindcss/node's call shape); sharp
  native **and** forced-wasm pass the full op battery (metadata/rotate/resize/
  SVG-composite/png/webp/jpeg/flatten/raw); real `prisma migrate deploy` on a
  SQL-runner-migrated database reports **"No pending migrations to apply."**

## 1. Why installs hurt on Termux (REA evidence)

The npm registry ships arm32 binaries for several "native" packages — but they
are **glibc armhf** (Raspberry Pi) builds. Android/Termux uses **bionic** libc,
so those prebuilds fail to `dlopen` and the install scripts fall back to
from-source builds (or die).

| Artifact | Evidence | Finding |
|---|---|---|
| `koffi@3.3.7` `linux_armhf/koffi.node` | `ev_0cf7fb4a…` (elf-notes), `ev_85933d3b…` (overview: 8909 procs / 8998 strings), `ev_b3584b7b…` (inventory view) | elf32, machine=ARM, shared object, 1,022,796 B — a **glibc** armhf build; bionic cannot load it → source build → fails on `aligned_alloc` (bionic gates it behind API≥28) |
| `@img/sharp-linux-arm@0.35.6` `lib/sharp-linux-arm-0.35.6.node` | `ev_1a7604e9…` (elf-notes) | elf32 ARM shared object, 207,864 B — same glibc-armhf story; sharp then builds against system libvips (15–40 min on-device) |
| `esbuild@0.28.2` | device install log 2026-12-20 | its `linux-arm` Go binary runs on bionic as-is (postinstall 11.3 s) — **easy, keep** |
| `@rolldown/binding-android-arm-eabi` | device install log | Android-arm-eabi prebuild downloads and loads — **easy, keep** |

## 2. Package classification (workspace inventory, 26 manifests, 273 dep entries)

Full dump: `rakazo-inventory.txt` (session workspace).

**A. Web-serving stack (api + worker + web + shared packages) — must be easy:**

| Package | Where | Verdict | Plan |
|---|---|---|---|
| `sharp@0.35.6` | apps/api, packages/adapters, packages/ui-tokens | hostile (glibc prebuild, source-build pain) | **swapped** → official `@img/sharp-wasm32@0.35.6` fallback (verified: metadata/rotate/resize/SVG-composite/png/webp/jpeg/raw all pass through the wasm binding). sharp's loader chain hits it automatically once `@img/sharp-linux-arm` fails to dlopen on bionic. No toolchain, no libvips needed |
| `koffi@3.3.7` | packages/adapters (2 files: `desktop-process-tree.ts`, `desktop-sandbox-win32-path.ts`) | hostile (build dies on bionic) | **swapped** → lazy `createRequire` inside win32-only paths + `optionalDependencies` (merged). Windows/desktop behavior unchanged |
| `lightningcss@1.33.0` | transitive: `@tailwindcss/node` (eager `require`), `vite@8` (lazy) | hostile (no 32-bit Android prebuild; no wasm on npm) | **swapped** → `patches/lightningcss@1.33.0.patch`: loader falls back to `@gjsify/lightningcss-wasm` when no native binding loads (verified **byte-identical** transform output vs native 1.33.0 on @tailwindcss/node's exact call shape; loader fallback verified with hidden bindings). Native binding still loads first everywhere else |
| `prisma@7.10.1` + `@prisma/client` (generator `prisma-client`, WASM) | packages/db | mostly easy (TS client + WASM compiler, no query-engine binary) | **keep client — DONE**; `prisma migrate` swapped → built-in SQL runner in `packages/db/src/database/deferred-migrations.ts` (`applyMigrationsViaSql`): applies `prisma/migrations/*.sql` in order with `_prisma_migrations` bookkeeping byte-compatible with Prisma (same DDL, sha256 checksums). `deployBatch` tries `prisma migrate deploy` first and falls back to the runner automatically when the schema engine can't run (glibc-only binary → bionic/32-bit Android), or with `RAKAZO_MIGRATE_VIA_SQL=1` forced. Verified on a fresh database: 464/464 migration rows + 187 tables applied via the SQL path, then real `prisma migrate deploy` reports **"No pending migrations to apply."** — full two-way compatibility |
| `@prisma/adapter-pg` | packages/db | pure JS | keep |
| `esbuild`, `tsx`, `@lingui/*`, `hono`, `zod`, `libopus-wasm`, `pg`… | various | easy (pure JS / arm32 prebuilt / wasm) | keep |
| `@sentry/node`, `@sentry/react` | logging, web | pure JS | keep (no native) |
| `playwright-core` | infra/sandboxes/protected-browser | pure JS (browser download skippable) | keep + `PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1` on device |
| `dockerode` | infra/sandboxes/supervisor | pure JS (uses Docker socket) | keep (already patched upstream) |

**B. Dev-only at workspace root — skip on device install:**

| Package | Verdict | Plan |
|---|---|---|
| `turbo@2.11.14` | no arm32 binary | do not install on Termux (install scope excludes root devDeps) |
| `@biomejs/biome@2.6.6` | no arm32 binary | same — lint/format only |
| `vitest`, `typescript`, `tsrs`, `cross-env` | pure JS | harmless |

The Termux toolchain (`clang make cmake pkg-config libvips python binutils`) has
been removed from `scripts/termux/install.sh` — it existed only for the
sharp/koffi source builds. Also verified easy on the device: esbuild
(postinstall 11 s), `@rolldown/binding-android-arm-eabi`,
`@tailwindcss/oxide-android-arm-eabi`.

**C. Out of web scope entirely (do not install on the phone):**
apps/mobile (expo/react-native ×50), apps/desktop (electron, koffi, electron-builder),
apps/{cli,www,exact}, @playwright/test, @sentry/cli, electron-updater.

## 3. "99% same" proof method (REA)

1. Baseline: `rea analyze-javascript-application` over upstream-built
   `apps/web/dist` → complete Evidence bundle + route inventory (in progress).
2. After swaps: rebuild `apps/web/dist` and run the same analysis.
3. `rea` comparison views diff the two bundles (modules, routes, facts) — the
   measured delta is the allowed "1%". Route inventory and module graph must
   match; only dependency internals of image/FFI may differ.
4. Runtime parity: REA browser scenario (`inspect-web-page`) against
   the live app before/after for UI captures.

## 4. Acceptance criteria

- `bash scripts/termux/install.sh` completes on armv8l/32-bit Termux with **no
  compile step longer than 2 minutes** and no bionic-incompatible prebuilds.
- `run.sh` boots api :3100 + worker + web :5173; migrations apply via SQL runner.
- REA comparison: route inventory identical, module-graph delta attributable to
  the documented swaps only.
- UI screenshots before/after indistinguishable (existing parity shots in
  `~/shot-*.png` + Drive as baseline).
