#!/bin/sh
# scripts/sync_ai_profiles.sh
# Synchronize default AI settings, baseline pricing, and all system AI profiles
# to the active Gemini baseline model (gemini-3.8-flash) with safe token budgets.
# Usage:
#   sh scripts/sync_ai_profiles.sh          # Auto-detect container vs local dev Docker
#   sh scripts/sync_ai_profiles.sh --local  # Force direct `bundle exec rails runner`

set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"

MODE="auto"
if [ "${1:-}" = "--local" ]; then
  MODE="local"
elif [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  echo "Usage: ./scripts/sync_ai_profiles.sh [--local]"
  echo "  Syncs default AI settings, baseline pricing, and all system AI profiles to the configured ai.gemini_model default (gemini-3.8-flash)."
  exit 0
fi

RUNNER_SCRIPT=$(cat <<'RUBY'
SettingService.sync_defaults!

gemini_setting = Setting.find_by(key: SettingConstants::Keys::AI_GEMINI_MODEL)
if gemini_setting && gemini_setting.value != gemini_setting.default_value
  SettingService.reset!(gemini_setting)
end

Ai::PriceSyncService.seed_baseline_prices!

target_model = SettingService.get(SettingConstants::Keys::AI_GEMINI_MODEL)
report = Ai::ProfileService.sync_defaults!(
  provider: AiConstants::Provider::GEMINI,
  model: target_model
)

price_map = Ai::Price.kept.where(provider: report[:provider], model: report[:model]).index_by(&:model)

puts "=================================================================="
puts "AI Profiles Sync Report"
puts "=================================================================="
puts format("%-22s %s", "Environment:", Rails.env)
puts format("%-22s %s", "Timestamp (UTC):", Time.current.utc.iso8601)
puts format("%-22s %s", "ai.gemini_model:", target_model)
puts format("%-22s %s / %s", "Target:", report[:provider], report[:model])
puts "------------------------------------------------------------------"
puts format(
  "Profiles: %d | Created: %d | Updated: %d | Unchanged: %d | Restored: %d",
  report[:profiles].size,
  report[:created_count].to_i,
  report[:updated_count].to_i,
  report[:unchanged_count].to_i,
  report[:restored_count].to_i
)
puts "------------------------------------------------------------------"
puts format(
  "  %-14s %-8s %-20s %6s %7s %10s %10s %10s  %s",
  "KEY", "PROVIDER", "MODEL", "OUT", "CTX", "INPUT/1M", "CACHED/1M", "OUTPUT/1M", "STATUS"
)
report[:profiles].each do |profile|
  price = price_map[profile[:model]]
  in_str = price ? format("$%.4f", price.input_cost_per_million.to_f) : "-"
  ca_str = price ? format("$%.4f", price.cached_cost_per_million.to_f) : "-"
  out_str = price ? format("$%.4f", price.output_cost_per_million.to_f) : "-"
  puts format(
    "  %-14s %-8s %-20s %6d %7d %10s %10s %10s  %s",
    profile[:key],
    profile[:provider],
    profile[:model],
    profile[:max_output_tokens].to_i,
    profile[:context_max_tokens].to_i,
    in_str,
    ca_str,
    out_str,
    profile[:status]
  )
end
puts "=================================================================="
RUBY
)

if [ "$MODE" = "local" ] || [ -f "/rails/bin/rails" ] || [ -f "/.dockerenv" ] || [ "${RAILS_ENV:-}" = "production" ]; then
  echo "Execution mode: direct (bundle exec rails runner)"
  printf '%s\n' "$RUNNER_SCRIPT" | bundle exec rails runner -
elif command -v docker >/dev/null 2>&1 && [ -f "$ROOT_DIR/docker-compose.dev.yaml" ] && docker compose -f "$ROOT_DIR/docker-compose.dev.yaml" ps --status running --services 2>/dev/null | grep -qx "api"; then
  echo "Execution mode: docker compose (service: api)"
  printf '%s\n' "$RUNNER_SCRIPT" | docker compose -f "$ROOT_DIR/docker-compose.dev.yaml" exec -T api bundle exec rails runner -
else
  echo "Execution mode: direct fallback (bundle exec rails runner)"
  printf '%s\n' "$RUNNER_SCRIPT" | bundle exec rails runner -
fi
