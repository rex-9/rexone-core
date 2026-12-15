#!/usr/bin/env bash
# ==============================================================================
# RexOne - Cross-Platform Dev & Prod Workstation / VPS Health Doctor
#
# Strictly read-only and zero-secret:
#   - Never deletes files, kills processes, or mutates system state.
#   - Never reads .env, keystores, .p8 keys, or secrets.
#   - Works on macOS (Bash 3.2+), Linux / VPS, WSL2, and Windows (Git Bash / MSYS2).
#
# Usage:
#   ./scripts/doctor.sh                     # Auto-detect Dev vs Prod, human report
#   ./scripts/doctor.sh --dev               # Force Local Dev profile
#   ./scripts/doctor.sh --prod              # Force Production / VPS profile
#   ./scripts/doctor.sh --ai                # Compact Markdown snapshot ready for AI
#   ./scripts/doctor.sh --json              # Pure-Bash valid JSON snapshot
#   ./scripts/doctor.sh --fast              # Skip slower disk-size scans
#   ./scripts/doctor.sh -h | --help         # Show usage
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CORE_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CORE_NAME="$(basename "${CORE_ROOT}")"
WORKSPACE_PARENT="$(dirname "${CORE_ROOT}")"
PRODUCT="$(printf '%s' "${CORE_NAME}" | sed -E 's/[-_][Cc][Oo][Rr][Ee]$//')"
[ -n "${PRODUCT}" ] || PRODUCT="${CORE_NAME}"

OUTPUT_FORMAT="human"
MODE="auto"
FAST=0

while [ $# -gt 0 ]; do
  case "$1" in
    --json)
      OUTPUT_FORMAT="json"
      shift
      ;;
    --ai)
      OUTPUT_FORMAT="ai"
      shift
      ;;
    --fast)
      FAST=1
      shift
      ;;
    --prod)
      MODE="prod"
      shift
      ;;
    --dev)
      MODE="dev"
      shift
      ;;
    -h|--help)
      sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      echo "Run ./scripts/doctor.sh --help for usage." >&2
      exit 2
      ;;
  esac
done

to_lower() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\t'/\\t}"
  s="${s//$'\r'/}"
  s="${s//$'\n'/\\n}"
  printf '%s' "$s"
}

format_kb() {
  local kb="${1:-0}"
  awk -v kb="$kb" 'BEGIN {
    if (kb < 1024) { printf "%d KB", kb }
    else if (kb < 1048576) { printf "%.1f MB", kb / 1024.0 }
    else { printf "%.1f GB", kb / 1048576.0 }
  }'
}

run_timeout() {
  local secs="$1"
  shift
  if command -v timeout >/dev/null 2>&1; then
    timeout "$secs" "$@" 2>/dev/null || return $?
  elif command -v gtimeout >/dev/null 2>&1; then
    gtimeout "$secs" "$@" 2>/dev/null || return $?
  else
    "$@" 2>/dev/null || return $?
  fi
}

dir_size_kb() {
  local target="$1"
  [ -e "$target" ] || return 1
  local out=""
  out="$(run_timeout 6 du -sk "$target" 2>/dev/null || true)"
  if [ -n "$out" ]; then
    printf '%s' "$out" | awk '{print $1}'
    return 0
  fi
  return 1
}

# ==============================================================================
# 1. Host OS, Hardware, Memory, Swap & Disk Detection
# ==============================================================================
UNAME_S="$(uname -s 2>/dev/null || echo unknown)"
ARCH="$(uname -m 2>/dev/null || echo unknown)"
OS_FAMILY="linux"
OS_LABEL="${UNAME_S}"
CPU_CORES=1
RAM_TOTAL_GB="0.0"
RAM_FREE_PCT="unknown"
SWAP_USED_GB="0.0"
LOAD_1M=""
LOAD_5M=""
LOAD_15M=""
WIN_CPU_PCT=""

