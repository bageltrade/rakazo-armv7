#!/data/data/com.termux/files/usr/bin/bash
# Termux (armv7 / arm64 / x86_64) installer for this Rakazo fork.
#
# Runs the full server stack natively in Termux without Docker: Postgres 18,
# the API, the Graphile worker, and the web app. See docs/termux-armv7.md for
# the architecture support matrix this installer is built from.
#
# Usage:  bash scripts/termux/install.sh
# Re-runnable: safe to run again after an interrupted install.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# --- 1. Environment detection -------------------------------------------------

if [ -z "${PREFIX:-}" ] || case "$PREFIX" in */com.termux/*) false ;; *) true ;; esac; then
  die "This installer must run inside Termux (PREFIX not detected). On other Linux hosts use the Docker compose stack instead."
fi
log "Termux detected: $PREFIX ($(uname -m))"

ARCH="$(uname -m)"
case "$ARCH" in
  armv7l|armv8l) NDK_ABI=arm ;;
  aarch64)       NDK_ABI=arm64 ;;
  x86_64)        NDK_ABI=x64 ;;
  i686)          NDK_ABI=x86 ;;
  *)             NDK_ABI="$ARCH" ;;
esac
log "Architecture: $ARCH (npm cpu '$NDK_ABI')"

# --- 2. System packages -------------------------------------------------------
# clang/make/python: node-gyp source builds (sharp + koffi on Android/bionic).
# libvips: sharp builds against it (no android-arm prebuilds exist upstream).
# postgresql: the database (Termux ships current Postgres; stack targets 18).

log "Installing Termux packages (pkg)"
# A flaky/mid-sync mirror must never abort the install: retry once, then
# continue with whatever package lists we already have.
pkg update -y || { log "pkg update failed (mirror sync?); retrying once"; pkg update -y || log "pkg update still failing; continuing with cached lists"; }
pkg install -y \
  nodejs postgresql python clang make cmake pkg-config \
  libvips openssl git which procps \
  binutils findutils

NODE_VERSION="$(node -v | sed 's/^v//')"
log "Node.js $NODE_VERSION"
if [ "$(printf '%s\n' "24.24.0" "$NODE_VERSION" | sort -V | head -1)" != "24.24.0" ]; then
  die "Node.js >= 24.24.0 is required (found $NODE_VERSION). Upgrade the Termux nodejs package and retry."
fi

# --- 3. pnpm (corepack, pinned by packageManager) -----------------------------
# Node 25+/Termux nodejs no longer bundles corepack, so bootstrap it if missing.
# pnpm 10's manage-package-manager-versions (on by default) would try to fetch
# the repo-pinned pnpm 12 at runtime — which has no 32-bit build. Disable it
# everywhere so pnpm 10 just runs as pnpm 10.

export npm_config_manage_package_manager_versions=false
if ! grep -qs '^manage-package-manager-versions=' "$HOME/.npmrc" 2>/dev/null; then
  printf 'manage-package-manager-versions=false\n' >> "$HOME/.npmrc"
fi

PINNED_PM="$(node -p "require('./package.json').packageManager")"
log "Activating pnpm (pinned: $PINNED_PM)"
if ! command -v corepack >/dev/null 2>&1; then
  log "corepack not found (Node $NODE_VERSION does not bundle it); bootstrapping"
  pkg install -y corepack 2>/dev/null || npm install -g corepack
fi
if command -v corepack >/dev/null 2>&1 \
   && corepack enable 2>/dev/null \
   && corepack prepare "$PINNED_PM" --activate \
   && pnpm --version >/dev/null 2>&1; then
  # corepack prepare --activate exits 0 even when the platform binary does not
  # exist (the failure only surfaces on first `pnpm` run), so the smoke test
  # above is what actually decides whether corepack gave us a working pnpm.
  log "pnpm activated via corepack"
else
  # pnpm 12 ships only 64-bit executables (@pnpm/exe.*): no android-arm or
  # linux-arm build exists, so corepack cannot provision it on 32-bit devices.
  # Fall back to the pure-JS pnpm 10. It reads the repo's lockfileVersion 9.0
  # lockfile, but its --frozen-lockfile rejects pnpm 12's hash-only
  # patchedDependencies entries — the install step below handles that.
  log "corepack cannot provide $PINNED_PM on $(uname -m); installing pure-JS pnpm 10"
  # --force: evict corepack's pnpm/pnpx shims from $PREFIX/bin if present.
  npm install -g pnpm@10 --force
fi
pnpm --version

# --- 4. Install workspace dependencies ---------------------------------------
# Same filters as the production image: what the server actually runs.
# On Termux, Node reports platform 'android', so glibc 'linux-arm' prebuilds are
# NOT selected; packages without android prebuilds fall back to source builds
# (sharp, koffi) which step 5 handles.

log "Installing workspace dependencies"
export npm_config_libvips_prefix="$PREFIX"
export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
FILTERS=(--filter=. --filter="@rakazo/api..." --filter="@rakazo/worker..."
  --filter="@rakazo/web..." --filter="@rakazo/sandbox-supervisor...")

# The lockfile is written by pnpm 12 (patchedDependencies as "name@version:
# hash", plus a pnpmfileChecksum). pnpm 10 rejects both under --frozen-lockfile,
# and a full --no-frozen-lockfile re-resolution overflows the 32-bit Node heap
# while resolving 2600+ packages. Convert just those two sections to pnpm 10's
# dialect first — then frozen passes in under a second with no resolution at
# all (verified against both pnpm 10.34.10 and pnpm 12.18.0). The pristine
# lockfile is restored afterwards so the checkout stays clean.
node scripts/termux/lockfile-pnpm10.cjs pnpm-lock.yaml
if ! pnpm install --frozen-lockfile "${FILTERS[@]}"; then
  log "frozen install failed; retrying with --no-frozen-lockfile and a larger heap"
  NODE_OPTIONS="--max-old-space-size=1280" pnpm install --no-frozen-lockfile "${FILTERS[@]}"
fi
if [ -d .git ]; then
  git checkout -- pnpm-lock.yaml 2>/dev/null || true
fi

# --- 5. Native source builds for Android (bionic) -----------------------------
# sharp: no @img/*-android packages exist; build the binding against Termux
# libvips. (koffi no longer needs building: it is an optionalDependency used
# only for Windows Job APIs and is loaded lazily — never on non-win32.)

log "Building native modules from source (sharp)"
pnpm rebuild sharp --build-from-source || {
  printf 'WARN: native rebuild reported errors. If sharp fails, check `pkg-config --modversion vips`.\n' >&2
}

# --- 6. Prisma client + database ---------------------------------------------

log "Generating Prisma client"
pnpm --filter @rakazo/db generate

if [ ! -d "$PREFIX/var/lib/postgresql" ] || [ -z "$(ls -A "$PREFIX/var/lib/postgresql" 2>/dev/null)" ]; then
  log "Initializing Postgres cluster"
  initdb "$PREFIX/var/lib/postgresql"
fi

log "Writing .env (first run only)"
if [ ! -f .env ]; then
  POSTGRES_PASSWORD="$(openssl rand -hex 16)"
  POSTGRES_APP_PASSWORD="$(openssl rand -hex 16)"
  BETTER_AUTH_SECRET="$(openssl rand -hex 32)"
  ENCRYPTION_KEY="$(openssl rand -hex 32)"
  SCREEN_PROXY_SECRET="$(openssl rand -hex 32)"
  SANDBOX_SUPERVISOR_TOKEN="$(openssl rand -hex 32)"
  sed \
    -e "s|^POSTGRES_PASSWORD=.*|POSTGRES_PASSWORD=$POSTGRES_PASSWORD|" \
    -e "s|^POSTGRES_APP_PASSWORD=.*|POSTGRES_APP_PASSWORD=$POSTGRES_APP_PASSWORD|" \
    -e "s|^BETTER_AUTH_SECRET=.*|BETTER_AUTH_SECRET=$BETTER_AUTH_SECRET|" \
    -e "s|^ENCRYPTION_KEY=|ENCRYPTION_KEY=$ENCRYPTION_KEY|" \
    -e "s|^SCREEN_PROXY_SECRET=|SCREEN_PROXY_SECRET=$SCREEN_PROXY_SECRET|" \
    -e "s|^SANDBOX_SUPERVISOR_TOKEN=|SANDBOX_SUPERVISOR_TOKEN=$SANDBOX_SUPERVISOR_TOKEN|" \
    -e "s|REPLACE_WITH_POSTGRES_APP_PASSWORD|$POSTGRES_APP_PASSWORD|" \
    -e "s|REPLACE_WITH_POSTGRES_PASSWORD|$POSTGRES_PASSWORD|" \
    .env.example > .env
  # Termux runs everything on loopback; no container names, default PG port.
  sed -i \
    -e "s|@127.0.0.1:5433/|@127.0.0.1:5432/|g" \
    .env
  printf 'Created .env with fresh secrets.\n'
else
  printf 'Keeping existing .env.\n'
fi

# --- 7. Build server bundles (esbuild: @esbuild/android-arm works on Termux) -

log "Building API and worker bundles"
pnpm --filter @rakazo/api --filter @rakazo/worker build

log "Building web app (may fall back; see docs/termux-armv7.md)"
if ! bash scripts/termux/build-web.sh; then
  printf 'WARN: on-device web build failed. Build apps/web on any x86_64/arm64 host\n' >&2
  printf '      (pnpm install && pnpm --filter @rakazo/web build) and copy apps/web/dist\n' >&2
  printf '      to this device, then rerun scripts/termux/run.sh.\n' >&2
fi

log "Done. Next: bash scripts/termux/run.sh"
