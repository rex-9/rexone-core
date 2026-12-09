#!/bin/sh
set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"

# Backfill Rails Pulse APM summaries
if [ -f "/rails/bin/rails" ] || [ -f "/.dockerenv" ] || [ "${RAILS_ENV:-}" = "production" ]; then
  bundle exec rails rails_pulse:backfill_summaries "$@"
elif command -v docker >/dev/null 2>&1 && [ -f "$ROOT_DIR/docker-compose.dev.yaml" ] && docker compose -f "$ROOT_DIR/docker-compose.dev.yaml" ps --status running --services 2>/dev/null | grep -qx "api"; then
  docker compose -f "$ROOT_DIR/docker-compose.dev.yaml" exec api bundle exec rails rails_pulse:backfill_summaries "$@"
else
  bundle exec rails rails_pulse:backfill_summaries "$@"
fi