case "$(to_lower "${UNAME_S}")" in
  darwin*)
    OS_FAMILY="macos"
    PNAME="$(sw_vers -productName 2>/dev/null || echo macOS)"
    PVER="$(sw_vers -productVersion 2>/dev/null || true)"
    OS_LABEL="${PNAME} ${PVER}"
    CPU_CORES="$(sysctl -n hw.logicalcpu 2>/dev/null || echo 1)"
    MEM_BYTES="$(sysctl -n hw.memsize 2>/dev/null || echo 0)"
    RAM_TOTAL_GB="$(awk -v b="${MEM_BYTES}" 'BEGIN { printf "%.1f", b / 1073741824.0 }')"
    SWAP_RAW="$(sysctl vm.swapusage 2>/dev/null || true)"
    if [ -n "${SWAP_RAW}" ]; then
      SWAP_USED_MB="$(printf '%s' "${SWAP_RAW}" | sed -nE 's/.*used = ([0-9.]+)M.*/\1/p')"
      if [ -n "${SWAP_USED_MB}" ]; then
        SWAP_USED_GB="$(awk -v m="${SWAP_USED_MB}" 'BEGIN { printf "%.2f", m / 1024.0 }')"
      fi
    fi
    MP_OUT="$(run_timeout 4 memory_pressure || true)"
    if [ -n "${MP_OUT}" ]; then
      PCT="$(printf '%s\n' "${MP_OUT}" | sed -nE 's/.*System-wide memory free percentage: ([0-9]+)%.*/\1/p' | head -n 1)"
      [ -n "${PCT}" ] && RAM_FREE_PCT="${PCT}"
    fi
    LOAD_LINE="$(uptime 2>/dev/null || true)"
    LOAD_1M="$(printf '%s' "${LOAD_LINE}" | sed -nE 's/.*load averages?: ([0-9.]+)[, ]+([0-9.]+)[, ]+([0-9.]+).*/\1/p')"
    LOAD_5M="$(printf '%s' "${LOAD_LINE}" | sed -nE 's/.*load averages?: ([0-9.]+)[, ]+([0-9.]+)[, ]+([0-9.]+).*/\2/p')"
    LOAD_15M="$(printf '%s' "${LOAD_LINE}" | sed -nE 's/.*load averages?: ([0-9.]+)[, ]+([0-9.]+)[, ]+([0-9.]+).*/\3/p')"
    ;;
  mingw*|msys*|cygwin*)
    OS_FAMILY="windows"
    OS_LABEL="Windows (${UNAME_S})"
    CPU_CORES="${NUMBER_OF_PROCESSORS:-1}"
    PS_BIN="$(command -v pwsh || command -v powershell || true)"
    if [ -n "${PS_BIN}" ]; then
      PS_DATA="$(run_timeout 6 "${PS_BIN}" -NoProfile -Command '$os=Get-CimInstance Win32_OperatingSystem; $cpu=(Get-CimInstance Win32_Processor|Measure-Object -Property LoadPercentage -Average).Average; $pf=Get-CimInstance Win32_PageFileUsage|Measure-Object -Property CurrentUsage -Sum; Write-Output "$($os.Caption)|$($os.TotalVisibleMemorySize)|$($os.FreePhysicalMemory)|$([int]$pf.Sum)|$([int]$cpu)"' || true)"
      if [ -n "${PS_DATA}" ]; then
        IFS='|' read -r W_CAP W_TOT_KB W_FREE_KB W_SWAP_MB W_CPU <<< "${PS_DATA}"
        [ -n "${W_CAP}" ] && OS_LABEL="${W_CAP}"
        if [ -n "${W_TOT_KB}" ] && [ "${W_TOT_KB}" -gt 0 ] 2>/dev/null; then
          RAM_TOTAL_GB="$(awk -v k="${W_TOT_KB}" 'BEGIN { printf "%.1f", k / 1048576.0 }')"
          RAM_FREE_PCT="$(awk -v f="${W_FREE_KB:-0}" -v t="${W_TOT_KB}" 'BEGIN { printf "%d", (f / t) * 100 }')"
        fi
        if [ -n "${W_SWAP_MB}" ]; then
          SWAP_USED_GB="$(awk -v m="${W_SWAP_MB}" 'BEGIN { printf "%.2f", m / 1024.0 }')"
        fi
        WIN_CPU_PCT="${W_CPU:-}"
      fi
    fi
    ;;
  linux*)
    if grep -qi microsoft /proc/version 2>/dev/null; then
      OS_FAMILY="wsl"
    else
      OS_FAMILY="linux"
    fi
    if [ -f /etc/os-release ]; then
      PRETTY="$(sed -nE 's/^PRETTY_NAME="(.*)"/\1/p' /etc/os-release | head -n 1)"
      [ -n "${PRETTY}" ] && OS_LABEL="${PRETTY}"
    fi
    [ "${OS_FAMILY}" = "wsl" ] && OS_LABEL="${OS_LABEL} (WSL)"
    CPU_CORES="$(nproc 2>/dev/null || grep -c '^processor' /proc/cpuinfo 2>/dev/null || echo 1)"
    if [ -r /proc/meminfo ]; then
      MEM_TOT_KB="$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)"
      MEM_AVAIL_KB="$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)"
      [ -n "${MEM_AVAIL_KB}" ] || MEM_AVAIL_KB="$(awk '/^MemFree:/ {print $2}' /proc/meminfo)"
      SWAP_TOT_KB="$(awk '/^SwapTotal:/ {print $2}' /proc/meminfo)"
      SWAP_FREE_KB="$(awk '/^SwapFree:/ {print $2}' /proc/meminfo)"
      if [ -n "${MEM_TOT_KB}" ] && [ "${MEM_TOT_KB}" -gt 0 ]; then
        RAM_TOTAL_GB="$(awk -v k="${MEM_TOT_KB}" 'BEGIN { printf "%.1f", k / 1048576.0 }')"
        RAM_FREE_PCT="$(awk -v a="${MEM_AVAIL_KB:-0}" -v t="${MEM_TOT_KB}" 'BEGIN { printf "%d", (a / t) * 100 }')"
      fi
      if [ -n "${SWAP_TOT_KB}" ] && [ -n "${SWAP_FREE_KB}" ]; then
        SWAP_USED_GB="$(awk -v t="${SWAP_TOT_KB}" -v f="${SWAP_FREE_KB}" 'BEGIN { u = t - f; if (u < 0) u = 0; printf "%.2f", u / 1048576.0 }')"
      fi
    fi
    if [ -r /proc/loadavg ]; then
      read -r LOAD_1M LOAD_5M LOAD_15M _ < /proc/loadavg
    fi
    ;;
esac

# Root / workspace disk stats in KB (POSIX df -Pk works on macOS, Linux, Git Bash)
DF_LINE="$(df -Pk "${CORE_ROOT}" 2>/dev/null | awk 'NR==2 {print $2, $4, $5}')"
DISK_FREE_GB="unknown"
DISK_USED_PCT="0"
if [ -n "${DF_LINE}" ]; then
  read -r DF_TOT_KB DF_AVAIL_KB DF_PCT_RAW <<< "${DF_LINE}"
  DISK_FREE_GB="$(awk -v k="${DF_AVAIL_KB}" 'BEGIN { printf "%.1f", k / 1048576.0 }')"
  DISK_USED_PCT="${DF_PCT_RAW%%%}"
fi

