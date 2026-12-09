#!/usr/bin/env bash
# scripts/sync_ai_prices.sh
# Synchronize upstream AI model pricing into ai_prices and print a full,
# truthful operational report (counts, provider breakdown, and profile audit).
# Usage:
#   ./scripts/sync_ai_prices.sh          # Auto-detect container vs local dev Docker
#   ./scripts/sync_ai_prices.sh --local  # Force direct `bundle exec rails runner`

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"

MODE="auto"
if [[ "${1:-}" == "--local" ]]; then
  MODE="local"
elif [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  echo "Usage: ./scripts/sync_ai_prices.sh [--local]"
  echo "  Runs Ai::PriceSyncService.sync_with_report! and prints full sync diagnostics."
  exit 0
fi

RUNNER_SCRIPT=$(cat <<'RUBY'
report = Ai::PriceSyncService.sync_with_report!

puts "=================================================================="
puts "AI Model Pricing Sync Report"
puts "=================================================================="
puts format("%-22s %s", "Environment:", Rails.env)
puts format("%-22s %s", "Timestamp (UTC):", Time.current.utc.iso8601)
puts format("%-22s %s", "Registry URL:", report[:registry_url])
puts format("%-22s %s", "HTTP Status:", report[:http_status] || "N/A")
puts format("%-22s %s ms", "Duration:", report[:duration_ms])
puts format("%-22s %s", "Status:", report[:success] ? "SUCCESS" : "FAILED")
puts format("%-22s %s", "Error:", report[:error]) if report[:error].present?
puts "------------------------------------------------------------------"
puts format(
  "Upstream entries: %d | Synced: %d | Created: %d | Updated: %d | Unchanged: %d | Restored: %d | Zero-cost skipped: %d",
  report[:upstream_entries].to_i,
  report[:synced_count].to_i,
  report[:created_count].to_i,
  report[:updated_count].to_i,
  report[:unchanged_count].to_i,
  report[:restored_count].to_i,
  report[:skipped_count].to_i
)

if report[:by_provider].present?
  puts "------------------------------------------------------------------"
  puts "Provider Breakdown:"
  puts format("  %-14s %7s %8s %8s %10s %9s", "PROVIDER", "TOTAL", "CREATED", "UPDATED", "UNCHANGED", "RESTORED")
  report[:by_provider].each do |provider, stats|
    puts format(
      "  %-14s %7d %8d %8d %10d %9d",
      provider,
      stats[:total].to_i,
      stats[:created].to_i,
      stats[:updated].to_i,
      stats[:unchanged].to_i,
      stats[:restored].to_i
    )
  end
end

if report[:active_profiles].present?
  puts "------------------------------------------------------------------"
  puts "Active AI Profiles Pricing Audit:"
  puts format(
    "  %-12s %-10s %-26s %-12s %-12s %-12s %s",
    "PROFILE", "PROVIDER", "MODEL", "INPUT/1M", "CACHED/1M", "OUTPUT/1M", "STATUS"
  )
  report[:active_profiles].each do |profile|
    in_str = profile[:priced] ? format("$%.4f", profile[:input].to_f) : "-"
    ca_str = profile[:priced] ? format("$%.4f", profile[:cached].to_f) : "-"
    out_str = profile[:priced] ? format("$%.4f", profile[:output].to_f) : "-"
    status = profile[:priced] ? "OK" : "MISSING PRICE ($0.00)"
    status += " [DISABLED]" unless profile[:enabled]
    puts format(
      "  %-12s %-10s %-26s %-12s %-12s %-12s %s",
      profile[:key],
      profile[:provider],
      profile[:model],
      in_str,
      ca_str,
      out_str,
      status
    )
  end
end

puts "=================================================================="
exit(1) unless report[:success]
RUBY
)

if [[ "$MODE" == "local" ]] || [[ -f "/.dockerenv" ]] || [[ "${RAILS_ENV:-}" == "production" ]]; then
  echo "Execution mode: direct (bundle exec rails runner)"
  printf '%s\n' "$RUNNER_SCRIPT" | bundle exec rails runner -
elif command -v docker &> /dev/null && [[ -f "$ROOT_DIR/docker-compose.dev.yaml" ]] && docker compose -f "$ROOT_DIR/docker-compose.dev.yaml" ps --status running --services 2>/dev/null | grep -qx "api"; then
  echo "Execution mode: docker compose (service: api)"
  printf '%s\n' "$RUNNER_SCRIPT" | docker compose -f "$ROOT_DIR/docker-compose.dev.yaml" exec -T api bundle exec rails runner -
else
  echo "Execution mode: direct fallback (bundle exec rails runner)"
  printf '%s\n' "$RUNNER_SCRIPT" | bundle exec rails runner -
fi
