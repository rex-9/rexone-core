#!/bin/sh
set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"

# Enter the Rails Console
if [ -f "/rails/bin/rails" ] || [ -f "/.dockerenv" ] || [ "${RAILS_ENV:-}" = "production" ]; then
  exec bundle exec rails console "$@"
elif command -v docker >/dev/null 2>&1 && [ -f "$ROOT_DIR/docker-compose.dev.yaml" ] && docker compose -f "$ROOT_DIR/docker-compose.dev.yaml" ps --status running --services 2>/dev/null | grep -qx "api"; then
  exec docker compose -f "$ROOT_DIR/docker-compose.dev.yaml" exec api bundle exec rails console "$@"
else
  exec bundle exec rails console "$@"
fi