# ==============================================================================
# 2. Sibling Workspace Discovery & Dev vs Prod Auto-Detection
# ==============================================================================
WEB_ROOT=""
MOBILE_ROOT=""
for candidate in "${WORKSPACE_PARENT}/${PRODUCT}-web" "${WORKSPACE_PARENT}/${PRODUCT}_web"; do
  if [ -d "${candidate}" ]; then WEB_ROOT="${candidate}"; break; fi
done
for candidate in "${WORKSPACE_PARENT}/${PRODUCT}-mobile" "${WORKSPACE_PARENT}/${PRODUCT}_mobile"; do
  if [ -d "${candidate}" ]; then MOBILE_ROOT="${candidate}"; break; fi
done

if [ "${MODE}" = "auto" ]; then
  if [ "${RAILS_ENV:-}" = "production" ] || [ "${APP_ENV:-}" = "production" ] || [ "${NODE_ENV:-}" = "production" ] || [ -d "/data/coolify" ]; then
    MODE="prod"
  elif [ "${OS_FAMILY}" = "linux" ] && [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ] && { [ -n "${SSH_CONNECTION:-}" ] || [ -n "${SSH_TTY:-}" ] || [ -z "${MOBILE_ROOT}" ]; }; then
    MODE="prod"
  else
    MODE="dev"
  fi
fi

CONSTRAINED_RAM=0
if awk -v g="${RAM_TOTAL_GB}" 'BEGIN { exit !(g > 0 && g <= 18.0) }'; then
  CONSTRAINED_RAM=1
fi

# ==============================================================================
# 3. Checks Accumulators (parallel indexed arrays for Bash 3.2 compatibility)
# ==============================================================================
CHECK_IDS=()
CHECK_STATUSES=()
CHECK_SUMMARIES=()

CACHE_IDS=()
CACHE_CATS=()
CACHE_SIZES=()
CACHE_PATHS=()
CACHE_REASONS=()
CACHE_CMDS=()

ACT_PRIOS=()
ACT_TITLES=()
ACT_WHYS=()
ACT_CMDS=()

add_check() {
  CHECK_IDS+=("$1")
  CHECK_STATUSES+=("$2")
  CHECK_SUMMARIES+=("$3")
}

add_cache() {
  CACHE_IDS+=("$1")
  CACHE_CATS+=("$2")
  CACHE_SIZES+=("$3")
  CACHE_PATHS+=("$4")
  CACHE_REASONS+=("$5")
  CACHE_CMDS+=("$6")
}

add_action() {
  ACT_PRIOS+=("$1")
  ACT_TITLES+=("$2")
  ACT_WHYS+=("$3")
  ACT_CMDS+=("$4")
}

# ==============================================================================
# 4. Shared Diagnostics (CPU Load, Memory/Swap, Disk, Docker)
# ==============================================================================
if [ -n "${LOAD_1M}" ]; then
  if awk -v l="${LOAD_1M}" -v c="${CPU_CORES}" 'BEGIN { exit !(l > c * 2.0) }'; then
    add_check "cpu_load" "action" "High CPU load average: ${LOAD_1M} across ${CPU_CORES} cores."
  elif awk -v l="${LOAD_1M}" -v c="${CPU_CORES}" 'BEGIN { exit !(l > c) }'; then
    add_check "cpu_load" "warn" "Elevated CPU load average: ${LOAD_1M} across ${CPU_CORES} cores."
  else
    add_check "cpu_load" "ok" "CPU healthy (load ${LOAD_1M} across ${CPU_CORES} cores)."
  fi
elif [ -n "${WIN_CPU_PCT}" ]; then
  add_check "cpu_load" "ok" "CPU usage: ${WIN_CPU_PCT}% across ${CPU_CORES} cores."
else
  add_check "cpu_load" "ok" "CPU cores: ${CPU_CORES}."
fi

if awk -v s="${SWAP_USED_GB}" 'BEGIN { exit !(s >= 4.0) }'; then
  add_check "memory_swap" "action" "Heavy swap usage: ${SWAP_USED_GB} GB (free RAM ${RAM_FREE_PCT}%)."
else
  add_check "memory_swap" "ok" "Memory and swap healthy (free RAM ${RAM_FREE_PCT}%, swap ${SWAP_USED_GB} GB)."
fi

LOW_DISK=0
if [ "${DISK_FREE_GB}" != "unknown" ] && awk -v f="${DISK_FREE_GB}" 'BEGIN { exit !(f < 25.0) }'; then
  LOW_DISK=1
elif [ "${DISK_USED_PCT}" -ge 85 ] 2>/dev/null; then
  LOW_DISK=1
fi
if [ "${LOW_DISK}" -eq 1 ]; then
  add_check "disk_space" "action" "Low disk space: ${DISK_FREE_GB} GB free (${DISK_USED_PCT}% used)."
else
  add_check "disk_space" "ok" "Disk space healthy: ${DISK_FREE_GB} GB free (${DISK_USED_PCT}% used)."
fi

DOCKER_AVAILABLE=0
DOCKER_RUNNING=0
DOCKER_PS_LINES=""
if command -v docker >/dev/null 2>&1; then
  DOCKER_AVAILABLE=1
  if run_timeout 4 docker info --format '{{.ServerVersion}}' >/dev/null; then
    DOCKER_RUNNING=1
    DOCKER_PS_LINES="$(run_timeout 4 docker ps --format '{{.Names}}|{{.Status}}' || true)"
  fi
fi

RUNNING_CONTAINER_COUNT=0
if [ -n "${DOCKER_PS_LINES}" ]; then
  RUNNING_CONTAINER_COUNT="$(printf '%s\n' "${DOCKER_PS_LINES}" | awk -F'|' 'NF>1 {c++} END {print c+0}')"
fi

