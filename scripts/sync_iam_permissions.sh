#!/usr/bin/env bash
# scripts/sync_iam_permissions.sh
# Synchronize IAM permission catalog (resources x actions) and system role
# assignments, printing a full truthful report without altering custom roles.
# Run whenever a new model, table, or IAM resource is added to IamConstants.
# Usage:
#   ./scripts/sync_iam_permissions.sh                         # Auto-detect container vs local dev Docker
#   ./scripts/sync_iam_permissions.sh --local                 # Force direct `bundle exec rails runner`
#   ./scripts/sync_iam_permissions.sh --create-missing-roles  # Also create missing system roles if absent

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"

MODE="auto"
CREATE_MISSING_ROLES="false"

for arg in "$@"; do
  case "$arg" in
    --local)
      MODE="local"
      ;;
    --create-missing-roles)
      CREATE_MISSING_ROLES="true"
      ;;
    -h|--help)
      echo "Usage: ./scripts/sync_iam_permissions.sh [--local] [--create-missing-roles]"
      echo "  Runs Iam::RoleSyncService.sync_with_report! and prints full catalog and role diagnostics."
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

RUNNER_SCRIPT=$(cat <<RUBY
report = Iam::RoleSyncService.sync_with_report!(create_missing_roles: ${CREATE_MISSING_ROLES})

puts "=================================================================="
puts "IAM Permissions & System Roles Sync Report"
puts "=================================================================="
puts format("%-24s %s", "Environment:", Rails.env)
puts format("%-24s %s", "Timestamp (UTC):", Time.current.utc.iso8601)
puts format("%-24s %s ms", "Duration:", report[:duration_ms])
puts format("%-24s %s", "Create Missing Roles:", ${CREATE_MISSING_ROLES})
puts "------------------------------------------------------------------"
puts format(
  "Resources: %d | Actions: %d | Expected Catalog: %d | DB Total: %d | Newly Created: %d",
  report[:resources_count].to_i,
  report[:actions_count].to_i,
  report[:expected_permissions_count].to_i,
  report[:total_permissions_count].to_i,
  report[:created_permissions].size
)

if report[:created_permissions].any?
  puts "New Permissions Created:"
  report[:created_permissions].each { |perm_name| puts "  + #{perm_name}" }
else
  puts "New Permissions Created: none (catalog already up to date)"
end

puts "------------------------------------------------------------------"
puts "System Role Synchronization:"
puts format("  %-18s %-10s %8s %9s %9s", "ROLE", "STATUS", "ADDED", "REMOVED", "TOTAL")
report[:roles].each do |role_name, stats|
  status = if stats[:missing]
    "MISSING"
  elsif stats[:created]
    "CREATED"
  else
    "SYNCED"
  end

  puts format(
    "  %-18s %-10s %8d %9d %9d",
    role_name,
    status,
    stats[:added_count].to_i,
    stats[:removed_count].to_i,
    stats[:total_count].to_i
  )
end

puts "=================================================================="
RUBY
)

if [[ "$MODE" == "local" ]] || [[ -f "/rails/bin/rails" ]] || [[ -f "/.dockerenv" ]] || [[ "${RAILS_ENV:-}" == "production" ]]; then
  echo "Execution mode: direct (bundle exec rails runner)"
  printf '%s\n' "$RUNNER_SCRIPT" | bundle exec rails runner -
elif command -v docker &> /dev/null && [[ -f "$ROOT_DIR/docker-compose.dev.yaml" ]] && docker compose -f "$ROOT_DIR/docker-compose.dev.yaml" ps --status running --services 2>/dev/null | grep -qx "api"; then
  echo "Execution mode: docker compose (service: api)"
  printf '%s\n' "$RUNNER_SCRIPT" | docker compose -f "$ROOT_DIR/docker-compose.dev.yaml" exec -T api bundle exec rails runner -
else
  echo "Execution mode: direct fallback (bundle exec rails runner)"
  printf '%s\n' "$RUNNER_SCRIPT" | bundle exec rails runner -
fi
