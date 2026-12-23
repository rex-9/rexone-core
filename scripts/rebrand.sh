#!/bin/bash
# scripts/rebrand.sh
# Master Rebranding Engine for the RexOne Ecosystem (Core, Web, Mobile)
# Supports both:
#   Mode 1: Display-Name Rebrand (brand.name changes; brand.slug, domain, package/bundle IDs preserved)
#   Mode 2: Full White-Label Spin-off (brand.slug, domain, package/bundle IDs, and infra updated together)
# Usage: ./scripts/rebrand.sh [path/to/brand.config.json]

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CORE_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
WORKSPACE_DIR="$(cd "$CORE_DIR/.." && pwd)"

CONFIG_FILE="${1:-$CORE_DIR/brand.config.json}"
if [[ "$CONFIG_FILE" != /* ]]; then
  if [ -f "$PWD/$CONFIG_FILE" ]; then
    CONFIG_FILE="$PWD/$CONFIG_FILE"
  elif [ -f "$CORE_DIR/$CONFIG_FILE" ]; then
    CONFIG_FILE="$CORE_DIR/$CONFIG_FILE"
  fi
fi

echo "============================================================"
echo "🏛️  REXONE ECOSYSTEM REBRANDING ENGINE"
echo "============================================================"

if [ ! -f "$CONFIG_FILE" ]; then
  echo "❌ Error: Config file not found at: $CONFIG_FILE"
  echo "Usage: ./scripts/rebrand.sh [brand.config.json]"
  exit 1
fi

echo "📖 Reading brand configuration from: $(basename "$CONFIG_FILE")..."

# Helper to read JSON values safely without shell interpolation inside code
read_json() {
  local key_path="$1"
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$CONFIG_FILE" "$key_path" <<'PY' 2>/dev/null
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as fp:
        val = json.load(fp)
    for part in sys.argv[2].split("."):
        val = val[part] if isinstance(val, dict) else None
    if val is not None:
        print(val)
except Exception:
    pass
PY
  elif command -v node >/dev/null 2>&1; then
    node -e '
      const fs = require("fs");
      try {
        let val = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
        for (const p of process.argv[2].split(".")) {
          val = (val && typeof val === "object") ? val[p] : undefined;
        }
        if (val !== undefined && val !== null) console.log(val);
      } catch (_) {}
    ' "$CONFIG_FILE" "$key_path" 2>/dev/null
  elif command -v ruby >/dev/null 2>&1; then
    ruby -rjson -e '
      begin
        c = JSON.parse(File.read(ARGV[0]))
        val = ARGV[1].split(".").inject(c) { |acc, k| acc.is_a?(Hash) ? acc[k] : nil }
        puts val unless val.nil?
      rescue
      end
    ' "$CONFIG_FILE" "$key_path" 2>/dev/null
  fi
}

BRAND_NAME=$(read_json "brand.name")
BRAND_SLUG_RAW=$(read_json "brand.slug")
BRAND_DEEP_LINK_SCHEME=$(read_json "brand.deepLinkScheme")
BRAND_SHORT_NAME=$(read_json "brand.shortName")
[ -z "$BRAND_SHORT_NAME" ] && BRAND_SHORT_NAME="$BRAND_NAME"
BRAND_DESC=$(read_json "brand.description")
BRAND_LOGO=$(read_json "brand.logoPath")
BRAND_COMPANY=$(read_json "brand.company")
[ -z "$BRAND_COMPANY" ] && BRAND_COMPANY="$BRAND_NAME"
BRAND_DOMAIN=$(read_json "brand.domain")
BRAND_SUPPORT_EMAIL=$(read_json "brand.supportEmail")
[ -z "$BRAND_SUPPORT_EMAIL" ] && BRAND_SUPPORT_EMAIL=$(read_json "core.mailerSender")

MOBILE_APP_NAME=$(read_json "mobile.appName")
[ -z "$MOBILE_APP_NAME" ] && MOBILE_APP_NAME="$BRAND_NAME"
MOBILE_PACKAGE=$(read_json "mobile.packageName")
[ -z "$MOBILE_PACKAGE" ] && MOBILE_PACKAGE=$(read_json "mobile.bundleId")

WEB_APP_NAME=$(read_json "web.appName")
[ -z "$WEB_APP_NAME" ] && WEB_APP_NAME="$BRAND_NAME"
WEB_TITLE=$(read_json "web.title")
[ -z "$WEB_TITLE" ] && WEB_TITLE="$BRAND_NAME"
WEB_SHORT_NAME=$(read_json "web.shortName")
[ -z "$WEB_SHORT_NAME" ] && WEB_SHORT_NAME="$BRAND_SHORT_NAME"

CORE_APP_NAME=$(read_json "core.appName")
[ -z "$CORE_APP_NAME" ] && CORE_APP_NAME="$BRAND_NAME"

if [ -z "$BRAND_NAME" ]; then
  echo "❌ Error: 'brand.name' is required in $CONFIG_FILE"
  exit 1
fi

SLUG_SOURCE="${BRAND_SLUG_RAW:-$BRAND_NAME}"

# Derive standardized technical naming forms strictly from SLUG_SOURCE per docs/NAMING_CONVENTIONS.md
BRAND_SLUG_KEBAB=$(echo "$SLUG_SOURCE" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g' | sed -E 's/^-+|-+$//g')
BRAND_SLUG_SNAKE=$(echo "$SLUG_SOURCE" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/_/g' | sed -E 's/^_+|_+$//g')
BRAND_SLUG_FLAT=$(echo "$SLUG_SOURCE" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+//g')
BRAND_SLUG_PASCAL=$(python3 - "$SLUG_SOURCE" <<'PY'
import re, sys
parts = [p for p in re.split(r"[^A-Za-z0-9]+", sys.argv[1].strip()) if p]
print("".join(p[0].upper() + p[1:] for p in parts))
PY
)
COMPANY_SLUG_FLAT=$(echo "$BRAND_COMPANY" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+//g')
[ -z "$COMPANY_SLUG_FLAT" ] && COMPANY_SLUG_FLAT="$BRAND_SLUG_FLAT"

if [ -z "$BRAND_DEEP_LINK_SCHEME" ]; then
  BRAND_DEEP_LINK_SCHEME="$BRAND_SLUG_FLAT"
fi
if [ -z "$BRAND_DOMAIN" ]; then
  BRAND_DOMAIN="${BRAND_SLUG_FLAT}.com"
fi

RESOLVED_FROM_EMAIL="${BRAND_SUPPORT_EMAIL:-support@${BRAND_DOMAIN}}"
RESOLVED_SMTP_DOMAIN="${BRAND_DOMAIN}"

# Split display name into primary/secondary tokens for two-tone HTML/JSX wordmarks
split_brand_parts() {
  python3 - "$1" "$2" <<'PY'
import re, sys
name = sys.argv[1].strip()
mode = sys.argv[2]
words = name.split()
if len(words) >= 2:
    first, second = words[0], " ".join(words[1:])
else:
    camel = re.findall(r"[A-Z]+(?=[A-Z][a-z]|\b)|[A-Z]?[a-z0-9]+", name)
    if len(camel) >= 2:
        first, second = camel[0], "".join(camel[1:])
    else:
        first, second = name, ""
if mode == "upper":
    print(f"{first.upper()}\t{second.upper()}")
else:
    print(f"{first}\t{second}")
PY
}

IFS=$'\t' read -r BRAND_TITLE_PRIMARY BRAND_TITLE_SECONDARY < <(split_brand_parts "$BRAND_NAME" "title")
IFS=$'\t' read -r BRAND_UPPER_PRIMARY BRAND_UPPER_SECONDARY < <(split_brand_parts "$BRAND_NAME" "upper")

# Locate sibling Web and Mobile repositories dynamically
CURRENT_REPO_PREFIX="$(basename "$CORE_DIR" | sed -E 's/[-_]core$//')"

WEB_DIR=""
for candidate in \
  "$WORKSPACE_DIR/${BRAND_SLUG_KEBAB}-web" \
  "$WORKSPACE_DIR/${BRAND_SLUG_SNAKE}_web" \
  "$WORKSPACE_DIR/${CURRENT_REPO_PREFIX}-web" \
  "$WORKSPACE_DIR/${CURRENT_REPO_PREFIX}_web" \
  "$WORKSPACE_DIR/web"; do
  if [ -d "$candidate" ]; then
    WEB_DIR="$candidate"
    break
  fi
done

MOBILE_DIR=""
for candidate in \
  "$WORKSPACE_DIR/${BRAND_SLUG_KEBAB}-mobile" \
  "$WORKSPACE_DIR/${BRAND_SLUG_SNAKE}_mobile" \
  "$WORKSPACE_DIR/${CURRENT_REPO_PREFIX}-mobile" \
  "$WORKSPACE_DIR/${CURRENT_REPO_PREFIX}_mobile" \
  "$WORKSPACE_DIR/mobile"; do
  if [ -d "$candidate" ]; then
    MOBILE_DIR="$candidate"
    break
  fi
done

# Detect current state BEFORE editing to determine Mode 1 (display-only) vs Mode 2 (full spin-off)
CURRENT_APP_NAME=""
CURRENT_CORE_SLUG=""
CURRENT_DOMAIN=""
CURRENT_SCHEME=""
if [ -f "$CORE_DIR/config/app_config.rb" ]; then
  CURRENT_APP_NAME=$(sed -nE 's/.*env_or\.call\("APP_NAME",[[:space:]]*"([^"]+)"\).*/\1/p' "$CORE_DIR/config/app_config.rb" | head -n 1 || true)
  CURRENT_CORE_SLUG=$(sed -nE 's/.*env_or\.call\("APP_SLUG",[[:space:]]*"([^"]+)"\).*/\1/p' "$CORE_DIR/config/app_config.rb" | head -n 1 || true)
  if [ -z "$CURRENT_CORE_SLUG" ]; then
    CURRENT_CORE_SLUG=$(sed -nE 's/.*env_or\.call\("S3_BUCKET",[[:space:]]*"([^"]+)"\).*/\1/p' "$CORE_DIR/config/app_config.rb" | head -n 1 || true)
  fi
  CURRENT_DOMAIN=$(sed -nE 's/.*env_or\.call\("SMTP_DOMAIN",[[:space:]]*"([^"]+)"\).*/\1/p' "$CORE_DIR/config/app_config.rb" | head -n 1 || true)
  CURRENT_SCHEME=$(sed -nE 's/.*env_or\.call\("APP_DEEP_LINK_SCHEME",[[:space:]]*"([^"]+)"\).*/\1/p' "$CORE_DIR/config/app_config.rb" | head -n 1 || true)
fi

CURRENT_MOBILE_PACKAGE=""
if [ -n "$MOBILE_DIR" ]; then
  if [ -f "$MOBILE_DIR/android/app/build.gradle.kts" ]; then
    CURRENT_MOBILE_PACKAGE=$(sed -nE 's/^[[:space:]]*applicationId[[:space:]]*=.*else[[:space:]]*"([^"]+)".*/\1/p' "$MOBILE_DIR/android/app/build.gradle.kts" | head -n 1 || true)
    if [ -z "$CURRENT_MOBILE_PACKAGE" ]; then
      CURRENT_MOBILE_PACKAGE=$(sed -nE 's/^[[:space:]]*applicationId[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' "$MOBILE_DIR/android/app/build.gradle.kts" | head -n 1 || true)
    fi
    if [ -z "$CURRENT_MOBILE_PACKAGE" ]; then
      CURRENT_MOBILE_PACKAGE=$(sed -nE 's/^[[:space:]]*namespace[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' "$MOBILE_DIR/android/app/build.gradle.kts" | head -n 1 || true)
    fi
  fi
  if [ -z "$CURRENT_MOBILE_PACKAGE" ] && [ -f "$MOBILE_DIR/ios/Runner.xcodeproj/project.pbxproj" ]; then
    CURRENT_MOBILE_PACKAGE=$(sed -nE 's/^[[:space:]]*PRODUCT_BUNDLE_IDENTIFIER[[:space:]]*=[[:space:]]*"?([A-Za-z0-9._-]+)"?;.*/\1/p' "$MOBILE_DIR/ios/Runner.xcodeproj/project.pbxproj" | grep -vE '(RunnerTests|\.uat$)' | head -n 1 || true)
  fi
fi

if [ -z "$MOBILE_PACKAGE" ]; then
  if [ -n "$CURRENT_MOBILE_PACKAGE" ]; then
    EXISTING_PACKAGE_PREFIX="${CURRENT_MOBILE_PACKAGE%.*}"
    if [ -n "$EXISTING_PACKAGE_PREFIX" ] && [ "$EXISTING_PACKAGE_PREFIX" != "$CURRENT_MOBILE_PACKAGE" ]; then
      MOBILE_PACKAGE="${EXISTING_PACKAGE_PREFIX}.${BRAND_SLUG_FLAT}"
    else
      MOBILE_PACKAGE="com.${COMPANY_SLUG_FLAT}.${BRAND_SLUG_FLAT}"
    fi
  else
    MOBILE_PACKAGE="com.${COMPANY_SLUG_FLAT}.${BRAND_SLUG_FLAT}"
  fi
fi

REBRAND_MODE="full"
if [ -n "$CURRENT_CORE_SLUG" ] \
  && [ "$BRAND_SLUG_KEBAB" = "$CURRENT_CORE_SLUG" ] \
  && { [ -z "$CURRENT_DOMAIN" ] || [ "$BRAND_DOMAIN" = "$CURRENT_DOMAIN" ]; } \
  && { [ -z "$CURRENT_SCHEME" ] || [ "$BRAND_DEEP_LINK_SCHEME" = "$CURRENT_SCHEME" ]; } \
  && { [ -z "$CURRENT_MOBILE_PACKAGE" ] || [ "$MOBILE_PACKAGE" = "$CURRENT_MOBILE_PACKAGE" ]; }; then
  REBRAND_MODE="display-only"
fi

RESOLVED_LOGO_PATH=""
if [ -n "$BRAND_LOGO" ]; then
  for candidate in \
    "$CORE_DIR/$BRAND_LOGO" \
    "$BRAND_LOGO" \
    "$WORKSPACE_DIR/$BRAND_LOGO" \
    "$WORKSPACE_DIR/${BRAND_SLUG_KEBAB}/$BRAND_LOGO" \
    "$WORKSPACE_DIR/${BRAND_SLUG_KEBAB}/$(basename "$BRAND_LOGO")" \
    "$WORKSPACE_DIR/${BRAND_SLUG_KEBAB}/logo.png" \
    "$WORKSPACE_DIR/${BRAND_SLUG_SNAKE}/$BRAND_LOGO" \
    "$WORKSPACE_DIR/${BRAND_SLUG_SNAKE}/logo.png" \
    "$CORE_DIR/brand/logo.png"; do
    if [ -f "$candidate" ]; then
      RESOLVED_LOGO_PATH="$(cd "$(dirname "$candidate")" && pwd)/$(basename "$candidate")"
      break
    fi
  done
fi

echo "🎯 Target Brand Configuration:"
echo "   - Rebrand Mode:          $REBRAND_MODE"
echo "   - Display Name:          $BRAND_NAME (previous: ${CURRENT_APP_NAME:-unknown})"
echo "   - Canonical Domain:      $BRAND_DOMAIN"
echo "   - Support Email:         $RESOLVED_FROM_EMAIL"
echo "   - Kebab Slug (Docker):   $BRAND_SLUG_KEBAB"
echo "   - Snake Slug (Database): $BRAND_SLUG_SNAKE"
echo "   - Flat Slug (Package):   $BRAND_SLUG_FLAT"
echo "   - Deep-Link Scheme:      $BRAND_DEEP_LINK_SCHEME"
echo "   - Core Backend Name:     $CORE_APP_NAME"
echo "   - Web App Title:         $WEB_APP_NAME ($WEB_TITLE)"
echo "   - Mobile App Package:    $MOBILE_APP_NAME ($MOBILE_PACKAGE)"
if [ -n "$RESOLVED_LOGO_PATH" ]; then
  echo "   - Brand Logo:            $RESOLVED_LOGO_PATH"
elif [ -n "$BRAND_LOGO" ]; then
  echo "   - Brand Logo:            ⚠️ Not found at $BRAND_LOGO"
fi
echo "------------------------------------------------------------"

# Escape &, /, and | for safe sed replacement strings
BRAND_NAME_SED=$(printf '%s' "$BRAND_NAME" | sed 's/[&/|]/\\&/g')
WEB_APP_NAME_SED=$(printf '%s' "$WEB_APP_NAME" | sed 's/[&/|]/\\&/g')

# Cross-platform sed -i helper (macOS BSD sed vs Linux GNU sed)
sedi() {
  if [[ "$OSTYPE" == "darwin"* ]]; then
    sed -i '' "$@"
  else
    sed -i "$@"
  fi
}

# ------------------------------------------------------------
# 1. Rebrand Core Backend & Infrastructure
# ------------------------------------------------------------
echo "⚙️  Rebranding Core Backend ($REBRAND_MODE mode)..."

# Law 5 Isolation: Committed *.example files (.env.example, database.example.yml, etc.)
# and gitignored local .env* files are NEVER touched by automation.

if [ "$REBRAND_MODE" = "full" ]; then
  # Update Core docker-compose.yaml (Production / Coolify)
  if [ -f "$CORE_DIR/docker-compose.yaml" ]; then
    sedi -E "s|image: [a-z0-9_-]+-core:local|image: ${BRAND_SLUG_KEBAB}-core:local|g" "$CORE_DIR/docker-compose.yaml"
    sedi -E "s|container_name: \\\$\{DB_CONTAINER_NAME:-[^}]*\}|container_name: \${DB_CONTAINER_NAME:-prod-${BRAND_SLUG_KEBAB}-db}|g" "$CORE_DIR/docker-compose.yaml"
    sedi -E "s|container_name: \\\$\{GARAGE_CONTAINER_NAME:-[^}]*\}|container_name: \${GARAGE_CONTAINER_NAME:-${BRAND_SLUG_KEBAB}-garage}|g" "$CORE_DIR/docker-compose.yaml"
    sedi -E "s|S3_BUCKET: \\\$\{S3_BUCKET:-[^}]*\}|S3_BUCKET: \${S3_BUCKET:-${BRAND_SLUG_KEBAB}}|g" "$CORE_DIR/docker-compose.yaml"
    sedi -E "s|POSTGRES_DB: \\\$\{PG_DATABASE:-[^}]*\}|POSTGRES_DB: \${PG_DATABASE:-${BRAND_SLUG_SNAKE}_production}|g" "$CORE_DIR/docker-compose.yaml"
    sedi -E "s|name: \\\$\{DOCKER_NETWORK:-[^}]*\}|name: \${DOCKER_NETWORK:-prod-${BRAND_SLUG_KEBAB}-net}|g" "$CORE_DIR/docker-compose.yaml"
    sedi -E "s|name: \\\$\{POSTGRES_VOLUME:-[^}]*\}|name: \${POSTGRES_VOLUME:-prod-${BRAND_SLUG_KEBAB}-postgres-data}|g" "$CORE_DIR/docker-compose.yaml"
    sedi -E "s|name: \\\$\{GARAGE_META_VOLUME:-[^}]*\}|name: \${GARAGE_META_VOLUME:-${BRAND_SLUG_KEBAB}-garage-meta}|g" "$CORE_DIR/docker-compose.yaml"
    sedi -E "s|name: \\\$\{GARAGE_DATA_VOLUME:-[^}]*\}|name: \${GARAGE_DATA_VOLUME:-${BRAND_SLUG_KEBAB}-garage-data}|g" "$CORE_DIR/docker-compose.yaml"
    echo "  ✅ Core: Synchronized docker-compose.yaml with prod-${BRAND_SLUG_KEBAB} containers"
  fi

  # Update Core docker-compose.dev.yaml (Development)
  if [ -f "$CORE_DIR/docker-compose.dev.yaml" ]; then
    sedi -E "s|container_name: \\\$\{GARAGE_CONTAINER_NAME:-[^}]*\}|container_name: \${GARAGE_CONTAINER_NAME:-dev-${BRAND_SLUG_KEBAB}-core-garage}|g" "$CORE_DIR/docker-compose.dev.yaml"
    sedi -E "s|container_name: \\\$\{DB_CONTAINER_NAME:-[^}]*\}|container_name: \${DB_CONTAINER_NAME:-dev-${BRAND_SLUG_KEBAB}-core-db}|g" "$CORE_DIR/docker-compose.dev.yaml"
    sedi -E "s|container_name: \\\$\{RAILS_CONTAINER_NAME:-[^}]*\}|container_name: \${RAILS_CONTAINER_NAME:-dev-${BRAND_SLUG_KEBAB}-core-api}|g" "$CORE_DIR/docker-compose.dev.yaml"
    sedi -E "s|container_name: \\\$\{WAKA_CONTAINER_NAME:-[^}]*\}|container_name: \${WAKA_CONTAINER_NAME:-dev-${BRAND_SLUG_KEBAB}-core-waka}|g" "$CORE_DIR/docker-compose.dev.yaml"
    sedi -E "s|container_name: \\\$\{MEDIA_CONTAINER_NAME:-[^}]*\}|container_name: \${MEDIA_CONTAINER_NAME:-dev-${BRAND_SLUG_KEBAB}-core-media}|g" "$CORE_DIR/docker-compose.dev.yaml"
    echo "  ✅ Core: Synchronized docker-compose.dev.yaml"
  fi

  # Update Core maintenance scripts with container/DB fallbacks
  if [ -f "$CORE_DIR/scripts/backup_db.sh" ]; then
    sedi -E "s/dev-[a-z0-9_-]+-core-db/dev-${BRAND_SLUG_KEBAB}-core-db/g" "$CORE_DIR/scripts/backup_db.sh"
    sedi -E "s/[a-z0-9_-]+_core_production/${BRAND_SLUG_SNAKE}_core_production/g" "$CORE_DIR/scripts/backup_db.sh"
    sedi -E "s/[a-z0-9_-]+_core_development/${BRAND_SLUG_SNAKE}_core_development/g" "$CORE_DIR/scripts/backup_db.sh"
    echo "  ✅ Core: Synchronized scripts/backup_db.sh"
  fi
  if [ -f "$CORE_DIR/scripts/backup_garage.sh" ]; then
    sedi -E "s/dev-[a-z0-9_-]+-core-garage/dev-${BRAND_SLUG_KEBAB}-core-garage/g" "$CORE_DIR/scripts/backup_garage.sh"
    echo "  ✅ Core: Synchronized scripts/backup_garage.sh"
  fi
  if [ -f "$CORE_DIR/scripts/dev_garage.sh" ]; then
    sedi -E "s/dev-[a-z0-9_-]+-core-garage/dev-${BRAND_SLUG_KEBAB}-core-garage/g" "$CORE_DIR/scripts/dev_garage.sh"
    sedi -E "s/KEY_NAME=\"[^\"]*\"/KEY_NAME=\"${BRAND_SLUG_KEBAB}-key\"/g" "$CORE_DIR/scripts/dev_garage.sh"
    sedi -E "s/BUCKET_NAME=\"\\\$\{S3_BUCKET:-[^}]*\}\"/BUCKET_NAME=\"\${S3_BUCKET:-${BRAND_SLUG_KEBAB}}\"/g" "$CORE_DIR/scripts/dev_garage.sh"
    echo "  ✅ Core: Synchronized scripts/dev_garage.sh"
  fi
  if [ -f "$CORE_DIR/scripts/prod_garage_init.sh" ]; then
    sedi -E "s/GARAGE_CONTAINER_NAME:-[a-z0-9_-]*-garage/GARAGE_CONTAINER_NAME:-${BRAND_SLUG_KEBAB}-garage/g" "$CORE_DIR/scripts/prod_garage_init.sh"
    sedi -E "s/S3_BUCKET:-[a-z0-9_-]+/S3_BUCKET:-${BRAND_SLUG_KEBAB}/g" "$CORE_DIR/scripts/prod_garage_init.sh"
    sedi -E "s/GARAGE_KEY_NAME:-[a-z0-9_-]*-key/GARAGE_KEY_NAME:-${BRAND_SLUG_KEBAB}-key/g" "$CORE_DIR/scripts/prod_garage_init.sh"
    echo "  ✅ Core: Synchronized scripts/prod_garage_init.sh"
  fi

  # Update Core Ruby module name strictly using valid PascalCase slug, preserving casing when slug matches
  if [ -f "$CORE_DIR/config/application.rb" ]; then
    TARGET_FILE="$CORE_DIR/config/application.rb" \
    SLUG_FLAT="$BRAND_SLUG_FLAT" \
    SLUG_PASCAL="$BRAND_SLUG_PASCAL" \
    python3 - <<'PY'
import os, re

path = os.environ["TARGET_FILE"]
slug_flat = os.environ["SLUG_FLAT"]
slug_pascal = os.environ["SLUG_PASCAL"]

with open(path, "r", encoding="utf-8") as fp:
    content = fp.read()

m = re.search(r"module ([A-Za-z0-9]+)Core\b", content)
if m:
    current_prefix = m.group(1)
    if current_prefix.lower() == slug_flat:
        print(f"  ✅ Core: Preserved config/application.rb (module {current_prefix}Core)")
    else:
        updated = re.sub(r"module [A-Za-z0-9]+Core\b", f"module {slug_pascal}Core", content, count=1)
        with open(path, "w", encoding="utf-8") as fp:
            fp.write(updated)
        print(f"  ✅ Core: Synchronized config/application.rb (module {slug_pascal}Core)")
PY
  fi

  # Update Core database.yml (database.example.yml is a committed stub and remains untouched)
  if [ -f "$CORE_DIR/config/database.yml" ]; then
    sedi -E "s/[a-z0-9_]+_core_development/${BRAND_SLUG_SNAKE}_core_development/g" "$CORE_DIR/config/database.yml"
    sedi -E "s/[a-z0-9_]+_core_test/${BRAND_SLUG_SNAKE}_core_test/g" "$CORE_DIR/config/database.yml"
    sedi -E "s/[a-z0-9_]+_core_production/${BRAND_SLUG_SNAKE}_core_production/g" "$CORE_DIR/config/database.yml"
    sedi -E "s/username: [a-z0-9_]+_core/username: ${BRAND_SLUG_SNAKE}_core/g" "$CORE_DIR/config/database.yml"
    echo "  ✅ Core: Synchronized config/database.yml"
  fi

  # Update Core garage.toml tokens & security boot guard placeholder
  if [ -f "$CORE_DIR/config/garage.toml" ]; then
    sedi -E "s/admin_token = \"[^\"]*\"/admin_token = \"${BRAND_SLUG_SNAKE}_garage_admin_token_secret_key_12345\"/g" "$CORE_DIR/config/garage.toml"
    sedi -E "s/metrics_token = \"[^\"]*\"/metrics_token = \"${BRAND_SLUG_SNAKE}_garage_metrics_token_secret_key_12345\"/g" "$CORE_DIR/config/garage.toml"
    echo "  ✅ Core: Synchronized config/garage.toml"
  fi
  if [ -f "$CORE_DIR/config/initializers/security_boot_guard.rb" ]; then
    sedi -E "s/\"[a-z0-9_]+_garage_admin_token_secret_key_12345\"/\"${BRAND_SLUG_SNAKE}_garage_admin_token_secret_key_12345\"/g" "$CORE_DIR/config/initializers/security_boot_guard.rb"
    echo "  ✅ Core: Synchronized config/initializers/security_boot_guard.rb"
  fi

  # Update Core sender email default in setting_constants.rb (source of truth for Devise & mailers)
  if [ -f "$CORE_DIR/app/constants/setting_constants.rb" ]; then
    TARGET_FILE="$CORE_DIR/app/constants/setting_constants.rb" FROM_EMAIL="$RESOLVED_FROM_EMAIL" python3 - <<'PY'
import os, re

path = os.environ["TARGET_FILE"]
email = os.environ["FROM_EMAIL"]
with open(path, "r", encoding="utf-8") as fp:
    content = fp.read()

updated = re.sub(
    r'(key:\s*Keys::EMAIL_FROM_ADDRESS,.*?default_value:\s*")[^"]*(")',
    lambda m: f"{m.group(1)}{email}{m.group(2)}",
    content,
    count=1,
    flags=re.S,
)
if updated != content:
    with open(path, "w", encoding="utf-8") as fp:
        fp.write(updated)
PY
    echo "  ✅ Core: Synchronized setting_constants.rb EMAIL_FROM_ADDRESS (${RESOLVED_FROM_EMAIL})"
  fi

  # Update Core Devise mailer sender only if an active uncommented config.mailer_sender line exists
  if [ -f "$CORE_DIR/config/initializers/devise.rb" ] && grep -qE '^[[:space:]]*config\.mailer_sender =' "$CORE_DIR/config/initializers/devise.rb"; then
    sedi -E "s/^([[:space:]]*)config\.mailer_sender = .*/\1config.mailer_sender = AppConfig::FROM_EMAIL/g" "$CORE_DIR/config/initializers/devise.rb"
    echo "  ✅ Core: Synchronized config/initializers/devise.rb"
  fi

  # Update Core speech user agent & session system
  if [ -f "$CORE_DIR/app/constants/speech_constants.rb" ]; then
    sedi -E "s/AZURE_USER_AGENT = \"[^\"]*\"/AZURE_USER_AGENT = \"${BRAND_SLUG_KEBAB}-core\"/g" "$CORE_DIR/app/constants/speech_constants.rb"
    echo "  ✅ Core: Synchronized speech_constants.rb"
  fi
  if [ -f "$CORE_DIR/app/services/speech_service/session.rb" ]; then
    sedi -E "s/name: \"[a-z0-9_-]+-core\"/name: \"${BRAND_SLUG_KEBAB}-core\"/g" "$CORE_DIR/app/services/speech_service/session.rb"
    echo "  ✅ Core: Synchronized speech_service/session.rb"
  fi
else
  echo "  ✅ Core: Preserved Docker, DB, Garage, Ruby module, mailer domain, and speech slugs (display-only mode)"
fi

# Update Core config/app_config.rb (display name always; technical fallbacks only in full mode)
if [ -f "$CORE_DIR/config/app_config.rb" ]; then
  TARGET_FILE="$CORE_DIR/config/app_config.rb" \
  MODE="$REBRAND_MODE" \
  BRAND_NAME_VAL="$BRAND_NAME" \
  SLUG_KEBAB="$BRAND_SLUG_KEBAB" \
  SLUG_SNAKE="$BRAND_SLUG_SNAKE" \
  SCHEME_VAL="$BRAND_DEEP_LINK_SCHEME" \
  SMTP_DOMAIN_VAL="$RESOLVED_SMTP_DOMAIN" \
  FROM_EMAIL_VAL="$RESOLVED_FROM_EMAIL" \
  python3 - <<'PY'
import os, re

path = os.environ["TARGET_FILE"]
mode = os.environ["MODE"]
brand_name = os.environ["BRAND_NAME_VAL"]
slug_kebab = os.environ["SLUG_KEBAB"]
slug_snake = os.environ["SLUG_SNAKE"]
scheme = os.environ["SCHEME_VAL"]
smtp_domain = os.environ["SMTP_DOMAIN_VAL"]
from_email = os.environ["FROM_EMAIL_VAL"]

with open(path, "r", encoding="utf-8") as fp:
    content = fp.read()

updated = re.sub(
    r"(# 🏛️ ).*?( Core Centralized Application Configuration)",
    lambda m: f"{m.group(1)}{brand_name}{m.group(2)}",
    content,
)
updated = re.sub(
    r'(env_or\.call\("APP_NAME",\s*")[^"]*("\))',
    lambda m: f"{m.group(1)}{brand_name}{m.group(2)}",
    updated,
)

if mode == "full":
    tech_replacements = [
        (r'(env_or\.call\("RAILS_JWT_SECRET_KEY",\s*")[^"]*("\))', slug_snake),
        (r'(env_or\.call\("SMTP_DOMAIN",\s*")[^"]*("\))', smtp_domain),
        (r'(env_or\.call\("FROM_EMAIL",\s*")[^"]*("\))', from_email),
        (r'(env_or\.call\("S3_BUCKET",\s*")[^"]*("\))', slug_kebab),
        (r'(env_or\.call\("APP_SLUG",\s*")[^"]*("\))', slug_kebab),
        (r'(env_or\.call\("APP_DEEP_LINK_SCHEME",\s*")[^"]*("\))', scheme),
    ]
    for pat, val in tech_replacements:
        updated = re.sub(pat, lambda m, v=val: f"{m.group(1)}{v}{m.group(2)}", updated)
    updated = re.sub(r"/[a-z0-9_]+_core_test", f"/{slug_snake}_core_test", updated)

if updated != content:
    with open(path, "w", encoding="utf-8") as fp:
        fp.write(updated)
PY
  echo "  ✅ Core: Synchronized config/app_config.rb"
fi

# Update Core DesignConstants::Brand (centralized brand design tokens)
if [ -f "$CORE_DIR/app/constants/design_constants.rb" ]; then
  TARGET_FILE="$CORE_DIR/app/constants/design_constants.rb" \
  BRAND_NAME_VAL="$BRAND_NAME" \
  BADGE_PRIMARY="$BRAND_UPPER_PRIMARY" \
  BADGE_SECONDARY="$BRAND_UPPER_SECONDARY" \
  COPYRIGHT_OWNER_VAL="$BRAND_COMPANY" \
  python3 - <<'PY'
import os, re

path = os.environ["TARGET_FILE"]
brand_name = os.environ["BRAND_NAME_VAL"]
badge_primary = os.environ["BADGE_PRIMARY"]
badge_secondary = os.environ["BADGE_SECONDARY"]
copyright_owner = os.environ["COPYRIGHT_OWNER_VAL"]

with open(path, "r", encoding="utf-8") as fp:
    content = fp.read()

updated = content
for key, val in [
    ("NAME", brand_name),
    ("ADMIN_TITLE", f"{brand_name} Admin"),
    ("EMAIL_BADGE_PRIMARY", badge_primary),
    ("EMAIL_BADGE_SECONDARY", badge_secondary),
    ("COPYRIGHT_OWNER", copyright_owner),
]:
    updated = re.sub(
        rf'^([ \t]*{key}[ \t]*=[ \t]*")[^"]*(")',
        lambda m, v=val: f"{m.group(1)}{v}{m.group(2)}",
        updated,
        flags=re.M,
    )

if updated != content:
    with open(path, "w", encoding="utf-8") as fp:
        fp.write(updated)
PY
  echo "  ✅ Core: Synchronized app/constants/design_constants.rb"
fi

# Update Core admin views (literal navigation brand mark & admin title)
if [ -f "$CORE_DIR/app/views/administrate/application/_navigation.html.erb" ]; then
  TARGET_FILE="$CORE_DIR/app/views/administrate/application/_navigation.html.erb" \
  TITLE_PRIMARY="$BRAND_TITLE_PRIMARY" \
  TITLE_SECONDARY="$BRAND_TITLE_SECONDARY" \
  python3 - <<'PY'
import os, re

path = os.environ["TARGET_FILE"]
p1 = os.environ["TITLE_PRIMARY"]
p2 = os.environ["TITLE_SECONDARY"]
mark = f"{p1}<span>{p2}</span>" if p2 else p1

with open(path, "r", encoding="utf-8") as fp:
    content = fp.read()

updated = re.sub(
    r'(<div class="navigation__brand">).*?(</div>)',
    lambda m: f"{m.group(1)}{mark}{m.group(2)}",
    content,
)
if updated != content:
    with open(path, "w", encoding="utf-8") as fp:
        fp.write(updated)
PY
  echo "  ✅ Core: Synchronized administrate navigation brand mark"
fi

if [ -f "$CORE_DIR/app/views/layouts/admin.html.erb" ]; then
  TARGET_FILE="$CORE_DIR/app/views/layouts/admin.html.erb" BRAND_NAME_VAL="$BRAND_NAME" python3 - <<'PY'
import os, re

path = os.environ["TARGET_FILE"]
brand_name = os.environ["BRAND_NAME_VAL"]
with open(path, "r", encoding="utf-8") as fp:
    content = fp.read()

# Preserve ERB interpolation (e.g. <%= DesignConstants::Brand::ADMIN_TITLE %>)
updated = re.sub(
    r"<title>(?!<%=)[^<]+ Admin</title>",
    f"<title>{brand_name} Admin</title>",
    content,
)
if updated != content:
    with open(path, "w", encoding="utf-8") as fp:
        fp.write(updated)
PY
fi

# Update Core notification defaults and locales
if [ -f "$CORE_DIR/app/constants/notification_constants.rb" ]; then
  sedi -E "s/Welcome to [^\"',!]+/Welcome to ${BRAND_NAME_SED}/g" "$CORE_DIR/app/constants/notification_constants.rb"
  sedi -E "s/joining [^\"'!]+!/joining ${BRAND_NAME_SED}!/g" "$CORE_DIR/app/constants/notification_constants.rb"
  echo "  ✅ Core: Synchronized notification_constants.rb"
fi
for locale_file in "$CORE_DIR/config/locales/notification.en.yml" "$CORE_DIR/config/locales/notification.my.yml"; do
  if [ -f "$locale_file" ]; then
    TARGET_FILE="$locale_file" NEW_BRAND="$BRAND_NAME" OLD_BRAND="$CURRENT_APP_NAME" python3 - <<'PY'
import os, re

path = os.environ["TARGET_FILE"]
new_brand = os.environ["NEW_BRAND"]
old_brand = os.environ.get("OLD_BRAND", "").strip()

with open(path, "r", encoding="utf-8") as fp:
    content = fp.read()

updated = content
updated = re.sub(r'(")[^"]+( will be temporarily unavailable)', lambda m: f"{m.group(1)}{new_brand}{m.group(2)}", updated)
updated = re.sub(r'(A new )[^"]+( feature)', lambda m: f"{m.group(1)}{new_brand}{m.group(2)}", updated)
updated = re.sub(r'(စနစ် ပြင်ဆင်နေစဉ် )[^"]+( ကို)', lambda m: f"{m.group(1)}{new_brand}{m.group(2)}", updated)
updated = re.sub(r'(")[^"]+( လုပ်ဆောင်ချက်အသစ်)', lambda m: f"{m.group(1)}{new_brand}{m.group(2)}", updated)

if old_brand and old_brand != new_brand:
    word_pat = re.compile(rf"(?<![A-Za-z0-9_./@-]){re.escape(old_brand)}(?![A-Za-z0-9_.-])")
    updated = re.sub(
        r'"(?:\\.|[^"\\])*"',
        lambda m: m.group(0) if ("http://" in m.group(0) or "https://" in m.group(0)) else word_pat.sub(lambda _: new_brand, m.group(0)),
        updated,
    )

if updated != content:
    with open(path, "w", encoding="utf-8") as fp:
        fp.write(updated)
PY
    echo "  ✅ Core: Synchronized $(basename "$locale_file")"
  fi
done

# Update Core email template renderer (preserving #{Time.current.year} and #{DesignConstants::Brand::...})
if [ -f "$CORE_DIR/app/services/email_service/template_renderer.rb" ]; then
  TARGET_FILE="$CORE_DIR/app/services/email_service/template_renderer.rb" \
  NEW_BRAND="$BRAND_NAME" \
  COPYRIGHT_OWNER_VAL="${BRAND_COMPANY:-$BRAND_NAME}" \
  UPPER_PRIMARY="$BRAND_UPPER_PRIMARY" \
  UPPER_SECONDARY="$BRAND_UPPER_SECONDARY" \
  python3 - <<'PY'
import os, re

path = os.environ["TARGET_FILE"]
new_brand = os.environ["NEW_BRAND"]
copyright_owner = os.environ["COPYRIGHT_OWNER_VAL"]
u1 = os.environ["UPPER_PRIMARY"]
u2 = os.environ["UPPER_SECONDARY"]

with open(path, "r", encoding="utf-8") as fp:
    content = fp.read()

updated = content
updated = re.sub(r"(registered user of )[^.\"]+(\.)", lambda m: f"{m.group(1)}{new_brand}{m.group(2)}", updated)
updated = re.sub(r"(Confirm your )[^\"']+( email)", lambda m: f"{m.group(1)}{new_brand}{m.group(2)}", updated)
updated = re.sub(r"(Reset your )[^\"']+( passcode)", lambda m: f"{m.group(1)}{new_brand}{m.group(2)}", updated)
updated = re.sub(r"(in the )[^\"']+( app)", lambda m: f"{m.group(1)}{new_brand}{m.group(2)}", updated)
updated = re.sub(r"(Welcome to )[^\"'!]+", lambda m: f"{m.group(1)}{new_brand}", updated)
updated = re.sub(r"(joining )[^\"'!.]+([.!])", lambda m: f"{m.group(1)}{new_brand}{m.group(2)}", updated)
updated = re.sub(r'(\|\|\s*"Open )[^"]+(")', lambda m: f"{m.group(1)}{new_brand}{m.group(2)}", updated)

# Update literal two-tone uppercase header mark (skips #{DesignConstants::Brand::...} ERB interpolation)
def replace_wordmark(match):
    prefix_ws, span_open, span_close = match.group(1), match.group(2), match.group(3)
    if u2:
        return f"{prefix_ws}{u1}{span_open}{u2}{span_close}"
    return f"{prefix_ws}{u1}"

updated = re.sub(
    r'^([ \t]*)[A-Z0-9]+(<span style="[^"]+">)[A-Z0-9 ]+(</span>)[ \t]*$',
    replace_wordmark,
    updated,
    flags=re.M,
)

# Update copyright owner while preserving dynamic #{Time.current.year} or static year and skipping DesignConstants::Brand
updated = re.sub(
    r'(&copy;\s*(?:#\{Time\.current\.year\}|\d{4})\s+)(?!#\{DesignConstants::Brand::COPYRIGHT_OWNER\})[^<.]*(\.\s*All rights reserved\.)',
    lambda m: f"{m.group(1)}{copyright_owner}{m.group(2)}",
    updated,
)

if updated != content:
    with open(path, "w", encoding="utf-8") as fp:
        fp.write(updated)
PY
  echo "  ✅ Core: Synchronized template_renderer.rb"
fi

# Update Core Swagger title
if [ -f "$CORE_DIR/spec/swagger_helper.rb" ]; then
  sedi -E "s/title: '[^']* Core API'/title: '${BRAND_NAME_SED} Core API'/g" "$CORE_DIR/spec/swagger_helper.rb"
  echo "  ✅ Core: Synchronized spec/swagger_helper.rb"
fi
if [ -f "$CORE_DIR/swagger/v1/swagger.yaml" ]; then
  sedi -E "s/^  title: .* Core API$/  title: ${BRAND_NAME_SED} Core API/" "$CORE_DIR/swagger/v1/swagger.yaml"
  echo "  ✅ Core: Synchronized swagger/v1/swagger.yaml"
fi

# Update Core admin stylesheet comment
if [ -f "$CORE_DIR/app/assets/stylesheets/admin.css" ]; then
  sedi -E "s/^([[:space:]]*)[^[:space:]].* Design Tokens/\1${BRAND_NAME_SED} Design Tokens/g" "$CORE_DIR/app/assets/stylesheets/admin.css"
  echo "  ✅ Core: Synchronized admin.css"
fi

# ------------------------------------------------------------
# 2. Rebrand Web Client & Infrastructure
# ------------------------------------------------------------
if [ -n "$WEB_DIR" ] && [ -d "$WEB_DIR" ]; then
  echo "🌐 Rebranding Web Client ($WEB_DIR | $REBRAND_MODE mode)..."

  # Law 5 Isolation: Committed Web *.example files and gitignored .env* files are NEVER touched.

  # Update AppConfig.tsx (handles both single-line and multi-line optionalEnv/import.meta.env fallbacks;
  # preserves requireEnv(...) and keeps APP_DEEP_LINK_SCHEME decoupled in display-only mode)
  if [ -f "$WEB_DIR/src/AppConfig.tsx" ]; then
    TARGET_FILE="$WEB_DIR/src/AppConfig.tsx" \
    MODE="$REBRAND_MODE" \
    APP_NAME_VAL="$WEB_APP_NAME" \
    SCHEME_VAL="$BRAND_DEEP_LINK_SCHEME" \
    FROM_EMAIL_VAL="$RESOLVED_FROM_EMAIL" \
    python3 - <<'PY'
import os, re

path = os.environ["TARGET_FILE"]
mode = os.environ["MODE"]
app_name = os.environ["APP_NAME_VAL"]
scheme = os.environ["SCHEME_VAL"]
from_email = os.environ["FROM_EMAIL_VAL"]

with open(path, "r", encoding="utf-8") as fp:
    content = fp.read()

updated = re.sub(
    r'(APP_NAME\s*=\s*(?:import\.meta\.env\.VITE_REACT_APP_NAME|optionalEnv\(\s*"VITE_REACT_APP_NAME"\s*\))\s*\|\|\s*")[^"]*(")',
    lambda m: f"{m.group(1)}{app_name}{m.group(2)}",
    content,
    flags=re.S,
)

if mode == "full":
    updated = re.sub(
        r'(APP_DEEP_LINK_SCHEME\s*=\s*optionalEnv\(\s*"VITE_APP_DEEP_LINK_SCHEME"\s*\)\s*\|\|\s*")[^"]*(")',
        lambda m: f"{m.group(1)}{scheme}{m.group(2)}",
        updated,
        flags=re.S,
    )
    updated = re.sub(
        r'(FROM_EMAIL\s*=\s*(?:import\.meta\.env\.VITE_REACT_APP_FROM_EMAIL|optionalEnv\(\s*"VITE_REACT_APP_FROM_EMAIL"\s*\))\s*\|\|\s*")[^"]*(")',
        lambda m: f"{m.group(1)}{from_email}{m.group(2)}",
        updated,
        flags=re.S,
    )

if updated != content:
    with open(path, "w", encoding="utf-8") as fp:
        fp.write(updated)
PY
    echo "  ✅ Web: Synchronized src/AppConfig.tsx (APP_NAME=\"$WEB_APP_NAME\")"
  fi

  # Update Web docker-compose.yaml (display APP_NAME always; infra URLs/network only in full mode)
  if [ -f "$WEB_DIR/docker-compose.yaml" ]; then
    sedi -E "s|VITE_REACT_APP_NAME: \"?\\\$\{VITE_REACT_APP_NAME:-[^}]*\}\"?|VITE_REACT_APP_NAME: \"\${VITE_REACT_APP_NAME:-${WEB_APP_NAME_SED}}\"|g" "$WEB_DIR/docker-compose.yaml"
    if [ "$REBRAND_MODE" = "full" ]; then
      sedi -E "s|name: \\\$\{DOCKER_NETWORK:-[^}]*\}|name: \${DOCKER_NETWORK:-prod-${BRAND_SLUG_KEBAB}-net}|g" "$WEB_DIR/docker-compose.yaml"
      sedi -E "s|VITE_REACT_APP_SERVER_BASE_URL: \\\$\{VITE_REACT_APP_SERVER_BASE_URL:-[^}]*\}|VITE_REACT_APP_SERVER_BASE_URL: \${VITE_REACT_APP_SERVER_BASE_URL:-https://api.${BRAND_DOMAIN}}|g" "$WEB_DIR/docker-compose.yaml"
      sedi -E "s|VITE_REACT_APP_CLIENT_BASE_URL: \\\$\{VITE_REACT_APP_CLIENT_BASE_URL:-[^}]*\}|VITE_REACT_APP_CLIENT_BASE_URL: \${VITE_REACT_APP_CLIENT_BASE_URL:-https://${BRAND_DOMAIN}}|g" "$WEB_DIR/docker-compose.yaml"
      sedi -E "s|VITE_REACT_APP_SERVER_WS_BASE_URL: \\\$\{VITE_REACT_APP_SERVER_WS_BASE_URL:-[^}]*\}|VITE_REACT_APP_SERVER_WS_BASE_URL: \${VITE_REACT_APP_SERVER_WS_BASE_URL:-wss://api.${BRAND_DOMAIN}}|g" "$WEB_DIR/docker-compose.yaml"
    fi
    echo "  ✅ Web: Synchronized docker-compose.yaml"
  fi

  # Update locales/en.json and my.json display strings (preserves all JSON keys)
  for web_locale in "$WEB_DIR/src/locales/en.json" "$WEB_DIR/src/locales/my.json"; do
    if [ -f "$web_locale" ]; then
      TARGET_FILE="$web_locale" NEW_BRAND="$BRAND_NAME" OLD_BRAND="$CURRENT_APP_NAME" python3 - <<'PY'
import json, os, re

path = os.environ["TARGET_FILE"]
new_brand = os.environ["NEW_BRAND"]
old_brand = os.environ.get("OLD_BRAND", "").strip()

with open(path, "r", encoding="utf-8") as fp:
    raw = fp.read()

patterns = [
    (r'("Welcome to )[^"]*(")', lambda m: f"{m.group(1)}{new_brand}{m.group(2)}"),
    (r"(to help improve )[^.\"]+(\.)", lambda m: f"{m.group(1)}{new_brand}{m.group(2)}"),
    (r"(e\.g\. Open )[^,\"]+(,)", lambda m: f"{m.group(1)}{new_brand}{m.group(2)}"),
    (r"(Defaults to 'Open )[^']+(')", lambda m: f"{m.group(1)}{new_brand}{m.group(2)}"),
    (r'(Tap to open in )[^"]+(")', lambda m: f"{m.group(1)}{new_brand}{m.group(2)}"),
    (r'(")[^"•]+( Ecosystem •)', lambda m: f"{m.group(1)}{new_brand}{m.group(2)}"),
    (r"(joining )[^!\"]+(!)", lambda m: f"{m.group(1)}{new_brand}{m.group(2)}"),
    (r'(")[^"]+( ပိုမိုကောင်းမွန်စေရန်)', lambda m: f"{m.group(1)}{new_brand}{m.group(2)}"),
    (r'(")[^"]+( မှ ကြိုဆိုပါသည်")', lambda m: f"{m.group(1)}{new_brand}{m.group(2)}"),
    (r"(Open )[^၊\"]+(၊)", lambda m: f"{m.group(1)}{new_brand}{m.group(2)}"),
    (r"('Open )[^']+(' ဖြစ်မည်)", lambda m: f"{m.group(1)}{new_brand}{m.group(2)}"),
    (r'(")[^"]+( တွင် ဖွင့်ကြည့်ရန်)', lambda m: f"{m.group(1)}{new_brand}{m.group(2)}"),
    (r'(")[^"]+( ဂေဟစနစ် •)', lambda m: f"{m.group(1)}{new_brand}{m.group(2)}"),
]

updated = raw
for pat, repl in patterns:
    updated = re.sub(pat, repl, updated)

if old_brand and old_brand != new_brand:
    word_pat = re.compile(rf"(?<![A-Za-z0-9_./@-]){re.escape(old_brand)}(?![A-Za-z0-9_.-])")
    try:
        data = json.loads(updated)
        def walk(node):
            if isinstance(node, dict):
                return {k: walk(v) for k, v in node.items()}
            if isinstance(node, list):
                return [walk(v) for v in node]
            if isinstance(node, str):
                if "http://" in node or "https://" in node or "@" in node:
                    return node
                return word_pat.sub(lambda _: new_brand, node)
            return node
        rewritten = json.dumps(walk(data), indent=2, ensure_ascii=False) + "\n"
        if rewritten != raw:
            updated = rewritten
    except Exception:
        pass

if updated != raw:
    with open(path, "w", encoding="utf-8") as fp:
        fp.write(updated)
PY
      echo "  ✅ Web: Updated brand references in $(basename "$web_locale")"
    fi
  done

  # Update assets/index.ts logo titles and banner (preserves asset file paths)
  if [ -f "$WEB_DIR/src/assets/index.ts" ]; then
    sedi -E "s/banner: \{ src: banner, alt: \"[^\"]*\", title: \"[^\"]*\" \}/banner: { src: banner, alt: \"${BRAND_NAME_SED} Banner\", title: \"${BRAND_NAME_SED} Banner\" }/g" "$WEB_DIR/src/assets/index.ts"
    sedi -E "s/([a-zA-Z0-9_]*[Ll]ogo): \{ src: ([^,]+), alt: \"[^\"]*\", title: \"[^\"]*\" \}/\1: { src: \2, alt: \"${BRAND_NAME_SED} Logo\", title: \"${BRAND_NAME_SED}\" }/g" "$WEB_DIR/src/assets/index.ts"
    echo "  ✅ Web: Synchronized src/assets/index.ts logo titles"
  fi

  # Update Web speech controller and api service comments
  if [ -f "$WEB_DIR/src/services/api.service.ts" ]; then
    sedi -E "s|// .* Core locale|// ${BRAND_NAME_SED} Core locale|g" "$WEB_DIR/src/services/api.service.ts"
  fi
  if [ -f "$WEB_DIR/src/modules/speech/speech.controller.ts" ]; then
    sedi -E "s|using .* Core STT|using ${BRAND_NAME_SED} Core STT|g" "$WEB_DIR/src/modules/speech/speech.controller.ts"
  fi

  # Copy logo only when a different logo file is provided
  if [ -n "$RESOLVED_LOGO_PATH" ]; then
    if [ -f "$WEB_DIR/public/brand/logo.png" ] && cmp -s "$RESOLVED_LOGO_PATH" "$WEB_DIR/public/brand/logo.png"; then
      echo "  ℹ️  Web: Logo unchanged at public/brand/logo.png (skipping copy)"
    else
      mkdir -p "$WEB_DIR/public/brand"
      cp "$RESOLVED_LOGO_PATH" "$WEB_DIR/public/brand/logo.png"
      cp "$RESOLVED_LOGO_PATH" "$WEB_DIR/public/favicon.png"
      echo "  ✅ Web: Updated public/brand/logo.png and public/favicon.png from $(basename "$RESOLVED_LOGO_PATH")"
    fi
  fi

  # Mode-specific Web updates
  if [ "$REBRAND_MODE" = "full" ]; then
    if [ -f "$WEB_DIR/package.json" ]; then
      sedi -E "s/^([[:space:]]*\"name\": )\"[^\"]*\"/\1\"${BRAND_SLUG_KEBAB}-web\"/" "$WEB_DIR/package.json"
      echo "  ✅ Web: Updated package.json (\"name\": \"${BRAND_SLUG_KEBAB}-web\")"
    fi
    if [ -f "$WEB_DIR/src/services/queryClient.ts" ]; then
      sedi -E "s/\"[a-z0-9_-]*_react_query_cache\"/\"${BRAND_SLUG_SNAKE}_react_query_cache\"/g" "$WEB_DIR/src/services/queryClient.ts"
      echo "  ✅ Web: Updated React Query cache key to \"${BRAND_SLUG_SNAKE}_react_query_cache\""
    fi
    if [ -f "$WEB_DIR/scripts/uat.sh" ]; then
      sedi -E "s|https://uat\.api\.[a-zA-Z0-9_.-]+|https://uat.api.${BRAND_DOMAIN}|g" "$WEB_DIR/scripts/uat.sh"
      sedi -E "s|wss://uat\.api\.[a-zA-Z0-9_.-]+|wss://uat.api.${BRAND_DOMAIN}|g" "$WEB_DIR/scripts/uat.sh"
      echo "  ✅ Web: Updated scripts/uat.sh target URLs"
    fi
    if [ -f "$WEB_DIR/scripts/prod.sh" ]; then
      sedi -E "s|https://api\.[a-zA-Z0-9_.-]+|https://api.${BRAND_DOMAIN}|g" "$WEB_DIR/scripts/prod.sh"
      sedi -E "s|wss://api\.[a-zA-Z0-9_.-]+|wss://api.${BRAND_DOMAIN}|g" "$WEB_DIR/scripts/prod.sh"
      echo "  ✅ Web: Updated scripts/prod.sh target URLs"
    fi
    if [ -f "$WEB_DIR/docker-compose.dev.yaml" ]; then
      sedi -E "s|container_name: dev-[^ ]*|container_name: dev-${BRAND_SLUG_KEBAB}-web|g" "$WEB_DIR/docker-compose.dev.yaml"
      echo "  ✅ Web: Synchronized docker-compose.dev.yaml (dev-${BRAND_SLUG_KEBAB}-web)"
    fi
    if [ -f "$WEB_DIR/src/modules/notification/helpers/notificationRoute.helper.ts" ]; then
      sedi -E "s|https://notification\.[a-zA-Z0-9_.-]+|https://notification.${BRAND_DOMAIN}|g" "$WEB_DIR/src/modules/notification/helpers/notificationRoute.helper.ts"
      echo "  ✅ Web: Synchronized notificationRoute.helper.ts"
    fi
    echo "  ℹ️  Web Note: Landing module (src/modules/landing) and SEO assets (index.html, robots.txt, sitemap.xml, llms.txt, llms-full.txt) are intentionally untouched in full spin-off mode (product SEO & landing are developer responsibility)."
  else
    echo "  ✅ Web: Preserved package.json, React Query cache key, API scripts, deep-link scheme, and dev container (display-only mode)"

    # In display-only mode when the display name changes, synchronize display names
    # in site.webmanifest, SEO/GEO docs, and split-tag JSX marks while keeping
    # domains, URLs, emails, and asset filenames untouched.
    if [ -n "$CURRENT_APP_NAME" ] && [ "$CURRENT_APP_NAME" != "$BRAND_NAME" ]; then
      if [ -f "$WEB_DIR/public/site.webmanifest" ]; then
        TARGET_FILE="$WEB_DIR/public/site.webmanifest" \
        WEB_NAME="$WEB_APP_NAME" \
        WEB_SHORT="$WEB_SHORT_NAME" \
        NEW_BRAND="$BRAND_NAME" \
        OLD_BRAND="$CURRENT_APP_NAME" \
        python3 - <<'PY'
import json, os, re

path = os.environ["TARGET_FILE"]
web_name = os.environ["WEB_NAME"]
web_short = os.environ["WEB_SHORT"]
new_brand = os.environ["NEW_BRAND"]
old_brand = os.environ.get("OLD_BRAND", "").strip()

with open(path, "r", encoding="utf-8") as fp:
    raw = fp.read()
data = json.loads(raw)
changed = False

if old_brand and old_brand != new_brand and isinstance(data.get("name"), str) and old_brand in data["name"]:
    updated_name = data["name"].replace(old_brand, web_name)
    if updated_name != data["name"]:
        data["name"] = updated_name
        changed = True
elif data.get("name") != web_name and not (" - " in str(data.get("name", ""))):
    data["name"] = web_name
    changed = True

if data.get("short_name") != web_short:
    data["short_name"] = web_short
    changed = True

if old_brand and old_brand != new_brand and isinstance(data.get("description"), str):
    word_pat = re.compile(rf"(?<![A-Za-z0-9_./@-]){re.escape(old_brand)}(?![A-Za-z0-9_.-])")
    updated_desc = word_pat.sub(lambda _: new_brand, data["description"])
    if updated_desc != data["description"]:
        data["description"] = updated_desc
        changed = True

if changed:
    with open(path, "w", encoding="utf-8") as fp:
        json.dump(data, fp, indent=2, ensure_ascii=False)
        fp.write("\n")
PY
        echo "  ✅ Web: Synchronized public/site.webmanifest display metadata"
      fi

      IFS=$'\t' read -r OLD_TITLE_PRIMARY OLD_TITLE_SECONDARY < <(split_brand_parts "$CURRENT_APP_NAME" "title")
      WEB_ROOT="$WEB_DIR" \
      OLD_BRAND="$CURRENT_APP_NAME" \
      NEW_BRAND="$BRAND_NAME" \
      OLD_T1="$OLD_TITLE_PRIMARY" \
      OLD_T2="$OLD_TITLE_SECONDARY" \
      NEW_T1="$BRAND_TITLE_PRIMARY" \
      NEW_T2="$BRAND_TITLE_SECONDARY" \
      python3 - <<'PY'
import os, re

web_root = os.environ["WEB_ROOT"]
old_brand = os.environ["OLD_BRAND"]
new_brand = os.environ["NEW_BRAND"]
old_t1, old_t2 = os.environ["OLD_T1"], os.environ["OLD_T2"]
new_t1, new_t2 = os.environ["NEW_T1"], os.environ["NEW_T2"]

# Protect URLs and email addresses while replacing exact-case display name in public discovery files
token_re = re.compile(r"https?://\S+|[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
word_re = re.compile(rf"(?<![A-Za-z0-9_./@-]){re.escape(old_brand)}(?![A-Za-z0-9_.-])")

def replace_display_text(text):
    parts = []
    last = 0
    for m in token_re.finditer(text):
        parts.append(word_re.sub(lambda _: new_brand, text[last:m.start()]))
        parts.append(m.group(0))
        last = m.end()
    parts.append(word_re.sub(lambda _: new_brand, text[last:]))
    return "".join(parts)

for rel in ("index.html", "public/llms.txt", "public/llms-full.txt"):
    fp_path = os.path.join(web_root, rel)
    if not os.path.isfile(fp_path):
        continue
    with open(fp_path, "r", encoding="utf-8") as fp:
        content = fp.read()
    updated = replace_display_text(content)
    if updated != content:
        with open(fp_path, "w", encoding="utf-8") as fp:
            fp.write(updated)
        print(f"  ✅ Web: Updated display name in {rel} (URLs/domains/assets preserved)")

# Update split-tag JSX brand marks (e.g. OldPrimary <span ...>OldSecondary</span> -> NewPrimary <span ...>NewSecondary</span>)
if old_t1 and old_t2:
    jsx_space = r'(?:\s|\{" "\})*'
    split_re = re.compile(
        r"\b" + re.escape(old_t1) + r"(" + jsx_space + r"<span\b[^>]*>)" + re.escape(old_t2) + r"(</span>)"
    )
    jsx_count = 0
    src_dir = os.path.join(web_root, "src")
    for root, _, files in os.walk(src_dir):
        for fn in files:
            if not fn.endswith((".tsx", ".jsx")):
                continue
            fp_path = os.path.join(root, fn)
            with open(fp_path, "r", encoding="utf-8") as fp:
                content = fp.read()
            def repl(m):
                if new_t2:
                    return f"{new_t1}{m.group(1)}{new_t2}{m.group(2)}"
                return new_t1
            updated = split_re.sub(repl, content)
            if updated != content:
                with open(fp_path, "w", encoding="utf-8") as fp:
                    fp.write(updated)
                jsx_count += 1
    if jsx_count:
        print(f"  ✅ Web: Synchronized split-tag JSX brand marks in {jsx_count} component(s)")
PY
    fi
  fi
else
  echo "ℹ️  Web repository not found in $WORKSPACE_DIR (skipping)"
fi

# ------------------------------------------------------------
# 3. Rebrand Mobile Client
# ------------------------------------------------------------
if [ -n "$MOBILE_DIR" ] && [ -d "$MOBILE_DIR" ]; then
  echo "📱 Rebranding Mobile Client ($MOBILE_DIR)..."

  if [ -f "$MOBILE_DIR/scripts/rebrand.sh" ]; then
    REBRAND_MODE="$REBRAND_MODE" \
    bash "$MOBILE_DIR/scripts/rebrand.sh" \
      "$MOBILE_APP_NAME" \
      "$MOBILE_PACKAGE" \
      "$RESOLVED_LOGO_PATH" \
      "$BRAND_NAME" \
      "$BRAND_DOMAIN" \
      "$RESOLVED_FROM_EMAIL" \
      "$SLUG_SOURCE" \
      "$BRAND_DEEP_LINK_SCHEME" \
      "$CURRENT_APP_NAME"
  fi
else
  echo "ℹ️  Mobile repository not found in $WORKSPACE_DIR (skipping)"
fi

# ------------------------------------------------------------
# 4. Synchronize Multi-Root Workspace (.code-workspace) - Full Mode Only
# ------------------------------------------------------------
if [ "$REBRAND_MODE" = "full" ]; then
  target_web_rel=""
  target_mobile_rel=""
  if [ -n "$WEB_DIR" ]; then
    target_web_rel="../$(basename "$WEB_DIR")"
  fi
  if [ -n "$MOBILE_DIR" ]; then
    target_mobile_rel="../$(basename "$MOBILE_DIR")"
  fi

  for ws_file in "$CORE_DIR"/*.code-workspace "$WORKSPACE_DIR"/*.code-workspace; do
    if [ -f "$ws_file" ]; then
      TARGET_FILE="$ws_file" WEB_REL="$target_web_rel" MOBILE_REL="$target_mobile_rel" python3 - <<'PY' 2>/dev/null || true
import os, re

path = os.environ["TARGET_FILE"]
web_rel = os.environ["WEB_REL"]
mobile_rel = os.environ["MOBILE_REL"]

if os.path.exists(path):
    with open(path, "r+", encoding="utf-8") as fp:
        content = fp.read()
        updated = content
        if web_rel:
            updated = re.sub(r'"path":\s*"(\.\./[^"]*(?:web)[^"]*)"', f'"path": "{web_rel}"', updated)
        if mobile_rel:
            updated = re.sub(r'"path":\s*"(\.\./[^"]*(?:mobile)[^"]*)"', f'"path": "{mobile_rel}"', updated)
        if updated != content:
            fp.seek(0)
            fp.write(updated)
            fp.truncate()
PY
      echo "  ✅ Workspace: Synchronized $(basename "$ws_file") folder paths"
    fi
  done
fi

echo "============================================================"
echo "🎉 REBRANDING COMPLETED SUCCESSFULLY FOR: $BRAND_NAME"
echo "   Rebrand Mode:         $REBRAND_MODE"
echo "   Docker Kebab Slug:    $BRAND_SLUG_KEBAB"
echo "   Database Snake Slug:  $BRAND_SLUG_SNAKE"
echo "   Deep-Link Scheme:     $BRAND_DEEP_LINK_SCHEME"
echo "   Mobile Package ID:    $MOBILE_PACKAGE"
echo "   Foundation: Built on top of the RexOne Ecosystem (rex-9)"
echo "------------------------------------------------------------"
echo "📌 CRITICAL DEVELOPER ACTIONS REQUIRED (SECURITY & SECRETS):"
echo "   1. Environment Files: Live local .env files (.env, .env.dev, .env.uat, .env.prod)"
echo "      are gitignored and NEVER touched by automation for security."
echo "      Update them manually using the generic .env.example templates (Law 5)."
if [ "$REBRAND_MODE" = "display-only" ]; then
  echo "   2. Display-Only Mode Active: Technical slug '$BRAND_SLUG_KEBAB', domain '$BRAND_DOMAIN',"
  echo "      deep-link scheme '$BRAND_DEEP_LINK_SCHEME', and bundle ID '$MOBILE_PACKAGE'"
  echo "      were preserved untouched. Zero Firebase/OAuth/App Store/Play Store/Docker"
  echo "      reconfiguration is required."
  echo "   3. Documentation & Policies: Repository docs (README.md, ECOSYSTEM.md,"
  echo "      docs/*) are never mutated by rebrand automation."
else
  echo "   2. Firebase / Google Services: Live credentials (google-services.json"
  echo "      and GoogleService-Info.plist) are gitignored and platform-generated."
  echo "      Download fresh configuration files from Firebase Console for"
  echo "      '$MOBILE_PACKAGE' and place them in android/app/ and ios/Runner/."
  echo "   3. Landing Module & SEO: Web landing (src/modules/landing) and SEO assets"
  echo "      (index.html, robots.txt, sitemap.xml, llms.txt, llms-full.txt) are left"
  echo "      untouched in full spin-off mode (100% developer responsibility)."
  echo "   4. Documentation & Policies: Repository docs (README.md, ECOSYSTEM.md,"
  echo "      docs/*) are never mutated by rebrand automation."
fi
echo "============================================================"