# ==============================================================================
# 5. Process & Environment Checks (Dev vs Prod)
# ==============================================================================
HAS_ACTIVE_BUILD=0
ACTIVE_BUILD_COUNT=0
JAVA_STORM_COUNT=0
OTHER_PRODUCT_CONTAINERS=""

if [ "${OS_FAMILY}" = "macos" ] || [ "${OS_FAMILY}" = "linux" ] || [ "${OS_FAMILY}" = "wsl" ]; then
  PS_OUT="$(ps -axo pid,%cpu,rss,comm,args 2>/dev/null || ps -ef 2>/dev/null || true)"
  if [ -n "${PS_OUT}" ]; then
    ACTIVE_BUILD_COUNT="$(printf '%s\n' "${PS_OUT}" | awk '/(xcodebuild|swift-frontend|SWBBuildService|flutter_tools)/ && !/(grep|doctor\.sh)/ {c++} END {print c+0}')"
    [ "${ACTIVE_BUILD_COUNT:-0}" -gt 0 ] 2>/dev/null && HAS_ACTIVE_BUILD=1 || true
    JAVA_STORM_COUNT="$(printf '%s\n' "${PS_OUT}" | awk '/(redhat\.java|vscjava\.vscode-gradle|GradleDaemon|gradle-server\.jar|\/bin\/jcmd)/ && !/grep/ {c++} END {print c+0}')"
  fi
fi

if [ "${MODE}" = "dev" ]; then
  # 5a. Cloud-sync check
  CLOUD_HIT=0
  CLOUD_REASON=""
  CLOUD_CMD=""
  LOWER_ROOT="$(to_lower "${CORE_ROOT}")"
  if [ "${OS_FAMILY}" = "macos" ]; then
    HOME_DESKTOP="$(cd "${HOME}/Desktop" 2>/dev/null && pwd || echo "${HOME}/Desktop")"
    HOME_DOCS="$(cd "${HOME}/Documents" 2>/dev/null && pwd || echo "${HOME}/Documents")"
    case "${CORE_ROOT}" in
      "${HOME_DESKTOP}"*|"${HOME_DOCS}"*)
        ICLOUD_ON="$(defaults read com.apple.finder FXICloudDriveDesktop 2>/dev/null || echo 0)"
        if [ "${ICLOUD_ON}" = "1" ]; then
          CLOUD_HIT=1
          CLOUD_REASON="macOS iCloud Desktop & Documents sync is enabled while repos live under ~/Desktop or ~/Documents."
          CLOUD_CMD="System Settings -> [Your Name] -> iCloud -> Drive -> Desktop & Documents Folders OFF, then: mv ~/Library/Mobile\\ Documents/com~apple~CloudDocs/Desktop/* ~/Desktop/"
        fi
        ;;
    esac
  fi
  if [ "${CLOUD_HIT}" -eq 0 ]; then
    for prov in "onedrive" "dropbox" "google drive" "mobile documents" "nextcloud"; do
      case "${LOWER_ROOT}" in
        *"${prov}"*)
          CLOUD_HIT=1
          CLOUD_REASON="Repos sit inside '${prov}', which causes background sync CPU/disk churn on build files."
          CLOUD_CMD="Move your dev workspace outside cloud-synced folders (for example ~/Dev or C:\\Dev)."
          break
          ;;
      esac
    done
  fi
  if [ "${CLOUD_HIT}" -eq 1 ]; then
    add_check "cloud_sync" "action" "Cloud-sync folder detected over dev repositories."
    add_action "high" "Disable cloud sync on your dev folder (zero data loss)" "${CLOUD_REASON}" "${CLOUD_CMD}"
  else
    add_check "cloud_sync" "ok" "Repositories are outside cloud-synced Desktop/OneDrive/Dropbox folders."
  fi

  # 5b. VS Code Java/Gradle storm check
  VSCODE_JAVA_EXTS=0
  if [ -d "${HOME}/.vscode/extensions" ]; then
    VSCODE_JAVA_EXTS="$(find "${HOME}/.vscode/extensions" -maxdepth 1 \( -name 'redhat.java*' -o -name 'vscjava.vscode-java*' -o -name 'vscjava.vscode-gradle*' -o -name 'vscjava.vscode-maven*' \) 2>/dev/null | wc -l | tr -d ' ')"
  fi
  if [ "${VSCODE_JAVA_EXTS:-0}" -gt 0 ] || [ "${JAVA_STORM_COUNT:-0}" -gt 0 ]; then
    add_check "vscode_java_storm" "action" "Detected ${VSCODE_JAVA_EXTS} VS Code Java/Gradle extensions and ${JAVA_STORM_COUNT} running Java/Gradle daemons."
    KILL_CMD="pkill -f 'redhat\\.java|gradle-server\\.jar|GradleDaemon'"
    [ "${OS_FAMILY}" = "windows" ] && KILL_CMD="Get-Process java -ErrorAction SilentlyContinue | Stop-Process -Force"
    add_action "high" "Remove VS Code Java/Gradle extension storm (keeps JS extensions intact)" "Flutter/Rails/React repos do not need redhat.java or vscjava.vscode-gradle indexing android/ folders with multi-GB JVMs." "code --uninstall-extension vscjava.vscode-java-pack && code --uninstall-extension redhat.java && code --uninstall-extension vscjava.vscode-gradle && ${KILL_CMD}"
  else
    add_check "vscode_java_storm" "ok" "No VS Code Java/Gradle daemon storm detected."
  fi

  # 5c. Docker contention & active mobile build check
  if [ "${DOCKER_RUNNING}" -eq 1 ] && [ "${RUNNING_CONTAINER_COUNT}" -gt 0 ]; then
    LOWER_PRODUCT="$(to_lower "${PRODUCT}")"
    while IFS='|' read -r cname cstatus; do
      [ -n "${cname}" ] || continue
      if [ "${CONSTRAINED_RAM}" -eq 1 ]; then
        case "$(to_lower "${cname}")" in
          *"${LOWER_PRODUCT}"*) ;;
          *)
            OTHER_PRODUCT_CONTAINERS="${OTHER_PRODUCT_CONTAINERS:+${OTHER_PRODUCT_CONTAINERS}, }${cname}"
            ;;
        esac
      fi
    done <<< "${DOCKER_PS_LINES}"

    if [ "${HAS_ACTIVE_BUILD}" -eq 1 ]; then
      add_check "docker_contention" "warn" "Docker is running (${RUNNING_CONTAINER_COUNT} containers) while a mobile build is active."
      add_action "medium" "Quit Docker Desktop during mobile release builds" "On <= 16 GB hosts, freeing the Docker Linux VM avoids multi-GB SSD swap during Xcode/Gradle builds." "docker compose -f docker-compose.dev.yaml stop && osascript -e 'quit app \"Docker Desktop\"'"
    elif [ -n "${OTHER_PRODUCT_CONTAINERS}" ]; then
      add_check "docker_contention" "warn" "Containers from other products are running alongside ${PRODUCT}: ${OTHER_PRODUCT_CONTAINERS}."
      add_action "medium" "Stop idle containers from other products" "Running multiple Core Docker stacks simultaneously exhausts RAM on <= 16 GB machines." "docker stop ${OTHER_PRODUCT_CONTAINERS//,/ }"
    else
      add_check "docker_contention" "ok" "Docker running cleanly for ${PRODUCT} (${RUNNING_CONTAINER_COUNT} containers)."
    fi
  else
    add_check "docker_contention" "ok" "Docker contention low (${RUNNING_CONTAINER_COUNT} containers running)."
  fi

  if [ "${HAS_ACTIVE_BUILD}" -eq 1 ]; then
    add_check "active_build" "warn" "Active mobile build detected (${ACTIVE_BUILD_COUNT} build processes); do NOT delete DerivedData or mobile/build/."
  fi
