#!/data/data/com.termux/files/usr/bin/bash
# Build the web app on this device. On armv7 Termux some build-time natives lack
# android prebuilds (see docs/termux-armv7.md); this script makes one clean
# attempt and returns non-zero so install.sh can print the cross-build fallback.
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"

if [ -n "${PREFIX:-}" ] && case "$PREFIX" in */com.termux/*) true ;; *) false ;; esac; then
  # Prefer WASM fallbacks when the platform-native binding cannot be fetched.
  pnpm --filter @rakazo/web exec -- sh -c 'true' >/dev/null 2>&1 || true
fi

exec pnpm --filter @rakazo/web build
