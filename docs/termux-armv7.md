# Rakazo on Termux — including 32-bit ARMv7

This fork adds native Termux support (Android, bionic libc) to the upstream
Rakazo server stack, with a focus on **32-bit ARMv7** phones where upstream
publishes nothing (upstream images: `linux/amd64` + `linux/arm64` only).

Everything here was derived from a teardown of the published production image
(`ghcr.io/elie222/rakazo/app`, OCI index + layers + ELF analysis of every
shipped native binary) and from the npm registry's per-platform package
matrices. Upstream remains Apache-2.0; see `LICENSE` and `NOTICE`.

## Quick start (Termux)

```bash
pkg install git git-lfs && git clone <this-fork> && cd rakazo
bash scripts/termux/install.sh     # packages, deps, natives, DB, builds
bash scripts/termux/run.sh         # postgres + api + worker + web
```

Open `http://127.0.0.1:5173` in the phone browser. Logs in `.termux-logs/`.
Stop app services with `bash scripts/termux/run.sh stop`.

Keep Termux awake (`pkg install termux-services` / disable battery optimization)
— the stack is a long-running server.

## What runs where

| Layer | armv7 Termux (bionic) | glibc linux/arm (Docker `arm/v7`) | Notes |
|---|---|---|---|
| Node.js ≥ 24.24 | `pkg install nodejs` ✓ | node:24 arm32v7 ✓ | engine-checked at install |
| Postgres | `pkg install postgresql` ✓ | postgres:18 arm32v7 ✓ | stack targets PG 18 |
| API + worker bundles | esbuild `@esbuild/android-arm` ✓ | `@esbuild/linux-arm` ✓ | built on-device |
| sharp 0.35 (image tooling) | source build vs Termux libvips ✓ | `@img/sharp-linux-arm` prebuilt ✓ | install.sh rebuilds |
| koffi 3.3 (FFI) | source build via node-gyp ✓ | `@koromix/koffi-linux-arm` ✓ | install.sh rebuilds |
| Prisma 7 runtime queries | WASM query compiler ✓ | ✓ | no Rust engine ships |
| Prisma 7 migrations | WASM `schema_engine_bg.wasm` ✓ | ✓ | native `schema-engine` binary has **no** arm32 build; the CLI falls back to WASM |
| Graphile worker | pure JS ✓ | ✓ | |
| web `vite preview` (serve) | rolldown `android-arm-eabi` ✓ | `linux-arm-gnueabihf` ✓ | |
| web `vite build` (bundle) | partial — see below | `linux-arm-gnueabihf` + wasm ✓ | |

### Known gaps (build-time only)

The **runtime** is fully armv7-capable. Building the web bundle *on* an armv7
phone may hit tooling without Android prebuilds:

| Package | arm32 linux (gnu) | android-arm | Fallback |
|---|---|---|---|
| `@rolldown/binding-*` | ✓ | ✓ `android-arm-eabi` | — |
| `@oxc-parser/binding-*` | ✓ | ✓ | — |
| `@esbuild/*` | ✓ | ✓ | — |
| `@tailwindcss/oxide-*` | ✓ + `wasm32-wasi` | ✗ | `@tailwindcss/oxide-wasm32-wasi` |
| `lightningcss-*` | ✓ | ✗ | build from source (Rust) or cross-build web |
| `@lingui/native-tools` | ✗ (x64/arm64 only) | ✗ | cross-build web |
| `@typescript/typescript-linux-*` | ✗ | ✗ | dev-time typecheck only; server builds use esbuild |

If `scripts/termux/build-web.sh` fails, build `apps/web` on any x86_64/arm64
machine (`pnpm install && pnpm --filter @rakazo/web build`) and copy
`apps/web/dist/` to the phone. API and worker are unaffected.

## How this differs from upstream (the 1%)

1. `pnpm-workspace.yaml`: `supportedArchitectures.cpu` includes `arm` so pnpm
   fetches 32-bit ARM prebuilds (Docker `linux/arm/v7` builds now work too).
2. `infra/compose/Dockerfile`: base images moved to `ARG NODE_IMAGE` /
   `ARG NODE_SLIM_IMAGE` (defaults unchanged, digests still pinned) so an
   arm/v7 build can substitute a locally built base.
3. `infra/compose/Dockerfile.node-armv7` + `infra/compose/build-armv7.sh`:
   build the app image for `linux/arm/v7` (`bash infra/compose/build-armv7.sh`).
4. `scripts/termux/` — installer, service runner, web-build helper.
5. This document.

No application code was changed.

### Docker `linux/arm/v7` — why the extra base builder

Binary-level checks of the pinned bases (`node:24.24.0-bookworm[|-slim]` digests)
show their image indexes cover **amd64, arm64/v8, ppc64le only** — official
docker-node dropped `linux/arm/v7`, and neither nodejs.org nor
unofficial-builds.nodejs.org publishes a Node 24 **armv7l** binary at all.
`Dockerfile.node-armv7` therefore compiles Node 24 from source on
`arm32v7/debian:bookworm-slim` (with `--with-intl=full-icu` to match the
official images' Intl data, which the web app's locales need), and
`build-armv7.sh` feeds the result into the unmodified main pipeline via the
build-args. Everything downstream (pnpm arm prebuilds, esbuild `linux-arm`,
sharp `@img/sharp-linux-arm` + libvips, koffi `koffi-linux-arm`, Prisma WASM)
resolves normally on glibc armhf. Prisma's engine download is fail-silent on
platforms without native engines (`failSilent: true`), so `pnpm install`
completes; migrations use the WASM schema engine.

## Evidence behind this matrix

The published `ghcr.io/elie222/rakazo/app` image was pulled layer-by-layer and
inspected (manifest, config, tar inventory, ELF dependency analysis):

- OCI index: `linux/amd64` + `linux/arm64` only (plus attestations) — no arm/v7.
- Image config: entrypoint `docker-entrypoint.sh`, `pnpm --filter @rakazo/api
  start`, Node 24.24.0, ports 3100 (api) / 5173 (web) / 7091.
- Production layer (8,626 members): full source tree + pnpm node_modules.
- Shipped native binaries (amd64 image): `sharp-linux-x64` (links
  `libvips-cpp.so.8.18.8` via `$ORIGIN` RPATH into `@img/sharp-libvips-*`),
  `koffi.node` (glibc + musl variants), `esbuild`, `schema-engine-debian-openssl-3.0.x`
  (needs `libssl.so.3`, `libcrypto.so.3`, `libgcc_s`, glibc), `tsc` (TS 7 native),
  plus build-tool bindings (rolldown ×2, oxc-parser, tailwind oxide, lightningcss,
  lingui native-tools). **Runtime natives are only sharp + koffi** — everything
  else is build-time or WASM.
- Prisma 7.10.1 in the image: `query_compiler_fast_bg.postgresql.wasm` +
  `schema_engine_bg.wasm` (engine-free runtime and migration path) with the
  native schema-engine present only as a fast path.

## Not included

- The desktop (Electron), iOS and Android **apps** are unchanged and not
  buildable on-device; they connect to this server like any upstream client.
- Bot "computers" (Docker sandbox supervisor) work with remote providers; the
  local Docker provider needs Docker, which Android does not offer.