else
  # ============================================================================
  # 5P. Production / VPS Checks
  # ============================================================================
  if [ "${DOCKER_RUNNING}" -eq 1 ]; then
    ALL_CONTAINERS="$(run_timeout 4 docker ps -a --format '{{.Names}}|{{.Status}}' || true)"
    UNHEALTHY_LIST=""
    CRASHING_LIST=""
    while IFS='|' read -r cname cstatus; do
      [ -n "${cname}" ] || continue
      case "$(to_lower "${cstatus}")" in
        *unhealthy*) UNHEALTHY_LIST="${UNHEALTHY_LIST:+${UNHEALTHY_LIST}, }${cname}" ;;
        *restarting*|*exited\ \([1-9]*) CRASHING_LIST="${CRASHING_LIST:+${CRASHING_LIST}, }${cname}" ;;
      esac
    done <<< "${ALL_CONTAINERS}"

    if [ -n "${UNHEALTHY_LIST}" ] || [ -n "${CRASHING_LIST}" ]; then
      add_check "container_health" "action" "Unhealthy or failing containers: ${UNHEALTHY_LIST} ${CRASHING_LIST}"
      add_action "high" "Inspect failing production containers immediately" "Check container logs without mutating volumes or restarting blindly." "docker ps -a && docker logs --tail 100 <container_name>"
    else
      add_check "container_health" "ok" "All running Docker containers are healthy (${RUNNING_CONTAINER_COUNT} active)."
    fi
  elif [ "${DOCKER_AVAILABLE}" -eq 1 ]; then
    add_check "container_health" "warn" "Docker CLI installed, but Docker daemon is not reachable."
  fi

  # Check cron schedule for vps_cleanup.sh
  CRON_RAW="$(crontab -l 2>/dev/null || true)"
  if printf '%s' "${CRON_RAW}" | grep -q 'vps_cleanup\.sh'; then
    add_check "vps_cleanup_cron" "ok" "Weekly vps_cleanup.sh cron job is configured."
  else
    add_check "vps_cleanup_cron" "warn" "vps_cleanup.sh is not scheduled in current user crontab."
    add_action "medium" "Schedule weekly non-destructive VPS cleanup (preserves all volumes)" "Prevents old Coolify Docker images and build cache from filling VPS disk." "0 3 * * 0 ${CORE_ROOT}/scripts/vps_cleanup.sh -y >> /var/log/rexone_vps_cleanup.log 2>&1"
  fi

  if [ "${FAST}" -eq 0 ] && command -v journalctl >/dev/null 2>&1; then
    J_USAGE="$(run_timeout 4 journalctl --disk-usage || true)"
    if [ -n "${J_USAGE}" ]; then
      add_cache "systemd_journal" "keep_warm" "${J_USAGE}" "/var/log/journal" "Linux systemd journal logs; vacuum cleanly only if exceeding 1 GB." "sudo journalctl --vacuum-time=14d"
    fi
  fi
fi

# ==============================================================================
# 6. Cache Inventory (Safe to Clean vs Keep Warm)
# ==============================================================================
scan_path_cache() {
  local id="$1"
  local default_cat="$2"
  local path="$3"
  local reason="$4"
  local clean_cmd="$5"
  local defer_active="${6:-0}"

  [ -e "${path}" ] || return 0
  local effective_cat="${default_cat}"
  if [ "${defer_active}" -eq 1 ] && [ "${HAS_ACTIVE_BUILD}" -eq 1 ]; then
    effective_cat="deferred_active_build"
  fi

  local size_str="skipped (--fast)"
  if [ "${FAST}" -eq 0 ]; then
    local kb=""
    kb="$(dir_size_kb "${path}" || true)"
    if [ -n "${kb}" ]; then
      size_str="$(format_kb "${kb}")"
    else
      size_str="unknown"
    fi
  fi

  add_cache "${id}" "${effective_cat}" "${size_str}" "${path}" "${reason}" "${clean_cmd}"
}

