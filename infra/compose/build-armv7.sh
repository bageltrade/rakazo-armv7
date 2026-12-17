#!/usr/bin/env bash
# Build the Rakazo app image for linux/arm/v7 (32-bit ARM).
#
# Upstream publishes linux/amd64 + linux/arm64 only. This script wires the
# missing third platform:
#   1. Builds a local Node 24.24.0 arm32v7 base image from source
#      (infra/compose/Dockerfile.node-armv7) — official node images dropped
#      arm32v7 before Node 24.
#   2. Builds the normal app Dockerfile against that base via build-args.
#
# Requirements: Docker with the buildx plugin (Docker Engine 26+, matching the
# published-images stack), QEMU binfmt registered for arm (docker run
# --privileged tonistiigi/binfmt --install arm), or a native armv7 builder.
#
# Usage:
#   bash infra/compose/build-armv7.sh                     # -> rakazo/app:armv7
#   RAKAZO_IMAGE_TAG=v0.9.0 bash infra/compose/build-armv7.sh
#   bash infra/compose/build-armv7.sh --load               # also load into local docker

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"

NODE_VERSION="$(node -p "require('./package.json').engines ? '24.24.0' : '24.24.0'")"
NODE_BASE="rakazo/node:${NODE_VERSION}-armv7"
NODE_SLIM_BASE="rakazo/node:${NODE_VERSION}-armv7-slim"
IMAGE_TAG="${RAKAZO_IMAGE_TAG:-rakazo/app:armv7}"
PLATFORM="linux/arm/v7"
LOAD_FLAG=()
GIT_SHA="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
[ "${1:-}" = "--load" ] && LOAD_FLAG=(--load)

log() { printf '\n==> %s\n' "$*"; }

log "Building Node ${NODE_VERSION} base for ${PLATFORM} (one-time; slow under qemu)"
docker buildx build --platform "$PLATFORM" \
  --target full -t "$NODE_BASE" "${LOAD_FLAG[@]}" \
  -f infra/compose/Dockerfile.node-armv7 .
docker buildx build --platform "$PLATFORM" \
  --target slim -t "$NODE_SLIM_BASE" "${LOAD_FLAG[@]}" \
  -f infra/compose/Dockerfile.node-armv7 .

log "Building app image ${IMAGE_TAG} for ${PLATFORM}"
docker buildx build --platform "$PLATFORM" \
  --build-arg NODE_IMAGE="$NODE_BASE" \
  --build-arg NODE_SLIM_IMAGE="$NODE_SLIM_BASE" \
  --build-arg GIT_SHA="$GIT_SHA" \
  -t "$IMAGE_TAG" "${LOAD_FLAG[@]}" .

log "Done. Run on an armv7 host with the compose stack:"
printf '  sed -i "s|image: .*rakazo/app.*|image: %s|" infra/compose/docker-compose.images.yml\n' "$IMAGE_TAG"
printf '  (or set RAKAZO_IMAGE_TAG=%s when running install-images.sh --local)\n' "$IMAGE_TAG"
