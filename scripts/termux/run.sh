#!/data/data/com.termux/files/usr/bin/bash
# Start the Rakazo server stack inside Termux: Postgres, API, worker, web.
#
# Usage:
#   bash scripts/termux/run.sh            # start everything (migrate + serve)
#   bash scripts/termux/run.sh --no-migrate
#   bash scripts/termux/run.sh stop       # stop api/worker/web (keeps Postgres up)
#
# Logs: $REPO_ROOT/.termux-logs/   PIDs: $REPO_ROOT/.termux-logs/*.pid

set -euo pipefail

# pnpm 10 must not try to self-manage the repo-pinned pnpm 12 (no 32-bit build).
export npm_config_manage_package_manager_versions=false

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"
LOG_DIR="$REPO_ROOT/.termux-logs"
mkdir -p "$LOG_DIR"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[ -f .env ] || die "No .env found. Run: bash scripts/termux/install.sh"
set -a; . ./.env; set +a

PGDATA="$PREFIX/var/lib/postgresql"

stop_all() {
  for name in api worker web; do
    if [ -f "$LOG_DIR/$name.pid" ]; then
      pid="$(cat "$LOG_DIR/$name.pid")"
      kill "$pid" 2>/dev/null && log "stopped $name (pid $pid)" || true
      rm -f "$LOG_DIR/$name.pid"
    fi
  done
}

if [ "${1:-}" = "stop" ]; then
  stop_all
  exit 0
fi

# --- Postgres ----------------------------------------------------------------

if ! pg_ctl -D "$PGDATA" status >/dev/null 2>&1; then
  log "Starting Postgres"
  pg_ctl -D "$PGDATA" -l "$LOG_DIR/postgres.log" start
  sleep 2
fi

if ! psql -U "$(whoami)" -d postgres -tAc "SELECT 1 FROM pg_roles WHERE rolname='${POSTGRES_USER:-rakazo}'" | grep -q 1; then
  log "Creating Postgres role ${POSTGRES_USER:-rakazo}"
  psql -U "$(whoami)" -d postgres -c "CREATE ROLE \"${POSTGRES_USER:-rakazo}\" LOGIN PASSWORD '${POSTGRES_PASSWORD}' CREATEDB"
fi
if ! psql -U "$(whoami)" -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname='${POSTGRES_DB:-rakazo}'" | grep -q 1; then
  log "Creating database ${POSTGRES_DB:-rakazo}"
  psql -U "$(whoami)" -d postgres -c "CREATE DATABASE \"${POSTGRES_DB:-rakazo}\" OWNER \"${POSTGRES_USER:-rakazo}\""
fi

# --- Migrations (owner login via DATABASE_MIGRATION_URL; creates rakazo_app) --

if [ "${1:-}" != "--no-migrate" ]; then
  log "Running database migrations"
  pnpm db:migrate
fi

# --- Services ----------------------------------------------------------------

start_svc() {
  name="$1"; shift
  log "Starting $name"
  ( cd "$1" && shift && "$@" >>"$LOG_DIR/$name.log" 2>&1 & echo $! >"$LOG_DIR/$name.pid" )
}

start_svc api "$REPO_ROOT/apps/api" node --enable-source-maps dist/index.js
start_svc worker "$REPO_ROOT/apps/worker" node --enable-source-maps --max-semi-space-size=64 dist/index.js
start_svc web "$REPO_ROOT/apps/web" node_modules/.bin/vite preview --host 0.0.0.0 --port 5173

log "Stack is up."
printf '  Web:  %s\n  API:  %s\n  Logs: %s\n  Stop: bash scripts/termux/run.sh stop\n' \
  "${WEB_ORIGIN:-http://127.0.0.1:5173}" "${API_URL:-http://127.0.0.1:3100}" "$LOG_DIR"