if [ "${MODE}" = "dev" ]; then
  if [ -n "${MOBILE_ROOT}" ]; then
    scan_path_cache "mobile_ios_archive" "clean_now" "${MOBILE_ROOT}/build/ios/archive" "Intermediate Xcode archive folder; no longer needed once IPA is exported." "rm -rf \"${MOBILE_ROOT}/build/ios/archive\"" 1
    if [ -d "${MOBILE_ROOT}/build/release-artifacts" ]; then
      IPA_COUNT="$(find "${MOBILE_ROOT}/build/release-artifacts" -maxdepth 1 -name '*.ipa' 2>/dev/null | wc -l | tr -d ' ')"
      if [ "${IPA_COUNT:-0}" -gt 2 ]; then
        add_cache "mobile_old_ipas" "clean_now" "${IPA_COUNT} IPAs" "${MOBILE_ROOT}/build/release-artifacts" "Keep only the latest 2 IPAs (release_ios.sh prunes older ones automatically)." "ls -1t \"${MOBILE_ROOT}/build/release-artifacts\"/*.ipa | tail -n +3 | xargs rm -f"
      fi
    fi
  fi

  if [ "${OS_FAMILY}" = "macos" ]; then
    scan_path_cache "xcode_derived_data" "keep_warm" "${HOME}/Library/Developer/Xcode/DerivedData" "Keep warm for fast incremental builds; clear only after Xcode/Pod upgrades or if > 6 GB." "rm -rf ~/Library/Developer/Xcode/DerivedData" 1
    scan_path_cache "core_simulator_caches" "clean_now" "${HOME}/Library/Developer/CoreSimulator/Caches" "Old simulator dyld/asset caches; safe to prune." "xcrun simctl delete unavailable && rm -rf ~/Library/Developer/CoreSimulator/Caches/*" 0
    scan_path_cache "cocoapods_cache" "keep_warm" "${HOME}/Library/Caches/CocoaPods" "CocoaPods cache; keep warm unless disk space is tight." "pod cache clean --all" 1
  fi

  PUB_CACHE_DIR="${PUB_CACHE:-${HOME}/.pub-cache}"
  [ "${OS_FAMILY}" = "windows" ] && [ -z "${PUB_CACHE:-}" ] && [ -d "${HOME}/AppData/Local/Pub/Cache" ] && PUB_CACHE_DIR="${HOME}/AppData/Local/Pub/Cache"
  scan_path_cache "flutter_pub_cache" "keep_warm" "${PUB_CACHE_DIR}" "Shared Flutter package cache; keep warm so pub get stays instant." "rm -rf \"${PUB_CACHE_DIR}\"" 1
  scan_path_cache "gradle_caches" "keep_warm" "${HOME}/.gradle/caches" "Android Gradle cache; keep warm unless corrupted or low on disk." "rm -rf ~/.gradle/caches" 1

  if [ -n "${WEB_ROOT}" ]; then
    scan_path_cache "web_vite_cache" "clean_now" "${WEB_ROOT}/node_modules/.vite" "Vite pre-bundle cache; safe to clear if dependency upgrades cause stale bundling." "rm -rf \"${WEB_ROOT}/node_modules/.vite\"" 0
  fi
fi

# Docker reclaimable space (Dev & Prod - NEVER touches Local Volumes)
if [ "${FAST}" -eq 0 ] && [ "${DOCKER_RUNNING}" -eq 1 ]; then
  DOCKER_DF_OUT="$(run_timeout 6 docker system df || true)"
  if [ -n "${DOCKER_DF_OUT}" ]; then
    DOCKER_SUMMARY="$(printf '%s\n' "${DOCKER_DF_OUT}" | awk 'NR>1 && $1 != "Local" {printf "%s %s (%s); ", $1, $4, $5}' | sed 's/; $//')"
    CLEAN_SCRIPT="./scripts/docker_clean.sh"
    [ "${MODE}" = "prod" ] && CLEAN_SCRIPT="./scripts/vps_cleanup.sh"
    add_cache "docker_reclaimable" "clean_now" "${DOCKER_SUMMARY:-check docker system df}" "Docker Engine (Images / Build Cache / Containers)" "Safe Docker prune (NEVER touches Local Volumes with DB/Garage data)." "${CLEAN_SCRIPT}"
  fi
fi

# ==============================================================================
# 7. Overall Status & Playbook
# ==============================================================================
OVERALL_STATUS="HEALTHY"
for st in "${CHECK_STATUSES[@]}"; do
  if [ "${st}" = "action" ]; then
    OVERALL_STATUS="ACTION_NEEDED"
    break
  elif [ "${st}" = "warn" ]; then
    OVERALL_STATUS="ATTENTION"
  fi
done

PB_BEFORE=()
PB_DURING=()
PB_AFTER=()

if [ "${MODE}" = "prod" ]; then
  PB_BEFORE=(
    "Check host disk/containers first: ./scripts/doctor.sh --fast"
    "Back up PostgreSQL and Garage before major migrations or upgrades: ./scripts/backup_all.sh"
  )
  PB_DURING=(
    "Run production tasks inside the deployed container cleanly (sync_iam_permissions.sh, sync_ai_prices.sh, precompile_assets.sh)."
    "NEVER run 'docker volume prune' on production - it would wipe PostgreSQL and Garage object storage."
  )
  PB_AFTER=(
    "Prune stale Coolify build layers & exited containers safely: ./scripts/vps_cleanup.sh"
    "Verify all services return healthy and solid_queue workers are processing."
  )
else
  PB_BEFORE=(
    "Check workspace readiness: ./scripts/doctor.sh --fast"
  )
  if [ "${CONSTRAINED_RAM}" -eq 1 ]; then
    PB_BEFORE+=("Stop other product Docker stacks so only ONE Core stack runs at a time on <= 16 GB RAM hosts.")
  else
    PB_BEFORE+=("Verify the active Core stack is running with ./scripts/dev.sh.")
  fi
  if [ "${OS_FAMILY}" = "macos" ]; then
    PB_BEFORE+=("Quit Docker Desktop before running sh scripts/release_ios.sh or release_android.sh so Xcode/Gradle do not swap.")
  elif [ "${OS_FAMILY}" = "windows" ] || [ "${OS_FAMILY}" = "wsl" ]; then
    PB_BEFORE+=("Run Core Docker inside WSL2 from a non-OneDrive local path (for example C:\\Dev).")
  fi

  if [ "${CONSTRAINED_RAM}" -eq 1 ]; then
    PB_DURING=("Run CI and tests sequentially (Core -> Web -> Mobile), not in parallel.")
  else
    PB_DURING=("Keep Core, Web, and Mobile test/build sessions cleanly isolated per product.")
  fi
  PB_DURING+=("Never delete DerivedData or mobile/build/ while xcodebuild or Gradle is actively running.")

  if [ "${OS_FAMILY}" = "macos" ]; then
    PB_AFTER=("scripts/release_ios.sh auto-cleans build/ios/archive & ipa and keeps only the latest 2 IPAs.")
  fi
  PB_AFTER+=(
    "Keep DerivedData, ~/.pub-cache, and ~/.gradle/caches warm between builds; clear DerivedData only after Xcode or major Pod upgrades."
    "Run ./scripts/docker_clean.sh periodically to reclaim unused images/build cache without touching DB volumes."
  )
fi

# ==============================================================================
# 8. Output Renderers (Human / AI Markdown / Pure-Bash JSON)
# ==============================================================================
if [ "${OUTPUT_FORMAT}" = "json" ]; then
  printf '{\n'
  printf '  "schema_version": "1.0",\n'
  printf '  "mode": "%s",\n' "$(json_escape "${MODE}")"
  printf '  "overall_status": "%s",\n' "$(json_escape "${OVERALL_STATUS}")"
  printf '  "host": {\n'
  printf '    "os_family": "%s",\n' "$(json_escape "${OS_FAMILY}")"
  printf '    "os_label": "%s",\n' "$(json_escape "${OS_LABEL}")"
  printf '    "arch": "%s",\n' "$(json_escape "${ARCH}")"
  printf '    "cpu_cores": %s,\n' "${CPU_CORES}"
  printf '    "ram_total_gb": "%s",\n' "$(json_escape "${RAM_TOTAL_GB}")"
  printf '    "ram_free_percent": "%s",\n' "$(json_escape "${RAM_FREE_PCT}")"
  printf '    "swap_used_gb": "%s",\n' "$(json_escape "${SWAP_USED_GB}")"
  printf '    "disk_free_gb": "%s",\n' "$(json_escape "${DISK_FREE_GB}")"
  printf '    "disk_used_percent": "%s"\n' "$(json_escape "${DISK_USED_PCT}")"
  printf '  },\n'
  printf '  "workspace": {\n'
  printf '    "product": "%s",\n' "$(json_escape "${PRODUCT}")"
  printf '    "core_root": "%s",\n' "$(json_escape "${CORE_ROOT}")"
  printf '    "web_root": "%s",\n' "$(json_escape "${WEB_ROOT}")"
  printf '    "mobile_root": "%s"\n' "$(json_escape "${MOBILE_ROOT}")"
  printf '  },\n'
  printf '  "checks": [\n'
  if [ "${#CHECK_IDS[@]}" -gt 0 ]; then
    for i in "${!CHECK_IDS[@]}"; do
      comma=","; [ "$i" -eq "$(( ${#CHECK_IDS[@]} - 1 ))" ] && comma=""
      printf '    {"id": "%s", "status": "%s", "summary": "%s"}%s\n' \
        "$(json_escape "${CHECK_IDS[$i]}")" \
        "$(json_escape "${CHECK_STATUSES[$i]}")" \
        "$(json_escape "${CHECK_SUMMARIES[$i]}")" \
        "${comma}"
    done
  fi
  printf '  ],\n'
  printf '  "caches": [\n'
  if [ "${#CACHE_IDS[@]}" -gt 0 ]; then
    for i in "${!CACHE_IDS[@]}"; do
      comma=","; [ "$i" -eq "$(( ${#CACHE_IDS[@]} - 1 ))" ] && comma=""
      printf '    {"id": "%s", "category": "%s", "size": "%s", "path": "%s", "reason": "%s", "clean_command": "%s"}%s\n' \
        "$(json_escape "${CACHE_IDS[$i]}")" \
        "$(json_escape "${CACHE_CATS[$i]}")" \
        "$(json_escape "${CACHE_SIZES[$i]}")" \
        "$(json_escape "${CACHE_PATHS[$i]}")" \
        "$(json_escape "${CACHE_REASONS[$i]}")" \
        "$(json_escape "${CACHE_CMDS[$i]}")" \
        "${comma}"
    done
  fi
  printf '  ],\n'
  printf '  "recommended_actions": [\n'
  if [ "${#ACT_TITLES[@]}" -gt 0 ]; then
    for i in "${!ACT_TITLES[@]}"; do
      comma=","; [ "$i" -eq "$(( ${#ACT_TITLES[@]} - 1 ))" ] && comma=""
      printf '    {"priority": "%s", "title": "%s", "why": "%s", "command": "%s"}%s\n' \
        "$(json_escape "${ACT_PRIOS[$i]}")" \
        "$(json_escape "${ACT_TITLES[$i]}")" \
        "$(json_escape "${ACT_WHYS[$i]}")" \
        "$(json_escape "${ACT_CMDS[$i]}")" \
        "${comma}"
    done
  fi
  printf '  ],\n'
  printf '  "playbook": {\n'
  for phase in before during after; do
    pcomma=","; [ "${phase}" = "after" ] && pcomma=""
    printf '    "%s": [\n' "${phase}"
    case "${phase}" in
      before) items=("${PB_BEFORE[@]}") ;;
      during) items=("${PB_DURING[@]}") ;;
      after)  items=("${PB_AFTER[@]}") ;;
    esac
    for i in "${!items[@]}"; do
      comma=","; [ "$i" -eq "$(( ${#items[@]} - 1 ))" ] && comma=""
      printf '      "%s"%s\n' "$(json_escape "${items[$i]}")" "${comma}"
    done
    printf '    ]%s\n' "${pcomma}"
  done
  printf '  }\n'
  printf '}\n'
  exit 0
fi

if [ "${OUTPUT_FORMAT}" = "ai" ]; then
  printf -- '### RexOne Doctor Snapshot (`%s`, mode=`%s`, status=`%s`)\n' "${PRODUCT}" "${MODE}" "${OVERALL_STATUS}"
  printf -- '- **Host**: %s (`%s`, %s cores, %s GB RAM, free RAM %s%%, swap used %s GB, disk free %s GB / %s%% used)\n' \
    "${OS_LABEL}" "${ARCH}" "${CPU_CORES}" "${RAM_TOTAL_GB}" "${RAM_FREE_PCT}" "${SWAP_USED_GB}" "${DISK_FREE_GB}" "${DISK_USED_PCT}"
  printf -- '- **Repos**: core=`%s`, web=`%s`, mobile=`%s`\n' "${CORE_ROOT}" "${WEB_ROOT:-none}" "${MOBILE_ROOT:-none}"
  printf -- '- **Checks**:\n'
  for i in "${!CHECK_IDS[@]}"; do
    printf -- '  - `%s` %s\n' "$(printf '%s' "${CHECK_STATUSES[$i]}" | tr '[:lower:]' '[:upper:]')" "${CHECK_SUMMARIES[$i]}"
  done
  if [ "${#ACT_TITLES[@]}" -gt 0 ]; then
    printf -- '- **Recommended Actions**:\n'
    for i in "${!ACT_TITLES[@]}"; do
      printf -- '  - **%s** (%s): %s -> `%s`\n' "${ACT_TITLES[$i]}" "${ACT_PRIOS[$i]}" "${ACT_WHYS[$i]}" "${ACT_CMDS[$i]}"
    done
  fi
  if [ "${#CACHE_IDS[@]}" -gt 0 ]; then
    printf -- '- **Caches**:\n'
    for i in "${!CACHE_IDS[@]}"; do
      printf -- '  - `%s` (%s): %s -> `%s`\n' "${CACHE_IDS[$i]}" "${CACHE_CATS[$i]}" "${CACHE_SIZES[$i]}" "${CACHE_CMDS[$i]}"
    done
  fi
  exit 0
fi

echo "========================================================================"
echo "REXONE WORKSPACE DOCTOR (${PRODUCT} | mode: ${MODE}) - Status: ${OVERALL_STATUS}"
echo "========================================================================"
echo "Host:   ${OS_LABEL} (${ARCH}, ${CPU_CORES} cores)"
echo "Memory: ${RAM_TOTAL_GB} GB RAM | Free: ${RAM_FREE_PCT}% | Swap used: ${SWAP_USED_GB} GB"
echo "Disk:   ${DISK_FREE_GB} GB free (${DISK_USED_PCT}% used)"
echo "Repos:  core=${CORE_ROOT}"
if [ "${MODE}" = "dev" ]; then
  echo "        web=${WEB_ROOT:-not found} | mobile=${MOBILE_ROOT:-not found}"
fi
echo ""
echo "Checks:"
for i in "${!CHECK_IDS[@]}"; do
  case "${CHECK_STATUSES[$i]}" in
    ok)     badge="[ OK ]" ;;
    warn)   badge="[WARN]" ;;
    action) badge="[ACT!]" ;;
    *)      badge="[INFO]" ;;
  esac
  echo "  ${badge} ${CHECK_SUMMARIES[$i]}"
done

if [ "${#CACHE_IDS[@]}" -gt 0 ]; then
  echo ""
  echo "Rebuildable Caches (Safe Cleanup vs Keep Warm):"
  for i in "${!CACHE_IDS[@]}"; do
    echo "  - [${CACHE_CATS[$i]}] ${CACHE_IDS[$i]}: ${CACHE_SIZES[$i]}"
    echo "    ${CACHE_REASONS[$i]}"
  done
fi

if [ "${#ACT_TITLES[@]}" -gt 0 ]; then
  echo ""
  echo "Recommended Actions:"
  for i in "${!ACT_TITLES[@]}"; do
    num="$((i + 1))"
    echo "  ${num}. (${ACT_PRIOS[$i]}) ${ACT_TITLES[$i]}"
    echo "     Why: ${ACT_WHYS[$i]}"
    echo "     Run: ${ACT_CMDS[$i]}"
  done
fi

echo ""
echo "Workflow Playbook (Before / During / After):"
echo "  BEFORE:"
for line in "${PB_BEFORE[@]}"; do echo "    - ${line}"; done
echo "  DURING:"
for line in "${PB_DURING[@]}"; do echo "    - ${line}"; done
echo "  AFTER:"
for line in "${PB_AFTER[@]}"; do echo "    - ${line}"; done
echo "========================================================================"
