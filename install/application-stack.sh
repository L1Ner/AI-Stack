#!/usr/bin/env bash
# =============================================================================
#  application-stack.sh
#  Управление сервером приложений: Host -> Edge -> Services -> Operations.
#
#  Запуск:  sudo -i
#           bash application-stack.sh
#           bash application-stack.sh --wizard
#           bash application-stack.sh --install --profile openclaw-wpp --detach
#           bash application-stack.sh --status
#
#  Слои:
#    Host      — пакеты, UFW, fail2ban, SSH, security-обновления.
#    Edge      — Caddy, TLS, SNI, домены, reconcile.
#    Services  — WPP, OpenClaw, GhostDesk и будущие сервисы.
#    Operations— статус, smoke-test, обновления, бэкапы, restore, логи.
#
#  Принципы:
#    - Caddy является инфраструктурным edge-слоем;
#    - WPP и OpenClaw — независимые сервисы;
#    - GhostDesk технически независим, логически связан с OpenClaw;
#    - секреты не хардкодятся в openclaw.json;
#    - приложения обновляются только после уведомления и проверки;
#    - security-обновления ОС — автоматически.
#
#  Документация:
#    WPP:      https://github.com/POLESNIESOVETI12/web-panel-proxy
#    OpenClaw: https://docs.openclaw.ai/
#    GhostDesk: https://github.com/YV17labs/GhostDesk
# =============================================================================
set -Eeuo pipefail

# =============================================================================
#  1. ПЕРЕМЕННЫЕ
# =============================================================================

STACK_NAME="application-stack"
STACK_PROFILE="with-wpp"          # with-wpp | without-wpp
EDGE_MODE="wpp"                    # wpp | standalone | tailscale
ENABLE_WPP="yes"
ENABLE_GHOSTDESK="yes"
# yes — использовать встроенный browser-плагин OpenClaw.
# no  — браузерные задачи идут через GhostDesk MCP, native browser отключён.
ENABLE_NATIVE_BROWSER="no"
STACK_DIR="/etc/application-stack"
SERVICES_DIR="${STACK_DIR}/services"
SECRETS_DIR="${STACK_DIR}/secrets"
VERSIONS_LOCK="${STACK_DIR}/versions.lock"
INSTALLED_ENV="${STACK_DIR}/installed.env"
UPDATES_JSON="${STACK_DIR}/updates.json"
UPDATE_CHECK_CRON="0 5 * * 1"
RUNTIME_UPDATE_ENABLED="no"
RUNTIME_UPDATE_CRON="0 6 * * 3"
UPDATE_POLICY="notify"
VERSION_POLICY="tested"             # tested | latest

OPENCLAW_DOMAIN="openclaw.example.com"
WPP_DOMAIN="pl.example.com"
DESK_DOMAIN="desk.example.com"
DESK_ACCESS_MODE="basic_auth"      # basic_auth | tailscale
DESK_BASIC_AUTH_USER="desk"
DESK_BASIC_AUTH_PASSWORD=""
DESK_CREDENTIALS_FILE="/root/desk-access.txt"
ACCESS_MODE="openclaw_auth"        # openclaw_auth | tailscale | both

WPP_VERSION="3.0.3"
CADDYFILE="/etc/caddy/Caddyfile"
ACME_EMAIL=""
WPP_ADMIN_USER="admin"
WPP_ADMIN_PASSWORD=""
WPP_INSTALL_LOG="/var/log/wpp-install.log"
WPP_CREDENTIALS_FILE="/root/wpp-install-summary.txt"
WPP_UPDATE_WRAPPER="/usr/local/bin/wpp-update-wrapper.sh"
WPP_ROLES="entry exit"
WPP_INGRESS_IP=""
WPP_EDGE_IPS=""
WPP_EXIT_SOURCE_IP=""
WPP_DOMAIN_MODE="single"
WPP_PANEL_ACCESS="tailscale"
WPP_PANEL_ALLOW_CIDRS=""
WPP_NODE_API_ALLOW_CIDRS=""
WPP_AUTO_ADD_EXIT_NODES="ask"
WPP_UPDATE_LOG="/var/log/wpp-update.log"

OPENCLAW_PORT="18789"
OPENCLAW_AGENT_NAME="main"
OPENCLAW_UPDATE_CHANNEL="stable"
OPENCLAW_UPDATE_CRON="0 5 * * 0"
OPENCLAW_UPDATE_ENABLED="no"
OPENCLAW_GATEWAY_TOKEN=""
CUSTOM_PROVIDER_ID=""
CUSTOM_BASE_URL=""
CUSTOM_MODEL_ID=""
CUSTOM_API_KEY=""
CUSTOM_COMPATIBILITY="openai"
DEFAULT_MODEL=""
FALLBACK_MODELS_JSON="[]"
TELEGRAM_BOT_TOKEN=""
TELEGRAM_ADMIN_USER_ID=""
TELEGRAM_CHAT_ID=""
TELEGRAM_DM_POLICY="pairing"
TELEGRAM_GROUP_IDS=""
TELEGRAM_GROUP_REQUIRE_MENTION="true"
GROQ_API_KEY=""
WEB_SEARCH_PROVIDER="none"
TAVILY_API_KEY=""
PERPLEXITY_API_KEY=""
BRAVE_API_KEY=""
EXA_API_KEY=""
FIRECRAWL_API_KEY=""
SEARXNG_BASE_URL=""
GHOSTDESK_MCP_PORT="3000"
GHOSTDESK_NOVNC_PORT="6080"
GHOSTDESK_IMAGE_TAG="latest"
GHOSTDESK_IMAGE="ghcr.io/yv17labs/ghostdesk:latest"
SSH_PORT=""
SSH_USER=""
SSH_DISABLE_PASSWORD_AUTH="no"
SMOKE_TEST_MODEL="yes"
CRON_TZ="Europe/Moscow"
AUTO_STEPS_FROM_ANSWERS="1 2 3 4 5 6 7 8 12 14 15 16"
STATUS_REFRESH_SECONDS="2"

OPENCLAW_USER="openclaw"
OPENCLAW_HOME="/home/${OPENCLAW_USER}/.openclaw"
OPENCLAW_PREFIX="/opt/openclaw"
OPENCLAW_BIN="/opt/openclaw/bin/openclaw"

GHOSTDESK_DATA_DIR="/opt/ghostdesk"
GHOSTDESK_UPDATE_WRAPPER="/usr/local/bin/ghostdesk-update-wrapper.sh"
GHOSTDESK_UPDATE_LOG="/var/log/ghostdesk-update.log"
GHOSTDESK_UPDATE_CRON="0 6 * * 0"
GHOSTDESK_UPDATE_ENABLED="no"
GHOSTDESK_CURRENT_IMAGE_FILE="/opt/ghostdesk/current-image.txt"
RESTIC_SCRIPT="/usr/local/bin/restic-backup.sh"
RESTIC_ENV="/etc/restic.env"
RESTIC_REPOSITORY=""
RESTIC_PASSWORD=""
RESTIC_AWS_ACCESS_KEY_ID=""
RESTIC_AWS_SECRET_ACCESS_KEY=""
RESTIC_AWS_DEFAULT_REGION="ru-central1"
RESTIC_LOG="/var/log/restic-backup.log"
UPDATE_WRAPPER="/usr/local/bin/openclaw-update-wrapper.sh"
UPDATE_LOG="/var/log/openclaw-update.log"
UPDATE_ENV="/etc/openclaw-update.env"
GATEWAY_ENV="/etc/openclaw-gateway.env"
# Root-only файл для админских скриптов (ротация, probe, уведомления апдейтера).
# Пользователь openclaw его не читает — в отличие от GATEWAY_ENV.
ADMIN_ENV="/etc/openclaw-admin.env"
AMOCRM_BASE_URL="${AMOCRM_BASE_URL:-https://pavlovagency.amocrm.ru}"
GHOSTDESK_CA_FILE="/opt/ghostdesk/tls/server.crt"
GHOSTDESK_MCP_URL="https://127.0.0.1:3000/mcp"
BACKUP_DIR="/var/backups/openclaw"
STATE_FILE="/var/lib/application-stack/state.list"

STATUS_DIR="/var/lib/application-stack"
STATUS_FILE="${STATUS_DIR}/status.json"
STATUS_LOG_DIR="/var/log/application-stack"
ANSWERS_FILE="/root/application-stack.env"
LOG_RETENTION_DAYS="7"
APT_UPGRADE="yes"
BASE_PACKAGES=(curl wget git ufw fail2ban unattended-upgrades jq openssl ca-certificates gnupg lsb-release iproute2 unzip xz-utils ncurses-bin cron python3 python3-pip python3-venv ffmpeg sqlite3 sudo tmux rclone)
APT_UPDATED=0
WPP_UPDATE_ENABLED="no"
WPP_UPDATE_CRON="30 5 * * 0"

SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}" 2>/dev/null || printf '%s' "$0")"
# Реестр провайдеров моделей (необязателен: без него работает ручной ввод)
APPSTACK_LIBDIR="$(dirname "$SCRIPT_PATH")/lib"
if [[ -f "${APPSTACK_LIBDIR}/providers.sh" ]]; then
  # shellcheck disable=SC1091
  . "${APPSTACK_LIBDIR}/providers.sh"
fi
AUTO_MODE=0
AUTO_YES=0
DETACH_MODE=0
WIZARD_MODE=0
STATUS_MODE=0
STATUS_JSON=0
RESTORE_ENV_VAR_NAME=""
RESTORE_ENV_VAR_PICK="1"
PASSTHRU_ARGS=()
RESTORE_S3_INSPECT_PATH=""
STATUS_WATCH=0
AUTO_STEPS=""
FORCE_STEPS="${FORCE_STEPS:-0}"
ACTION=""
STACK_PROFILE_CLI=""
RESTORE_MODE="none"
RESTORE_ARCHIVE=""
RESTORE_MODE_CLI=""
RESTORE_ARCHIVE_CLI=""
RESTORE_SOURCE=""
RESTORE_MERGE_CONFIG="yes"
RESTORE_MCP="yes"
RESTORE_STAGE_ROOT="/var/lib/openclaw-restore"
RESTORE_S3_ENV="/etc/openclaw-s3-restore.env"
RESTORE_S3_ENDPOINT=""
RESTORE_S3_BUCKET=""
RESTORE_S3_REGION=""
RESTORE_S3_ACCESS_KEY=""
RESTORE_S3_SECRET_KEY=""
RESTORE_S3_PREFIX="openclaw/backups"
RESTORE_S3_RUN_ID=""
RESTORE_S3_MODE="full"
RESTORE_S3_PASSPHRASE=""
RESTORE_S3_KEEP_STAGE="no"
RCLONE_BIN="${RCLONE_BIN:-$(command -v rclone 2>/dev/null || true)}"

# Workspace/runtime toolchain for OpenClaw user
# Режим службы OpenClaw:
#   user   — systemd --user + linger. Нужен, чтобы обновления из веб-интерфейса
#            сами останавливали/перезапускали Gateway и переключали release trial.
#   system — /etc/systemd/system/openclaw-gateway.service. Надёжнее для root,
#            но веб-обновление не может перезапустить system unit без root,
#            поэтому такие обновления приходится запускать вручную от root.
OPENCLAW_SERVICE_MODE="user"
OPENCLAW_SYSTEMD_UNIT="openclaw-gateway.service"
MEMORY_SEARCH_PROVIDER="none"   # none | timeweb | ollama | openai | openai-compatible | lmstudio | gemini
MEMORY_SEARCH_MODEL=""          # например timeweb/bge-m3 или bge-m3
MEMORY_SEARCH_BASE_URL=""       # для timeweb по умолчанию https://api.timeweb.ai/v1
MEMORY_SEARCH_API_KEY_ID=""     # имя секрета в store, по умолчанию TIMEWEB_AI_KEY
MEMORY_SEARCH_DIMENSIONS=""     # для timeweb/bge-m3 — 1024
MEMORY_OLLAMA_KEEP_ALIVE="5m"   # сколько держать bge-m3 в RAM после запроса
MEMORY_OLLAMA_CONTEXT_LENGTH="8192"  # нативное окно bge-m3; дефолт Ollama 4096 обрезает чанки
MEMORY_OLLAMA_TIMEOUT_SECONDS="180"    # таймаут запроса к Ollama (CPU-инференс медленный)
MEMORY_SEARCH_GGUF_FLAVOR="FP16"  # только для MEMORY_SEARCH_FALLBACK=local
MEMORY_SEARCH_GGUF_PATH=""        # по умолчанию /var/lib/openclaw/embed-models/bge-m3-${FLAVOR}.gguf
MEMORY_SEARCH_GGUF_URL=""         # по умолчанию gpustack/bge-m3-GGUF
MEMORY_SEARCH_FALLBACK="ollama-fallback"  # ollama-fallback | local | none | auto
MEMORY_REINDEX_AGENTS="main"    # каких агентов переиндексировать в step_16 (main | "main youtube" | all)
BACKUP_S3_CRON="30 3 * * *"
BACKUP_S3_PRUNE_CRON="30 4 * * *"
BACKUP_S3_KEEP="1"
MEMORY_RERANK_MODEL="timeweb/bge-reranker-v2-m3"
MEMORY_RERANK_BASE_URL="https://api.timeweb.ai/v1"
MEMORY_RERANK_API_KEY_ID="TIMEWEB_AI_KEY"
OPENCLAW_INSTALL_RUNTIME_TOOLS="yes"
OPENCLAW_UV_PYTHON_VERSION="3.15"
OPENCLAW_UV_TOOLS="yt-dlp"
OPENCLAW_PYTHON_TOOLS="telethon python-socks[asyncio] pypdf"
OPENCLAW_WORKSPACE_MCP_PACKAGE="workspace-mcp"
MIGRATION_OUTPUT_DIR="${MIGRATION_OUTPUT_DIR:-/root/openclaw-migrations}"
MIGRATION_BUNDLE="${MIGRATION_BUNDLE:-}"
MIGRATION_PASSPHRASE="${OPENCLAW_MIGRATION_PASSPHRASE:-${MIGRATION_PASSPHRASE:-}}"


# =============================================================================
#  2. ОФОРМЛЕНИЕ ИНТЕРФЕЙСА
# =============================================================================

C_RESET=""; C_BOLD=""; C_DIM=""; C_BLUE=""; C_CYAN=""
C_GREEN=""; C_YELLOW=""; C_RED=""; C_MAGENTA=""; C_WHITE=""; C_BORDER=""
UI_WIDTH=80; UI_INNER=76; UI_HEIGHT=24; UI_DRAWN_LINES=0; UI_UNICODE=1
UI_TL="+"; UI_TR="+"; UI_BL="+"; UI_BR="+"; UI_ML="+"; UI_MR="+"
UI_H="-"; UI_V="|"; UI_MARK_DONE="[x]"; UI_MARK_NEXT="[>]"; UI_MARK_TODO="[ ]"
UI_BAR_FILL="#"; UI_BAR_EMPTY="-"; UI_ARROW="->"; UI_BULLET="*"

log()  { printf '\n%b[%s]%b %s\n' "${C_BOLD}${C_BLUE}" "$(date +%H:%M:%S)" "$C_RESET" "$*"; }
warn() { printf '%b[WARN]%b %s\n' "${C_BOLD}${C_YELLOW}" "$C_RESET" "$*"; }
ok()   { printf '%b[ OK ]%b %s\n' "${C_BOLD}${C_GREEN}" "$C_RESET" "$*"; }
die()  { printf '%b[FATAL]%b %s\n' "${C_BOLD}${C_RED}" "$C_RESET" "$*" >&2; exit 1; }

pause() {
  (( AUTO_MODE )) && return 0
  local msg="${1:-Нажми Enter, чтобы продолжить...}"
  printf '\n%b>>> %s%b\n' "${C_BOLD}${C_GREEN}" "$msg" "$C_RESET"
  read -r -p "" _ || true
}

setup_ui() {
  local colors=0 charmap=""
  if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]; then
    colors=$(tput colors 2>/dev/null || echo 0)
    if [[ "$colors" =~ ^[0-9]+$ ]] && (( colors >= 8 )); then
      C_RESET=$'\033[0m'
      C_BOLD=$'\033[1m'
      C_DIM=$'\033[2m'
      C_BLUE=$'\033[34m'
      C_CYAN=$'\033[36m'
      C_GREEN=$'\033[32m'
      C_YELLOW=$'\033[33m'
      C_RED=$'\033[31m'
      C_MAGENTA=$'\033[35m'
      C_WHITE=$'\033[37m'
      C_BORDER=$'\033[90m'
    fi
  fi

  charmap=$(locale charmap 2>/dev/null || true)
  if [[ "$charmap" =~ [Uu][Tt][Ff]-?8 ]] || \
     [[ "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" =~ [Uu][Tt][Ff]-?8 ]]; then
    UI_UNICODE=1
    UI_TL="╭"; UI_TR="╮"; UI_BL="╰"; UI_BR="╯"; UI_ML="├"; UI_MR="┤"
    UI_H="─"; UI_V="│"
    UI_MARK_DONE="✓"; UI_MARK_NEXT="→"; UI_MARK_TODO="○"
    UI_BAR_FILL="█"; UI_BAR_EMPTY="░"; UI_ARROW="→"; UI_BULLET="·"
  else
    UI_UNICODE=0
  fi
}

ui_width_init() {
  local cols="${COLUMNS:-}" rows="${LINES:-}"
  if [[ -t 1 ]]; then
    [[ "$cols" =~ ^[0-9]+$ ]] || cols=$(tput cols 2>/dev/null || echo 80)
    [[ "$rows" =~ ^[0-9]+$ ]] || rows=$(tput lines 2>/dev/null || echo 24)
  fi
  [[ "$cols" =~ ^[0-9]+$ ]] || cols=80
  [[ "$rows" =~ ^[0-9]+$ ]] || rows=24
  (( cols < 60 )) && cols=60
  (( rows < 12 )) && rows=12
  UI_WIDTH=$(( cols > 2 ? cols - 2 : 80 ))
  UI_HEIGHT=$rows
  UI_INNER=$(( UI_WIDTH - 4 ))
}

UI_ALT_SCREEN=0
ui_alt_enter() {
  [[ -t 1 ]] || return 0
  if command -v tput >/dev/null 2>&1 && tput smcup 2>/dev/null; then
    UI_ALT_SCREEN=1
    trap 'ui_alt_exit' EXIT
  fi
}
ui_alt_exit() {
  (( UI_ALT_SCREEN )) || return 0
  command -v tput >/dev/null 2>&1 && tput rmcup 2>/dev/null || true
  UI_ALT_SCREEN=0
}

ui_clear() {
  UI_DRAWN_LINES=0
  if [[ -t 1 && -z "${NO_CLEAR_SCREEN:-}" ]]; then
    if command -v tput >/dev/null 2>&1; then
      tput clear 2>/dev/null || printf '\033[2J\033[H'
    else
      printf '\033[2J\033[H'
    fi
  fi
  ui_width_init
}

ui_repeat() {
  local ch="$1" n="$2" out="" i
  for (( i=0; i<n; i++ )); do out+="$ch"; done
  printf '%s' "$out"
}

ui_top()    { UI_DRAWN_LINES=$((UI_DRAWN_LINES + 1)); printf '%s%s%s%s%s\n' "$C_BORDER" "$UI_TL" "$(ui_repeat "$UI_H" $((UI_WIDTH - 2)))" "$UI_TR" "$C_RESET"; }
ui_sep()    { UI_DRAWN_LINES=$((UI_DRAWN_LINES + 1)); printf '%s%s%s%s%s\n' "$C_BORDER" "$UI_ML" "$(ui_repeat "$UI_H" $((UI_WIDTH - 2)))" "$UI_MR" "$C_RESET"; }
ui_bottom() { UI_DRAWN_LINES=$((UI_DRAWN_LINES + 1)); printf '%s%s%s%s%s\n' "$C_BORDER" "$UI_BL" "$(ui_repeat "$UI_H" $((UI_WIDTH - 2)))" "$UI_BR" "$C_RESET"; }
ui_fill_bottom() {
  [[ -t 1 ]] || return 0
  local pad=$(( UI_HEIGHT - UI_DRAWN_LINES - 1 ))
  (( pad > 0 )) || return 0
  local i
  for ((i=0; i<pad; i++)); do printf '\n'; done
  UI_DRAWN_LINES=$((UI_HEIGHT - 1))
}

ui_row() {
  UI_DRAWN_LINES=$((UI_DRAWN_LINES + 1))
  local plain="$1" color="${2:-$C_WHITE}" len pad
  len=${#plain}
  if (( len > UI_INNER )); then
    plain="${plain:0:UI_INNER}"
    len=$UI_INNER
  fi
  pad=$(( UI_INNER - len ))
  printf '%s%s%s %s%s' "$C_BORDER" "$UI_V" "$C_RESET" "$color" "$plain"
  printf '%*s' "$pad" ''
  printf '%s %s%s%s\n' "$C_RESET" "$C_BORDER" "$UI_V" "$C_RESET"
}

ui_row_lr() {
  local left="$1" right="$2" color="${3:-$C_WHITE}" avail gap
  if (( ${#left} > UI_INNER )); then left="${left:0:UI_INNER}"; fi
  avail=$(( UI_INNER - ${#left} - 1 ))
  (( avail < 1 )) && avail=1
  if (( ${#right} > avail )); then right="${right:0:avail}"; fi
  gap=$(( UI_INNER - ${#left} - ${#right} ))
  (( gap < 1 )) && gap=1
  ui_row "${left}$(printf '%*s' "$gap" '')${right}" "$color"
}


ui_menu() {
  local title="$1" subtitle="${2:-}"
  shift 2 || true
  ui_clear
  echo
  ui_top
  ui_row "  ${title}" "${C_BOLD}${C_CYAN}"
  [[ -z "$subtitle" ]] || ui_row "  ${subtitle}" "$C_DIM"
  ui_sep
  local line
  for line in "$@"; do
    if [[ -z "$line" ]]; then
      ui_sep
    else
      ui_row "  ${line}" "$C_WHITE"
    fi
  done
  ui_bottom
  ui_fill_bottom
}

ui_ask() {
  local label="$1"
  printf '  %b%s%b ' "${C_BOLD}${C_CYAN}" "$label" "$C_RESET"
}

# =============================================================================
#  2b. SPINNER И STATUS
# =============================================================================

SPIN_PID=""

spin_start() {
  local msg="${1:-Выполняется}"
  spin_stop
  if [[ ! -t 2 ]]; then
    printf '%s...\n' "$msg" >&2
    return 0
  fi
  (
    local -a frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏) i=0 started=$SECONDS
    while kill -0 "$$" 2>/dev/null; do
      printf '\r  %s %s %ss' "${frames[i % ${#frames[@]}]}" "$msg" "$((SECONDS - started))" >&2
      i=$((i + 1))
      sleep 0.1
    done
  ) &
  SPIN_PID=$!
}

spin_stop() {
  [[ -n "$SPIN_PID" ]] || return 0
  kill "$SPIN_PID" 2>/dev/null || true
  wait "$SPIN_PID" 2>/dev/null || true
  SPIN_PID=""
  [[ -t 2 ]] && printf '\r\033[K' >&2
  return 0
}

status_init() {
  mkdir -p "$STATUS_DIR" "$STATUS_LOG_DIR"
  chmod 700 "$STATUS_DIR" "$STATUS_LOG_DIR" 2>/dev/null || true
  if [[ ! -f "$STATUS_FILE" ]]; then
    if command -v jq >/dev/null 2>&1; then
      jq -n --arg run "$(date +%Y%m%d-%H%M%S)" --arg started "$(date +%Y-%m-%dT%H:%M:%S%z)" \
        '{run_id:$run, started_at:$started, updated_at:$started, current_step:null, mode:"manual", steps:{}}' \
        > "$STATUS_FILE"
    else
      printf '{"run_id":"%s","started_at":"%s","updated_at":"%s","steps":{}}\n' \
        "$(date +%Y%m%d-%H%M%S)" "$(date +%Y-%m-%dT%H:%M:%S%z)" "$(date +%Y-%m-%dT%H:%M:%S%z)" > "$STATUS_FILE"
    fi
    chmod 600 "$STATUS_FILE"
  fi
}

status_set_mode() {
  status_init
  command -v jq >/dev/null 2>&1 || return 0
  local tmp mode="$1"
  tmp=$(mktemp)
  jq --arg mode "$mode" --arg now "$(date +%Y-%m-%dT%H:%M:%S%z)" '.mode=$mode | .updated_at=$now' "$STATUS_FILE" > "$tmp" \
    && mv "$tmp" "$STATUS_FILE" || rm -f "$tmp"
}

status_step_start() {
  local n="$1" name="$2"
  status_init
  command -v jq >/dev/null 2>&1 || return 0
  local tmp
  tmp=$(mktemp)
  local logfile="${STATUS_LOG_DIR}/$(printf '%02d' "$n")-${name// /_}.log"
  mkdir -p "$STATUS_LOG_DIR"
  printf '[%s] START step %s: %s
' "$(date +%Y-%m-%dT%H:%M:%S%z)" "$n" "$name" >> "$logfile"
  jq --arg n "$n" --arg name "$name" --arg now "$(date +%Y-%m-%dT%H:%M:%S%z)" --arg epoch "$(date +%s)" --arg log "$logfile" '
    .updated_at=$now |
    .current_step=($n|tonumber) |
    .steps[$n] = ((.steps[$n] // {}) + {name:$name,status:"running",started_at:$now,started_epoch:($epoch|tonumber),finished_at:null,finished_epoch:null,message:"",duration_seconds:null,log:$log})
  ' "$STATUS_FILE" > "$tmp" && mv "$tmp" "$STATUS_FILE" || rm -f "$tmp"
}

status_step_finish() {
  local n="$1" state="$2" msg="${3:-}"
  status_init
  command -v jq >/dev/null 2>&1 || return 0
  local tmp
  tmp=$(mktemp)
  local logfile
  logfile=$(jq -r --arg n "$n" '.steps[$n].log // empty' "$STATUS_FILE" 2>/dev/null || true)
  [[ -n "$logfile" ]] && printf '[%s] END step %s: %s %s
' "$(date +%Y-%m-%dT%H:%M:%S%z)" "$n" "$state" "$msg" >> "$logfile"
  jq --arg n "$n" --arg state "$state" --arg msg "$msg" --arg now "$(date +%Y-%m-%dT%H:%M:%S%z)" --arg epoch "$(date +%s)" '
    .updated_at=$now |
    .steps[$n] = ((.steps[$n] // {}) + {status:$state,finished_at:$now,finished_epoch:($epoch|tonumber),message:$msg})
    | .steps[$n].duration_seconds = (
        if (.steps[$n].started_epoch | type) == "number" then
          (($epoch|tonumber) - .steps[$n].started_epoch)
        else null end
      )
  ' "$STATUS_FILE" > "$tmp" && mv "$tmp" "$STATUS_FILE" || rm -f "$tmp"
}

status_step_skip() {
  local n="$1"
  status_init
  command -v jq >/dev/null 2>&1 || return 0
  local tmp
  tmp=$(mktemp)
  jq --arg n "$n" --arg now "$(date +%Y-%m-%dT%H:%M:%S%z)" '
    .updated_at=$now |
    .steps[$n] = ((.steps[$n] // {}) + {status:"skipped",finished_at:$now,message:"уже выполнено"})
  ' "$STATUS_FILE" > "$tmp" && mv "$tmp" "$STATUS_FILE" || rm -f "$tmp"
}

status_print() {
  ui_width_init
  if [[ ! -f "$STATUS_FILE" ]] || ! command -v jq >/dev/null 2>&1; then
    echo "Статус установки пока недоступен: нет ${STATUS_FILE} или не установлен jq."
    return 1
  fi
  if (( STATUS_JSON )); then
    cat "$STATUS_FILE"
    return 0
  fi

  local run started mode current total done_count percent n name state duration marks line color
  run=$(jq -r '.run_id // "?"' "$STATUS_FILE")
  started=$(jq -r '.started_at // "?"' "$STATUS_FILE")
  mode=$(jq -r '.mode // "manual"' "$STATUS_FILE")
  current=$(jq -r '.current_step // empty' "$STATUS_FILE")
  total=13
  done_count=$(jq '[.steps[] | select(.status=="ok")] | length' "$STATUS_FILE")
  percent=$(( done_count * 100 / total ))

  local bar_width=28 filled bar
  filled=$(( done_count * bar_width / total ))
  bar="$(ui_repeat "$UI_BAR_FILL" "$filled")$(ui_repeat "$UI_BAR_EMPTY" $((bar_width - filled)))"

  local -a names=(
    "База ОС" "Web Panel Proxy" "OpenClaw" "systemd unit" "Обновление OpenClaw"
    "Caddy reverse proxy" "Docker" "GhostDesk" "clawstash" "restic"
    "Провайдеры моделей" "Groq Whisper" "MCP-серверы"
  )

  echo
  ui_top
  ui_row_lr "  Статус установки" "run: ${run}" "${C_BOLD}${C_CYAN}"
  ui_row "  Начат: ${started} ${UI_BULLET} режим: ${mode}" "$C_DIM"
  ui_sep
  for n in $(seq 1 13); do
    state=$(jq -r --arg n "$n" '.steps[$n].status // "pending"' "$STATUS_FILE")
    name="${names[$((n-1))]}"
    duration=""
    color="$C_DIM"
    if [[ "$state" == "running" && -n "$current" && "$n" == "$current" ]]; then
      marks="${UI_MARK_NEXT}"; duration="сейчас"; color="$C_YELLOW"
    else
      case "$state" in
        ok) marks="$UI_MARK_DONE"; duration=$(jq -r --arg n "$n" '.steps[$n].duration_seconds // empty | if . then "\(.)s" else "" end' "$STATUS_FILE"); color="$C_GREEN" ;;
        failed) marks="✗"; duration="ошибка"; color="$C_RED" ;;
        skipped) marks="—"; duration="пропущен"; color="$C_DIM" ;;
        running) marks="…"; duration="запущен"; color="$C_YELLOW" ;;
        *) marks="$UI_MARK_TODO" ;;
      esac
    fi
    line=$(printf '  %s %2d  %-27s %s' "$marks" "$n" "$name" "$duration")
    ui_row "$line" "$color"
  done
  ui_sep
  ui_row_lr "  Прогресс  ${bar}" "${percent}%  (${done_count}/16)" "$C_MAGENTA"
  local failed_step current_log
  failed_step=$(jq -r '[.steps | to_entries[] | select(.value.status=="failed") | .key] | first // empty' "$STATUS_FILE")
  if [[ -n "$failed_step" ]]; then
    ui_row "  Ошибка на шаге ${failed_step}: $(jq -r --arg n "$failed_step" '.steps[$n].message // "смотри лог"' "$STATUS_FILE")" "$C_RED"
  fi
  if [[ -n "$current" ]]; then
    current_log=$(jq -r --arg n "$current" '.steps[$n].log // empty' "$STATUS_FILE" 2>/dev/null || true)
    [[ -z "$current_log" ]] || ui_row "  Лог: ${current_log}" "$C_DIM"
  fi
  ui_bottom
  echo
}

status_watch() {
  while true; do
    clear 2>/dev/null || printf '\033[2J\033[H'
    status_print || return 1
    local current
    current=$(jq -r '.current_step // empty' "$STATUS_FILE" 2>/dev/null || true)
    printf '  Обновление каждые %ss · Ctrl+C — выход' "${STATUS_REFRESH_SECONDS:-2}"
    sleep "${STATUS_REFRESH_SECONDS:-2}"
  done
}

# =============================================================================
#  2c. CLI, ANSWERS И WIZARD
# =============================================================================

show_cli_help() {
  cat <<'HELP'
application-stack.sh — Application Stack: Host, Caddy, OpenClaw, WPP, GhostDesk

  bash application-stack.sh
      интерактивное меню

  bash application-stack.sh --wizard [--answers FILE]
      заполнить/обновить answers-файл

  bash application-stack.sh --install [--profile with-wpp|without-wpp] [--detach]
      установить выбранный профиль

  bash application-stack.sh --host
      настроить Host-слой

  bash application-stack.sh --edge
      установить/проверить Caddy edge

  bash application-stack.sh --update-check
  bash application-stack.sh --update-plan
  bash application-stack.sh --versions
      проверка обновлений и версии

  bash application-stack.sh --runtime-update
      обновить uv-tools, pip-пакеты и плагины OpenClaw
      (часть шагов выполняется от пользователя openclaw)

  bash application-stack.sh --mcp-oauth-guide
      инструкция для MCP OAuth без Dynamic Client Registration

  bash application-stack.sh --memory-fallback-test
      проверить fallback embeddings одним probe-запросом (без переиндексации)

  bash application-stack.sh --rerank-setup
      проверить /rerank у Timeweb и зарегистрировать реранкер как провайдера

  bash application-stack.sh --env-audit
      показать, какие переменные из /etc/openclaw-gateway.env можно убрать
      (секреты, покрытые SecretRef в secrets store)

  bash application-stack.sh --harden-env
      убрать такие переменные из env-файла с проверкой health и откатом

  bash application-stack.sh --cleanup-leftovers
      удалить оставшиеся после ручных restore копии state и env-снимки

  bash application-stack.sh --mcp-secret-audit
      найти inline-секреты в mcp.servers.*.headers (SecretRef туда не пишется)

  bash application-stack.sh --harden-secrets-dir
      привести ~openclaw/.secrets к 0700/0600 и показать содержимое

  bash application-stack.sh --old-platform-scan
      найти следы старой платформы (IP прокси/хоста) в /etc и ~openclaw

  bash application-stack.sh --purge-old-platform
      убрать мёртвые артефакты старой платформы в карантин /var/lib/openclaw-purge

  bash application-stack.sh --skill-env-harden
      привести ~openclaw/.openclaw/skill-env к 0600 и показать имена переменных

  bash application-stack.sh --skills-old-platform-fix
      отключить скиллы, которые тянут инструкции с мёртвого хоста

  bash application-stack.sh --vkusvill-health
      проверить, жив ли локальный прокси VkusVill MCP

  bash application-stack.sh --vkusvill-proxy-install
      поставить прокси VkusVill как systemd-сервис и убрать cron-watchdog

  bash application-stack.sh --amocrm-token-check
      проверить long-lived токен amoCRM: права, JWT aud/exp (без печати токена)

  bash application-stack.sh --config-env-check
      сверить ${VAR}-ссылки в openclaw.json с окружением Gateway

  bash application-stack.sh --restore-env-var NAME [N]
      восстановить переменную в /etc/openclaw-gateway.env из env-бэкапа №N

  bash application-stack.sh --ghostdesk-token-check
      проверить, принимает ли GhostDesk MCP текущий GHOSTDESK_MCP_TOKEN

  bash application-stack.sh --ghostdesk-token-recover
      перебрать токены из бэкапов и записать тот, который GhostDesk принимает

  bash application-stack.sh --ghostdesk-token-sync
      взять GHOSTDESK_AUTH__TOKEN из контейнера ghostdesk и записать в env Gateway

  bash application-stack.sh --ghostdesk-token-rotate
      полная ротация: новый токен -> env контейнера -> пересоздание -> OpenClaw

  bash application-stack.sh --ghostdesk-token-status
      состояние токена: длина, совпадение env/контейнер, дата создания (без значений)

  bash application-stack.sh --backup-env-init
      создать /etc/openclaw-s3-backup.env (root:root 0600, ввод без эха)

  bash application-stack.sh --backup-env-check
      проверить env-файл S3 и доступ к бакету (значения не раскрываются)

  bash application-stack.sh --backup-passphrase-set
      задать пароль архивов вручную (ввод без эха)

  bash application-stack.sh --backup-passphrase-generate
      сгенерировать случайный пароль, записать в backup/restore env и показать один раз

  bash application-stack.sh --backup-passphrase-show
      показать текущий пароль архивов (root-only) для копирования в менеджер паролей

  bash application-stack.sh --backup-passphrase-verify [RUN_ID]
      сверить пароль с отпечатком в manifest (по умолчанию последний run)

  bash application-stack.sh --backup-s3-run [аргументы openclaw-s3-backup.sh]
      запустить S3 backup от пользователя openclaw

  bash application-stack.sh --backup-s3-schedule
      поставить ежедневный cron для S3 backup (BACKUP_S3_CRON)

  bash application-stack.sh --backup-s3-list
      список run_id в S3

  bash application-stack.sh --backup-s3-prune [--keep N] [--dry-run] [--yes]
      удалить старые бэкапы, оставив последние N (по умолчанию 1)

  bash application-stack.sh --env-perms-check
      проверить и исправить права /etc/openclaw-gateway.env и admin env

  bash application-stack.sh --service-mode user|system
      переключить режим службы OpenClaw.
      user   — обновления из веб-интерфейса работают штатно (рекомендуется);
      system — system unit, обновления запускаются вручную от root.

  openclaw-agent [args]
      запустить OpenClaw CLI от пользователя openclaw из root-терминала

  bash application-stack.sh --migrate-export [--migrate-output DIR]
      экспортировать OpenClaw в зашифрованный migration-bundle

  bash application-stack.sh --migrate-import FILE
      импортировать OpenClaw из migration-bundle

  bash application-stack.sh --status [--json|--watch]
  bash application-stack.sh --restore-archive FILE
  bash application-stack.sh --restore-dir DIR
      статус и восстановление OpenClaw

  bash application-stack.sh --restore-s3 RUN_ID [--restore-s3-mode full|data|config|sqlite|secrets|staging]
      восстановление OpenClaw из S3-бэкапа openclaw-s3-backup.sh

  Параметры S3:
    --restore-s3-prefix PREFIX   prefix в bucket (по умолчанию openclaw/backups)
    --restore-s3-env FILE        env-файл S3 (по умолчанию /etc/openclaw-s3-restore.env)
    --restore-s3-keep-stage      сохранить staging-каталог

  bash application-stack.sh --restore-s3-inspect [PATH]
      показать содержимое последнего staging-restore и проверить SQLite

  bash application-stack.sh --restore-s3-cleanup
      удалить staging-каталоги (live не затрагивается)

Параметры:
  --answers FILE    answers-файл
  --profile NAME    with-wpp | without-wpp
  --with-wpp        установить вместе с WPP
  --without-wpp     установить без WPP
  --detach          запустить выполнение в tmux
  --yes             подтверждать безопасные вопросы
HELP
}

parse_cli() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --answers) ANSWERS_FILE="${2:?--answers требует путь}"; shift 2 ;;
      --install) ACTION="install"; AUTO_MODE=1; AUTO_YES=1; shift ;;
      --host) ACTION="host"; shift ;;
      --edge) ACTION="edge"; shift ;;
      --update-check) ACTION="update-check"; shift ;;
      --runtime-update) ACTION="runtime-update"; shift ;;
      --mcp-oauth-guide) ACTION="mcp-oauth-guide"; shift ;;
      --memory-fallback-test) ACTION="memory-fallback-test"; shift ;;
      --rerank-setup) ACTION="rerank-setup"; shift ;;
      --env-audit) ACTION="env-audit"; shift ;;
      --harden-env) ACTION="harden-env"; shift ;;
      --cleanup-leftovers) ACTION="cleanup-leftovers"; shift ;;
      --mcp-secret-audit) ACTION="mcp-secret-audit"; shift ;;
      --harden-secrets-dir) ACTION="harden-secrets-dir"; shift ;;
      --old-platform-scan) ACTION="old-platform-scan"; shift ;;
      --purge-old-platform) ACTION="purge-old-platform"; shift ;;
      --skill-env-harden) ACTION="skill-env-harden"; shift ;;
      --skills-old-platform-fix) ACTION="skills-old-platform-fix"; shift ;;
      --vkusvill-health) ACTION="vkusvill-health"; shift ;;
      --vkusvill-proxy-install) ACTION="vkusvill-proxy-install"; shift ;;
      --amocrm-token-check) ACTION="amocrm-token-check"; shift ;;
      --config-env-check) ACTION="config-env-check"; shift ;;
      --ghostdesk-token-check) ACTION="ghostdesk-token-check"; shift ;;
      --ghostdesk-token-recover) ACTION="ghostdesk-token-recover"; shift ;;
      --ghostdesk-token-sync) ACTION="ghostdesk-token-sync"; shift ;;
      --ghostdesk-token-rotate) ACTION="ghostdesk-token-rotate"; shift ;;
      --ghostdesk-token-status) ACTION="ghostdesk-token-status"; shift ;;
      --backup-env-init) ACTION="backup-env-init"; shift ;;
      --backup-env-check) ACTION="backup-env-check"; shift ;;
      --backup-passphrase-set) ACTION="backup-passphrase-set"; shift ;;
      --backup-passphrase-generate) ACTION="backup-passphrase-generate"; shift ;;
      --backup-passphrase-show) ACTION="backup-passphrase-show"; shift ;;
      --backup-passphrase-verify) ACTION="backup-passphrase-verify"; shift ;;
      --backup-s3-run)
        ACTION="backup-s3-run"
        shift
        PASSTHRU_ARGS=("$@")
        set --
        ;;
      --backup-s3-schedule) ACTION="backup-s3-schedule"; shift ;;
      --backup-s3-list) ACTION="backup-s3-list"; shift ;;
      --backup-s3-prune)
        ACTION="backup-s3-prune"
        shift
        # Всё дальнейшее — аргументы для openclaw-s3-backup.sh --prune.
        PASSTHRU_ARGS=("$@")
        set --
        ;;
      --env-perms-check) ACTION="env-perms-check"; shift ;;
      --restore-env-var)
        ACTION="restore-env-var"
        RESTORE_ENV_VAR_NAME="${2:?--restore-env-var требует имя переменной}"
        shift 2
        if [[ "${1:-}" =~ ^[0-9]+$ ]]; then RESTORE_ENV_VAR_PICK="$1"; shift; fi
        ;;
      --service-mode) OPENCLAW_SERVICE_MODE="${2:?--service-mode требует user|system}"; OPENCLAW_SERVICE_MODE_CLI="$OPENCLAW_SERVICE_MODE"; shift 2 ;;
      --update-plan) ACTION="update-plan"; shift ;;
      --versions) ACTION="versions"; shift ;;
      --versions-sync) ACTION="versions-sync"; shift ;;
      --profile) STACK_PROFILE="${2:?--profile требует имя}"; STACK_PROFILE_CLI="$STACK_PROFILE"; shift 2 ;;
      --with-wpp) ENABLE_WPP="yes"; STACK_PROFILE="with-wpp"; STACK_PROFILE_CLI="with-wpp"; shift ;;
      --without-wpp) ENABLE_WPP="no"; STACK_PROFILE="without-wpp"; STACK_PROFILE_CLI="without-wpp"; shift ;;
      --auto) AUTO_MODE=1; AUTO_YES=1; shift ;;
      --auto-step|--step)
        AUTO_MODE=1; AUTO_YES=1
        AUTO_STEPS+=" ${2:?--auto-step требует номер шага}"; shift 2 ;;
      --wizard) WIZARD_MODE=1; shift ;;
      --status) STATUS_MODE=1; shift ;;
      --json) STATUS_JSON=1; shift ;;
      --watch) STATUS_WATCH=1; shift ;;
      --detach) DETACH_MODE=1; shift ;;
      --restore-archive) RESTORE_MODE="openclaw_archive"; RESTORE_ARCHIVE="${2:?--restore-archive требует путь}"; RESTORE_MODE_CLI="openclaw_archive"; RESTORE_ARCHIVE_CLI="$RESTORE_ARCHIVE"; shift 2 ;;
      --restore-dir) RESTORE_MODE="openclaw_dir"; RESTORE_ARCHIVE="${2:?--restore-dir требует путь}"; RESTORE_MODE_CLI="openclaw_dir"; RESTORE_ARCHIVE_CLI="$RESTORE_ARCHIVE"; shift 2 ;;
      --restore-s3) RESTORE_MODE="s3"; RESTORE_S3_RUN_ID="${2:?--restore-s3 требует RUN_ID}"; shift 2 ;;
      --restore-s3-mode) RESTORE_S3_MODE="${2:?--restore-s3-mode требует full|data|config|sqlite|staging}"; shift 2 ;;
      --restore-s3-prefix) RESTORE_S3_PREFIX="${2:?--restore-s3-prefix требует путь}"; shift 2 ;;
      --restore-s3-env) RESTORE_S3_ENV="${2:?--restore-s3-env требует путь}"; shift 2 ;;
      --restore-s3-keep-stage) RESTORE_S3_KEEP_STAGE="yes"; shift ;;
      --restore-s3-inspect)
        ACTION="restore-s3-inspect"
        if [[ -n "${2:-}" && "${2:-}" != --* ]]; then RESTORE_S3_INSPECT_PATH="$2"; shift; fi
        shift
        ;;
      --restore-s3-cleanup) ACTION="restore-s3-cleanup"; shift ;;
      --migrate-export) ACTION="migrate-export"; shift ;;
      --migrate-import) ACTION="migrate-import"; MIGRATION_BUNDLE="${2:?--migrate-import требует путь к архиву}"; shift 2 ;;
      --migrate-output) MIGRATION_OUTPUT_DIR="${2:?--migrate-output требует путь}"; shift 2 ;;
      --yes) AUTO_YES=1; shift ;;
      -h|--help) show_cli_help; exit 0 ;;
      *) die "Неизвестный аргумент: $1" ;;
    esac
  done
}

# Answers-файл исполняется через source. Значение с пробелом без кавычек
# превращается в команду: "WPP_ROLES=entry exit" выполнит exit и установка
# молча завершится с кодом 0, ничего не сделав. Проверяем до source.
answers_validate() {
  local f="${1:-$ANSWERS_FILE}" line n=0 bad=0 key val
  [[ -f "$f" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    n=$((n + 1))
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    if [[ ! "$line" =~ ^[A-Z_][A-Z0-9_]*= ]]; then
      warn "answers:${n}: не похоже на KEY=VALUE — строка будет выполнена как команда"
      warn "  ${line}"
      bad=$((bad + 1))
      continue
    fi
    key="${line%%=*}"
    val="${line#*=}"
    if [[ "$val" == *[[:space:]]* && "$val" != \"*\" && "$val" != \'*\' ]]; then
      warn "answers:${n}: значение с пробелом не в кавычках"
      warn "  было:   ${line}"
      warn "  надо:   ${key}=\"${val}\""
      bad=$((bad + 1))
    fi
  done < "$f"
  if (( bad > 0 )); then
    die "Answers-файл ${f}: ${bad} небезопасных строк. Исправь и повтори."
  fi
}

load_answers() {
  [[ -f "$ANSWERS_FILE" ]] || die "Answers-файл не найден: ${ANSWERS_FILE}"
  answers_validate "$ANSWERS_FILE"
  # shellcheck disable=SC1090
  set -a
  source "$ANSWERS_FILE"
  set +a
  [[ -n "${TELEGRAM_CHAT_ID:-}" ]] || TELEGRAM_CHAT_ID="${TELEGRAM_ADMIN_USER_ID:-}"
  [[ -n "${SSH_PORT:-}" ]] || SSH_PORT=$(detect_ssh_port)
  if [[ -n "${RESTORE_MODE_CLI:-}" ]]; then
    RESTORE_MODE="$RESTORE_MODE_CLI"
    RESTORE_ARCHIVE="$RESTORE_ARCHIVE_CLI"
  fi
  [[ -z "${STACK_PROFILE_CLI:-}" ]] || STACK_PROFILE="$STACK_PROFILE_CLI"
  [[ -n "${OPENCLAW_GATEWAY_PORT:-}" ]] && OPENCLAW_PORT="$OPENCLAW_GATEWAY_PORT"
  normalize_stack_profile
  GHOSTDESK_IMAGE="ghcr.io/yv17labs/ghostdesk:${GHOSTDESK_IMAGE_TAG:-latest}"
}

detect_ssh_port() {
  local port=""
  if [[ -n "${SSH_CONNECTION:-}" ]]; then
    port=$(awk '{print $4}' <<<"$SSH_CONNECTION")
  fi
  if [[ -z "$port" ]] && command -v sshd >/dev/null 2>&1; then
    port=$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}')
  fi
  printf '%s\n' "${port:-22}"
}

detect_ssh_user() {
  if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
    printf '%s\n' "$SUDO_USER"
  elif [[ -n "${SSH_CONNECTION:-}" ]]; then
    who am i 2>/dev/null | awk '{print $1}' | head -n1
  else
    id -un
  fi
}

answer_write() {
  local key="$1" value="$2"
  printf '%s=%q\n' "$key" "$value" >> "$ANSWERS_TMP"
}

save_answers_var() {
  local key="$1" value="$2" tmp
  mkdir -p "$(dirname "$ANSWERS_FILE")"
  tmp=$(mktemp)
  if [[ -f "$ANSWERS_FILE" ]]; then
    grep -v "^${key}=" "$ANSWERS_FILE" > "$tmp" 2>/dev/null || true
  fi
  printf '%s=%q\n' "$key" "$value" >> "$tmp"
  chmod 600 "$tmp"
  mv "$tmp" "$ANSWERS_FILE"
}

step_required_vars() {
  case "$1" in
    2) printf '%s\n' ACME_EMAIL WPP_ADMIN_USER ;;
    10) printf '%s\n' RESTIC_REPOSITORY RESTIC_PASSWORD RESTIC_AWS_ACCESS_KEY_ID RESTIC_AWS_SECRET_ACCESS_KEY ;;
    *) return 0 ;;
  esac
}

ask_answer_var() {
  local var="$1" ans=""
  case "$var" in
    ACME_EMAIL) read -r -p "ACME email: " ans || true ;;
    WPP_ADMIN_USER) read -r -p "Логин администратора WPP [admin]: " ans || true; ans="${ans:-admin}" ;;
    CUSTOM_PROVIDER_ID) read -r -p "ID провайдера [custom]: " ans || true; ans="${ans:-custom}" ;;
    CUSTOM_BASE_URL) read -r -p "Base URL провайдера (https://.../v1): " ans || true ;;
    CUSTOM_MODEL_ID) read -r -p "ID основной модели: " ans || true ;;
    CUSTOM_API_KEY) read -r -s -p "API key провайдера: " ans || true; echo ;;
    RESTIC_REPOSITORY) read -r -p "RESTIC_REPOSITORY: " ans || true ;;
    RESTIC_PASSWORD) read -r -s -p "RESTIC_PASSWORD: " ans || true; echo ;;
    RESTIC_AWS_ACCESS_KEY_ID) read -r -p "S3 Access Key ID: " ans || true ;;
    RESTIC_AWS_SECRET_ACCESS_KEY) read -r -s -p "S3 Secret Access Key: " ans || true; echo ;;
    *) read -r -p "${var}: " ans || true ;;
  esac
  [[ -n "$ans" ]] || return 1
  printf -v "$var" '%s' "$ans"
  save_answers_var "$var" "$ans"
}

ensure_answers_for_step() {
  local n="$1" var missing=() required=()
  if (( AUTO_MODE )) && [[ "$n" =~ ^(9|11|13)$ ]]; then
    warn "Шаг ${n} пока не поддерживается в auto-режиме: он интерактивный."
    return 1
  fi
  while IFS= read -r var; do
    [[ -n "$var" ]] && required+=("$var")
  done < <(step_required_vars "$n")
  if (( ${#required[@]} == 0 )); then
    return 0
  fi

  if [[ ! -f "$ANSWERS_FILE" ]]; then
    if (( AUTO_MODE )); then
      warn "Нет answers-файла: ${ANSWERS_FILE}."
      return 1
    fi
    install -m 0600 /dev/null "$ANSWERS_FILE"
  fi

  for var in "${required[@]}"; do
    [[ -n "${!var:-}" ]] || missing+=("$var")
  done
  if (( ${#missing[@]} == 0 )); then
    return 0
  fi

  if (( AUTO_MODE )); then
    warn "Для шага ${n} не хватает ответов: ${missing[*]}"
    warn "Заполни ${ANSWERS_FILE} или запусти --wizard."
    return 1
  fi

  warn "Для шага ${n} нужно дозаполнить: ${missing[*]}"
  for var in "${missing[@]}"; do
    ask_answer_var "$var" || {
      warn "Без ${var} шаг ${n} запускать нельзя."
      return 1
    }
  done
  ok "Недостающие ответы сохранены в ${ANSWERS_FILE}."
  return 0
}

wizard() {
  local ans
  echo
  echo "Мастер параметров Application Stack"
  echo "Enter — оставить значение по умолчанию."
  echo

  read -r -p "Устанавливать Web Panel Proxy? [Y/n]: " ans || true
  if [[ "${ans:-}" =~ ^([nNнН])$ ]]; then ENABLE_WPP="no"; else ENABLE_WPP="yes"; fi
  normalize_stack_profile

  echo "Политика версий:"
  echo "  1) tested — проверенные версии из versions.lock"
  echo "  2) latest — последние доступные версии из репозиториев"
  read -r -p "Выбор [1]: " ans || true
  case "${ans:-1}" in
    2) VERSION_POLICY="latest" ;;
    *) VERSION_POLICY="tested" ;;
  esac

  read -r -p "ACME email [${ACME_EMAIL}]: " ans || true
  [[ -n "${ans:-}" ]] && ACME_EMAIL="$ans"

  read -r -p "Логин администратора WPP [${WPP_ADMIN_USER}]: " ans || true
  [[ -n "${ans:-}" ]] && WPP_ADMIN_USER="$ans"

  read -r -s -p "Пароль администратора WPP (Enter — сгенерировать): " ans || true; echo
  [[ -n "${ans:-}" ]] && WPP_ADMIN_PASSWORD="$ans"

  echo
  echo "Доступ к Control UI:"
  echo "  1) публично со штатной авторизацией OpenClaw"
  echo "  2) только Tailscale"
  echo "  3) оба варианта"
  read -r -p "Выбор [1]: " ans || true
  case "${ans:-1}" in
    2) ACCESS_MODE="tailscale" ;;
    3) ACCESS_MODE="both" ;;
    *) ACCESS_MODE="openclaw_auth" ;;
  esac

  if [[ "${ENABLE_WPP:-yes}" == "yes" ]]; then
    echo
    echo "Роли WPP: entry | exit | relay | entry+exit"
    read -r -p "Роли через пробел [${WPP_ROLES}]: " ans || true
    [[ -n "${ans:-}" ]] && WPP_ROLES="$ans"
    read -r -p "Ingress IP WPP (через запятую): " ans || true
    [[ -n "${ans:-}" ]] && WPP_INGRESS_IP="$ans"
    read -r -p "Exit source IP WPP (через запятую): " ans || true
    [[ -n "${ans:-}" ]] && WPP_EXIT_SOURCE_IP="$ans"
    echo "Доступ к панели WPP:"
    echo "  1) tailscale"
    echo "  2) SSH-туннель"
    echo "  3) IP allowlist"
    read -r -p "Выбор [1]: " ans || true
    case "${ans:-1}" in
      2) WPP_PANEL_ACCESS="ssh_only" ;;
      3) WPP_PANEL_ACCESS="ip_allow" ;;
      *) WPP_PANEL_ACCESS="tailscale" ;;
    esac
    read -r -p "Node API allow CIDR (entry IP): " ans || true
    [[ -n "${ans:-}" ]] && WPP_NODE_API_ALLOW_CIDRS="$ans"
  fi

  ui_ask "Устанавливать GhostDesk + noVNC? [Y/n]:"; read -r -p "" ans || true
  if [[ "${ans:-}" =~ ^([nNнН])$ ]]; then ENABLE_GHOSTDESK="no"; else ENABLE_GHOSTDESK="yes"; fi

  echo
  echo "Основная модель — необязательно. Можно пропустить и настроить позже:"
  read -r -p "ID провайдера [${CUSTOM_PROVIDER_ID:-custom}]: " ans || true
  [[ -n "${ans:-}" ]] && CUSTOM_PROVIDER_ID="$ans"
  read -r -p "Base URL (например https://api.example.com/v1): " ans || true
  [[ -n "${ans:-}" ]] && CUSTOM_BASE_URL="$ans"
  read -r -p "ID модели: " ans || true
  [[ -n "${ans:-}" ]] && CUSTOM_MODEL_ID="$ans"
  read -r -s -p "API key (Enter — пропустить): " ans || true; echo
  [[ -n "${ans:-}" ]] && CUSTOM_API_KEY="$ans"

  read -r -p "Основная модель provider/model [${DEFAULT_MODEL}]: " ans || true
  [[ -n "${ans:-}" ]] && DEFAULT_MODEL="$ans"

  echo
  echo "Telegram (опционально):"
  read -r -s -p "Bot token (Enter — пропустить): " ans || true; echo
  [[ -n "${ans:-}" ]] && TELEGRAM_BOT_TOKEN="$ans"
  read -r -p "ID администратора (число, Enter — пропустить): " ans || true
  [[ -n "${ans:-}" ]] && TELEGRAM_ADMIN_USER_ID="$ans"
  read -r -p "ID групп через запятую (Enter — не настраивать): " ans || true
  [[ -n "${ans:-}" ]] && TELEGRAM_GROUP_IDS="$ans"
  read -r -p "Политика личных сообщений (pairing/allowlist) [${TELEGRAM_DM_POLICY}]: " ans || true
  [[ -n "${ans:-}" ]] && TELEGRAM_DM_POLICY="$ans"

  read -r -s -p "Groq API key (Enter — пропустить): " ans || true; echo
  [[ -n "${ans:-}" ]] && GROQ_API_KEY="$ans"

  echo
  read -r -p "Домен noVNC [${DESK_DOMAIN}]: " ans || true
  [[ -n "${ans:-}" ]] && DESK_DOMAIN="$ans"
  echo "Доступ к noVNC:"
  echo "  1) публично + Basic Auth"
  echo "  2) только Tailscale"
  read -r -p "Выбор [1]: " ans || true
  case "${ans:-1}" in
    2) DESK_ACCESS_MODE="tailscale" ;;
    *) DESK_ACCESS_MODE="basic_auth" ;;
  esac

  echo
  read -r -p "Выполнять apt-get upgrade при Шаге 1? [Y/n]: " ans || true
  if [[ "${ans:-}" =~ ^([nNнН])$ ]]; then APT_UPGRADE="no"; else APT_UPGRADE="yes"; fi

  read -r -p "Отключить SSH-вход по паролю после проверки ключа? [y/N]: " ans || true
  if [[ "${ans:-}" =~ ^([yYдД])$ ]]; then SSH_DISABLE_PASSWORD_AUTH="yes"; else SSH_DISABLE_PASSWORD_AUTH="no"; fi

  ANSWERS_TMP=$(mktemp)
  chmod 600 "$ANSWERS_TMP"
  answer_write STACK_PROFILE "$STACK_PROFILE"
  answer_write EDGE_MODE "$EDGE_MODE"
  answer_write ENABLE_WPP "$ENABLE_WPP"
  answer_write ENABLE_GHOSTDESK "$ENABLE_GHOSTDESK"
  answer_write ENABLE_NATIVE_BROWSER "$ENABLE_NATIVE_BROWSER"
  answer_write ACCESS_MODE "$ACCESS_MODE"
  answer_write ACME_EMAIL "$ACME_EMAIL"
  answer_write WPP_ADMIN_USER "$WPP_ADMIN_USER"
  answer_write WPP_ADMIN_PASSWORD "$WPP_ADMIN_PASSWORD"
  answer_write SSH_PORT "$(detect_ssh_port)"
  answer_write SSH_USER "$(detect_ssh_user)"
  answer_write SSH_DISABLE_PASSWORD_AUTH "${SSH_DISABLE_PASSWORD_AUTH:-no}"
  answer_write OPENCLAW_DOMAIN "$OPENCLAW_DOMAIN"
  answer_write WPP_DOMAIN "$WPP_DOMAIN"
  answer_write WPP_ROLES "$WPP_ROLES"
  answer_write WPP_INGRESS_IP "$WPP_INGRESS_IP"
  answer_write WPP_EXIT_SOURCE_IP "$WPP_EXIT_SOURCE_IP"
  answer_write WPP_PANEL_ACCESS "$WPP_PANEL_ACCESS"
  answer_write WPP_PANEL_ALLOW_CIDRS "$WPP_PANEL_ALLOW_CIDRS"
  answer_write WPP_NODE_API_ALLOW_CIDRS "$WPP_NODE_API_ALLOW_CIDRS"
  answer_write WPP_DOMAIN_MODE "$WPP_DOMAIN_MODE"
  answer_write DESK_DOMAIN "$DESK_DOMAIN"
  answer_write DESK_ACCESS_MODE "$DESK_ACCESS_MODE"
  answer_write DESK_BASIC_AUTH_USER "$DESK_BASIC_AUTH_USER"
  answer_write DESK_BASIC_AUTH_PASSWORD "$DESK_BASIC_AUTH_PASSWORD"
  answer_write OPENCLAW_AGENT_NAME "$OPENCLAW_AGENT_NAME"
  answer_write OPENCLAW_GATEWAY_TOKEN "$OPENCLAW_GATEWAY_TOKEN"
  answer_write CUSTOM_PROVIDER_ID "$CUSTOM_PROVIDER_ID"
  answer_write CUSTOM_BASE_URL "$CUSTOM_BASE_URL"
  answer_write CUSTOM_MODEL_ID "$CUSTOM_MODEL_ID"
  answer_write CUSTOM_API_KEY "$CUSTOM_API_KEY"
  answer_write CUSTOM_COMPATIBILITY "$CUSTOM_COMPATIBILITY"
  answer_write DEFAULT_MODEL "$DEFAULT_MODEL"
  answer_write TELEGRAM_BOT_TOKEN "$TELEGRAM_BOT_TOKEN"
  answer_write TELEGRAM_ADMIN_USER_ID "$TELEGRAM_ADMIN_USER_ID"
  answer_write TELEGRAM_CHAT_ID "${TELEGRAM_CHAT_ID:-$TELEGRAM_ADMIN_USER_ID}"
  answer_write TELEGRAM_DM_POLICY "$TELEGRAM_DM_POLICY"
  answer_write TELEGRAM_GROUP_IDS "$TELEGRAM_GROUP_IDS"
  answer_write TELEGRAM_GROUP_REQUIRE_MENTION "$TELEGRAM_GROUP_REQUIRE_MENTION"
  answer_write GROQ_API_KEY "$GROQ_API_KEY"
  answer_write WEB_SEARCH_PROVIDER "$WEB_SEARCH_PROVIDER"
  answer_write TAVILY_API_KEY "$TAVILY_API_KEY"
  answer_write PERPLEXITY_API_KEY "$PERPLEXITY_API_KEY"
  answer_write BRAVE_API_KEY "$BRAVE_API_KEY"
  answer_write EXA_API_KEY "$EXA_API_KEY"
  answer_write FIRECRAWL_API_KEY "$FIRECRAWL_API_KEY"
  answer_write SEARXNG_BASE_URL "$SEARXNG_BASE_URL"
  answer_write CRON_TZ "$CRON_TZ"
  answer_write OPENCLAW_UPDATE_CHANNEL "$OPENCLAW_UPDATE_CHANNEL"
  answer_write UPDATE_POLICY "$UPDATE_POLICY"
  answer_write UPDATE_CHECK_CRON "$UPDATE_CHECK_CRON"
  answer_write RUNTIME_UPDATE_ENABLED "$RUNTIME_UPDATE_ENABLED"
  answer_write RUNTIME_UPDATE_CRON "$RUNTIME_UPDATE_CRON"
  answer_write VERSION_POLICY "$VERSION_POLICY"
  answer_write OPENCLAW_UPDATE_CRON "$OPENCLAW_UPDATE_CRON"
  answer_write OPENCLAW_UPDATE_ENABLED "$OPENCLAW_UPDATE_ENABLED"
  answer_write AUTO_STEPS_FROM_ANSWERS "$AUTO_STEPS_FROM_ANSWERS"
  answer_write SMOKE_TEST_MODEL "$SMOKE_TEST_MODEL"
  answer_write WPP_UPDATE_ENABLED "$WPP_UPDATE_ENABLED"
  answer_write WPP_UPDATE_CRON "$WPP_UPDATE_CRON"
  answer_write GHOSTDESK_IMAGE_TAG "$GHOSTDESK_IMAGE_TAG"
  answer_write GHOSTDESK_UPDATE_ENABLED "$GHOSTDESK_UPDATE_ENABLED"
  answer_write GHOSTDESK_UPDATE_CRON "$GHOSTDESK_UPDATE_CRON"
  answer_write LOG_RETENTION_DAYS "$LOG_RETENTION_DAYS"
  answer_write APT_UPGRADE "$APT_UPGRADE"
  answer_write RESTIC_REPOSITORY "$RESTIC_REPOSITORY"
  answer_write RESTIC_PASSWORD "$RESTIC_PASSWORD"
  answer_write RESTIC_AWS_ACCESS_KEY_ID "$RESTIC_AWS_ACCESS_KEY_ID"
  answer_write RESTIC_AWS_SECRET_ACCESS_KEY "$RESTIC_AWS_SECRET_ACCESS_KEY"
  answer_write RESTIC_AWS_DEFAULT_REGION "$RESTIC_AWS_DEFAULT_REGION"
  answer_write RESTORE_MODE "$RESTORE_MODE"
  answer_write RESTORE_ARCHIVE "$RESTORE_ARCHIVE"
  answer_write RESTORE_MERGE_CONFIG "$RESTORE_MERGE_CONFIG"
  answer_write RESTORE_MCP "$RESTORE_MCP"
  answer_write RESTORE_S3_ENV "$RESTORE_S3_ENV"
  answer_write RESTORE_S3_ENDPOINT "$RESTORE_S3_ENDPOINT"
  answer_write RESTORE_S3_BUCKET "$RESTORE_S3_BUCKET"
  answer_write RESTORE_S3_REGION "$RESTORE_S3_REGION"
  answer_write RESTORE_S3_ACCESS_KEY "$RESTORE_S3_ACCESS_KEY"
  answer_write RESTORE_S3_SECRET_KEY "$RESTORE_S3_SECRET_KEY"
  answer_write RESTORE_S3_PREFIX "$RESTORE_S3_PREFIX"
  answer_write RESTORE_S3_RUN_ID "$RESTORE_S3_RUN_ID"
  answer_write RESTORE_S3_MODE "$RESTORE_S3_MODE"
  answer_write RESTORE_S3_PASSPHRASE "$RESTORE_S3_PASSPHRASE"
  answer_write RESTORE_S3_KEEP_STAGE "$RESTORE_S3_KEEP_STAGE"
  answer_write OPENCLAW_SERVICE_MODE "$OPENCLAW_SERVICE_MODE"
  answer_write MEMORY_SEARCH_PROVIDER "$MEMORY_SEARCH_PROVIDER"
  answer_write MEMORY_SEARCH_MODEL "$MEMORY_SEARCH_MODEL"
  answer_write MEMORY_SEARCH_BASE_URL "$MEMORY_SEARCH_BASE_URL"
  answer_write MEMORY_SEARCH_API_KEY_ID "$MEMORY_SEARCH_API_KEY_ID"
  answer_write MEMORY_SEARCH_DIMENSIONS "$MEMORY_SEARCH_DIMENSIONS"
  answer_write MEMORY_OLLAMA_KEEP_ALIVE "$MEMORY_OLLAMA_KEEP_ALIVE"
  answer_write MEMORY_OLLAMA_CONTEXT_LENGTH "$MEMORY_OLLAMA_CONTEXT_LENGTH"
  answer_write MEMORY_OLLAMA_TIMEOUT_SECONDS "$MEMORY_OLLAMA_TIMEOUT_SECONDS"
  answer_write MEMORY_SEARCH_GGUF_FLAVOR "$MEMORY_SEARCH_GGUF_FLAVOR"
  answer_write MEMORY_SEARCH_GGUF_PATH "$MEMORY_SEARCH_GGUF_PATH"
  answer_write MEMORY_SEARCH_GGUF_URL "$MEMORY_SEARCH_GGUF_URL"
  answer_write MEMORY_SEARCH_FALLBACK "$MEMORY_SEARCH_FALLBACK"
  answer_write MEMORY_REINDEX_AGENTS "$MEMORY_REINDEX_AGENTS"
  answer_write BACKUP_S3_CRON "$BACKUP_S3_CRON"
  answer_write BACKUP_S3_PRUNE_CRON "$BACKUP_S3_PRUNE_CRON"
  answer_write BACKUP_S3_KEEP "$BACKUP_S3_KEEP"
  answer_write MEMORY_RERANK_MODEL "$MEMORY_RERANK_MODEL"
  answer_write MEMORY_RERANK_BASE_URL "$MEMORY_RERANK_BASE_URL"
  answer_write MEMORY_RERANK_API_KEY_ID "$MEMORY_RERANK_API_KEY_ID"
  answer_write OPENCLAW_INSTALL_RUNTIME_TOOLS "$OPENCLAW_INSTALL_RUNTIME_TOOLS"
  answer_write OPENCLAW_UV_PYTHON_VERSION "$OPENCLAW_UV_PYTHON_VERSION"
  answer_write OPENCLAW_UV_TOOLS "$OPENCLAW_UV_TOOLS"
  answer_write OPENCLAW_PYTHON_TOOLS "$OPENCLAW_PYTHON_TOOLS"
  answer_write OPENCLAW_WORKSPACE_MCP_PACKAGE "$OPENCLAW_WORKSPACE_MCP_PACKAGE"
  mv "$ANSWERS_TMP" "$ANSWERS_FILE"
  chmod 600 "$ANSWERS_FILE"
  ok "Параметры сохранены: ${ANSWERS_FILE}"
}

# =============================================================================
#  3. ОБЩИЕ ФУНКЦИИ
# =============================================================================

confirm() {
  (( AUTO_MODE && AUTO_YES )) && return 0
  local msg="${1:-Продолжить?}" ans
  read -r -p "${msg} [y/N]: " ans || true
  [[ "${ans:-}" =~ ^([yYдД])$ ]]
}

require_root() {
  [[ "${EUID}" -eq 0 ]] || die "Запускай от root: sudo -i, затем bash application-stack.sh"
  install -d -m 0755 "$(dirname "$STATE_FILE")" "$STATUS_DIR"
  touch "$STATE_FILE"
  chmod 600 "$STATE_FILE"
}

[[ "$(uname -s)" == "Linux" ]] || die "Скрипт предназначен для Linux."

mark_done()    { grep -qx "$1" "$STATE_FILE" 2>/dev/null || echo "$1" >> "$STATE_FILE"; }
state_has()    { grep -qx "$1" "$STATE_FILE" 2>/dev/null; }
state_forget() { sed -i "/^${1}$/d" "$STATE_FILE" 2>/dev/null || true; }

detect_done() {
  case "$1" in
    1) command -v fail2ban-client >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active" ;;
    # Проверяем РЕЗУЛЬТАТ, а не наличие файла: частично установленный WPP
    # оставлял unit-файл, после чего шаг считался выполненным и повторный
    # запуск его пропускал.
    2) systemctl is-active --quiet tproxy-panel.service 2>/dev/null \
         && [[ -s /var/lib/tproxy-panel/data.json ]] ;;
    3) command -v openclaw >/dev/null 2>&1 \
         && id -u "$OPENCLAW_USER" >/dev/null 2>&1 \
         && [[ -s "$OPENCLAW_HOME/openclaw.json" ]] ;;
    4) { [[ -f /etc/systemd/system/openclaw-gateway.service ]] \
         || [[ -f "$OPENCLAW_HOME/.config/systemd/user/openclaw-gateway.service" ]]; } \
         && openclaw_service_is_active ;;
    5) [[ -x "$UPDATE_WRAPPER" ]] && crontab -l 2>/dev/null | grep -q 'openclaw-update-wrapper.sh' ;;
    6) grep -q 'OPENCLAW CADDY BEGIN' "$CADDYFILE" 2>/dev/null \
         && caddy validate --config "$CADDYFILE" --adapter caddyfile >/dev/null 2>&1 ;;
    7) command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1 ;;
    8) docker ps -a --format '{{.Names}}' 2>/dev/null | grep -qx ghostdesk ;;
    9) run_as_openclaw bash -lc 'command -v clawstash' >/dev/null 2>&1 ;;
    10) [[ -x "$RESTIC_SCRIPT" ]] && [[ -f "$RESTIC_ENV" ]] ;;
    11) state_has 11 ;;
    12) [[ -f "$GATEWAY_ENV" ]] && grep -q '^GROQ_API_KEY=' "$GATEWAY_ENV" 2>/dev/null && grep -Eq '"provider"[[:space:]]*:[[:space:]]*"groq"' "$OPENCLAW_HOME/openclaw.json" 2>/dev/null ;;
    13) state_has 13 ;;
    *) return 1 ;;
  esac
}

is_done() { state_has "$1" || detect_done "$1"; }

guard() {
  local n="$1" ans
  if (( FORCE_STEPS )); then
    return 0
  fi
  if is_done "$n"; then
    if (( AUTO_MODE )); then
      warn "Шаг ${n} уже выполнен — пропускаю."
      return 1
    fi
    warn "Шаг ${n} уже выглядит выполненным."
    read -r -p "Enter — выполнить повторно, s — пропустить, q — выход: " ans || true
    case "${ans:-}" in
      s|S) return 1 ;;
      q|Q) exit 0 ;;
      *) return 0 ;;
    esac
  fi
  return 0
}

finish() { mark_done "$1"; ok "Шаг $1 отмечен как выполненный."; }

# Аккуратно записать/заменить переменную в env-файле формата KEY=VALUE.
set_env_var() {
  local file="$1" key="$2" value="$3" tmp
  tmp=$(mktemp)
  if [[ -f "$file" ]]; then
    grep -v "^${key}=" "$file" > "$tmp" 2>/dev/null || true
  fi
  value="${value//$'\n'/}"
  printf '%s=%s\n' "$key" "$value" >> "$tmp"
  chmod 600 "$tmp"
  mv "$tmp" "$file"
}

# Вызов команды от имени владельца состояния с cwd=/home/openclaw.
# Это критично: если запускать sudo -u из /root, дочерние worker-процессы
# OpenClaw получают cwd=/root и падают с EACCES.
run_as_openclaw() {
  sudo -u "$OPENCLAW_USER" -H bash -lc 'cd "$HOME" && exec "$@"' _ "$@"
}

# Значение для админских операций: сначала root-only ADMIN_ENV, потом GATEWAY_ENV.
# Нужен, когда секрет уже убран из env-файла Gateway, но скрипту (probe/rerank)
# он всё ещё требуется. Пользователь openclaw ADMIN_ENV прочитать не может.
openclaw_admin_secret() {
  local name="$1" value=""
  if [[ -r "$ADMIN_ENV" ]]; then
    value=$(sed -n "s/^${name}=//p" "$ADMIN_ENV" 2>/dev/null | head -n1 || true)
  fi
  if [[ -z "$value" && -r "$GATEWAY_ENV" ]]; then
    value=$(sed -n "s/^${name}=//p" "$GATEWAY_ENV" 2>/dev/null | head -n1 || true)
  fi
  value="${value%\"}"; value="${value#\"}"
  printf '%s' "$value"
}

openclaw_admin_env_permissions() {
  if [[ -f "$ADMIN_ENV" ]]; then
    chown root:root "$ADMIN_ENV" 2>/dev/null || true
    chmod 0600 "$ADMIN_ENV" 2>/dev/null || true
  fi
}

openclaw_cli() {
  local token=""
  if [[ -r "$GATEWAY_ENV" ]]; then
    token=$(sed -n 's/^OPENCLAW_GATEWAY_TOKEN=//p' "$GATEWAY_ENV" 2>/dev/null | head -n1 || true)
  fi
  if [[ -n "$token" ]]; then
    run_as_openclaw env OPENCLAW_GATEWAY_TOKEN="$token" "$OPENCLAW_BIN" "$@"
  else
    run_as_openclaw "$OPENCLAW_BIN" "$@"
  fi
}

# Без этого блока любой SecretRef вида {source:store} ломает старт gateway:
# "SecretProviderResolutionError: Secret provider \"store\" is not configured".
# На чистой установке его нет, а шаги моделей/памяти создают такие ссылки.
ensure_store_secret_provider() {
  local cur
  cur=$(openclaw_cli config get secrets.providers.store --json 2>/dev/null || true)
  [[ -n "$cur" && "$cur" != "null" ]] && return 0
  oc_config_mutate config set secrets.providers.store '{"source":"store"}' --strict-json --merge >/dev/null 2>&1 \
    && ok "secrets.providers.store включён." \
    || warn "Не удалось включить secrets.providers.store."
}

# Мутация конфига с офлайн-фолбэком. CLI может не пройти авторизацию на
# gateway ("gateway token mismatch"), хотя тот же токен лежит в GATEWAY_ENV.
# Тогда останавливаем gateway, пишем конфиг офлайн и поднимаем обратно.
oc_config_mutate() {
  local out rc was_active=0
  if out=$(openclaw_cli "$@" 2>&1); then
    return 0
  fi
  rc=$?
  if ! printf '%s' "$out" | grep -qiE 'token mismatch|unauthorized|pair the device|No local mutation'; then
    printf '%s\n' "$out" >&2
    return "$rc"
  fi
  warn "Gateway не принял мутацию конфига — повторяю офлайн."
  if openclaw_service_is_active; then
    was_active=1
    openclaw_service_stop
  fi
  set +e
  out=$(openclaw_cli "$@" 2>&1)
  rc=$?
  set -e
  if (( was_active )); then
    openclaw_service_start || warn "Gateway не поднялся после офлайн-мутации."
  fi
  if (( rc != 0 )); then
    printf '%s\n' "$out" >&2
    return "$rc"
  fi
  return 0
}

# Swap для машин с небольшой RAM: без него Ollama и индексация памяти
# упираются в OOM. 2x RAM, в пределах 2..8 GB, идемпотентно.
ensure_swap() {
  local mem_mb swap_mb
  mem_mb=$(awk '/^MemTotal:/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo 0)
  (( ${mem_mb:-0} > 0 )) || return 0
  if swapon --show 2>/dev/null | grep -q .; then
    ok "swap уже активен."
    return 0
  fi
  swap_mb=$(( mem_mb * 2 ))
  (( swap_mb > 8192 )) && swap_mb=8192
  (( swap_mb < 2048 )) && swap_mb=2048
  if [[ ! -f /swapfile ]]; then
    fallocate -l "${swap_mb}M" /swapfile 2>/dev/null \
      || dd if=/dev/zero of=/swapfile bs=1M count="$swap_mb" status=none || {
        warn "Не удалось создать swap-файл."; return 0; }
  fi
  chmod 600 /swapfile
  mkswap /swapfile >/dev/null 2>&1 || { warn "mkswap не удался."; return 0; }
  swapon /swapfile 2>/dev/null || { warn "swapon не удался."; return 0; }
  grep -q '^/swapfile' /etc/fstab 2>/dev/null \
    || echo '/swapfile none swap sw 0 0' >> /etc/fstab
  ok "swap ${swap_mb} MB создан и записан в /etc/fstab."
}

# --- Таймзоны ---------------------------------------------------------------

is_private_ip() {
  local ip="${1:-}"
  [[ -z "$ip" ]] && return 0
  [[ "$ip" =~ ^127\. ]] && return 0
  [[ "$ip" =~ ^10\. ]] && return 0
  [[ "$ip" =~ ^192\.168\. ]] && return 0
  [[ "$ip" =~ ^172\.(1[6-9]|2[0-9]|3[0-1])\. ]] && return 0
  [[ "$ip" == "::1" ]] && return 0
  return 1
}

detect_server_timezone() {
  local tz="" json=""
  if command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
    json=$(curl -fsSL --max-time 5 "http://ip-api.com/json/" 2>/dev/null || true)
    [[ -n "$json" ]] && tz=$(jq -r '.timezone // empty' <<<"$json" 2>/dev/null || true)
    if [[ -z "$tz" ]]; then tz=$(curl -fsSL --max-time 5 "https://ipinfo.io/timezone" 2>/dev/null || true); fi
    if [[ -z "$tz" ]]; then tz=$(curl -fsSL --max-time 5 "https://ipapi.co/timezone/" 2>/dev/null || true); fi
  fi
  tz="${tz//$'\r'/}"; tz="${tz//$'\n'/}"
  if [[ -n "$tz" ]] && timedatectl list-timezones 2>/dev/null | grep -qx "$tz"; then
    printf '%s\n' "$tz"
  else
    printf '\n'
  fi
}

detect_client_timezone() {
  local client_ip="" tz=""
  if [[ -n "${SSH_CONNECTION:-}" ]]; then client_ip=$(awk '{print $1}' <<<"$SSH_CONNECTION"); fi
  is_private_ip "$client_ip" && { printf '\n'; return 0; }
  if command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
    tz=$(curl -fsSL --max-time 5 "http://ip-api.com/json/${client_ip}" 2>/dev/null | jq -r '.timezone // empty' 2>/dev/null || true)
    if [[ -z "$tz" ]]; then tz=$(curl -fsSL --max-time 5 "https://ipapi.co/${client_ip}/timezone/" 2>/dev/null || true); fi
  fi
  tz="${tz//$'\r'/}"; tz="${tz//$'\n'/}"
  if [[ -n "$tz" ]] && timedatectl list-timezones 2>/dev/null | grep -qx "$tz"; then
    printf '%s\n' "$tz"
  else
    printf '\n'
  fi
}

choose_cron_tz() {
  [[ -n "${CRON_TZ:-}" ]] && return 0
  if state_has "cron_tz_set"; then
    CRON_TZ=$(grep '^cron_tz=' "$STATE_FILE" | cut -d= -f2- || true)
    [[ -n "$CRON_TZ" ]] && { ok "CRON_TZ=${CRON_TZ} (из state)."; return 0; }
  fi

  local ALL_TZ server_tz client_tz
  ALL_TZ=$(timedatectl list-timezones 2>/dev/null || true)
  if [[ -z "$ALL_TZ" ]]; then
    CRON_TZ="Europe/Moscow"
    echo "cron_tz=${CRON_TZ}" >> "$STATE_FILE"; mark_done "cron_tz_set"
    return 0
  fi
  server_tz=$(detect_server_timezone || true)
  client_tz=$(detect_client_timezone || true)

  local choice chosen n keys values i
  while true; do
    echo
    echo "=============== Выбор таймзоны для cron и OpenClaw ==============="
    n=1; keys=(); values=()
    if [[ -n "$server_tz" ]]; then
      echo "  ${n}) ${server_tz}  (по IP сервера)"; values+=("$server_tz")
    else
      echo "  ${n}) [недоступно] Определить по IP сервера"; values+=("")
    fi
    keys+=("$n"); n=$((n+1))
    if [[ -n "$client_tz" ]]; then
      echo "  ${n}) ${client_tz}  (по IP текущего SSH-клиента)"; values+=("$client_tz")
    else
      echo "  ${n}) [недоступно] Определить по IP SSH-клиента"; values+=("")
    fi
    keys+=("$n"); n=$((n+1))
    echo "  ${n}) Europe/Moscow";      keys+=("$n"); values+=("Europe/Moscow"); n=$((n+1))
    echo "  ${n}) Europe/Warsaw";      keys+=("$n"); values+=("Europe/Warsaw"); n=$((n+1))
    echo "  ${n}) UTC";                keys+=("$n"); values+=("UTC"); n=$((n+1))
    echo "  ${n}) Найти по подстроке";  keys+=("$n"); values+=("__SEARCH__"); n=$((n+1))
    echo "  ${n}) Показать весь список"; keys+=("$n"); values+=("__ALL__"); n=$((n+1))
    echo "  ${n}) Ввести вручную";      keys+=("$n"); values+=("__MANUAL__"); n=$((n+1))
    echo "==================================================================="
    read -r -p "Твой выбор [1]: " choice || true
    choice="${choice:-1}"
    chosen=""
    for i in "${!keys[@]}"; do
      [[ "${keys[$i]}" == "$choice" ]] && { chosen="${values[$i]}"; break; }
    done
    case "$chosen" in
      "") warn "Пункт недоступен."; continue ;;
      __SEARCH__)
        local q matches
        read -r -p "Подстрока: " q || true
        [[ -z "$q" ]] && continue
        matches=$(grep -i -- "$q" <<<"$ALL_TZ" || true)
        [[ -z "$matches" ]] && { warn "Ничего не найдено."; continue; }
        select CRON_TZ in $matches; do [[ -n "${CRON_TZ:-}" ]] && break; warn "Неверный номер."; done
        [[ -z "${CRON_TZ:-}" ]] && continue
        ;;
      __ALL__)
        select CRON_TZ in $ALL_TZ; do [[ -n "${CRON_TZ:-}" ]] && break; warn "Неверный номер."; done
        [[ -z "${CRON_TZ:-}" ]] && continue
        ;;
      __MANUAL__) read -r -p "Введи IANA-таймзону: " CRON_TZ || true ;;
      *) CRON_TZ="$chosen" ;;
    esac
    if ! grep -qx "${CRON_TZ:-}" <<<"$ALL_TZ"; then
      warn "Таймзона '${CRON_TZ:-}' не найдена."
      CRON_TZ=""; continue
    fi
    break
  done
  echo "cron_tz=${CRON_TZ}" >> "$STATE_FILE"
  mark_done "cron_tz_set"
  ok "CRON_TZ=${CRON_TZ} сохранён."
}

# --- Pre-flight -------------------------------------------------------------

apt_prepare() {
  export DEBIAN_FRONTEND=noninteractive
  export NEEDRESTART_MODE=a
  if (( ! APT_UPDATED )); then
    spin_start "apt-get update"
    apt-get -o DPkg::Lock::Timeout=120 update -y || { spin_stop; die "apt-get update завершился ошибкой."; }
    spin_stop
    APT_UPDATED=1
  fi
}

ensure_base_packages() {
  local p missing=()
  if ! command -v dpkg-query >/dev/null 2>&1; then
    die "dpkg-query не найден — это не Debian/Ubuntu?"
  fi
  for p in "${BASE_PACKAGES[@]}"; do
    if ! dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q 'install ok installed'; then
      missing+=("$p")
    fi
  done
  if (( ${#missing[@]} == 0 )); then
    ok "Базовые пакеты уже установлены."
    return 0
  fi

  warn "Не хватает базовых пакетов: ${missing[*]}"
  apt_prepare
  dpkg --configure -a >/dev/null 2>&1 || true
  spin_start "Установка базовых пакетов"
  apt-get -o DPkg::Lock::Timeout=120 install -y "${missing[@]}" || { spin_stop; die "Не удалось установить базовые пакеты."; }
  spin_stop
  ok "Базовые пакеты установлены."
}

ensure_packages() {
  local p missing=()
  for p in "$@"; do
    if ! dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q 'install ok installed'; then
      missing+=("$p")
    fi
  done
  (( ${#missing[@]} )) || return 0
  warn "Устанавливаю пакеты для этапа: ${missing[*]}"
  apt_prepare
  apt-get -o DPkg::Lock::Timeout=120 install -y "${missing[@]}" \
    || die "Не удалось установить пакеты: ${missing[*]}"
}

apt_upgrade_once() {
  if [[ "${APT_UPGRADE:-yes}" != "yes" ]]; then
    warn "apt-get upgrade пропущен: APT_UPGRADE=${APT_UPGRADE:-no}."
    return 0
  fi
  if state_has "apt_upgraded"; then
    ok "apt-get upgrade уже выполнялся — пропускаю."
    return 0
  fi
  apt_prepare
  spin_start "apt-get upgrade"
  apt-get -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold -o DPkg::Lock::Timeout=120 upgrade -y \
    || { spin_stop; warn "apt-get upgrade завершился с замечаниями."; return 1; }
  spin_stop
  mark_done "apt_upgraded"
  if [[ -f /var/run/reboot-required ]]; then
    warn "После обновления требуется перезагрузка: /var/run/reboot-required"
  fi
}

preflight_check() {
  log "PRE-FLIGHT: проверка окружения"
  local issues=0

  local arch
  arch=$(uname -m)
  if [[ "$arch" == "x86_64" ]]; then
    ok "Архитектура: ${arch} (WPP требует x86_64)."
  else
    warn "Архитектура ${arch}: web-panel-proxy официально требует x86_64."
    issues=$((issues+1))
  fi

  local sys_tz detected_tz
  sys_tz=$(timedatectl show -p Timezone --value 2>/dev/null || true)
  detected_tz=$(detect_server_timezone || true)
  [[ -n "$sys_tz" ]] && ok "Системная таймзона: ${sys_tz} (не меняем)."
  if [[ -n "$sys_tz" && -n "$detected_tz" && "$sys_tz" != "$detected_tz" ]]; then
    warn "Системная зона (${sys_tz}) ≠ зона по IP (${detected_tz}). Это нормально."
  fi
  warn "Для cron и OpenClaw используется CRON_TZ=${CRON_TZ}."

  if command -v ss >/dev/null 2>&1; then
    local port
    # WPP занимает 443/tcp и держит внутренние 8080/8081 на loopback.
    for port in 443 8080 8081; do
      if ss -H -tuln "sport = :${port}" 2>/dev/null | grep -q .; then
        if [[ "$port" == "443" ]] && systemctl is-active --quiet caddy; then
          ok "Порт 443/tcp занят ожидаемым Caddy."
        elif [[ "$port" == "8080" || "$port" == "8081" ]] && systemctl is-active --quiet tproxy-server; then
          ok "Порт ${port}/tcp занят ожидаемым tproxy-server."
        else
          warn "Порт ${port}/tcp занят:"
          ss -tulnp "sport = :${port}" 2>/dev/null | sed 's/^/    /' || true
          issues=$((issues+1))
        fi
      else
        ok "Порт ${port}/tcp свободен."
      fi
    done
    if ss -H -tuln "sport = :80" 2>/dev/null | grep -q .; then
      warn "Порт 80/tcp занят. WPP его не использует, но для чистого сервера это неожиданно."
    else
      ok "Порт 80/tcp свободен (WPP его не занимает)."
    fi
    if ss -H -tln "sport = :${SSH_PORT}" 2>/dev/null | grep -q .; then
      ok "SSH слушает ${SSH_PORT}/tcp."
    else
      warn "SSH не слушает ${SSH_PORT}/tcp — проверь SSH_PORT."
      issues=$((issues+1))
    fi
  else
    warn "ss не найден — проверка портов пропущена."
  fi

  local avail_gb
  avail_gb=$(df -BG / | awk 'NR==2 {gsub("G","",$4); print $4}')
  if [[ -n "${avail_gb:-}" ]] && (( avail_gb < 10 )); then
    warn "Свободно ${avail_gb} ГБ — рекомендуется ≥ 10 ГБ."
    issues=$((issues+1))
  else
    ok "Свободно на /: ${avail_gb:-?} ГБ."
  fi

  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --max-time 8 https://openclaw.ai/install-cli.sh -o /dev/null 2>/dev/null \
      && ok "openclaw.ai/install-cli.sh достижим." \
      || { warn "openclaw.ai/install-cli.sh недоступен."; issues=$((issues+1)); }
    curl -fsSL --max-time 8 "https://raw.githubusercontent.com/POLESNIESOVETI12/web-panel-proxy/v${WPP_VERSION}/install.sh" -o /dev/null 2>/dev/null \
      && ok "install.sh WPP v${WPP_VERSION} достижим." \
      || { warn "install.sh WPP v${WPP_VERSION} недоступен."; issues=$((issues+1)); }
  else
    warn "curl не найден — проверка сети пропущена."
  fi

  if command -v getent >/dev/null 2>&1; then
    local my_ip ip_openclaw ip_wpp
    my_ip=$(curl -4fsSL --max-time 5 https://ifconfig.me 2>/dev/null || true)
    ip_openclaw=$(getent ahostsv4 "$OPENCLAW_DOMAIN" | awk 'NR==1 {print $1}' || true)
    ip_wpp=$(getent ahostsv4 "$WPP_DOMAIN" | awk 'NR==1 {print $1}' || true)
    if [[ -z "$ip_openclaw" ]]; then
      warn "DNS ${OPENCLAW_DOMAIN} не резолвится."; issues=$((issues+1))
    elif [[ -n "$my_ip" && "$ip_openclaw" != "$my_ip" ]]; then
      warn "DNS ${OPENCLAW_DOMAIN} → ${ip_openclaw}, IP сервера ${my_ip}."; issues=$((issues+1))
    else
      ok "DNS ${OPENCLAW_DOMAIN} → ${ip_openclaw:-?}."
    fi
    if [[ -z "$ip_wpp" ]]; then
      warn "DNS ${WPP_DOMAIN} не резолвится."; issues=$((issues+1))
    else
      ok "DNS ${WPP_DOMAIN} → ${ip_wpp}."
    fi
    if [[ -n "${DESK_DOMAIN:-}" && "${DESK_ACCESS_MODE:-}" == "basic_auth" ]]; then
      local ip_desk
      ip_desk=$(getent ahostsv4 "$DESK_DOMAIN" | awk 'NR==1 {print $1}' || true)
      if [[ -z "$ip_desk" ]]; then
        warn "DNS ${DESK_DOMAIN} не резолвится (нужен для noVNC)."; issues=$((issues+1))
      elif [[ -n "$my_ip" && "$ip_desk" != "$my_ip" ]]; then
        warn "DNS ${DESK_DOMAIN} → ${ip_desk}, IP сервера ${my_ip}."; issues=$((issues+1))
      else
        ok "DNS ${DESK_DOMAIN} → ${ip_desk:-?}."
      fi
    fi
  fi

  echo
  if (( issues > 0 )); then
    warn "Pre-flight: ${issues} предупреждений."
    confirm "Продолжить несмотря на предупреждения?" || die "Остановлено пользователем."
  else
    ok "Pre-flight пройден."
  fi
}

check_wpp_version() {
  local ver="$1" code latest
  code=$(curl -fsSL -o /dev/null -w "%{http_code}" "https://raw.githubusercontent.com/POLESNIESOVETI12/web-panel-proxy/v${ver}/install.sh" 2>/dev/null || echo 000)
  [[ "$code" == "200" ]] || die "install.sh WPP v${ver} не найден (HTTP ${code})."
  ok "install.sh WPP v${ver} доступен."
  command -v jq >/dev/null 2>&1 || { warn "jq не установлен — проверка тегов пропущена."; return 0; }
  latest=$(curl -fsSL "https://api.github.com/repos/POLESNIESOVETI12/web-panel-proxy/tags" 2>/dev/null | jq -r '.[].name' 2>/dev/null | sed 's/^v//' | sort -V | tail -1 || true)
  if [[ -n "$latest" && "$latest" != "$ver" ]]; then
    [[ "$(printf '%s\n%s\n' "$ver" "$latest" | sort -V | tail -1)" == "$latest" ]] \
      && warn "На GitHub есть более новый тег v${latest}." || ok "Используется v${ver}."
  elif [[ -n "$latest" ]]; then
    ok "Версия v${ver} — последняя на GitHub."
  fi
}


harden_ssh_if_requested() {
  [[ "${SSH_DISABLE_PASSWORD_AUTH:-no}" == "yes" ]] || return 0

  local current_ip current_user keyfile evidence=0
  current_ip=$(awk '{print $1}' <<<"${SSH_CONNECTION:-}")
  current_user=$(detect_ssh_user)
  if [[ "$current_user" == "root" ]]; then
    keyfile="/root/.ssh/authorized_keys"
  else
    keyfile="/home/${current_user}/.ssh/authorized_keys"
  fi

  if [[ -s "$keyfile" ]]; then
    ok "Найден authorized_keys: ${keyfile}"
  else
    warn "SSH hardening пропущен: ${keyfile} пуст или не найден."
    return 0
  fi

  if [[ -n "$current_ip" ]] && command -v journalctl >/dev/null 2>&1; then
    if { journalctl -u ssh -u sshd --since '-15 min' --no-pager 2>/dev/null || true; } \
         | grep -qE "Accepted publickey for ${current_user} from ${current_ip//./\\.}"; then
      evidence=1
    fi
  fi
  if (( ! evidence )); then
    warn "SSH hardening пропущен: не удалось подтвердить, что текущая сессия открыта по ключу."
    warn "Проверь вручную: journalctl -u ssh --since '-15 min' | grep 'Accepted publickey'"
    return 0
  fi

  install -d -m 0755 /etc/ssh/sshd_config.d
  cat > /etc/ssh/sshd_config.d/99-openclaw-hardening.conf <<'SSHCONF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin prohibit-password
SSHCONF
  chmod 644 /etc/ssh/sshd_config.d/99-openclaw-hardening.conf

  if sshd -t; then
    systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null || true
    ok "SSH: парольный вход отключён, root — только по ключу."
    warn "НЕ закрывай текущую сессию, пока не проверишь новый вход по ключу."
  else
    warn "sshd -t не прошёл — файл hardening оставлен, но reload не выполнен."
    return 1
  fi
}

install_logrotate() {
  mkdir -p "$STATUS_LOG_DIR"
  cat > /etc/logrotate.d/application-stack <<EOF
/var/log/openclaw-update.log
/var/log/restic-backup.log
/var/log/wpp-install.log
/var/log/wpp-update.log
/var/log/ghostdesk-update.log
/var/log/openclaw-probe.log
/var/log/openclaw-plugins-update.log
${STATUS_LOG_DIR}/*.log {
    daily
    rotate ${LOG_RETENTION_DAYS:-7}
    maxage ${LOG_RETENTION_DAYS:-7}
    compress
    delaycompress
    missingok
    notifempty
    copytruncate
}
EOF
  chmod 644 /etc/logrotate.d/application-stack
}

# =============================================================================
#  4. ЧАСТЬ A — ИНФРАСТРУКТУРА
# =============================================================================

step_1() {
  guard 1 || return 0
  log "ШАГ 1: база ОС — UFW, fail2ban, unattended-upgrades"
  pause "Будут установлены базовые пакеты и настроен firewall. Продолжить?"

  ensure_base_packages
  apt_upgrade_once || true

  local sys_tz
  sys_tz=$(timedatectl show -p Timezone --value 2>/dev/null || echo unknown)
  ok "Системная таймзона: ${sys_tz} (не меняем)."
  warn "Cron и OpenClaw используют CRON_TZ=${CRON_TZ}."

  ufw default deny incoming
  ufw default allow outgoing
  ufw allow "${SSH_PORT}/tcp" comment 'SSH'
  ufw allow 443/tcp comment 'HTTPS (WPP/Caddy)'
  ufw --force enable
  ok "UFW включён: SSH + 443/tcp. Порт 80/tcp не используется WPP."

  cat > /etc/fail2ban/jail.local <<EOF
[DEFAULT]
ignoreip = 127.0.0.1/8 ::1
bantime  = 1h
findtime = 10m
maxretry = 5

[sshd]
enabled = true
port    = ${SSH_PORT}
EOF
  systemctl enable --now fail2ban
  systemctl restart fail2ban
  sleep 1
  if fail2ban-client status sshd >/dev/null 2>&1; then
    ok "fail2ban [sshd] активен, порт ${SSH_PORT}."
  else
    warn "fail2ban [sshd] не поднялся — проверь fail2ban-client status."
  fi

  install_logrotate
  ok "logrotate для логов установки настроен (${LOG_RETENTION_DAYS} дней)."

  # Без -f noninteractive dpkg-reconfigure открывает debconf-диалог и
  # навсегда вешает неинтерактивную установку (проверено на чистом сервере).
  DEBIAN_FRONTEND=noninteractive dpkg-reconfigure -f noninteractive unattended-upgrades >/dev/null 2>&1 || true
  systemctl enable --now unattended-upgrades
  sleep 1
  if systemctl is-active --quiet unattended-upgrades; then
    ok "unattended-upgrades активен."
    unattended-upgrades --dry-run >> /var/log/unattended-upgrades-dryrun.log 2>&1 || true
  else
    warn "unattended-upgrades не активен — проверь 20auto-upgrades."
  fi
  ensure_swap
  harden_ssh_if_requested
  finish 1
  pause "Проверь: ufw status; fail2ban-client status sshd. Enter — далее."
}

install_wpp_update_wrapper() {
  local updater="/usr/local/sbin/web-panel-proxy-update"
  if [[ ! -x "$updater" ]]; then
    warn "WPP updater не найден: ${updater} — автообновление WPP не настроено."
    return 0
  fi

  cat > "$WPP_UPDATE_WRAPPER" <<'WPPWRAPPER'
#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

WPP_UPDATER="__WPP_UPDATER__"
WPP_DOMAIN="__WPP_DOMAIN__"
WPP_LOG="__WPP_UPDATE_LOG__"
APPSTACK_SCRIPT="__APPSTACK__"
ENV_FILE="/etc/openclaw-update.env"
BACKUP_DIR="/var/backups/wpp"
KEEP=5

exec 9>/var/lock/wpp-update.lock
flock -n 9 || exit 0
mkdir -p "$BACKUP_DIR"
log() { echo "[$(date +%Y-%m-%dT%H:%M:%S%z)] $*" | tee -a "$WPP_LOG"; }

telegram_notify() {
  local msg="$1" token="" chat=""
  if [[ -f "$ENV_FILE" ]]; then
    # shellcheck disable=SC1090
    source "$ENV_FILE"
    token="${TELEGRAM_BOT_TOKEN:-}"
    chat="${TELEGRAM_CHAT_ID:-}"
  fi
  [[ -n "$token" && -n "$chat" ]] || return 0
  curl -fsS -X POST "https://api.telegram.org/bot${token}/sendMessage" \
    --data-urlencode "chat_id=${chat}" \
    --data-urlencode "text=${msg}" >/dev/null 2>&1 || true
}

before=$(cat /etc/web-proxy-panel/version 2>/dev/null || echo unknown)
stamp=$(date +%Y%m%d-%H%M%S)
snapshot="${BACKUP_DIR}/wpp-before-${stamp}.tar.gz"
tar czf "$snapshot" /etc/web-proxy-panel /etc/caddy/Caddyfile 2>/dev/null || rm -f "$snapshot"
find "$BACKUP_DIR" -maxdepth 1 -type f -name 'wpp-before-*.tar.gz' -printf '%T@ %p\n' \
  | sort -nr | tail -n +$((KEEP + 1)) | cut -d' ' -f2- | while read -r old; do rm -f -- "$old"; done

log "WPP update: ${before} -> latest"
if ! timeout 1800 "$WPP_UPDATER" >>"$WPP_LOG" 2>&1; then
  log "WPP updater завершился ошибкой; WPP должен был выполнить автоматический откат."
  telegram_notify "WPP: обновление не удалось, проверь ${WPP_LOG}"
  exit 1
fi

after=$(cat /etc/web-proxy-panel/version 2>/dev/null || echo unknown)
if ! caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1; then
  log "Caddyfile не прошёл validate после WPP update"
  telegram_notify "WPP: после обновления Caddyfile невалиден. Нужна проверка."
  exit 1
fi
if ! systemctl is-active --quiet caddy || ! systemctl is-active --quiet tproxy-panel; then
  log "Сервисы WPP/Caddy не активны после обновления"
  telegram_notify "WPP: после обновления Caddy или tproxy-panel не активны. Нужна проверка."
  exit 1
fi
code=$(curl -sS --max-time 15 -o /dev/null -w '%{http_code}' "https://${WPP_DOMAIN}/" 2>/dev/null || echo 000)
if [[ ! "$code" =~ ^[234][0-9][0-9]$ ]]; then
  log "WPP HTTPS вернул HTTP ${code}"
  telegram_notify "WPP: после обновления HTTPS вернул HTTP ${code}. Нужна проверка."
  exit 1
fi

if [[ "$before" != "$after" ]]; then
  [[ -x "$APPSTACK_SCRIPT" ]] && bash "$APPSTACK_SCRIPT" --versions-sync >/dev/null 2>&1 || true
  telegram_notify "WPP обновлён: ${before} -> ${after}"
else
  log "Версия WPP не изменилась."
fi
WPPWRAPPER

  sed -i \
    -e "s|__WPP_UPDATER__|${updater}|g" \
    -e "s|__WPP_DOMAIN__|${WPP_DOMAIN}|g" \
    -e "s|__WPP_UPDATE_LOG__|${WPP_UPDATE_LOG}|g" \
    -e "s|__APPSTACK__|${SCRIPT_PATH}|g" \
    "$WPP_UPDATE_WRAPPER"
  chmod 755 "$WPP_UPDATE_WRAPPER"
  install -m 0600 /dev/null "$WPP_UPDATE_LOG"

  if [[ "${WPP_UPDATE_ENABLED:-yes}" == "yes" ]]; then
    ( crontab -l 2>/dev/null | grep -vF 'wpp-update-wrapper.sh' | grep -vF 'CRON_TZ=' ; \
      echo "CRON_TZ=${CRON_TZ}" ; \
      echo "${WPP_UPDATE_CRON:-30 5 * * 0} ${WPP_UPDATE_WRAPPER} >> ${WPP_UPDATE_LOG} 2>&1" ) | crontab -
    ok "WPP auto-update установлен: ${WPP_UPDATE_CRON}."
  else
    warn "WPP auto-update отключён в answers."
  fi
}

step_2() {
  guard 2 || return 0
  ensure_answers_for_step 2 || return 0
  log "ШАГ 2: web-panel-proxy v${WPP_VERSION} (Caddy, 443/tcp)"
  ensure_packages python3 python3-venv
  warn "WPP занимает 443/tcp, внутренние сервисы — 8080/8081 на loopback."
  warn "Порт 80/tcp не используется. A-запись ${WPP_DOMAIN} должна указывать на сервер."
  if [[ -z "${ACME_EMAIL:-}" ]]; then
    if (( AUTO_MODE )); then
      die "ACME_EMAIL не задан в answers-файле (или запусти --wizard)."
    fi
    read -r -p "ACME email для Let's Encrypt: " ACME_EMAIL || true
    [[ -n "$ACME_EMAIL" ]] || die "ACME_EMAIL обязателен."
  fi
  warn "Домен, ACME email и пароль администратора подставляются автоматически."
  warn "Для установки, переживающей обрыв SSH, запускай скрипт в tmux: tmux new -s application-stack"

  local port busy=0
  for port in 443 8080 8081; do
    if ss -H -tuln "sport = :${port}" 2>/dev/null | grep -q .; then
      if [[ "$port" == "443" ]] && systemctl is-active --quiet caddy; then
        ok "443/tcp занят ожидаемым edge-Caddy; WPP переиспользует его."
      else
        warn "Порт ${port}/tcp уже занят:"
        ss -tulnp "sport = :${port}" 2>/dev/null | sed 's/^/    /' || true
        busy=1
      fi
    fi
  done
  if (( busy )); then
    confirm "Порты заняты. Всё равно запустить установщик WPP?" || return 0
  fi

  check_wpp_version "$WPP_VERSION"
  caddyfile_normalize_for_wpp "$CADDYFILE"
  if ! curl -4fsSL "https://raw.githubusercontent.com/POLESNIESOVETI12/web-panel-proxy/v${WPP_VERSION}/install.sh" -o /tmp/wpp-install.sh; then
    die "Не удалось скачать установщик WPP."
  fi

  local admin_pass install_status=0
  admin_pass="${WPP_ADMIN_PASSWORD:-$(openssl rand -base64 24 | tr -dc 'A-Za-z0-9' | head -c 24)}"
  install -m 0600 /dev/null "$WPP_INSTALL_LOG"

  pause "Запустить автоматическую установку WPP v${WPP_VERSION}? Enter."
  spin_start "Установка WPP v${WPP_VERSION}"
  # Начиная с 3.0 install.sh — bootstrap: клонирует тег и запускает
  # install-final.sh. Без аргумента он ставит latest, игнорируя пиннинг URL,
  # поэтому тег передаём явно.
  printf '%s\n%s\n' "$WPP_ADMIN_USER" "$admin_pass" | \
    env WEB_PANEL_PROXY_DOMAIN="$WPP_DOMAIN" \
        WEB_PANEL_PROXY_ACME_EMAIL="$ACME_EMAIL" \
        DEBIAN_FRONTEND=noninteractive \
        bash /tmp/wpp-install.sh "v${WPP_VERSION}" > "$WPP_INSTALL_LOG" 2>&1 || install_status=$?
  spin_stop
  rm -f /tmp/wpp-install.sh

  if (( install_status != 0 )); then
    warn "Установщик WPP завершился с кодом ${install_status}. Последние строки лога:"
    tail -n 40 "$WPP_INSTALL_LOG" || true
    die "Установка WPP не завершена. Полный лог: ${WPP_INSTALL_LOG}"
  fi
  ok "Установщик WPP завершился успешно."

  # Проверяем, что Caddyfile действительно создан.
  if [[ -s "$CADDYFILE" ]]; then
    ok "Caddyfile создан: ${CADDYFILE}"
  else
    die "После установки WPP не найден Caddyfile: ${CADDYFILE}"
  fi
  if caddy validate --config "$CADDYFILE" --adapter caddyfile >/dev/null 2>&1; then
    ok "Caddyfile проходит caddy validate."
  else
    warn "Caddyfile не прошёл caddy validate — проверь ${CADDYFILE}."
  fi

  local panel_path panel_url node_token api_key
  panel_path=$(sed -n 's/^Environment=WEBPROXY_PANEL_PATH=//p' /etc/systemd/system/tproxy-panel.service 2>/dev/null | head -n1 || true)
  panel_url="https://${WPP_DOMAIN}${panel_path}/login"
  api_key=$(cat /var/lib/tproxy-panel/api.key 2>/dev/null || true)
  node_token=$(python3 - "$WPP_DOMAIN" <<'PYWPP' 2>/dev/null || true
import sys
sys.path.insert(0, "/opt/tproxy-panel")
import wpp_nodes
key = open("/var/lib/tproxy-panel/api.key", encoding="ascii").read().strip()
print(wpp_nodes.make_connection_token(sys.argv[1], key))
PYWPP
)

  umask 077
  {
    echo "WEB PANEL PROXY v${WPP_VERSION}"
    echo "Installed: $(date +%Y-%m-%dT%H:%M:%S%z)"
    echo "Panel URL: ${panel_url}"
    echo "Admin login: ${WPP_ADMIN_USER}"
    echo "Admin password: ${admin_pass}"
    echo "Node API token: ${node_token:-<не найден>}"
    echo "Raw API key: ${api_key:-<не найден>}"
    echo "Install log: ${WPP_INSTALL_LOG}"
  } > "$WPP_CREDENTIALS_FILE"
  chmod 600 "$WPP_CREDENTIALS_FILE"

  if systemctl is-active --quiet caddy; then
    ok "Caddy активен."
  else
    warn "Caddy не активен — проверь systemctl status caddy."
  fi
  if systemctl is-active --quiet tproxy-panel; then
    ok "tproxy-panel активен."
  else
    warn "tproxy-panel не активен — проверь systemctl status tproxy-panel."
  fi
  command -v WPP >/dev/null 2>&1 && ok "Консольное меню WPP доступно." || warn "Команда WPP не найдена в PATH."

  ok "Данные панели сохранены в ${WPP_CREDENTIALS_FILE}"
  warn "Порты VPN-протоколов WPP открывает в UFW сам."
  warn "Те же порты нужно открыть в firewall хостинг-провайдера — смотри раздел портов в панели WPP."
  ufw status numbered || true
  install_wpp_update_wrapper
  finish 2
  pause "Проверь ${WPP_CREDENTIALS_FILE}. Enter — далее."
}

configure_telegram() {
  [[ -n "${TELEGRAM_BOT_TOKEN:-}" ]] || { warn "Telegram не настроен: токен не задан."; return 0; }

  set_env_var "$GATEWAY_ENV" "TELEGRAM_BOT_TOKEN" "$TELEGRAM_BOT_TOKEN"
  set_env_var "$UPDATE_ENV" "TELEGRAM_BOT_TOKEN" "$TELEGRAM_BOT_TOKEN"
  set_env_var "$UPDATE_ENV" "TELEGRAM_CHAT_ID" "${TELEGRAM_CHAT_ID:-$TELEGRAM_ADMIN_USER_ID}"

  if run_as_openclaw env TELEGRAM_BOT_TOKEN="$TELEGRAM_BOT_TOKEN" \
       "$OPENCLAW_BIN" channels add --channel telegram --use-env; then
    ok "Telegram-канал добавлен через env."
  else
    warn "Не удалось добавить Telegram-канал — проверь openclaw channels status --probe."
    return 0
  fi

  openclaw_cli config set channels.telegram.enabled true >/dev/null 2>&1 || true
  openclaw_cli config set channels.telegram.dmPolicy "$TELEGRAM_DM_POLICY" >/dev/null 2>&1 \
    || warn "Не удалось записать channels.telegram.dmPolicy."

  local allow_json
  if [[ -n "${TELEGRAM_ADMIN_USER_ID:-}" ]]; then
    allow_json=$(jq -n --arg id "$TELEGRAM_ADMIN_USER_ID" '[$id]')
    openclaw_cli config set channels.telegram.allowFrom "$allow_json" --strict-json >/dev/null 2>&1 \
      || warn "Не удалось записать channels.telegram.allowFrom."
  fi

  if [[ -n "${TELEGRAM_GROUP_IDS:-}" ]]; then
    local groups_json
    groups_json=$(jq -n --arg ids "$TELEGRAM_GROUP_IDS" \
      --arg req "$TELEGRAM_GROUP_REQUIRE_MENTION" '
      ($ids | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0))
       | map({key: ., value: {requireMention: ($req == "true")}}) | from_entries)
    ')
    openclaw_cli config set channels.telegram.groups "$groups_json" --strict-json >/dev/null 2>&1 \
      || warn "Не удалось записать channels.telegram.groups."
  fi

  if openclaw_service_is_active 2>/dev/null; then
    local probe
    probe=$(run_as_openclaw env TELEGRAM_BOT_TOKEN="$TELEGRAM_BOT_TOKEN" \
      "$OPENCLAW_BIN" channels status --probe 2>&1 || true)
    if grep -qiE 'telegram.*(ok|connected|ready)' <<<"$probe"; then
      ok "Telegram-канал отвечает."
    else
      warn "Telegram-канал добавлен, но probe пока не подтвердил соединение."
      warn "Проверь после Шага 4: openclaw channels status --probe"
    fi
  else
    warn "Telegram-канал записан; probe будет после запуска Gateway в Шаге 4."
  fi
}

step_3() {
  guard 3 || return 0
  log "ШАГ 3: OpenClaw — Node.js, установка и onboarding"
  warn "Официальный установщик OpenClaw сам проверит/поставит поддерживаемый Node.js."
  warn "Onboarding выполняется БЕЗ установки user-сервиса: systemd system unit будет в Шаге 4."
  pause "Продолжить?"

  if ! id -u "$OPENCLAW_USER" >/dev/null 2>&1; then
    useradd -m -s /bin/bash "$OPENCLAW_USER"
  fi

  # Rootless-установка в отдельный prefix, принадлежащий openclaw:
  # так openclaw update сможет обновлять пакет без root и без правки /usr/local.
  install -d -o "$OPENCLAW_USER" -g "$OPENCLAW_USER" -m 0755 "$OPENCLAW_PREFIX"
  chown "$OPENCLAW_USER:$OPENCLAW_USER" "$OPENCLAW_PREFIX"
  run_as_openclaw bash -c \
    "curl -fsSL https://openclaw.ai/install-cli.sh | bash -s -- --prefix '${OPENCLAW_PREFIX}' --no-onboard"

  [[ -x "$OPENCLAW_BIN" ]] || die "OpenClaw не найден: ${OPENCLAW_BIN}"
  ln -sfn "$OPENCLAW_BIN" /usr/local/bin/openclaw
  openclaw_cli --version
  openclaw_cli doctor --help >/dev/null 2>&1 || warn "openclaw doctor недоступен — проверь установку."

  local gateway_token="${OPENCLAW_GATEWAY_TOKEN:-}"
  [[ -n "$gateway_token" ]] || gateway_token=$(openssl rand -hex 32)
  OPENCLAW_GATEWAY_TOKEN="$gateway_token"
  set_env_var "$GATEWAY_ENV" "OPENCLAW_GATEWAY_TOKEN" "$gateway_token"
  [[ -z "${CUSTOM_API_KEY:-}" ]] || set_env_var "$GATEWAY_ENV" "CUSTOM_API_KEY" "$CUSTOM_API_KEY"

  # Onboarding пишет конфиг офлайн. Если gateway уже работает, OpenClaw
  # отказывает: "No local mutation was attempted". Останавливаем и поднимаем
  # обратно после настройки.
  local gw_was_active=0
  if openclaw_service_is_active; then
    gw_was_active=1
    warn "Gateway активен — останавливаю на время onboarding."
    openclaw_service_stop
  fi

  if [[ -n "${CUSTOM_BASE_URL:-}" && -n "${CUSTOM_MODEL_ID:-}" && -n "${CUSTOM_API_KEY:-}" ]]; then
    log "Non-interactive onboarding с основным провайдером."
    if ! run_as_openclaw env CUSTOM_API_KEY="$CUSTOM_API_KEY" OPENCLAW_GATEWAY_TOKEN="$gateway_token" \
         "$OPENCLAW_BIN" onboard --non-interactive --accept-risk --skip-health \
           --mode local \
           --agent-name "${OPENCLAW_AGENT_NAME:-main}" \
           --auth-choice custom-api-key \
           --custom-base-url "$CUSTOM_BASE_URL" \
           --custom-model-id "$CUSTOM_MODEL_ID" \
           --custom-compatibility "${CUSTOM_COMPATIBILITY:-openai}" \
           --secret-input-mode ref \
           --gateway-auth token \
           --gateway-token-ref-env OPENCLAW_GATEWAY_TOKEN \
           --gateway-port "$OPENCLAW_PORT" \
           --gateway-bind loopback \
           --skip-channels --skip-ui --skip-hooks --skip-skills --skip-search \
           --no-install-daemon; then
      warn "Non-interactive onboarding не прошёл. Создаю baseline-конфигурацию без модели."
      run_as_openclaw "$OPENCLAW_BIN" setup --baseline || die "openclaw setup --baseline завершился ошибкой."
    fi
  else
    log "Провайдер модели не задан: создаю baseline-конфигурацию без модели."
    run_as_openclaw "$OPENCLAW_BIN" setup --baseline || die "openclaw setup --baseline завершился ошибкой."
  fi

  ensure_store_secret_provider

  if (( gw_was_active )); then
    openclaw_service_start || warn "Gateway не поднялся после onboarding — проверь openclaw-gateway.service."
  fi

  # Gateway должен запускаться без выбранной модели. Модели добавляются позже.
  openclaw_cli config set gateway.mode local >/dev/null 2>&1 \
    || warn "Не удалось записать gateway.mode=local."
  openclaw_cli config set gateway.bind loopback >/dev/null 2>&1 \
    || warn "Не удалось записать gateway.bind=loopback."
  openclaw_cli config set gateway.port "$OPENCLAW_PORT" >/dev/null 2>&1 \
    || warn "Не удалось записать gateway.port."
  openclaw_cli config set gateway.auth.mode token >/dev/null 2>&1 \
    || warn "Не удалось записать gateway.auth.mode=token."
  openclaw_cli config set-ref gateway.auth.token env OPENCLAW_GATEWAY_TOKEN >/dev/null 2>&1 \
    || warn "Не удалось записать gateway.auth.token как SecretRef."

  [[ -z "${DEFAULT_MODEL:-}" ]] || openclaw_cli models set "$DEFAULT_MODEL" \
    || warn "Модель ${DEFAULT_MODEL} пока не активирована — добавь провайдера позже."

  # Onboarding обязан записать gateway.mode=local; проверяем и при необходимости фиксируем.
  if ! openclaw_cli config set gateway.mode local >/dev/null 2>&1; then
    warn "Не удалось явно записать gateway.mode=local — проверь openclaw config get gateway.mode."
  fi
  configure_telegram
  openclaw_cli config file || true
  run_as_openclaw env OPENCLAW_GATEWAY_TOKEN="$gateway_token" "$OPENCLAW_BIN" config validate \
    || warn "config validate нашёл замечания — проверь вывод выше."

  finish 3
  pause "Onboarding завершён. Enter — перейти к systemd-юниту."
}

install_openclaw_agent_wrapper() {
  local uid
  uid=$(id -u "$OPENCLAW_USER")

  cat > /usr/local/bin/openclaw-agent <<'OPENCLAW_AGENT_WRAPPER'
#!/usr/bin/env bash
set -Eeuo pipefail

ENV_FILE="/etc/openclaw-gateway.env"
OPENCLAW_USER="openclaw"
OPENCLAW_BIN="/opt/openclaw/bin/openclaw"
GHOSTDESK_CA="/opt/ghostdesk/tls/server.crt"

# Подставляется install_openclaw_agent_wrapper при генерации.
SERVICE_MODE="__SERVICE_MODE__"
OPENCLAW_UID="__OPENCLAW_UID__"
OPENCLAW_SYSTEMD_UNIT="__OPENCLAW_SYSTEMD_UNIT__"

if [[ "${EUID}" -ne 0 ]]; then
  echo "openclaw-agent: запускай от root" >&2
  exit 1
fi

[[ -r "$ENV_FILE" ]] || {
  echo "openclaw-agent: не найден $ENV_FILE" >&2
  exit 1
}

# Явный список переменных, которые пробрасываются в OpenClaw CLI.
env_keys=(
  OPENCLAW_GATEWAY_TOKEN
  GHOSTDESK_MCP_TOKEN
  TIMEWEB_AI_KEY
  TAVILY_API_KEY
  PERPLEXITY_API_KEY
  BRAVE_API_KEY
  EXA_API_KEY
  FIRECRAWL_API_KEY
  GROQ_API_KEY
  TELEGRAM_BOT_TOKEN
  OPENAI_API_KEY
  YOUTUBE_API_KEY
)
env_values=()
for key in "${env_keys[@]}"; do
  value=$(sed -n "s/^${key}=//p" "$ENV_FILE" 2>/dev/null | head -n1 || true)
  env_values+=("${key}=${value}")
done

runner=()
if command -v runuser >/dev/null 2>&1; then
  runner=(runuser -u "$OPENCLAW_USER" --)
else
  runner=(sudo -u "$OPENCLAW_USER" -H)
fi

env_args=(
  "HOME=/home/${OPENCLAW_USER}"
  "USER=${OPENCLAW_USER}"
  "LOGNAME=${OPENCLAW_USER}"
  "PATH=/home/${OPENCLAW_USER}/.local/bin:/opt/openclaw/bin:/opt/openclaw/tools/node/bin:/usr/local/bin:/usr/bin:/bin"
)

if [[ "$SERVICE_MODE" == "user" ]]; then
  # Чтобы CLI видел systemd --user и мог управлять user-unit.
  env_args+=("XDG_RUNTIME_DIR=/run/user/${OPENCLAW_UID}")
  env_args+=("DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/${OPENCLAW_UID}/bus")
else
  # Подсказываем OpenClaw, какой system unit он обслуживает.
  [[ -z "$OPENCLAW_SYSTEMD_UNIT" ]] || env_args+=("OPENCLAW_SYSTEMD_UNIT=${OPENCLAW_SYSTEMD_UNIT}")
fi

for item in "${env_values[@]}"; do
  key="${item%%=*}"
  value="${item#*=}"
  [[ -n "$value" ]] && env_args+=("${key}=${value}")
done
[[ ! -f "$GHOSTDESK_CA" ]] || env_args+=("NODE_EXTRA_CA_CERTS=${GHOSTDESK_CA}")

exec "${runner[@]}" env "${env_args[@]}" \
  bash -lc 'cd "$HOME" && exec "$@"' bash "$OPENCLAW_BIN" "$@"
OPENCLAW_AGENT_WRAPPER

  sed -i \
    -e "s|__SERVICE_MODE__|${OPENCLAW_SERVICE_MODE:-user}|g" \
    -e "s|__OPENCLAW_UID__|${uid}|g" \
    -e "s|__OPENCLAW_SYSTEMD_UNIT__|${OPENCLAW_SYSTEMD_UNIT:-openclaw-gateway.service}|g" \
    /usr/local/bin/openclaw-agent

  chmod 0755 /usr/local/bin/openclaw-agent
  ok "Установлена обёртка: openclaw-agent (service-mode=${OPENCLAW_SERVICE_MODE:-user})"
}

install_root_openclaw_shim() {
  local rc="/root/.bashrc"
  touch "$rc"
  if ! grep -q 'application-stack openclaw-agent shim' "$rc" 2>/dev/null; then
    cat >> "$rc" <<'ROOT_SHIM'

# application-stack openclaw-agent shim: OpenClaw CLI работает в контексте пользователя openclaw
openclaw() { /usr/local/bin/openclaw-agent "$@"; }
ROOT_SHIM
    ok "В /root/.bashrc добавлена команда openclaw → openclaw-agent."
  fi
}

ensure_openclaw_service_path_dropin() {
  local dropin_dir="/etc/systemd/system/openclaw-gateway.service.d"
  local dropin="${dropin_dir}/10-path.conf"
  install -d -m 0755 "$dropin_dir"
  cat > "$dropin" <<'EOF'
[Service]
Environment=PATH=/home/openclaw/.local/bin:/opt/openclaw/bin:/opt/openclaw/tools/node/bin:/usr/local/bin:/usr/bin:/bin
EOF
  chmod 0644 "$dropin"
  systemctl daemon-reload
  ok "OpenClaw systemd PATH drop-in установлен: ${dropin}"
}

openclaw_user_systemctl() {
  local uid
  uid=$(id -u "$OPENCLAW_USER")
  run_as_openclaw env \
    XDG_RUNTIME_DIR="/run/user/${uid}" \
    DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/${uid}/bus" \
    systemctl --user "$@"
}

# Определяет фактический владелец lifecycle по наличию/активности unit-файлов,
# а не по переменной из answers: при миграции переменная уже новая, а служба ещё старая.
openclaw_detect_service_mode() {
  if systemctl is-active --quiet openclaw-gateway.service 2>/dev/null \
     || [[ -f /etc/systemd/system/openclaw-gateway.service ]]; then
    echo "system"
    return 0
  fi
  local uid unit_file
  uid=$(id -u "$OPENCLAW_USER" 2>/dev/null || echo 1000)
  unit_file="/home/${OPENCLAW_USER}/.config/systemd/user/openclaw-gateway.service"
  if [[ -f "$unit_file" ]] \
     || run_as_openclaw env XDG_RUNTIME_DIR="/run/user/${uid}" \
          DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/${uid}/bus" \
          systemctl --user is-active --quiet openclaw-gateway.service 2>/dev/null; then
    echo "user"
    return 0
  fi
  echo "${OPENCLAW_SERVICE_MODE:-user}"
}

openclaw_service_is_active() {
  if [[ "$(openclaw_detect_service_mode)" == "user" ]]; then
    openclaw_user_systemctl is-active --quiet openclaw-gateway.service 2>/dev/null
  else
    systemctl is-active --quiet openclaw-gateway.service 2>/dev/null
  fi
}

openclaw_service_stop() {
  if [[ "$(openclaw_detect_service_mode)" == "user" ]]; then
    openclaw_user_systemctl stop openclaw-gateway.service 2>/dev/null || true
  else
    systemctl stop openclaw-gateway.service 2>/dev/null || true
  fi
}

openclaw_service_start() {
  if [[ "$(openclaw_detect_service_mode)" == "user" ]]; then
    openclaw_user_systemctl reset-failed openclaw-gateway.service 2>/dev/null || true
    openclaw_user_systemctl start openclaw-gateway.service 2>/dev/null || true
  else
    systemctl reset-failed openclaw-gateway.service 2>/dev/null || true
    systemctl start openclaw-gateway.service 2>/dev/null || true
  fi
}

openclaw_service_restart() {
  if [[ "$(openclaw_detect_service_mode)" == "user" ]]; then
    openclaw_user_systemctl restart openclaw-gateway.service 2>/dev/null || true
  else
    systemctl restart openclaw-gateway.service 2>/dev/null || true
  fi
}

openclaw_service_enable() {
  if [[ "$(openclaw_detect_service_mode)" == "user" ]]; then
    openclaw_user_systemctl enable openclaw-gateway.service 2>/dev/null || true
  else
    systemctl enable openclaw-gateway.service 2>/dev/null || true
  fi
}

openclaw_service_reset_failed() {
  if [[ "$(openclaw_detect_service_mode)" == "user" ]]; then
    openclaw_user_systemctl reset-failed openclaw-gateway.service 2>/dev/null || true
  else
    systemctl reset-failed openclaw-gateway.service 2>/dev/null || true
  fi
}

openclaw_user_unit_prereqs() {
  ensure_packages dbus-user-session
  loginctl enable-linger "$OPENCLAW_USER" >/dev/null 2>&1 \
    || warn "Не удалось включить linger для ${OPENCLAW_USER}."
  ok "linger включён: Gateway будет работать без логина."
}

openclaw_env_permissions() {
  # systemd --user читает EnvironmentFile как пользователь openclaw,
  # поэтому root:root 0600 не подходит. Групповое чтение — компромисс:
  # файл остаётся недоступен остальным пользователям системы.
  if [[ -f "$GATEWAY_ENV" ]]; then
    chown root:"$OPENCLAW_USER" "$GATEWAY_ENV" 2>/dev/null || true
    chmod 0640 "$GATEWAY_ENV" 2>/dev/null || true
  fi
}


# --- Аудит и ужесточение /etc/openclaw-gateway.env --------------------------
#
# Проблема: агент работает под тем же OS-пользователем openclaw, что и
# Gateway, поэтому любой plaintext в env-файле (или в /proc/<pid>/environ)
# ему доступен. Реальное закрытие — держать секреты только в secrets store
# и ссылаться на них через SecretRef.
#
# Убирать переменную из env можно ТОЛЬКО если одновременно:
#   1) в store она лежит как kind=secret;
#   2) в openclaw.json есть хотя бы одна SecretRef с её id;
#   3) её не читают workspace-скрипты через os.environ/getenv/process.env;
#   4) в конфиге нет подстановки ${VAR} (env-expansion для MCP headers и т.п.).

# Поиск забытых plaintext-копий секретов в домашнем каталоге openclaw.
# Реальные случаи, которые надо ловить:
#   ~/.openclaw.restore-secrets/openclaw-secrets.env   — распакованный env-снимок
#   ~/.openclaw.restored-pristine-*/                   — полная копия state
#   ~/.openclaw/workspace/**/*.env                     — локальные env для скриптов
# Секреты не печатаем: только имена файлов, права и ИМЕНА переменных.
# Аудит секретов, которые лежат в конфиге inline, а не через SecretRef.
# Известный случай: mcp.servers.<name>.headers — это map string->string,
# объект SecretRef туда записать нельзя (config set вернёт Invalid).
# Такие значения остаются plaintext в openclaw.json и видны агенту.
# Следы старой платформы: IP прокси/хоста, которые больше не используются.
# Сами по себе IP не секрет, но в файлах рядом могут быть логины/пароли прокси,
# поэтому значения строк не печатаем — только файл и номер строки.
OPENCLAW_OLD_PLATFORM_HOSTS="${OPENCLAW_OLD_PLATFORM_HOSTS:-}"

openclaw_old_platform_scan() {
  local -a hosts=(${OPENCLAW_OLD_PLATFORM_HOSTS})
  local pattern
  pattern=$(printf '%s\\|' "${hosts[@]}"); pattern="${pattern%\\|}"

  log "Поиск следов старой платформы (${OPENCLAW_OLD_PLATFORM_HOSTS})"

  local -a hits=()
  while IFS= read -r f; do
    [[ -n "$f" ]] && hits+=("$f")
  done < <(grep -rIlE "$pattern" \
             /etc /home/"$OPENCLAW_USER" \
             --exclude-dir=.git --exclude-dir=node_modules \
             --exclude-dir=.venv --exclude-dir=logs 2>/dev/null | head -n 40)

  if [[ ${#hits[@]} -eq 0 ]]; then
    ok "Следов не найдено."
    return 0
  fi

  warn "Файлы со следами старой платформы:"
  local f n
  for f in "${hits[@]}"; do
    n=$(grep -cE "$pattern" "$f" 2>/dev/null || echo 0)
    printf '    %-72s совпадений: %s\\n' "$f" "$n"
  done

  warn "Автоматически ничего не удаляю: часть файлов может быть рабочими."
  warn "Проверь вручную: grep -nE '${pattern}' <файл>"
  return 1
}

# Удаляет заведомо мёртвые артефакты старой платформы и бэкапы конфига.
openclaw_old_platform_purge() {
  local stamp dir
  stamp=$(date +%Y%m%d-%H%M%S)
  dir="/var/lib/openclaw-purge/${stamp}"

  local -a targets=(
    "/home/${OPENCLAW_USER}/.openclaw/wa-proxy-fixed.cjs"
    "/home/${OPENCLAW_USER}/.openclaw/skill-env"
  )

  # Бэкапы конфига, в которых остались старые адреса.
  local f
  while IFS= read -r f; do
    [[ -n "$f" ]] && targets+=("$f")
  done < <(find "/home/${OPENCLAW_USER}/.openclaw" -maxdepth 1 -type f \
             -name 'openclaw.json.*' -print0 2>/dev/null \
           | xargs -0 -r grep -lE "$(printf '%s\\|' ${OPENCLAW_OLD_PLATFORM_HOSTS} | sed 's/\\|$//')" 2>/dev/null)

  local -a existing=()
  for f in "${targets[@]}"; do
    [[ -f "$f" ]] && existing+=("$f")
  done

  if [[ ${#existing[@]} -eq 0 ]]; then
    ok "Нечего удалять."
    return 0
  fi

  log "Будут перемещены в ${dir} (с последующим удалением):"
  printf '    %s\\n' "${existing[@]}"

  confirm "Продолжить?" || { warn "Отменено."; return 0; }

  install -d -m 0700 "$dir"
  for f in "${existing[@]}"; do
    mv -f "$f" "$dir/" 2>/dev/null || warn "Не удалось переместить ${f}"
  done

  ok "Перемещено в ${dir}. Проверь и удали: rm -rf ${dir}"
  warn "Скрипты workspace (skills/*/SKILL.md) не тронуты — там только документация."
  return 0
}

# --- skill-env и SKILL.md, указывающие на мёртвую платформу -----------------
#
# Реальные находки:
#   ~/.openclaw/skill-env                      0644, содержит OPENROUTER_PROXY_TOKEN
#   ~/.openclaw/skills/*/SKILL.md              curl http://<старый-хост>/api/skills/...
#   ~/.openclaw/skills-disabled/*/SKILL.md     то же
# Такие скиллы при вызове ходят на старый хост и либо падают, либо тянут
# инструкции с чужого сервера — это ещё и вектор подмены инструкций агенту.

# --- VkusVill MCP proxy как systemd-сервис --------------------------------
#
# Почему не cron-watchdog: `nohup ... &` из cron умирает вместе с сессией
# cron-джобы (logind KillUserProcesses / SIGHUP-цепочка), поэтому прокси
# периодически "есть" в логе, но pgrep пуст. systemd держит процесс сам,
# перезапускает при падении и стартует после ребута.
VKUSVILL_PROXY_UNIT="vkusvill-mcp-proxy.service"
VKUSVILL_PROXY_PORT="8910"
VKUSVILL_PROXY_SCRIPT="/home/openclaw/.openclaw/tools/vkusvill_mcp_proxy.py"
VKUSVILL_PROXY_LOG="/var/log/vkusvill-mcp-proxy.log"

install_vkusvill_proxy_service() {
  if [[ ! -f "$VKUSVILL_PROXY_SCRIPT" ]]; then
    warn "Не найден ${VKUSVILL_PROXY_SCRIPT} — сервис не создаю."
    return 1
  fi

  # Прокси читает ~/.secrets/vkusvill-client-* и ~/.secrets/vkusvill-tokens.json,
  # поэтому запускается строго от openclaw.
  cat > "/etc/systemd/system/${VKUSVILL_PROXY_UNIT}" <<EOF
[Unit]
Description=VkusVill MCP proxy (127.0.0.1:${VKUSVILL_PROXY_PORT} -> https://mcp.vkusvill.ru/mcp)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${OPENCLAW_USER}
Group=${OPENCLAW_USER}
WorkingDirectory=/home/${OPENCLAW_USER}
Environment=HOME=/home/${OPENCLAW_USER}
Environment=PYTHONUNBUFFERED=1
ExecStart=/usr/bin/python3 ${VKUSVILL_PROXY_SCRIPT}
Restart=always
RestartSec=5
StandardOutput=append:${VKUSVILL_PROXY_LOG}
StandardError=append:${VKUSVILL_PROXY_LOG}
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=read-only
ReadWritePaths=/home/${OPENCLAW_USER}/.secrets

[Install]
WantedBy=multi-user.target
EOF

  chmod 0644 "/etc/systemd/system/${VKUSVILL_PROXY_UNIT}"
  install -d -m 0750 "/var/log"
  : >> "$VKUSVILL_PROXY_LOG"
  chown "root:adm" "$VKUSVILL_PROXY_LOG" 2>/dev/null || true
  chmod 0640 "$VKUSVILL_PROXY_LOG"

  systemctl daemon-reload
  systemctl enable --now "$VKUSVILL_PROXY_UNIT" >/dev/null 2>&1 || true
  systemctl restart "$VKUSVILL_PROXY_UNIT"

  # Убираем cron-watchdog: он теперь не нужен и мешает (два процесса на порт).
  if crontab -u "$OPENCLAW_USER" -l 2>/dev/null | grep -q 'vkusvill_mcp_proxy'; then
    ( crontab -u "$OPENCLAW_USER" -l 2>/dev/null | grep -v 'vkusvill_mcp_proxy' ) \
      | crontab -u "$OPENCLAW_USER" - 2>/dev/null || warn "Не удалось убрать cron-watchdog."
    ok "cron-watchdog VkusVill убран."
  fi

  sleep 3
  if systemctl is-active --quiet "$VKUSVILL_PROXY_UNIT"; then
    ok "VkusVill proxy запущен как ${VKUSVILL_PROXY_UNIT}."
  else
    warn "Сервис не поднялся. Последние строки лога:"
    tail -n 20 "$VKUSVILL_PROXY_LOG" 2>/dev/null | sed 's/^/    /'
    return 1
  fi

  local code
  code=$(curl -sS --max-time 5 -o /dev/null -w '%{http_code}' \
    "http://127.0.0.1:${VKUSVILL_PROXY_PORT}/mcp" 2>/dev/null || echo 000)
  [[ "$code" == "000" ]] \
    && warn "Порт ${VKUSVILL_PROXY_PORT} не отвечает, хотя сервис активен." \
    || ok "MCP proxy отвечает: HTTP ${code}."
  return 0
}

# amoCRM long-lived token: не MCP, а прямой токен для API.
# Проверяем, что файл читается пользователем openclaw и что это JWT,
# и показываем aud/exp — по ним видно аккаунт и срок жизни.
openclaw_amocrm_token_check() {
  local f="/home/${OPENCLAW_USER}/.secrets/amocrm-token"
  if [[ ! -f "$f" ]]; then
    warn "Нет файла ${f}."
    return 1
  fi

  local owner mode size
  owner=$(stat -c '%U:%G' "$f" 2>/dev/null || echo '?')
  mode=$(stat -c '%a' "$f" 2>/dev/null || echo '?')
  size=$(stat -c '%s' "$f" 2>/dev/null || echo '?')
  log "amoCRM token: ${owner} ${mode} ${size} байт"

  if [[ "$owner" != "${OPENCLAW_USER}:${OPENCLAW_USER}" ]]; then
    warn "Владелец ${owner}: процесс openclaw НЕ сможет прочитать токен."
    confirm "Исправить на ${OPENCLAW_USER}:${OPENCLAW_USER} 0600?" \
      && chown "${OPENCLAW_USER}:${OPENCLAW_USER}" "$f" && chmod 0600 "$f" \
      && ok "Права исправлены."
  elif [[ "$mode" != "600" ]]; then
    chmod 0600 "$f" && ok "Права приведены к 0600."
  fi

  # Разбор JWT без сетевых вызовов и без печати самого токена.
  sudo -u "$OPENCLAW_USER" -H python3 - "$f" <<'PY' 2>/dev/null || warn "Не удалось разобрать токен."
import base64, json, sys, time
raw = open(sys.argv[1]).read().strip()
parts = raw.split('.')
if len(parts) != 3:
    print(f"не JWT: длина {len(raw)} символов (возможно, это не long-lived token)")
    raise SystemExit(0)
def pad(s): return s + '=' * (-len(s) % 4)
try:
    payload = json.loads(base64.urlsafe_b64decode(pad(parts[1])))
except Exception as exc:
    print("не удалось декодировать payload:", exc)
    raise SystemExit(0)
now = int(time.time())
exp = payload.get('exp')
print("aud (поддомен):", payload.get('aud'))
print("account_id:", payload.get('account_id'))
if exp:
    left = exp - now
    days = left // 86400
    state = "истёк" if left <= 0 else f"осталось {days} дн."
    print("exp:", time.strftime('%Y-%m-%d %H:%M:%S UTC', time.gmtime(exp)), f"({state})")
else:
    print("exp: нет поля (токен без срока)")
PY

  # Живая проверка. ВАЖНО: aud в JWT — это UUID аккаунта, а НЕ поддомен.
  # Домен берём из AMOCRM_BASE_URL (по умолчанию pavlovagency.amocrm.ru).
  local base="${AMOCRM_BASE_URL:-}"
  if [[ -z "$base" ]]; then
    base=$(sed -n 's/^AMOCRM_BASE_URL=//p' "$GATEWAY_ENV" 2>/dev/null | head -n1 || true)
    base="${base%\"}"; base="${base#\"}"
  fi
  if [[ -z "$base" ]]; then
    warn "AMOCRM_BASE_URL не задан — пропускаю живую проверку."
    return 0
  fi

  local token code_account code_leads
  token=$(sudo -u "$OPENCLAW_USER" -H cat "$f" 2>/dev/null | tr -d '\r\n')
  code_account=$(curl -sS --max-time 20 -o /dev/null -w '%{http_code}' \
    -H "Authorization: Bearer ${token}" \
    "${base%/}/api/v4/account" 2>/dev/null || echo 000)
  code_leads=$(curl -sS --max-time 20 -o /dev/null -w '%{http_code}' \
    -H "Authorization: Bearer ${token}" \
    "${base%/}/api/v4/leads?limit=1" 2>/dev/null || echo 000)
  unset token

  printf '    %-28s %s\n' "account:" "$code_account"
  printf '    %-28s %s\n' "leads:" "$code_leads"

  case "$code_account" in
    200) ok "amoCRM: токен живой (${base})." ;;
    401) warn "amoCRM: 401 — токен отозван/недействителен. Выпусти новый long-lived token." ;;
    403) warn "amoCRM: 403 — токен валиден, но нет прав на /api/v4/account." ;;
    000) warn "amoCRM: нет соединения с ${base}." ;;
    *)   warn "amoCRM: неожиданный ответ ${code_account} от ${base}." ;;
  esac
  return 0
}

openclaw_skill_env_harden() {
  local f="${OPENCLAW_HOME}/skill-env"
  if [[ ! -f "$f" ]]; then
    ok "skill-env отсутствует."
    return 0
  fi

  local mode owner
  mode=$(stat -c '%a' "$f" 2>/dev/null || echo '?')
  owner=$(stat -c '%U:%G' "$f" 2>/dev/null || echo '?')
  warn "skill-env: ${owner} ${mode} $(stat -c '%s' "$f" 2>/dev/null) байт"

  if [[ "$mode" != "600" ]]; then
    chmod 0600 "$f" && ok "Права skill-env приведены к 0600."
  fi
  [[ "$owner" == "${OPENCLAW_USER}:${OPENCLAW_USER}" ]] \
    || chown "${OPENCLAW_USER}:${OPENCLAW_USER}" "$f" 2>/dev/null || true

  log "Переменные в skill-env (значения не печатаю):"
  grep -oE '^[A-Z][A-Z0-9_]{2,}=' "$f" 2>/dev/null | tr -d '=' | sed 's/^/    /'

  warn "Если там живые токены — перенеси их в secrets store и очисти файл:"
  warn "  : > ${f} && chmod 0600 ${f}"
  return 0
}

# Скиллы, которые тянут инструкции с мёртвого хоста, надо отключить:
# агент не должен исполнять инструкции с чужого сервера.
openclaw_skills_old_platform_fix() {
  local pattern
  pattern=$(printf '%s\|' ${OPENCLAW_OLD_PLATFORM_HOSTS}); pattern="${pattern%\|}"

  local -a hits=()
  local f
  while IFS= read -r f; do
    [[ -n "$f" ]] && hits+=("$f")
  done < <(grep -rlE "$pattern" \
             "${OPENCLAW_HOME}/skills" "${OPENCLAW_HOME}/skills-disabled" \
             2>/dev/null)

  if [[ ${#hits[@]} -eq 0 ]]; then
    ok "Скиллов со ссылками на старую платформу нет."
    return 0
  fi

  warn "Скиллы со ссылками на старую платформу:"
  for f in "${hits[@]}"; do
    printf '    %s\n' "$f"
  done

  confirm "Отключить эти скиллы (переименовать SKILL.md → SKILL.md.disabled)?" \
    || { warn "Отменено."; return 0; }

  local stamp
  stamp=$(date +%Y%m%d-%H%M%S)
  local n=0
  for f in "${hits[@]}"; do
    if [[ "$f" == *.md && "$f" != *.disabled ]]; then
      mv -f "$f" "${f}.disabled-${stamp}" 2>/dev/null && n=$((n+1))
    fi
  done
  ok "Отключено скиллов: ${n}. Вернуть: переименовать обратно."
  return 0
}

# Прокси VkusVill — единственный потребитель ~/.secrets/vkusvill-*.
# Если он лежит, MCP vkusvill мёртв, хотя в конфиге прописан.
openclaw_vkusvill_proxy_health() {
  local port="${VKUSVILL_PROXY_PORT:-8910}"
  local code
  code=$(curl -sS --max-time 5 -o /dev/null -w '%{http_code}' \
    "http://127.0.0.1:${port}/mcp" 2>/dev/null || echo 000)

  if [[ "$code" != "000" ]]; then
    ok "VkusVill proxy отвечает на 127.0.0.1:${port} (HTTP ${code})."
    return 0
  fi

  warn "VkusVill proxy не отвечает на 127.0.0.1:${port}."
  pgrep -af 'vkusvill_mcp_proxy' || warn "Процесс vkusvill_mcp_proxy не запущен."
  [[ -r /tmp/vkproxy.log ]] && { warn "Последние строки /tmp/vkproxy.log:"; tail -n 15 /tmp/vkproxy.log | sed 's/^/    /'; }
  return 1
}

openclaw_mcp_inline_secret_audit() {
  local cfg="$OPENCLAW_HOME/openclaw.json"
  [[ -r "$cfg" ]] || { warn "Нет ${cfg}"; return 1; }

  log "Аудит inline-секретов в MCP-конфиге"
  local rows
  rows=$(jq -r '
    (.mcp.servers // {}) | to_entries[] as $s
    | ($s.value.headers // {}) | to_entries[]
    | select(.value | type == "string")
    | select((.value | length) > 0)
    | [$s.key, .key, (.value | length | tostring)] | @tsv
  ' "$cfg" 2>/dev/null || true)

  if [[ -z "$rows" ]]; then
    ok "Inline-секретов в mcp.servers.*.headers не найдено."
  else
    warn "Найдены inline-значения в заголовках MCP (значения не печатаю):"
    printf '    %-20s %-20s %s\n' "SERVER" "HEADER" "ДЛИНА"
    while IFS=$'\t' read -r srv hdr len; do
      [[ -n "$srv" ]] || continue
      printf '    %-20s %-20s %s\n' "$srv" "$hdr" "$len"
    done <<<"$rows"
    warn "headers принимает только строки: SecretRef туда не записать."
    warn "Варианты: оставить в env-файле 0600 и не давать агенту exec,"
    warn "либо убрать auth у MCP и полагаться на loopback + TLS."
  fi

  # Проверяем, есть ли вообще в схеме MCP поле для ссылки на секрет.
  local has_ref
  has_ref=$(openclaw_cli config schema 2>/dev/null \
    | jq -r '[paths | map(tostring) | join(".")
             | select(test("mcp.*(secretRef|apiKey|auth|token|headersFromEnv)"))] | length' \
      2>/dev/null || echo 0)
  if [[ "${has_ref:-0}" -gt 0 ]]; then
    ok "В схеме есть поля для ссылок на секреты в MCP — смотри:"
    openclaw_cli config schema 2>/dev/null \
      | jq -r 'paths | map(tostring) | join(".")
               | select(test("mcp.*(secretRef|apiKey|auth|token|headersFromEnv)"))' \
      | head -10 | sed 's/^/    /'
  else
    warn "В схеме нет поля SecretRef для MCP-заголовков — только inline строки."
  fi
  return 0
}

# Гигиена каталога ~/.secrets: там лежат файлы, которые читают workspace-скрипты.
openclaw_secrets_dir_harden() {
  local dir="/home/${OPENCLAW_USER}/.secrets"
  if [[ ! -d "$dir" ]]; then
    ok "Каталог ${dir} отсутствует — нечего ужесточать."
    return 0
  fi

  local cur_owner cur_mode
  cur_owner=$(stat -c '%U:%G' "$dir" 2>/dev/null || echo '?')
  cur_mode=$(stat -c '%a' "$dir" 2>/dev/null || echo '?')
  log "Каталог ${dir}: ${cur_owner} ${cur_mode}"

  if [[ "$cur_owner" != "${OPENCLAW_USER}:${OPENCLAW_USER}" || "$cur_mode" != "700" ]]; then
    chown "$OPENCLAW_USER:$OPENCLAW_USER" "$dir" 2>/dev/null || true
    chmod 0700 "$dir" 2>/dev/null || true
    ok "Права каталога приведены к 0700 ${OPENCLAW_USER}:${OPENCLAW_USER}."
  else
    ok "Права каталога в порядке."
  fi

  local f fixed=0
  while IFS= read -r -d '' f; do
    local m
    m=$(stat -c '%a' "$f" 2>/dev/null || echo '?')
    if [[ "$m" != "600" ]]; then
      chmod 0600 "$f" 2>/dev/null || true
      fixed=$((fixed+1))
    fi
  done < <(find "$dir" -maxdepth 1 -type f -print0 2>/dev/null)

  (( fixed > 0 )) && ok "Файлов с исправленными правами: ${fixed}." \
                  || ok "Права файлов в порядке."

  log "Содержимое ${dir} (только имена):"
  find "$dir" -maxdepth 1 -type f -printf '    %f (%s байт)\n' 2>/dev/null | sort
  return 0
}

openclaw_secrets_leftover_scan() {
  local home_dir="/home/${OPENCLAW_USER}"
  local found=0

  log "Поиск plaintext-копий секретов в ${home_dir}"

  # 1. Каталоги-остатки restore/бэкапов рядом с .openclaw
  local d
  while IFS= read -r d; do
    [[ -n "$d" ]] || continue
    found=1
    warn "Каталог-остаток: ${d}"
    du -sh "$d" 2>/dev/null | sed 's/^/    размер: /'
    stat -c '    права: %A %U:%G' "$d" 2>/dev/null || true
  done < <(find "$home_dir" -maxdepth 1 -type d \
             \( -name '.openclaw.restore*' -o -name '.openclaw.restored*' \
                -o -name '.openclaw.before-restore*' -o -name '.openclaw.pre-restore*' \
                -o -name '.openclaw.bak*' -o -name '.openclaw.backup*' \
                -o -name '.openclaw.orig*' -o -name '.openclaw.old*' \) 2>/dev/null)

  # 2. env-файлы вне штатных мест
  local f
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    found=1
    local names
    names=$(grep -oE '^[A-Z][A-Z0-9_]{2,}=' "$f" 2>/dev/null | tr -d '=' | sort -u | paste -sd, -)
    warn "env-файл: ${f}"
    stat -c '    права: %A %U:%G %s байт' "$f" 2>/dev/null || true
    [[ -n "$names" ]] && printf '    переменные: %s\n' "$names"
  done < <(find "$home_dir" -xdev -type f \
             \( -name '*.env' -o -name '*secrets*.env' -o -name '.env.*' \) \
             -not -path "${OPENCLAW_HOME}/.env" \
             -not -path '*/node_modules/*' -not -path '*/.venv/*' \
             -not -path '*/git-install/*' -not -path '*/.git/*' \
             2>/dev/null | head -n 20)

  # 3. Токен-подобные значения в скриптах workspace (только факт, не значение)
  # -I: не считать бинарники (jpg/pdf) токенами.
  # Точные префиксы реальных токенов, чтобы не ловить base64 в HTML-экспортах.
  local hits
  hits=$(grep -rIlE '(^|[^A-Za-z0-9])(sk-[A-Za-z0-9]{20,}|gsk_[A-Za-z0-9]{20,}|xox[bap]-[A-Za-z0-9-]{10,}|ghp_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}|[0-9]{8,10}:AA[A-Za-z0-9_-]{33,})' \
           --exclude-dir=.git --exclude-dir=.venv --exclude-dir=node_modules \
           --exclude-dir=assets --exclude-dir=export-* --exclude-dir=manual-* \
           "${OPENCLAW_HOME}/workspace" 2>/dev/null | head -n 10 || true)
  if [[ -n "$hits" ]]; then
    found=1
    warn "Похоже на токены внутри файлов workspace:"
    printf '    %s\n' $hits
  fi

  if [[ "$found" -eq 0 ]]; then
    ok "Plaintext-остатков не найдено."
    return 0
  fi

  warn "Найдены потенциальные plaintext-копии. Проверь и удали:"
  warn "  shred -u <файл>; rm -rf <каталог>"
  warn "Скрипт ничего не удаляет автоматически."
  return 1
}

# Удаление найденных plaintext-остатков. Секреты не печатаем.
# Для файлов используем shred, для каталогов — rm -rf после подтверждения.
openclaw_leftovers_cleanup() {
  local home_dir="/home/${OPENCLAW_USER}"
  local -a dirs=() files=()

  while IFS= read -r d; do
    [[ -n "$d" ]] && dirs+=("$d")
  done < <(find "$home_dir" -maxdepth 1 -type d \
             \( -name '.openclaw.restore*' -o -name '.openclaw.restored*' \
                -o -name '.openclaw.before-restore*' -o -name '.openclaw.pre-restore*' \
                -o -name '.openclaw.bak*' -o -name '.openclaw.backup*' \
                -o -name '.openclaw.orig*' -o -name '.openclaw.old*' \) 2>/dev/null)

  while IFS= read -r f; do
    [[ -n "$f" ]] && files+=("$f")
  done < <(find "$home_dir" -xdev -type f \
             \( -name '*.env' -o -name '*secrets*.env' -o -name '.env.*' \) \
             -not -path "${OPENCLAW_HOME}/.env" 2>/dev/null | head -n 20)

  if [[ ${#dirs[@]} -eq 0 && ${#files[@]} -eq 0 ]]; then
    ok "Plaintext-остатков нет — чистить нечего."
    return 0
  fi

  # Убеждаемся, что на них нет ссылок и процессов.
  local d f refs
  for d in "${dirs[@]}"; do
    refs=$(grep -rIl -- "$(basename "$d")" \
             /etc/systemd/system "/home/${OPENCLAW_USER}/.config/systemd/user" \
             "$OPENCLAW_HOME/openclaw.json" 2>/dev/null | head -n1 || true)
    [[ -z "$refs" ]] || { warn "На ${d} есть ссылка в ${refs} — пропускаю."; continue; }
    pgrep -af "$(basename "$d")" >/dev/null 2>&1 \
      && { warn "Процесс использует ${d} — пропускаю."; continue; }
    log "К удалению: ${d} ($(du -sh "$d" 2>/dev/null | cut -f1))"
  done
  for f in "${files[@]}"; do
    log "К удалению (shred): ${f} ($(stat -c '%s' "$f" 2>/dev/null || echo '?') байт)"
  done

  confirm "Удалить перечисленное безвозвратно?" || { warn "Отменено."; return 0; }

  local removed=0
  for f in "${files[@]}"; do
    shred -u "$f" 2>/dev/null || rm -f "$f"
    removed=$((removed+1))
  done
  for d in "${dirs[@]}"; do
    refs=$(grep -rIl -- "$(basename "$d")" \
             /etc/systemd/system "/home/${OPENCLAW_USER}/.config/systemd/user" \
             "$OPENCLAW_HOME/openclaw.json" 2>/dev/null | head -n1 || true)
    [[ -z "$refs" ]] || continue
    rm -rf "$d" && removed=$((removed+1))
  done

  ok "Удалено объектов: ${removed}."
  warn "Если в удалённых файлах были живые токены — их надо ротировать."
  return 0
}

env_var_workspace_consumers() {
  local var="$1"
  grep -rlE "(environ|getenv|process\.env)[^\"']*[\"']?${var}[\"']?" \
    --exclude-dir=.git --exclude-dir=.venv --exclude-dir=node_modules \
    --exclude-dir=node_modules --exclude-dir=.cache \
    "$OPENCLAW_HOME/workspace" 2>/dev/null | head -n 5 || true
}

# Все переменные, на которые openclaw.json ссылается как ${VAR} или $VAR.
# Такие имена обязаны присутствовать в окружении Gateway: иначе config
# выдаёт "Missing env var ... feature using this value will be unavailable".
openclaw_config_env_refs() {
  local cfg="$OPENCLAW_HOME/openclaw.json"
  [[ -r "$cfg" ]] || return 0
  grep -oE '\$\{[A-Z][A-Z0-9_]*\}|\$[A-Z][A-Z0-9_]*' "$cfg" 2>/dev/null \
    | sed -E 's/^\$\{?//; s/\}$//' | sort -u
}

env_var_config_expansion() {
  local var="$1"
  openclaw_config_env_refs | grep -qx "$var"
}

# Есть ли в конфиге неразрешённые ${VAR} (их видно в gateway status).
openclaw_config_missing_env_warnings() {
  local out
  out=$(openclaw_cli gateway status 2>&1 || true)
  printf '%s\n' "$out" | grep -qiE 'Missing .*var|Missing env var'
}

# Ждём, пока Gateway поднимется (health.ok).
openclaw_wait_gateway_health() {
  local tries="${1:-40}" i
  for i in $(seq 1 "$tries"); do
    if openclaw_cli health --json --timeout 5000 2>/dev/null | jq -e '.ok == true' >/dev/null 2>&1; then
      return 0
    fi
    sleep 2
  done
  return 1
}

# Предупреждения о Missing env var могут появляться на первых секундах после
# рестарта (Gateway ещё читает конфиг). Поэтому проверяем с повторами и только
# после успешного health.
openclaw_wait_no_missing_env() {
  local tries="${1:-15}" i
  openclaw_wait_gateway_health 40 || return 1
  for i in $(seq 1 "$tries"); do
    openclaw_config_missing_env_warnings || return 0
    sleep 2
  done
  return 1
}

env_var_cron_usage() {
  local var="$1"
  { crontab -l 2>/dev/null; crontab -u "$OPENCLAW_USER" -l 2>/dev/null; } \
    | grep -q "$var" 2>/dev/null
}

# Печатает таблицу: VAR | store-kind | SecretRef | consumers | вердикт
openclaw_env_audit() {
  local env_file="${1:-$GATEWAY_ENV}"
  [[ -r "$env_file" ]] || { warn "Нет файла $env_file"; return 1; }

  openclaw_secrets_leftover_scan || true
  echo

  local store_json
  store_json=$(openclaw_cli secrets store list --json 2>/dev/null || echo '[]')

  # Переменные, без которых конфиг не резолвится: их удалять нельзя.
  local -a cfg_refs=()
  mapfile -t cfg_refs < <(openclaw_config_env_refs)
  if [[ ${#cfg_refs[@]} -gt 0 ]]; then
    log "openclaw.json ссылается на переменные окружения:"
    printf '    %s\n' "${cfg_refs[@]}"
    echo
  fi

  local cfg="$OPENCLAW_HOME/openclaw.json"
  printf '%-26s %-8s %-6s %-9s %s\n' "VAR" "STORE" "REF" "EXPAND" "ВЕРДИКТ"
  printf '%-26s %-8s %-6s %-9s %s\n' "--------------------------" "--------" "------" "---------" "--------"

  local var kind refs expand cons verdict
  while IFS= read -r var; do
    [[ -n "$var" ]] || continue
    kind=$(jq -r --arg n "$var" '.[]? | select(.name == $n) | .kind' \
      <<<"$store_json" 2>/dev/null | head -n1)
    [[ -n "$kind" ]] || kind="-"
    refs=$(grep -c "\"id\"[[:space:]]*:[[:space:]]*\"${var}\"" "$cfg" 2>/dev/null || true)
    refs="${refs:-0}"
    expand="no"
    env_var_config_expansion "$var" && expand="yes"
    cons=$(env_var_workspace_consumers "$var")

    if [[ "$kind" != "secret" ]]; then
      verdict="KEEP (не секрет / нет в store)"
    elif [[ "$refs" -lt 1 ]]; then
      verdict="KEEP (нет SecretRef — нужен ручной разбор)"
    elif [[ "$expand" == "yes" ]]; then
      verdict="KEEP (используется как \${${var}} в конфиге)"
    elif [[ -n "$cons" ]]; then
      verdict="KEEP (читают скрипты: $(tr '\n' ' ' <<<"$cons" | cut -c1-40))"
    elif env_var_cron_usage "$var"; then
      verdict="KEEP (упоминается в cron)"
    else
      verdict="REMOVE (уже в store)"
    fi
    printf '%-26s %-8s %-6s %-9s %s\n' "$var" "$kind" "$refs" "$expand" "$verdict"
  done < <(grep -oE '^[A-Z][A-Z0-9_]*=' "$env_file" 2>/dev/null | tr -d '=' | sort -u)
}

# Убирает из env-файла переменные с вердиктом MOVE, с проверкой и откатом.
# Проверка: все ${VAR} из конфига должны присутствовать в окружении Gateway
# (GATEWAY_ENV) или в ADMIN_ENV. Иначе фича молча отключается.
openclaw_config_env_check() {
  local -a refs=()
  mapfile -t refs < <(openclaw_config_env_refs)

  if [[ ${#refs[@]} -eq 0 ]]; then
    ok "openclaw.json не использует \${VAR}-подстановки."
    return 0
  fi

  log "Ссылки конфига на переменные окружения:"
  local v where missing=0
  for v in "${refs[@]}"; do
    where=""
    grep -qE "^${v}=" "$GATEWAY_ENV" 2>/dev/null && where="${GATEWAY_ENV}"
    if [[ -z "$where" ]] && grep -qE "^${v}=" "$ADMIN_ENV" 2>/dev/null; then
      where="${ADMIN_ENV} (root-only, Gateway НЕ видит!)"
    fi
    if [[ -z "$where" ]]; then
      printf '    %-28s ОТСУТСТВУЕТ\n' "$v"
      missing=$((missing+1))
    else
      printf '    %-28s %s\n' "$v" "$where"
    fi
  done

  if (( missing > 0 )); then
    warn "Переменных не хватает: ${missing}. Соответствующие фичи отключены."
    return 1
  fi
  ok "Все \${VAR} из конфига присутствуют в окружении Gateway."
  return 0
}

# Восстановление потерянного значения из бэкапов (частный случай GHOSTDESK_MCP_TOKEN).
# Ищет литеральные значения в env-бэкапах и старых openclaw.json, ничего не печатая.
openclaw_restore_env_var_from_backup() {
  local var="${1:?укажи имя переменной}"
  local -a cands=()
  local f line

  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    line=$(grep -m1 -E "^${var}=.+" "$f" 2>/dev/null || true)
    [[ -n "$line" ]] && cands+=("$f")
  done < <(ls -1t /etc/openclaw-gateway.env* /etc/openclaw-admin.env* \
             2>/dev/null | grep -v '\.bak-.*\.bak-' || true)

  if [[ ${#cands[@]} -eq 0 ]]; then
    warn "Значение ${var} в env-бэкапах не найдено."
    warn "Варианты: взять токен из настроек сервиса или выпустить новый."
    return 1
  fi

  log "Кандидаты (значение не печатаю):"
  local i=1
  for f in "${cands[@]}"; do
    printf '    %d) %s (%s байт)\n' "$i" "$f" "$(stat -c '%s' "$f" 2>/dev/null)"
    i=$((i+1))
  done

  local pick="${2:-1}"
  [[ "$pick" =~ ^[0-9]+$ ]] || { warn "Номер кандидата должен быть числом."; return 1; }
  (( pick >= 1 && pick <= ${#cands[@]} )) || { warn "Нет кандидата №${pick}."; return 1; }

  local src="${cands[$((pick-1))]}"
  local value
  value=$(sed -n "s/^${var}=//p" "$src" 2>/dev/null | head -n1)
  value="${value%\"}"; value="${value#\"}"
  [[ -n "$value" ]] || { warn "Пустое значение в ${src}."; return 1; }

  # Возвращаем в GATEWAY_ENV: именно его читает процесс Gateway.
  if grep -qE "^${var}=" "$GATEWAY_ENV" 2>/dev/null; then
    sed -i "s|^${var}=.*|${var}=${value}|" "$GATEWAY_ENV"
  else
    printf '%s=%s\n' "$var" "$value" >> "$GATEWAY_ENV"
  fi
  openclaw_env_permissions
  openclaw_admin_env_permissions
  ok "${var} восстановлен в ${GATEWAY_ENV} из ${src}."

  openclaw_restart_gateway_quiet || true
  sleep 12
  if openclaw_config_missing_env_warnings; then
    warn "Предупреждения о Missing env var остались — проверь gateway status."
    return 1
  fi
  ok "Конфиг резолвится, предупреждений нет."
  return 0
}

# --- GhostDesk MCP token: проверка и восстановление -------------------------
#
# GhostDesk слушает https://127.0.0.1:3000/mcp с самоподписанным сертификатом
# и проверяет заголовок Authorization. В openclaw.json он подставляется как
# ${GHOSTDESK_MCP_TOKEN}, поэтому переменная обязана быть в окружении Gateway.
# Если значение потеряно, MCP молча отключается ("Missing env var").
openclaw_ghostdesk_probe() {
  local token="${1:-}"
  if [[ -z "$token" ]]; then
    token=$(sed -n 's/^GHOSTDESK_MCP_TOKEN=//p' "$GATEWAY_ENV" 2>/dev/null | head -n1 || true)
    token="${token%\"}"; token="${token#\"}"
  fi
  [[ -n "$token" ]] || { printf '000'; return 0; }

  local ca_opt=()
  [[ -r "$GHOSTDESK_CA_FILE" ]] && ca_opt=(--cacert "$GHOSTDESK_CA_FILE")

  curl -sS --max-time 10 -o /dev/null -w '%{http_code}' \
    "${ca_opt[@]}" \
    -H "Authorization: Bearer ${token}" \
    -H 'Content-Type: application/json' \
    -H 'Accept: application/json, text/event-stream' \
    -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"probe","version":"0"}}}' \
    "$GHOSTDESK_MCP_URL" 2>/dev/null || printf '000'
}

# Собирает кандидатов токена из бэкапов конфига и env-файлов, пробует каждый.
# Печатает только источник и HTTP-код, значения не раскрывает.
openclaw_ghostdesk_token_recover() {
  local -a sources=() values=()

  # 1) текущий env
  local cur
  cur=$(sed -n 's/^GHOSTDESK_MCP_TOKEN=//p' "$GATEWAY_ENV" 2>/dev/null | head -n1 || true)
  cur="${cur%\"}"; cur="${cur#\"}"
  if [[ -n "$cur" ]]; then
    sources+=("${GATEWAY_ENV} (текущий)")
    values+=("$cur")
  fi

  # 2) литеральные Authorization в бэкапах openclaw.json
  local f auth
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    auth=$(python3 - "$f" <<'PY' 2>/dev/null || true
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    raise SystemExit(0)
v = (((d.get('mcp') or {}).get('servers') or {}).get('ghostdesk') or {}).get('headers', {}).get('Authorization')
if isinstance(v, str) and v and '${' not in v:
    print(v)
PY
)
    [[ -n "$auth" ]] || continue
    auth="${auth#Bearer }"; auth="${auth#bearer }"
    sources+=("$f")
    values+=("$auth")
  done < <(ls -1t "$OPENCLAW_HOME"/openclaw.json* 2>/dev/null)

  # 3) env-бэкапы
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    local v
    v=$(sed -n 's/^GHOSTDESK_MCP_TOKEN=//p' "$f" 2>/dev/null | head -n1 || true)
    v="${v%\"}"; v="${v#\"}"
    [[ -n "$v" ]] || continue
    sources+=("$f")
    values+=("$v")
  done < <(ls -1t /etc/openclaw-gateway.env* /etc/openclaw-admin.env* 2>/dev/null)

  if [[ ${#values[@]} -eq 0 ]]; then
    warn "Кандидатов не найдено. Нужен токен со стороны GhostDesk:"
    warn "  docker inspect ghostdesk --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -i token"
    warn "  grep -rIn 'MCP_TOKEN\\|Authorization' /opt/ghostdesk 2>/dev/null | head"
    return 1
  fi

  log "Проверяю кандидатов против GhostDesk (значения не печатаю):"
  local i code good_idx=""
  for i in "${!values[@]}"; do
    code=$(openclaw_ghostdesk_probe "${values[$i]}")
    printf '    %d) HTTP %s  %s\n' "$((i+1))" "$code" "${sources[$i]}"
    [[ "$code" == "200" && -z "$good_idx" ]] && good_idx="$i"
  done

  if [[ -z "$good_idx" ]]; then
    warn "Ни один кандидат не дал HTTP 200."
    warn "Если GhostDesk отвечает 401 — токен на его стороне другой:"
    warn "  docker inspect ghostdesk --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -i token"
    warn "  ls -la /opt/ghostdesk; grep -rIn 'token' /opt/ghostdesk/*.env 2>/dev/null"
    return 1
  fi

  local good="${values[$good_idx]}"
  sed -i "/^GHOSTDESK_MCP_TOKEN=/d" "$GATEWAY_ENV" 2>/dev/null || true
  printf 'GHOSTDESK_MCP_TOKEN=%s\n' "$good" >> "$GATEWAY_ENV"
  chown "root:${OPENCLAW_USER}" "$GATEWAY_ENV" 2>/dev/null || true
  chmod 0640 "$GATEWAY_ENV" 2>/dev/null || true

  printf '%s' "$good" | openclaw_cli secrets store set GHOSTDESK_MCP_TOKEN \
    --kind secret --value-file - >/dev/null 2>&1 || warn "Не удалось обновить store."

  ok "Рабочий токен взят из: ${sources[$good_idx]}"
  openclaw_restart_gateway_quiet || true
  sleep 15
  if openclaw_config_missing_env_warnings; then
    warn "Предупреждения о Missing env var остались."
    return 1
  fi
  ok "Конфиг резолвится, GhostDesk MCP должен быть доступен."
  return 0
}

# Права env-файлов: после ручных правок они часто уезжают.
openclaw_env_permissions_check() {
  local f
  for f in "$GATEWAY_ENV" "$ADMIN_ENV"; do
    [[ -f "$f" ]] || continue
    local owner mode
    owner=$(stat -c '%U:%G' "$f" 2>/dev/null || echo '?')
    mode=$(stat -c '%a' "$f" 2>/dev/null || echo '?')
    printf '    %-32s %-16s %s\n' "$f" "$owner" "$mode"
  done

  if [[ -f "$GATEWAY_ENV" ]]; then
    local want_owner="root:${OPENCLAW_USER}" want_mode="640"
    local owner mode
    owner=$(stat -c '%U:%G' "$GATEWAY_ENV" 2>/dev/null || echo '?')
    mode=$(stat -c '%a' "$GATEWAY_ENV" 2>/dev/null || echo '?')
    if [[ "$owner" != "$want_owner" || "$mode" != "$want_mode" ]]; then
      warn "Права ${GATEWAY_ENV} неверные (${owner} ${mode}) — исправляю."
      chown "$want_owner" "$GATEWAY_ENV" && chmod "$want_mode" "$GATEWAY_ENV" \
        && ok "Приведено к ${want_owner} ${want_mode}."
    else
      ok "${GATEWAY_ENV}: ${want_owner} ${want_mode}."
    fi
  fi

  if [[ -f "$ADMIN_ENV" ]]; then
    local owner mode
    owner=$(stat -c '%U:%G' "$ADMIN_ENV" 2>/dev/null || echo '?')
    mode=$(stat -c '%a' "$ADMIN_ENV" 2>/dev/null || echo '?')
    if [[ "$owner" != "root:root" || "$mode" != "600" ]]; then
      warn "Права ${ADMIN_ENV} неверные (${owner} ${mode}) — исправляю."
      chown root:root "$ADMIN_ENV" && chmod 0600 "$ADMIN_ENV" \
        && ok "Приведено к root:root 600."
    else
      ok "${ADMIN_ENV}: root:root 600."
    fi
  fi
  return 0
}

# --- GhostDesk: взять токен со стороны контейнера ---------------------------
#
# GhostDesk задаёт ожидаемый токен через GHOSTDESK_AUTH__TOKEN в окружении
# контейнера. OpenClaw подставляет ${GHOSTDESK_MCP_TOKEN} в заголовок.
# Значит истина — в docker inspect, и её надо синхронизировать в env Gateway.
openclaw_ghostdesk_container_token() {
  docker inspect ghostdesk --format '{{range .Config.Env}}{{println .}}{{end}}' 2>/dev/null \
  | sed -n 's/^GHOSTDESK_AUTH__TOKEN=//p' | head -n1
}

ghostdesk_token_check_action() {
  local code
  code=$(openclaw_ghostdesk_probe)
  if [[ "$code" == "200" ]]; then
    ok "GhostDesk MCP принял токен (HTTP 200)."
    return 0
  fi
  warn "GhostDesk MCP ответил HTTP ${code} — токен не подходит."
  warn "Синхронизировать с контейнером: bash application-stack.sh --ghostdesk-token-sync"
  return 1
}

openclaw_ghostdesk_token_sync() {
  local token
  token=$(openclaw_ghostdesk_container_token)
  if [[ -z "$token" ]]; then
    warn "Не удалось прочитать GHOSTDESK_AUTH__TOKEN из контейнера ghostdesk."
    warn "Проверь: docker inspect ghostdesk --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -i token"
    return 1
  fi
  ok "Токен получен из контейнера ghostdesk (длина ${#token})."

  # Проверяем прежде, чем записывать.
  local code
  code=$(openclaw_ghostdesk_probe "$token")
  if [[ "$code" != "200" ]]; then
    warn "Контейнерный токен тоже дал HTTP ${code} — проблема не в токене."
    warn "Проверь TLS/сертификат GhostDesk: ${GHOSTDESK_CA_FILE}"
    return 1
  fi

  # GATEWAY_ENV: именно его читает процесс Gateway для ${VAR}.
  sed -i '/^GHOSTDESK_MCP_TOKEN=/d' "$GATEWAY_ENV" 2>/dev/null || true
  printf 'GHOSTDESK_MCP_TOKEN=%s\n' "$token" >> "$GATEWAY_ENV"
  openclaw_env_permissions

  # ADMIN_ENV: root-only копия для админских скриптов.
  if [[ -f "$ADMIN_ENV" ]]; then
    sed -i '/^GHOSTDESK_MCP_TOKEN=/d' "$ADMIN_ENV" 2>/dev/null || true
    printf 'GHOSTDESK_MCP_TOKEN=%s\n' "$token" >> "$ADMIN_ENV"
    openclaw_admin_env_permissions
  fi

  # store: чтобы значение не потерялось при пересборке env-файла.
  printf '%s' "$token" | openclaw_cli secrets store set GHOSTDESK_MCP_TOKEN \
    --kind secret --value-file - >/dev/null 2>&1 \
    && ok "GHOSTDESK_MCP_TOKEN обновлён в secrets store." \
    || warn "Не удалось обновить store."

  openclaw_restart_gateway_quiet || true
  if ! openclaw_wait_no_missing_env 15; then
    warn "Предупреждения о Missing env var остались (или Gateway не поднялся)."
    warn "Проверь: openclaw-agent gateway status 2>&1 | grep -i missing"
    return 1
  fi

  code=$(openclaw_ghostdesk_probe)
  if [[ "$code" == "200" ]]; then
    ok "GhostDesk MCP доступен (HTTP 200), конфиг резолвится."
    return 0
  fi
  warn "После перезапуска GhostDesk ответил HTTP ${code}."
  return 1
}

# --- Полная ротация токена GhostDesk ---------------------------------------
#
# Порядок важен: сначала меняем токен на стороне GhostDesk и пересоздаём
# контейнер, только потом обновляем OpenClaw. Иначе OpenClaw отправляет новый
# токен, контейнер ждёт старый -> 401.
openclaw_ghostdesk_container_spec() {
  local c=ghostdesk
  docker inspect "$c" >/dev/null 2>&1 || { warn "Контейнер ${c} не найден."; return 1; }

  printf 'image=%s\n'   "$(docker inspect "$c" --format '{{.Config.Image}}')"
  printf 'restart=%s\n' "$(docker inspect "$c" --format '{{.HostConfig.RestartPolicy.Name}}')"
  printf 'network=%s\n' "$(docker inspect "$c" --format '{{.HostConfig.NetworkMode}}')"
  printf 'ports:\n'
  docker inspect "$c" --format '{{json .HostConfig.PortBindings}}' 2>/dev/null \
    | jq -r 'to_entries[] | "  \(.key) -> \(.value[0].HostIp // "0.0.0.0"):\(.value[0].HostPort)"' 2>/dev/null || true
  printf 'mounts:\n'
  docker inspect "$c" --format '{{json .Mounts}}' 2>/dev/null \
    | jq -r '.[] | "  \(.Source) -> \(.Destination)\(if .RW then "" else " (ro)" end)"' 2>/dev/null || true
  printf 'binds:\n'
  docker inspect "$c" --format '{{json .HostConfig.Binds}}' 2>/dev/null \
    | jq -r 'if . == null then empty else .[] | "  \(.)" end' 2>/dev/null || true
}

openclaw_ghostdesk_token_rotate() {
  local c=ghostdesk
  local env_file="/opt/ghostdesk/ghostdesk.env"
  local ca="/opt/ghostdesk/tls/server.crt"

  docker inspect "$c" >/dev/null 2>&1 || { warn "Контейнер ${c} не найден."; return 1; }
  [[ -f "$env_file" ]] || { warn "Нет ${env_file}."; return 1; }

  local stamp backup
  stamp=$(date +%Y%m%d-%H%M%S)
  backup="/root/ghostdesk-rotate-${stamp}"
  install -d -m 0700 "$backup"

  docker inspect "$c" > "${backup}/inspect.json" 2>/dev/null || true
  cp -a "$env_file" "${backup}/ghostdesk.env" || { warn "Не удалось сохранить env."; return 1; }
  ok "Снимок состояния: ${backup}"

  log "Текущая конфигурация контейнера:"
  openclaw_ghostdesk_container_spec | sed 's/^/    /'

  local new
  new=$(openssl rand -hex 32)
  [[ ${#new} -eq 64 ]] || { warn "Не удалось сгенерировать токен."; return 1; }

  # 1) GhostDesk: новый токен в env-файл контейнера
  sed -i "s|^GHOSTDESK_AUTH__TOKEN=.*|GHOSTDESK_AUTH__TOKEN=${new}|" "$env_file" \
    || { warn "Не удалось обновить ${env_file}."; return 1; }
  grep -q "^GHOSTDESK_AUTH__TOKEN=${new}$" "$env_file" \
    || { warn "Проверка записи токена в ${env_file} не прошла."; return 1; }
  chmod 0600 "$env_file"
  ok "Новый токен записан в ${env_file}."

  # 2) Пересоздание контейнера с теми же параметрами
  local image restart network
  image=$(docker inspect "$c" --format '{{.Config.Image}}')
  restart=$(docker inspect "$c" --format '{{.HostConfig.RestartPolicy.Name}}')
  network=$(docker inspect "$c" --format '{{.HostConfig.NetworkMode}}')

  local -a port_args=() bind_args=()
  local p
  while IFS= read -r p; do
    [[ -n "$p" ]] && port_args+=(-p "$p")
  done < <(docker inspect "$c" --format '{{json .HostConfig.PortBindings}}' 2>/dev/null \
    | jq -r 'to_entries[] | "\(.value[0].HostIp // "0.0.0.0"):\(.value[0].HostPort):\(.key | sub("/tcp$";""))"' 2>/dev/null)

  local b
  while IFS= read -r b; do
    [[ -n "$b" ]] && bind_args+=(-v "$b")
  done < <(docker inspect "$c" --format '{{json .HostConfig.Binds}}' 2>/dev/null \
    | jq -r 'if . == null then empty else .[] end' 2>/dev/null)

  local -a cmd=(docker run -d --name "$c")
  [[ -z "$restart" || "$restart" == "no" ]] || cmd+=(--restart "$restart")
  [[ -z "$network" || "$network" == "default" || "$network" == "bridge" ]] || cmd+=(--network "$network")
  cmd+=(--env-file "$env_file")
  cmd+=("${port_args[@]}")
  cmd+=("${bind_args[@]}")
  cmd+=("$image")

  log "Команда пересоздания контейнера:"
  printf '    %s\n' "${cmd[*]}"

  if ! confirm "Пересоздать контейнер ${c} с новым токеном?"; then
    warn "Отменено. Env-файл контейнера уже изменён — верни его из ${backup}/ghostdesk.env"
    return 1
  fi

  docker rm -f "$c" >/dev/null 2>&1 || { warn "Не удалось удалить контейнер."; return 1; }
  if ! "${cmd[@]}" >/dev/null; then
    warn "docker run завершился с ошибкой. Восстанавливаю старый env и контейнер."
    cp -a "${backup}/ghostdesk.env" "$env_file"
    docker rm -f "$c" >/dev/null 2>&1 || true
    "${cmd[@]}" >/dev/null 2>&1 || warn "Пересоздание старым токеном тоже не удалось."
    return 1
  fi

  # 3) Ждём, пока GhostDesk поднимется
  local i code="000"
  for i in $(seq 1 30); do
    code=$(curl -sS --max-time 5 -o /dev/null -w '%{http_code}' \
      --cacert "$ca" "https://127.0.0.1:3000/mcp" 2>/dev/null || echo 000)
    [[ "$code" != "000" ]] && break
    sleep 2
  done
  ok "GhostDesk слушает (HTTP ${code})."

  # 4) Проверяем новый токен против контейнера
  local probe
  probe=$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' \
    --cacert "$ca" \
    -H "Authorization: Bearer ${new}" \
    -H 'Content-Type: application/json' \
    -H 'Accept: application/json, text/event-stream' \
    -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"probe","version":"0"}}}' \
    "https://127.0.0.1:3000/mcp" 2>/dev/null || echo 000)
  if [[ "$probe" != "200" ]]; then
    warn "Новый токен не принят контейнером (HTTP ${probe})."
    warn "Контейнер пересоздан с новым токеном, но проверка не прошла."
    warn "Снимок: ${backup}"
    return 1
  fi
  ok "Контейнер принимает новый токен (HTTP 200)."

  # 5) OpenClaw: env Gateway + admin env + store
  sed -i '/^GHOSTDESK_MCP_TOKEN=/d' "$GATEWAY_ENV" 2>/dev/null || true
  printf 'GHOSTDESK_MCP_TOKEN=%s\n' "$new" >> "$GATEWAY_ENV"
  openclaw_env_permissions

  if [[ -f "$ADMIN_ENV" ]]; then
    sed -i '/^GHOSTDESK_MCP_TOKEN=/d' "$ADMIN_ENV" 2>/dev/null || true
    printf 'GHOSTDESK_MCP_TOKEN=%s\n' "$new" >> "$ADMIN_ENV"
    openclaw_admin_env_permissions
  fi

  printf '%s' "$new" | openclaw_cli secrets store set GHOSTDESK_MCP_TOKEN \
    --kind secret --value-file - >/dev/null 2>&1 \
    && ok "GHOSTDESK_MCP_TOKEN обновлён в secrets store." \
    || warn "Не удалось обновить store."

  # 6) Перезапуск Gateway и финальная проверка
  openclaw_restart_gateway_quiet || true
  if ! openclaw_wait_no_missing_env 15; then
    warn "Gateway не поднялся или остались Missing env var. Снимок: ${backup}"
    return 1
  fi

  code=$(openclaw_ghostdesk_probe)
  if [[ "$code" == "200" ]]; then
    ok "Ротация завершена: GhostDesk MCP 200, конфиг резолвится."
    warn "Старый токен больше не действителен. Снимок: ${backup}"
    return 0
  fi

  warn "GhostDesk ответил HTTP ${code} после ротации. Снимок: ${backup}"
  return 1
}

# --- GhostDesk: состояние токена без раскрытия значений ---------------------
#
# Отвечает на три вопроса:
#   1) не пустой ли GHOSTDESK_MCP_TOKEN в env Gateway;
#   2) совпадает ли он с тем, что ждёт контейнер;
#   3) пересоздавался ли контейнер (иначе в нём всё ещё старый токен).
openclaw_ghostdesk_token_status() {
  local env_tok ctr_tok
  env_tok=$(sed -n 's/^GHOSTDESK_MCP_TOKEN=//p' "$GATEWAY_ENV" 2>/dev/null | head -n1 || true)
  ctr_tok=$(openclaw_ghostdesk_container_token 2>/dev/null || true)

  printf '    %-34s %s\n' "env Gateway: длина" "${#env_tok}"
  printf '    %-34s %s\n' "контейнер: длина" "${#ctr_tok}"

  local env_h ctr_h
  env_h=$(printf '%s' "$env_tok" | sha256sum | cut -c1-12)
  ctr_h=$(printf '%s' "$ctr_tok" | sha256sum | cut -c1-12)
  printf '    %-34s %s\n' "env sha256[:12]" "$env_h"
  printf '    %-34s %s\n' "контейнер sha256[:12]" "$ctr_h"

  if [[ -z "$env_tok" ]]; then
    warn "GHOSTDESK_MCP_TOKEN в env пустой — MCP работает без авторизации или не работает."
  elif [[ "$env_h" == "$ctr_h" ]]; then
    ok "Токен в env совпадает с контейнером."
  else
    warn "Токен в env НЕ совпадает с контейнером — MCP вернёт 401."
  fi

  # Когда контейнер создан: если дата старая, ротации не было.
  local created started env_mtime
  created=$(docker inspect ghostdesk --format '{{.Created}}' 2>/dev/null || echo '?')
  started=$(docker inspect ghostdesk --format '{{.State.StartedAt}}' 2>/dev/null || echo '?')
  env_mtime=$(stat -c '%y' /opt/ghostdesk/ghostdesk.env 2>/dev/null || echo '?')
  printf '    %-34s %s\n' "контейнер создан" "$created"
  printf '    %-34s %s\n' "контейнер запущен" "$started"
  printf '    %-34s %s\n' "ghostdesk.env изменён" "$env_mtime"

  local code
  code=$(openclaw_ghostdesk_probe)
  printf '    %-34s %s\n' "MCP initialize" "HTTP ${code}"

  if [[ "$code" != "200" ]]; then
    warn "MCP не принимает текущий токен."
    return 1
  fi
  ok "MCP доступен (HTTP 200)."
  return 0
}

# --- S3 backup: создание env-файла без раскрытия секретов -------------------
#
# /etc/openclaw-s3-backup.env — root:root 0600. Пользователь openclaw его
# прочитать не может, поэтому секреты S3 не видны агенту.
# Запуск: root читает файл, затем передаёт значения дочернему процессу
# через `runuser -u openclaw -- env ...` (файл остаётся root-only).
# Значения вводятся через read -s и не попадают в history/вывод.
backup_env_init() {
  local f="/etc/openclaw-s3-backup.env"

  if [[ -f "$f" ]]; then
    warn "Файл ${f} уже существует."
    confirm "Перезаписать?" || { warn "Отменено."; return 0; }
  fi

  local endpoint bucket region prefix pass access secret

  read -rp "S3 endpoint [https://s3.twcstorage.ru]: " endpoint
  endpoint="${endpoint:-https://s3.twcstorage.ru}"

  read -rp "S3 bucket: " bucket
  [[ -n "$bucket" ]] || { warn "Bucket обязателен."; return 1; }

  read -rp "S3 region [ru-1]: " region
  region="${region:-ru-1}"

  read -rp "S3 prefix [openclaw/backups]: " prefix
  prefix="${prefix:-openclaw/backups}"

  read -rp "S3 access key: " access
  [[ -n "$access" ]] || { warn "Access key обязателен."; return 1; }

  read -rsp "S3 secret key: " secret; echo
  [[ -n "$secret" ]] || { warn "Secret key обязателен."; return 1; }

  read -rsp "Export passphrase (шифрование архивов): " pass; echo
  [[ ${#pass} -ge 16 ]] || { warn "Passphrase минимум 16 символов."; return 1; }
  local pass2
  read -rsp "Повтори passphrase: " pass2; echo
  [[ "$pass" == "$pass2" ]] || { warn "Passphrase не совпадает."; unset pass pass2 secret; return 1; }
  unset pass2

  umask 077
  cat > "$f" <<EOF
S3_ENDPOINT=${endpoint}
S3_BUCKET=${bucket}
S3_REGION=${region}
S3_ACCESS_KEY=${access}
S3_SECRET_KEY=${secret}
S3_PREFIX=${prefix}
EXPORT_PASSPHRASE=${pass}
EOF
  chown root:root "$f"
  chmod 0600 "$f"
  unset pass secret access

  ok "Создан ${f} (root:root 0600)."
  log "Проверка без раскрытия значений:"
  awk -F= '{ if ($1 ~ /KEY|PASSPHRASE/) printf "    %-20s длина %d\n", $1, length($2); else printf "    %-20s %s\n", $1, $2 }' "$f"

  warn "Passphrase не восстановить: сохрани его в менеджере паролей, иначе бэкап бесполезен."
  return 0
}

# Запуск бэкапа: root читает root-only env и передаёт значения дочернему
# процессу openclaw через env. Файл секретов остаётся недоступен агенту.
backup_s3_run() {
  local script="/root/openclaw-s3-backup.sh"
  local env_file="/etc/openclaw-s3-backup.env"
  [[ -f "$script" ]] || { warn "Нет ${script}. Скопируй openclaw-s3-backup.sh в /root."; return 1; }
  [[ -r "$env_file" ]] || { warn "Нет ${env_file}. Запусти --backup-env-init."; return 1; }

  # /root недоступен пользователю openclaw (0700). Копируем скрипт в
  # каталог, читаемый openclaw, и запускаем оттуда. Секретов в скрипте нет.
  local run_script="/usr/local/lib/openclaw-s3-backup.sh"
  install -d -m 0755 /usr/local/lib
  install -m 0755 -o root -g root "$script" "$run_script" \
    || { warn "Не удалось установить ${run_script}."; return 1; }

  local S3_ENDPOINT="" S3_BUCKET="" S3_REGION="" S3_PREFIX=""
  local S3_ACCESS_KEY="" S3_SECRET_KEY="" EXPORT_PASSPHRASE=""
  local BACKUP_ENCRYPTION="" S3_RCLONE_REGION=""
  # shellcheck disable=SC1090
  set -a; source "$env_file"; set +a
  local enc_mode="${BACKUP_ENCRYPTION:-aes}"

  local missing=()
  local -a required=(S3_ENDPOINT S3_BUCKET S3_ACCESS_KEY S3_SECRET_KEY)
  [[ "$enc_mode" == "aes" ]] && required+=(EXPORT_PASSPHRASE)
  for v in "${required[@]}"; do
    [[ -n "${!v:-}" ]] || missing+=("$v")
  done
  if [[ ${#missing[@]} -gt 0 ]]; then
    warn "В ${env_file} не хватает: ${missing[*]}"
    return 1
  fi

  log "Запускаю S3 backup от пользователя ${OPENCLAW_USER}."
  runuser -u "$OPENCLAW_USER" -- env \
    "S3_ENDPOINT=${S3_ENDPOINT}" \
    "S3_BUCKET=${S3_BUCKET}" \
    "S3_REGION=${S3_REGION:-ru-1}" \
    "S3_PREFIX=${S3_PREFIX:-openclaw/backups}" \
    "S3_ACCESS_KEY=${S3_ACCESS_KEY}" \
    "S3_SECRET_KEY=${S3_SECRET_KEY}" \
    "EXPORT_PASSPHRASE=${EXPORT_PASSPHRASE}" \
    "BACKUP_ENCRYPTION=${enc_mode}" \
    "S3_RCLONE_REGION=${S3_RCLONE_REGION:-}" \
    bash "$run_script" "$@"
}

# Ежедневный cron для бэкапа (от root, чтобы читать /etc/openclaw-s3-backup.env).
backup_s3_schedule() {
  local cron_expr="${BACKUP_S3_CRON:-30 3 * * *}"
  local line="${cron_expr} /usr/local/bin/openclaw-s3-backup-cron.sh >> /var/log/openclaw-s3-backup.log 2>&1"

  cat > /usr/local/bin/openclaw-s3-backup-cron.sh <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
exec 9>/var/lock/openclaw-s3-backup.lock
flock -n 9 || exit 0

ENV_FILE=/etc/openclaw-s3-backup.env
[[ -r "$ENV_FILE" ]] || { echo "нет $ENV_FILE" >&2; exit 1; }

S3_ENDPOINT=""; S3_BUCKET=""; S3_REGION=""; S3_PREFIX=""
S3_ACCESS_KEY=""; S3_SECRET_KEY=""; EXPORT_PASSPHRASE=""; BACKUP_ENCRYPTION=""
S3_RCLONE_REGION=""
set -a; source "$ENV_FILE"; set +a

runuser -u openclaw -- env \
  "S3_ENDPOINT=${S3_ENDPOINT}" "S3_BUCKET=${S3_BUCKET}" \
  "S3_REGION=${S3_REGION:-ru-1}" "S3_PREFIX=${S3_PREFIX:-openclaw/backups}" \
  "S3_ACCESS_KEY=${S3_ACCESS_KEY}" "S3_SECRET_KEY=${S3_SECRET_KEY}" \
  "EXPORT_PASSPHRASE=${EXPORT_PASSPHRASE}" \
  "BACKUP_ENCRYPTION=${BACKUP_ENCRYPTION:-aes}" \
  "S3_RCLONE_REGION=${S3_RCLONE_REGION:-}" \
  bash /usr/local/lib/openclaw-s3-backup.sh "$@"
EOF
  chmod 0755 /usr/local/bin/openclaw-s3-backup-cron.sh
  install -d -m 0755 /var/log
  : >> /var/log/openclaw-s3-backup.log
  chmod 0640 /var/log/openclaw-s3-backup.log

  if crontab -l 2>/dev/null | grep -qF 'openclaw-s3-backup-cron.sh'; then
    ok "Cron для S3 backup уже настроен."
  else
    ( crontab -l 2>/dev/null; echo "$line" ) | crontab -
    ok "Cron для S3 backup добавлен: ${cron_expr}"
  fi
  crontab -l 2>/dev/null | grep 'openclaw-s3-backup-cron.sh' | sed 's/^/    /'

  # Ретенция: после успешного бэкапа оставляем последние N run.
  local keep="${BACKUP_S3_KEEP:-1}"
  if crontab -l 2>/dev/null | grep -qF 'openclaw-s3-backup-prune'; then
    ok "Ретенция уже настроена."
  else
    local prune_line="${BACKUP_S3_PRUNE_CRON:-30 4 * * *} /usr/local/bin/openclaw-s3-backup-prune.sh >> /var/log/openclaw-s3-backup.log 2>&1"
    cat > /usr/local/bin/openclaw-s3-backup-prune.sh <<EOF
#!/usr/bin/env bash
set -Eeuo pipefail
exec 9>/var/lock/openclaw-s3-backup-prune.lock
flock -n 9 || exit 0

ENV_FILE=/etc/openclaw-s3-backup.env
[[ -r "\$ENV_FILE" ]] || { echo "нет \$ENV_FILE" >&2; exit 1; }

S3_ENDPOINT=""; S3_BUCKET=""; S3_REGION=""; S3_PREFIX=""
S3_ACCESS_KEY=""; S3_SECRET_KEY=""; EXPORT_PASSPHRASE=""; BACKUP_ENCRYPTION=""
S3_RCLONE_REGION=""
set -a; source "\$ENV_FILE"; set +a

runuser -u openclaw -- env \
  "S3_ENDPOINT=\${S3_ENDPOINT}" "S3_BUCKET=\${S3_BUCKET}" \
  "S3_REGION=\${S3_REGION:-ru-1}" "S3_PREFIX=\${S3_PREFIX:-openclaw/backups}" \
  "S3_ACCESS_KEY=\${S3_ACCESS_KEY}" "S3_SECRET_KEY=\${S3_SECRET_KEY}" \
  "EXPORT_PASSPHRASE=\${EXPORT_PASSPHRASE}" \
  "BACKUP_ENCRYPTION=\${BACKUP_ENCRYPTION:-aes}" \
  "S3_RCLONE_REGION=\${S3_RCLONE_REGION:-}" \
  bash /usr/local/lib/openclaw-s3-backup.sh --prune --keep ${keep} --yes
EOF
    chmod 0755 /usr/local/bin/openclaw-s3-backup-prune.sh
    ( crontab -l 2>/dev/null; echo "$prune_line" ) | crontab -
    ok "Ретенция настроена: хранить последние ${keep} бэкап(ов)."
    crontab -l 2>/dev/null | grep 'openclaw-s3-backup-prune' | sed 's/^/    /'
  fi
  return 0
}

# --- Проверка /etc/openclaw-s3-backup.env без раскрытия секретов -------------
backup_env_check() {
  local f="${1:-/etc/openclaw-s3-backup.env}"
  if [[ ! -f "$f" ]]; then
    warn "Нет ${f}. Создай: bash application-stack.sh --backup-env-init"
    return 1
  fi

  local owner mode
  owner=$(stat -c '%U:%G' "$f" 2>/dev/null || echo '?')
  mode=$(stat -c '%a' "$f" 2>/dev/null || echo '?')
  log "Файл: ${f} (${owner} ${mode})"

  local S3_ENDPOINT="" S3_BUCKET="" S3_REGION="" S3_PREFIX=""
  local S3_ACCESS_KEY="" S3_SECRET_KEY="" EXPORT_PASSPHRASE=""
  local BACKUP_ENCRYPTION="" S3_RCLONE_REGION=""
  # shellcheck disable=SC1090
  set -a; source "$f"; set +a
  local enc_mode="${BACKUP_ENCRYPTION:-aes}"

  printf '    %-22s %s\n' "BACKUP_ENCRYPTION" "$enc_mode"
  printf '    %-22s %s\n' "S3_RCLONE_REGION" "${S3_RCLONE_REGION:-<наследует S3_REGION>}"
  printf '    %-22s %s\n' "S3_ENDPOINT" "${S3_ENDPOINT:-<пусто>}"
  printf '    %-22s %s\n' "S3_BUCKET" "${S3_BUCKET:-<пусто>}"
  printf '    %-22s %s\n' "S3_REGION" "${S3_REGION:-<пусто>}"
  printf '    %-22s %s\n' "S3_PREFIX" "${S3_PREFIX:-<пусто>}"
  printf '    %-22s %s\n' "S3_ACCESS_KEY" "$([[ -n "$S3_ACCESS_KEY" ]] && echo "длина ${#S3_ACCESS_KEY}" || echo '<пусто>')"
  printf '    %-22s %s\n' "S3_SECRET_KEY" "$([[ -n "$S3_SECRET_KEY" ]] && echo "длина ${#S3_SECRET_KEY}" || echo '<пусто>')"
  printf '    %-22s %s\n' "EXPORT_PASSPHRASE" "$([[ -n "$EXPORT_PASSPHRASE" ]] && echo "длина ${#EXPORT_PASSPHRASE}" || echo '<пусто>')"

  local bad=0
  local v
  local -a required=(S3_ENDPOINT S3_BUCKET S3_ACCESS_KEY S3_SECRET_KEY)
  [[ "$enc_mode" == "aes" ]] && required+=(EXPORT_PASSPHRASE)
  for v in "${required[@]}"; do
    [[ -n "${!v:-}" ]] || { warn "Не задано: ${v}"; bad=1; }
  done
  if [[ "$enc_mode" == "aes" && -n "$EXPORT_PASSPHRASE" && ${#EXPORT_PASSPHRASE} -lt 16 ]]; then
    warn "EXPORT_PASSPHRASE короче 16 символов."
    bad=1
  fi
  if [[ "$enc_mode" == "none" ]]; then
    warn "BACKUP_ENCRYPTION=none: архивы будут лежать в S3 в открытом виде."
    warn "В них openclaw.json, state SQLite с secrets store и ~/.secrets."
  fi

  if [[ "$owner" != "root:root" || "$mode" != "600" ]]; then
    warn "Права должны быть root:root 0600 (сейчас ${owner} ${mode})."
    confirm "Исправить права?" && { chown root:root "$f"; chmod 0600 "$f"; ok "Права исправлены."; }
  fi

  # Проверка доступа к бакету (rclone с env-переменными, без конфиг-файла).
  if [[ -n "$S3_ENDPOINT" && -n "$S3_BUCKET" && -n "$S3_ACCESS_KEY" && -n "$S3_SECRET_KEY" ]]; then
    log "Проверяю доступ к бакету..."
    local rc_region="${S3_RCLONE_REGION:-${S3_REGION:-ru-1}}"
    local -a rce=(env
      RCLONE_CONFIG_BAK_TYPE=s3
      RCLONE_CONFIG_BAK_PROVIDER=Other
      "RCLONE_CONFIG_BAK_ENDPOINT=${S3_ENDPOINT}"
      "RCLONE_CONFIG_BAK_ACCESS_KEY_ID=${S3_ACCESS_KEY}"
      "RCLONE_CONFIG_BAK_SECRET_ACCESS_KEY=${S3_SECRET_KEY}"
      RCLONE_CONFIG_BAK_FORCE_PATH_STYLE=true)
    [[ -n "$rc_region" && "$rc_region" != "auto" ]] && rce+=("RCLONE_CONFIG_BAK_REGION=${rc_region}")

    if "${rce[@]}" rclone lsd "bak:${S3_BUCKET}/${S3_PREFIX}" --max-depth 1 \
         --s3-no-check-bucket 2>/dev/null | head -5; then
      ok "Бакет доступен (region=${rc_region:-<не задан>})."
    else
      warn "Не удалось прочитать ${S3_BUCKET}/${S3_PREFIX}."
      warn "Проверь ключи/endpoint. Повтори с -vv для деталей:"
      warn "  ${rce[*]} rclone lsd bak:${S3_BUCKET} -vv"
      bad=1
    fi

    # Проверка записи — именно она падала с InvalidLocationConstraint.
    local probe="bak:${S3_BUCKET}/${S3_PREFIX}/.preflight-$(date +%s)"
    if echo preflight | "${rce[@]}" rclone rcat "$probe" --s3-no-check-bucket 2>/dev/null; then
      "${rce[@]}" rclone deletefile "$probe" --s3-no-check-bucket >/dev/null 2>&1 || true
      ok "Запись в бакет работает."
    else
      warn "Запись в бакет НЕ работает."
      warn "Если ошибка InvalidLocationConstraint — задай в ${f}:"
      warn "    S3_RCLONE_REGION=\"us-east-1\""
      bad=1
    fi
  fi

  if (( bad )); then
    warn "Есть проблемы — бэкап, скорее всего, не пройдёт."
    return 1
  fi
  ok "Конфигурация S3 backup выглядит корректной."
  return 0
}

# --- Пароль архивов S3: установка, проверка, сверка -------------------------

backup_passphrase_fingerprint() {
  python3 - "$1" <<'PYFP' 2>/dev/null
import hashlib, sys
p = sys.argv[1].encode()
print(hashlib.pbkdf2_hmac('sha256', p, b'openclaw-s3-backup-verifier-v1', 200000, 16).hex())
PYFP
}

# Задаёт EXPORT_PASSPHRASE в backup env и RESTORE_S3_PASSPHRASE в restore env.
# Значения не печатаются. Старые архивы, зашифрованные другим паролем,
# останутся нечитаемыми — об этом предупреждаем.
backup_passphrase_set() {
  local benv="/etc/openclaw-s3-backup.env"
  local renv="/etc/openclaw-s3-restore.env"

  [[ -f "$benv" ]] || { warn "Нет ${benv}. Сначала --backup-env-init."; return 1; }

  local old_fp=""
  old_fp=$(sed -n 's/^EXPORT_PASSPHRASE=//p' "$benv" 2>/dev/null | head -n1 | tr -d '"')
  if [[ -n "$old_fp" ]]; then
    old_fp=$(backup_passphrase_fingerprint "$old_fp")
  fi

  local p1 p2
  read -rsp "Новый пароль архивов (мин. 16 символов): " p1; echo
  [[ ${#p1} -ge 16 ]] || { warn "Слишком короткий пароль."; unset p1; return 1; }
  read -rsp "Повтори пароль: " p2; echo
  [[ "$p1" == "$p2" ]] || { warn "Пароли не совпадают."; unset p1 p2; return 1; }
  unset p2

  local new_fp
  new_fp=$(backup_passphrase_fingerprint "$p1")

  if [[ -n "$old_fp" && "$old_fp" != "$new_fp" ]]; then
    warn "Пароль отличается от прежнего."
    warn "Архивы, созданные со старым паролем, новым НЕ расшифруются."
    warn "Проверь, что старый пароль сохранён, иначе старые run_id бесполезны."
    confirm "Продолжить?" || { unset p1; warn "Отменено."; return 0; }
  fi

  if grep -q '^EXPORT_PASSPHRASE=' "$benv" 2>/dev/null; then
    sed -i "s|^EXPORT_PASSPHRASE=.*|EXPORT_PASSPHRASE=\"${p1}\"|" "$benv"
  else
    printf 'EXPORT_PASSPHRASE="%s"\n' "$p1" >> "$benv"
  fi
  chown root:root "$benv"; chmod 0600 "$benv"
  ok "EXPORT_PASSPHRASE обновлён в ${benv}."

  # Restore env: создаём из backup env, если ещё нет.
  if [[ ! -f "$renv" ]]; then
    local S3_ENDPOINT="" S3_BUCKET="" S3_REGION="" S3_PREFIX=""
    local S3_ACCESS_KEY="" S3_SECRET_KEY=""
    # shellcheck disable=SC1090
    set -a; source "$benv"; set +a
    umask 077
    cat > "$renv" <<EOF
RESTORE_S3_ENDPOINT="${S3_ENDPOINT}"
RESTORE_S3_BUCKET="${S3_BUCKET}"
RESTORE_S3_REGION="${S3_REGION:-ru-1}"
RESTORE_S3_ACCESS_KEY="${S3_ACCESS_KEY}"
RESTORE_S3_SECRET_KEY="${S3_SECRET_KEY}"
RESTORE_S3_PREFIX="${S3_PREFIX:-openclaw/backups}"
RESTORE_S3_PASSPHRASE="${p1}"
EOF
    chown root:root "$renv"; chmod 0600 "$renv"
    ok "Создан ${renv} (root:root 0600)."
  else
    if grep -q '^RESTORE_S3_PASSPHRASE=' "$renv" 2>/dev/null; then
      sed -i "s|^RESTORE_S3_PASSPHRASE=.*|RESTORE_S3_PASSPHRASE=\"${p1}\"|" "$renv"
    else
      printf 'RESTORE_S3_PASSPHRASE="%s"\n' "$p1" >> "$renv"
    fi
    chown root:root "$renv"; chmod 0600 "$renv"
    ok "RESTORE_S3_PASSPHRASE обновлён в ${renv}."
  fi

  unset p1
  log "Отпечаток пароля: ${new_fp}"
  warn "Сохрани пароль в менеджере паролей — восстановить его с сервера нельзя."
  return 0
}

# Сверяет пароль с отпечатком в manifest конкретного run_id.
backup_passphrase_verify() {
  local run_id="${1:-}"
  local benv="/etc/openclaw-s3-backup.env"
  [[ -f "$benv" ]] || { warn "Нет ${benv}."; return 1; }

  local S3_ENDPOINT="" S3_BUCKET="" S3_REGION="" S3_PREFIX=""
  local S3_ACCESS_KEY="" S3_SECRET_KEY="" EXPORT_PASSPHRASE=""
  # shellcheck disable=SC1090
  set -a; source "$benv"; set +a
  [[ -n "$EXPORT_PASSPHRASE" ]] || { warn "EXPORT_PASSPHRASE пустой."; return 1; }

  local -a rc=(env
    RCLONE_CONFIG_BAK_TYPE=s3
    RCLONE_CONFIG_BAK_PROVIDER=Other
    "RCLONE_CONFIG_BAK_ENDPOINT=${S3_ENDPOINT}"
    "RCLONE_CONFIG_BAK_REGION=${S3_REGION:-ru-1}"
    "RCLONE_CONFIG_BAK_ACCESS_KEY_ID=${S3_ACCESS_KEY}"
    "RCLONE_CONFIG_BAK_SECRET_ACCESS_KEY=${S3_SECRET_KEY}"
    RCLONE_CONFIG_BAK_FORCE_PATH_STYLE=true
    rclone)

  if [[ -z "$run_id" ]]; then
    run_id=$("${rc[@]}" lsf "bak:${S3_BUCKET}/${S3_PREFIX}/" --dirs-only 2>/dev/null \
      | sort | tail -1 | tr -d '/')
  fi
  [[ -n "$run_id" ]] || { warn "Не удалось определить run_id."; return 1; }

  local manifest fp_local fp_remote
  manifest=$("${rc[@]}" cat "bak:${S3_BUCKET}/${S3_PREFIX}/${run_id}/manifest.json" 2>/dev/null) \
    || { warn "Не удалось прочитать manifest ${run_id}."; return 1; }

  fp_local=$(backup_passphrase_fingerprint "$EXPORT_PASSPHRASE")
  fp_remote=$(jq -r '.encryption.passphrase_fingerprint // empty' <<<"$manifest" 2>/dev/null)

  log "run_id: ${run_id}"
  if [[ -z "$fp_remote" ]]; then
    warn "В manifest нет отпечатка (старый формат) — совместимость не проверить."
    return 0
  fi
  printf '    %-24s %s\n' "локальный отпечаток" "$fp_local"
  printf '    %-24s %s\n' "в manifest" "$fp_remote"
  if [[ "$fp_local" == "$fp_remote" ]]; then
    ok "Пароль совпадает — архив расшифруется."
    return 0
  fi
  warn "Пароль НЕ совпадает — restore этого run_id не сработает."
  return 1
}

# Автоматический пароль: 64 hex-символа, без ввода с клавиатуры.
# Решает задачу "не хочу каждый раз вводить пароль", не отключая шифрование.
backup_passphrase_generate() {
  local benv="/etc/openclaw-s3-backup.env"
  local renv="/etc/openclaw-s3-restore.env"
  [[ -f "$benv" ]] || { warn "Нет ${benv}. Сначала --backup-env-init."; return 1; }

  local p
  p=$(openssl rand -hex 32)
  [[ ${#p} -eq 64 ]] || { warn "Не удалось сгенерировать пароль."; return 1; }

  if grep -q '^EXPORT_PASSPHRASE=' "$benv" 2>/dev/null; then
    local old
    old=$(sed -n 's/^EXPORT_PASSPHRASE=//p' "$benv" | head -n1 | tr -d '"')
    if [[ -n "$old" ]]; then
      warn "Пароль уже задан. Новый сделает старые архивы нечитаемыми."
      confirm "Заменить пароль?" || { unset p; warn "Отменено."; return 0; }
    fi
    sed -i "s|^EXPORT_PASSPHRASE=.*|EXPORT_PASSPHRASE=\"${p}\"|" "$benv"
  else
    printf 'EXPORT_PASSPHRASE="%s"\n' "$p" >> "$benv"
  fi
  grep -q '^BACKUP_ENCRYPTION=' "$benv" 2>/dev/null \
    || printf 'BACKUP_ENCRYPTION="aes"\n' >> "$benv"
  chown root:root "$benv"; chmod 0600 "$benv"
  ok "Пароль сгенерирован и записан в ${benv} (root:root 0600)."

  if [[ ! -f "$renv" ]]; then
    local S3_ENDPOINT="" S3_BUCKET="" S3_REGION="" S3_PREFIX=""
    local S3_ACCESS_KEY="" S3_SECRET_KEY=""
    # shellcheck disable=SC1090
    set -a; source "$benv"; set +a
    umask 077
    cat > "$renv" <<EOF
RESTORE_S3_ENDPOINT="${S3_ENDPOINT}"
RESTORE_S3_BUCKET="${S3_BUCKET}"
RESTORE_S3_REGION="${S3_REGION:-ru-1}"
RESTORE_S3_ACCESS_KEY="${S3_ACCESS_KEY}"
RESTORE_S3_SECRET_KEY="${S3_SECRET_KEY}"
RESTORE_S3_PREFIX="${S3_PREFIX:-openclaw/backups}"
RESTORE_S3_PASSPHRASE="${p}"
EOF
    chown root:root "$renv"; chmod 0600 "$renv"
    ok "Создан ${renv} (root:root 0600)."
  else
    grep -q '^RESTORE_S3_PASSPHRASE=' "$renv" 2>/dev/null \
      && sed -i "s|^RESTORE_S3_PASSPHRASE=.*|RESTORE_S3_PASSPHRASE=\"${p}\"|" "$renv" \
      || printf 'RESTORE_S3_PASSPHRASE="%s"\n' "$p" >> "$renv"
    chown root:root "$renv"; chmod 0600 "$renv"
    ok "RESTORE_S3_PASSPHRASE обновлён в ${renv}."
  fi

  log "Отпечаток: $(backup_passphrase_fingerprint "$p")"
  echo
  echo "  Скопируй пароль в менеджер паролей (показывается один раз):"
  echo
  echo "      ${p}"
  echo
  unset p
  warn "После закрытия терминала пароль останется только в ${benv} и ${renv}."
  return 0
}

# Показать текущий пароль архивов (только root), чтобы скопировать его
# в менеджер паролей. Пароль лежит в /etc/openclaw-s3-backup.env (0600 root).
backup_passphrase_show() {
  local benv="/etc/openclaw-s3-backup.env"
  [[ -f "$benv" ]] || { warn "Нет ${benv}."; return 1; }

  local p enc
  p=$(sed -n 's/^EXPORT_PASSPHRASE=//p' "$benv" 2>/dev/null | head -n1)
  p="${p%\"}"; p="${p#\"}"
  enc=$(sed -n 's/^BACKUP_ENCRYPTION=//p' "$benv" 2>/dev/null | head -n1)
  enc="${enc%\"}"; enc="${enc#\"}"

  if [[ "${enc:-aes}" == "none" ]]; then
    warn "BACKUP_ENCRYPTION=none — пароль не используется."
    return 0
  fi
  if [[ -z "$p" ]]; then
    warn "EXPORT_PASSPHRASE не задан. Сгенерируй: --backup-passphrase-generate"
    return 1
  fi

  warn "Пароль будет выведен в терминал. Убедись, что рядом нет записи экрана."
  confirm "Показать?" || { warn "Отменено."; return 0; }

  echo
  echo "  EXPORT_PASSPHRASE = ${p}"
  echo "  отпечаток         = $(backup_passphrase_fingerprint "$p")"
  echo
  warn "Скопируй в менеджер паролей и очисти экран (Ctrl+L)."
  return 0
}

# Удаление старых бэкапов: обёртка над openclaw-s3-backup.sh --prune.
# По умолчанию оставляет 1 последний run, сначала показывает dry-run.
backup_s3_prune() {
  local keep="1" dry="yes"
  local -a extra=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --keep) keep="${2:?--keep требует число}"; shift 2 ;;
      --dry-run) dry="yes"; shift ;;
      --yes) dry="no"; extra+=(--yes); shift ;;
      *) warn "Неизвестный аргумент: $1"; return 1 ;;
    esac
  done

  # Сначала всегда показываем, что будет удалено.
  log "Предпросмотр: оставить последних ${keep}"
  backup_s3_run --prune --keep "$keep" --dry-run || return 1

  if [[ "$dry" == "yes" ]]; then
    warn "Это был dry-run. Для удаления: --backup-s3-prune --keep ${keep} --yes"
    return 0
  fi

  confirm "Удалить старые бэкапы безвозвратно?" || { warn "Отменено."; return 0; }
  backup_s3_run --prune --keep "$keep" "${extra[@]}"
}

openclaw_env_harden() {
  local env_file="${1:-$GATEWAY_ENV}"
  [[ -r "$env_file" ]] || { warn "Нет файла $env_file"; return 1; }

  local store_json
  store_json=$(openclaw_cli secrets store list --json 2>/dev/null || echo '[]')

  local cfg="$OPENCLAW_HOME/openclaw.json"
  local -a move_vars=() cfg_refs=()
  mapfile -t cfg_refs < <(openclaw_config_env_refs)
  local var kind refs
  while IFS= read -r var; do
    [[ -n "$var" ]] || continue
    kind=$(jq -r --arg n "$var" '.[]? | select(.name == $n) | .kind' \
      <<<"$store_json" 2>/dev/null | head -n1)
    [[ "$kind" == "secret" ]] || continue
    refs=$(grep -c "\"id\"[[:space:]]*:[[:space:]]*\"${var}\"" "$cfg" 2>/dev/null || true)
    [[ "${refs:-0}" -ge 1 ]] || continue
    # Нельзя убирать переменную, на которую ссылается ${VAR} в конфиге:
    # Gateway потеряет значение (пример: GHOSTDESK_MCP_TOKEN в mcp headers).
    if printf '%s\n' "${cfg_refs[@]}" | grep -qx "$var"; then
      continue
    fi
    [[ -z "$(env_var_workspace_consumers "$var")" ]] || continue
    env_var_cron_usage "$var" && continue
    move_vars+=("$var")
  done < <(grep -oE '^[A-Z][A-Z0-9_]*=' "$env_file" 2>/dev/null | tr -d '=' | sort -u)

  # Preflight: CLI должен уметь авторизоваться без OPENCLAW_GATEWAY_TOKEN из env.
  # Обёртка openclaw-agent передаёт токен CLI именно из env-файла, поэтому
  # если CLI без него не авторизуется — переменную оставляем.
  if printf '%s\n' "${move_vars[@]}" | grep -qx 'OPENCLAW_GATEWAY_TOKEN'; then
    if sudo -u "$OPENCLAW_USER" -H env -u OPENCLAW_GATEWAY_TOKEN \
         "$OPENCLAW_BIN" gateway status --require-rpc >/dev/null 2>&1; then
      ok "CLI авторизуется без OPENCLAW_GATEWAY_TOKEN (через SecretRef/store)."
    else
      warn "CLI НЕ авторизуется без OPENCLAW_GATEWAY_TOKEN — оставляю его в env."
      warn "  Причина: openclaw-agent передаёт токен CLI из ${env_file}."
      local -a filtered=()
      for var in "${move_vars[@]}"; do
        [[ "$var" == "OPENCLAW_GATEWAY_TOKEN" ]] || filtered+=("$var")
      done
      move_vars=("${filtered[@]}")
    fi
  fi

  if [[ ${#move_vars[@]} -eq 0 ]]; then
    ok "Нечего переносить: в env-файле нет секретов, покрытых SecretRef."
    return 0
  fi

  log "Будут убраны из ${env_file} (значения остаются в store):"
  printf '    %s\n' "${move_vars[@]}"

  if ! confirm "Продолжить? Gateway будет перезапущен с откатом при ошибке"; then
    warn "Отменено."
    return 0
  fi

  local stamp backup tmp dotenv dotenv_backup=""
  stamp=$(date +%Y%m%d-%H%M%S)
  backup="${env_file}.bak-${stamp}"
  cp -a "$env_file" "$backup" || { warn "Не удалось сделать backup."; return 1; }
  chmod 0600 "$backup"

  # ~/.openclaw/.env тоже читается процессом openclaw (0600 openclaw:openclaw),
  # поэтому дубли токенов надо убирать и оттуда.
  dotenv="${OPENCLAW_HOME}/.env"
  if [[ -f "$dotenv" ]]; then
    dotenv_backup="${dotenv}.bak-${stamp}"
    cp -a "$dotenv" "$dotenv_backup" || { warn "Не удалось сделать backup ${dotenv}."; return 1; }
    chmod 0600 "$dotenv_backup"
  fi

  # Root-only копия значений: нужна админским скриптам (rerank probe, ротация)
  # и апдейтер-обёртке для Telegram-уведомлений. Агент её прочитать не может.
  local admin_tmp
  admin_tmp=$(mktemp)
  if [[ -f "$ADMIN_ENV" ]]; then cp -a "$ADMIN_ENV" "$admin_tmp"; else : > "$admin_tmp"; fi
  for var in "${move_vars[@]}"; do
    local v
    v=$(sed -n "s/^${var}=//p" "$env_file" 2>/dev/null | head -n1 || true)
    [[ -n "$v" ]] || continue
    sed -i "/^${var}=/d" "$admin_tmp"
    printf '%s=%s\n' "$var" "$v" >> "$admin_tmp"
  done
  install -m 0600 -o root -g root "$admin_tmp" "$ADMIN_ENV" \
    && ok "Root-only копии секретов: ${ADMIN_ENV} (0600 root:root)." \
    || warn "Не удалось записать ${ADMIN_ENV}."
  rm -f "$admin_tmp"

  tmp=$(mktemp)
  cp -a "$env_file" "$tmp"
  for var in "${move_vars[@]}"; do
    sed -i "/^${var}=/d" "$tmp"
  done

  # Сохраняем владельца/права исходного файла.
  local owner mode
  owner=$(stat -c '%U:%G' "$env_file" 2>/dev/null || echo "root:$OPENCLAW_USER")
  mode=$(stat -c '%a' "$env_file" 2>/dev/null || echo 640)
  install -m "$mode" -o "${owner%%:*}" -g "${owner##*:}" "$tmp" "$env_file" \
    || { warn "Не удалось записать новый env-файл."; rm -f "$tmp"; return 1; }
  rm -f "$tmp"

  if [[ -f "$dotenv" ]]; then
    for var in "${move_vars[@]}"; do
      sed -i "/^${var}=/d" "$dotenv"
    done
    chown "$OPENCLAW_USER:$OPENCLAW_USER" "$dotenv" 2>/dev/null || true
    chmod 0600 "$dotenv"
  fi

  ok "Убрано переменных: ${#move_vars[@]}. Backup: ${backup}${dotenv_backup:+, ${dotenv_backup}}"

  # Проверяем, что Gateway стартует и CLI авторизуется.
  openclaw_restart_gateway_quiet || true
  local healthy="no"
  local i
  for i in $(seq 1 30); do
    if openclaw_cli health --json --timeout 5000 2>/dev/null | jq -e '.ok == true' >/dev/null 2>&1; then
      healthy="yes"; break
    fi
    sleep 2
  done

  local missing_env="no"
  if [[ "$healthy" == "yes" ]] && openclaw_config_missing_env_warnings; then
    missing_env="yes"
    warn "После удаления переменных конфиг ссылается на отсутствующие \${VAR}."
  fi

  if [[ "$healthy" != "yes" || "$missing_env" == "yes" ]]; then
    warn "Откатываю env-файл (health=${healthy}, missing-env=${missing_env})."
    install -m "$mode" -o "${owner%%:*}" -g "${owner##*:}" "$backup" "$env_file" \
      || warn "Не удалось восстановить ${env_file} — восстанови вручную из ${backup}"
    if [[ -n "$dotenv_backup" && -f "$dotenv_backup" ]]; then
      cp -a "$dotenv_backup" "$dotenv" \
        || warn "Не удалось восстановить ${dotenv} — восстанови вручную из ${dotenv_backup}"
      chown "$OPENCLAW_USER:$OPENCLAW_USER" "$dotenv" 2>/dev/null || true
      chmod 0600 "$dotenv"
    fi
    openclaw_restart_gateway_quiet || true
    sleep 5
    openclaw_cli health --json 2>/dev/null | jq -e '.ok == true' >/dev/null 2>&1 \
      && warn "Откат выполнен, Gateway снова работает." \
      || warn "Откат выполнен, но Gateway всё ещё нездоров — смотри journalctl."
    return 1
  fi

  ok "Gateway здоров без plaintext-секретов в env."
  openclaw_cli gateway status --require-rpc >/dev/null 2>&1 \
    && ok "CLI авторизуется через store (gateway.auth.token SecretRef)." \
    || warn "CLI не смог авторизоваться — проверь OPENCLAW_GATEWAY_TOKEN."
  warn "Ротация значений не выполнена: старые значения остаются валидными, пока их не сменят."
  return 0
}

openclaw_restart_gateway_quiet() {
  if [[ "${OPENCLAW_SERVICE_MODE:-user}" == "user" ]]; then
    openclaw_user_systemctl restart openclaw-gateway.service >/dev/null 2>&1 || return 1
  else
    systemctl restart openclaw-gateway.service >/dev/null 2>&1 || return 1
  fi
  return 0
}

openclaw_user_unit_path() {
  echo "/home/${OPENCLAW_USER}/.config/systemd/user/openclaw-gateway.service"
}

# user@<uid>.service — родительский менеджер для systemd --user.
# Его TimeoutStopSec по умолчанию 5s, и при shutdown/reboot systemd
# обрывает Gateway раньше, чем он успевает корректно завершиться.
ensure_user_manager_stop_timeout() {
  local uid dropin_dir dropin
  uid=$(id -u "$OPENCLAW_USER")
  dropin_dir="/etc/systemd/system/user@${uid}.service.d"
  dropin="${dropin_dir}/zz-openclaw-stop-timeout.conf"

  if [[ -f "$dropin" ]] && grep -q '^TimeoutStopSec=330' "$dropin" 2>/dev/null; then
    ok "TimeoutStopSec=330 для user@${uid}.service уже настроен."
    return 0
  fi

  install -d -m 0755 "$dropin_dir"
  cat > "$dropin" <<'EOF'
[Service]
TimeoutStopSec=330
EOF
  chmod 0644 "$dropin"
  systemctl daemon-reload
  ok "TimeoutStopSec=330 для user@${uid}.service установлен (${dropin})."
}

install_openclaw_user_unit() {
  local uid unit dropin_dir
  uid=$(id -u "$OPENCLAW_USER")
  unit=$(openclaw_user_unit_path)
  dropin_dir="${unit}.d"

  # Убираем system unit, чтобы не было двух владельцев одного порта.
  systemctl disable --now openclaw-gateway.service 2>/dev/null || true
  rm -f /etc/systemd/system/openclaw-gateway.service
  rm -rf /etc/systemd/system/openclaw-gateway.service.d
  systemctl daemon-reload

  openclaw_user_unit_prereqs
  ensure_user_manager_stop_timeout
  openclaw_env_permissions

  install -d -o "$OPENCLAW_USER" -g "$OPENCLAW_USER" -m 0755 \
    "/home/${OPENCLAW_USER}/.config/systemd/user"

  # Unit пишем сами, а не через `openclaw gateway install --force`:
  # installer отказывается ставить user-unit, если SecretRef
  # gateway.auth.token не виден ему в контексте будущего демона.
  # Ручной unit читает тот же EnvironmentFile, что и system-вариант,
  # и OpenClaw распознаёт его как managed user-unit по пути и команде.
  cat > "$unit" <<EOF
[Unit]
Description=OpenClaw Gateway
After=network-online.target
Wants=network-online.target
StartLimitBurst=10
StartLimitIntervalSec=300

[Service]
Type=simple
WorkingDirectory=/home/${OPENCLAW_USER}
Environment=HOME=/home/${OPENCLAW_USER}
Environment=PATH=/home/${OPENCLAW_USER}/.local/bin:/opt/openclaw/bin:/opt/openclaw/tools/node/bin:/usr/local/bin:/usr/bin:/bin
Environment=OPENCLAW_SYSTEMD_UNIT=openclaw-gateway.service
EnvironmentFile=-${GATEWAY_ENV}
ExecStart=${OPENCLAW_BIN} gateway --port ${OPENCLAW_PORT} --bind loopback
Restart=always
RestartSec=5
RestartPreventExitStatus=78
TimeoutStopSec=330
TimeoutStartSec=30
SuccessExitStatus=0 143
OOMPolicy=continue
KillMode=mixed

[Install]
WantedBy=default.target
EOF

  chown "$OPENCLAW_USER:$OPENCLAW_USER" "$unit"
  chmod 0644 "$unit"

  # Delegate=yes нужен для cgroup-изоляции exec-инструментов агента.
  # Без него Doctor выдаёт "Agent exec resource isolation needs Delegate=yes".
  install -d -o "$OPENCLAW_USER" -g "$OPENCLAW_USER" -m 0755 "$dropin_dir"
  cat > "${dropin_dir}/20-delegate.conf" <<'EOF'
[Service]
Delegate=yes
DelegateSubgroup=gateway
EOF
  chown -R "$OPENCLAW_USER:$OPENCLAW_USER" "$dropin_dir"
  chmod 0644 "${dropin_dir}/20-delegate.conf"

  openclaw_user_systemctl daemon-reload 2>/dev/null || true
  openclaw_user_systemctl enable openclaw-gateway.service 2>/dev/null \
    || warn "Не удалось enable user-unit."
  openclaw_user_systemctl start openclaw-gateway.service 2>/dev/null \
    || warn "Не удалось start user-unit."

  ok "OpenClaw работает как systemd --user unit: ${unit}"
}

install_openclaw_system_unit() {
  pause "Создать /etc/systemd/system/openclaw-gateway.service? Enter."
  cat > /etc/systemd/system/openclaw-gateway.service <<EOF
[Unit]
Description=OpenClaw Gateway
After=network-online.target
Wants=network-online.target
StartLimitBurst=10
StartLimitIntervalSec=300

[Service]
Type=simple
User=${OPENCLAW_USER}
Group=${OPENCLAW_USER}
WorkingDirectory=/home/${OPENCLAW_USER}
Environment=HOME=/home/${OPENCLAW_USER}
Environment=PATH=/home/${OPENCLAW_USER}/.local/bin:/opt/openclaw/bin:/opt/openclaw/tools/node/bin:/usr/local/bin:/usr/bin:/bin
Environment=OPENCLAW_SYSTEMD_UNIT=${OPENCLAW_SYSTEMD_UNIT}
EnvironmentFile=-${GATEWAY_ENV}
ExecStart=${OPENCLAW_BIN} gateway --port ${OPENCLAW_PORT} --bind loopback
Restart=always
RestartSec=5
RestartPreventExitStatus=78
TimeoutStopSec=330
TimeoutStartSec=30
SuccessExitStatus=0 143
OOMPolicy=continue
KillMode=mixed

[Install]
WantedBy=multi-user.target
EOF
  ensure_openclaw_service_path_dropin
  systemctl daemon-reload
  systemctl enable --now openclaw-gateway.service
}

openclaw_migrate_service_mode() {
  local target="${1:-}"
  case "$target" in
    user|system) ;;
    *) die "openclaw_migrate_service_mode: ожидается user или system." ;;
  esac

  local current
  current=$(openclaw_detect_service_mode)
  OPENCLAW_SERVICE_MODE="$current"

  if [[ "$current" == "$target" ]]; then
    # Режим уже нужный, но wrapper мог остаться от старой версии скрипта
    # (например, с OPENCLAW_SERVICE_REPAIR_POLICY=external). Перегенерируем его
    # и проверим health, ничего не останавливая.
    ok "Режим службы уже ${target} — обновляю wrapper."
    install_openclaw_agent_wrapper
    local ready=0 i
    for i in $(seq 1 30); do
      if openclaw_cli health --json --timeout 2000 2>/dev/null | jq -e '.ok == true' >/dev/null 2>&1; then
        ready=1; break
      fi
      sleep 2
    done
    (( ready )) && ok "Gateway healthy." || warn "Gateway не отвечает — проверь журнал службы."
    return 0
  fi

  log "Переключение службы OpenClaw: ${current} → ${target}"
  confirm "Остановить Gateway и переключить режим службы?" || return 0

  # Останавливаем текущий владелец lifecycle.
  openclaw_service_stop
  sleep 5

  # Если unit-файл уже удалён, а процесс остался — гасим его напрямую,
  # иначе user-unit не сможет занять порт.
  local leftover
  leftover=$(ps -eo pid=,args= 2>/dev/null \
    | awk '/openclaw.*gateway --port/ && !/awk/ {print $1}')
  if [[ -n "$leftover" ]]; then
    warn "Остались процессы Gateway (${leftover//$'\n'/ }) — останавливаю."
    # shellcheck disable=SC2086
    kill $leftover 2>/dev/null || true
    sleep 5
    leftover=$(ps -eo pid=,args= 2>/dev/null \
      | awk '/openclaw.*gateway --port/ && !/awk/ {print $1}')
    if [[ -n "$leftover" ]]; then
      # shellcheck disable=SC2086
      kill -9 $leftover 2>/dev/null || true
      sleep 2
    fi
  fi

  OPENCLAW_SERVICE_MODE="$target"
  save_answers_var OPENCLAW_SERVICE_MODE "$target" 2>/dev/null || true

  if [[ "$target" == "user" ]]; then
    install_openclaw_user_unit || die "Не удалось установить user-unit."
  else
    # Убираем user-unit, чтобы не было двух владельцев порта.
    openclaw_user_systemctl disable --now openclaw-gateway.service 2>/dev/null || true
    local uid unit_dir
    uid=$(id -u "$OPENCLAW_USER")
    unit_dir="/home/${OPENCLAW_USER}/.config/systemd/user"
    rm -f "${unit_dir}/openclaw-gateway.service"
    openclaw_user_systemctl daemon-reload 2>/dev/null || true
    install_openclaw_system_unit || die "Не удалось установить system unit."
  fi

  install_openclaw_agent_wrapper

  local ready=0 i
  for i in $(seq 1 45); do
    if openclaw_cli health --json --timeout 2000 2>/dev/null | jq -e '.ok == true' >/dev/null 2>&1; then
      ready=1; break
    fi
    sleep 2
  done

  if (( ready )); then
    ok "Gateway healthy в режиме ${target}."
  else
    warn "Gateway не прошёл health-check после переключения режима."
    return 1
  fi

  warn "Проверь: openclaw-agent gateway status --deep"
  return 0
}

step_4() {
  guard 4 || return 0
  log "ШАГ 4: systemd unit openclaw-gateway (режим: ${OPENCLAW_SERVICE_MODE:-user})"

  [[ -f "$GATEWAY_ENV" ]] || install -m 0600 /dev/null "$GATEWAY_ENV"

  openclaw_cli config set gateway.bind loopback >/dev/null 2>&1 \
    || warn "Не удалось записать gateway.bind=loopback."

  if [[ "${OPENCLAW_SERVICE_MODE:-user}" == "user" ]]; then
    # user-unit — единственный режим, в котором OpenClaw сам может
    # перезапускать Gateway и переключать release trial при обновлении
    # из веб-интерфейса.
    pause "Создать systemd --user unit для ${OPENCLAW_USER}? Enter."
    install_openclaw_user_unit || { finish 4 failed; return 1; }
  else
    install_openclaw_system_unit
  fi

  local ready=0 i
  for i in $(seq 1 45); do
    if openclaw_cli health --json --timeout 2000 2>/dev/null | jq -e '.ok == true' >/dev/null 2>&1; then
      ready=1; break
    fi
    sleep 2
  done
  if (( ready )); then
    ok "Gateway запущен и health-check прошёл."
  else
    warn "Gateway не прошёл health-check за 90 секунд."
    if [[ "${OPENCLAW_SERVICE_MODE:-user}" == "user" ]]; then
      openclaw_user_systemctl status openclaw-gateway.service --no-pager -l 2>/dev/null || true
      journalctl --user-unit openclaw-gateway.service -n 80 --no-pager 2>/dev/null || true
    else
      journalctl -u openclaw-gateway.service -n 80 --no-pager || true
    fi
  fi
  openclaw_cli gateway status --deep --require-rpc || warn "gateway status --deep --require-rpc завершился с ошибкой."
  ss -ltnp "sport = :${OPENCLAW_PORT}" 2>/dev/null | sed 's/^/    /' || true

  install_openclaw_agent_wrapper
  install_root_openclaw_shim

  finish 4
  pause "Проверь: openclaw-agent gateway status --deep. Enter — далее."
}

step_5() {
  guard 5 || return 0
  log "ШАГ 5: безопасное автообновление OpenClaw"
  warn "Wrapper: проверка места → backup create --verify → prune(3) → update stable → health-check → repair → Telegram-дайджест."
  pause "Продолжить?"

  install -d -o "$OPENCLAW_USER" -g "$OPENCLAW_USER" -m 0700 "$BACKUP_DIR"

  cat > "$UPDATE_WRAPPER" <<'WRAPPER'
#!/usr/bin/env bash
set -Eeuo pipefail

OPENCLAW_USER="__OPENCLAW_USER__"
OPENCLAW_HOME="__OPENCLAW_HOME__"
OPENCLAW_BIN="__OPENCLAW_BIN__"
GATEWAY_UNIT="openclaw-gateway.service"
BACKUP_KEEP="3"
BACKUP_DIR="__BACKUP_DIR__"
LOG="__UPDATE_LOG__"
ENV_FILE="__UPDATE_ENV__"
ADMIN_ENV="__ADMIN_ENV__"
OPENCLAW_JSON="${OPENCLAW_HOME}/openclaw.json"
UPDATE_CHANNEL="__UPDATE_CHANNEL__"
APPSTACK_SCRIPT="__APPSTACK__"

exec 9>/var/lock/openclaw-update.lock
flock -n 9 || exit 0
log() { echo "[$(date +%Y-%m-%dT%H:%M:%S%z)] $*" | tee -a "$LOG"; }

# cwd должен быть доступен пользователю openclaw, иначе worker spawn даёт EACCES.
cd "$(dirname "$OPENCLAW_HOME")" || exit 1

telegram_notify() {
  local msg="$1" token="" chat=""
  if [[ -f "$OPENCLAW_JSON" ]] && command -v jq >/dev/null 2>&1; then
    token=$(jq -r '.channels?.telegram?.botToken // empty' "$OPENCLAW_JSON" 2>/dev/null || true)
    chat=$(jq -r '.channels?.telegram?.allowFrom[0] // (.channels?.telegram?.groups // {} | keys_unsorted | .[0]) // empty' "$OPENCLAW_JSON" 2>/dev/null || true)
  fi
  # Токен уведомлений живёт в root-only ADMIN_ENV: в GATEWAY_ENV его уже нет
  # (переведён в secrets store), а боту нужен именно plaintext.
  if [[ -z "$token" || -z "$chat" ]] && [[ -f "$ADMIN_ENV" ]]; then
    # shellcheck disable=SC1090
    source "$ADMIN_ENV"
    token="${TELEGRAM_BOT_TOKEN:-$token}"
    chat="${TELEGRAM_CHAT_ID:-$chat}"
  fi
  if [[ -z "$token" || -z "$chat" ]] && [[ -f "$ENV_FILE" ]]; then
    # shellcheck disable=SC1090
    source "$ENV_FILE"
    token="${TELEGRAM_BOT_TOKEN:-$token}"
    chat="${TELEGRAM_CHAT_ID:-$chat}"
  fi
  if [[ -z "$token" || -z "$chat" ]]; then
    log "telegram_notify: token/chat не найдены"
    return 0
  fi
  curl -fsS -X POST "https://api.telegram.org/bot${token}/sendMessage" \
    --data-urlencode "chat_id=${chat}" \
    --data-urlencode "text=${msg}" >/dev/null 2>&1 || true
}

health_check() {
  systemctl is-active --quiet "$GATEWAY_UNIT" || return 1
  sudo -u "$OPENCLAW_USER" -H "$OPENCLAW_BIN" health --json --timeout 15000 2>/dev/null \
    | jq -e '.ok == true' >/dev/null 2>&1
}

wait_health() {
  local i tries=20 cores
  cores=$(nproc 2>/dev/null || echo 2)
  # На 1-2 ядрах старт gateway занимает до 90 секунд: 40 секунд ожидания
  # давали ложный 502 сразу после установки.
  (( cores <= 2 )) && tries=75
  for i in $(seq 1 "$tries"); do
    health_check && return 0
    sleep 2
  done
  return 1
}

mkdir -p "$BACKUP_DIR"
SIZE=$(du -sb "$OPENCLAW_HOME" 2>/dev/null | awk '{print $1}')
SIZE="${SIZE:-0}"
AVAIL=$(df --output=avail -B1 / | tail -1)
NEEDED=$(( SIZE * 2 ))
log "Размер ${OPENCLAW_HOME}: ${SIZE} B; нужно: ${NEEDED} B; свободно: ${AVAIL} B"
if (( AVAIL < NEEDED )); then
  log "Мало места — пропуск"
  telegram_notify "OpenClaw update пропущен: нужно ${NEEDED} B, свободно ${AVAIL} B"
  exit 0
fi

OLD_VER=$(sudo -u "$OPENCLAW_USER" -H "$OPENCLAW_BIN" --version 2>/dev/null || echo unknown)
log "Текущая версия: ${OLD_VER}"

if ! sudo -u "$OPENCLAW_USER" -H "$OPENCLAW_BIN" backup create --output "$BACKUP_DIR" --verify >>"$LOG" 2>&1; then
  log "Бэкап не удался — обновление отменено"
  telegram_notify "OpenClaw: бэкап перед обновлением не удался. Обновление отменено."
  exit 0
fi
log "Бэкап создан и верифицирован"

find "$BACKUP_DIR" -maxdepth 1 -type f \( -name '*.tar.gz' -o -name '*.tgz' -o -name '*.tar' -o -name '*.zip' \) \
  -printf '%T@ %p\n' 2>/dev/null | sort -nr | tail -n +$((BACKUP_KEEP + 1)) | cut -d' ' -f2- | while read -r old; do
    log "Удаляю старый бэкап: ${old}"
    rm -f -- "$old"
  done

UPDATE_FAILED=0
if ! sudo -u "$OPENCLAW_USER" -H "$OPENCLAW_BIN" update --channel "$UPDATE_CHANNEL" --yes >>"$LOG" 2>&1; then
  UPDATE_FAILED=1
  log "openclaw update вернул ошибку"
fi

NEW_VER=$(sudo -u "$OPENCLAW_USER" -H "$OPENCLAW_BIN" --version 2>/dev/null || echo unknown)
log "Новая версия: ${NEW_VER} (было: ${OLD_VER})"

# Для system-scope systemd updater не перезапускает сервис сам — делаем это здесь.
systemctl restart "$GATEWAY_UNIT" || true
if ! wait_health; then
  log "Health-check не прошёл — пробую openclaw update repair"
  sudo -u "$OPENCLAW_USER" -H "$OPENCLAW_BIN" update repair >>"$LOG" 2>&1 || true
  systemctl restart "$GATEWAY_UNIT" || true
fi

if (( UPDATE_FAILED == 1 )) || ! wait_health; then
  log "Обновление/health-check не удались"
  telegram_notify "OpenClaw: обновление ${OLD_VER} -> ${NEW_VER} не удалось. Требуется ручное вмешательство. Лог: ${LOG}"
  exit 1
fi

if [[ "$OLD_VER" != "$NEW_VER" ]]; then
  [[ -x "$APPSTACK_SCRIPT" ]] && bash "$APPSTACK_SCRIPT" --versions-sync >/dev/null 2>&1 || true
  telegram_notify "OpenClaw обновлён: ${OLD_VER} -> ${NEW_VER}"
else
  log "Версия не изменилась — дайджест не отправляется."
fi
WRAPPER

  sed -i \
    -e "s|__OPENCLAW_USER__|${OPENCLAW_USER}|g" \
    -e "s|__OPENCLAW_HOME__|${OPENCLAW_HOME}|g" \
    -e "s|__OPENCLAW_BIN__|${OPENCLAW_BIN}|g" \
    -e "s|__BACKUP_DIR__|${BACKUP_DIR}|g" \
    -e "s|__UPDATE_LOG__|${UPDATE_LOG}|g" \
    -e "s|__UPDATE_ENV__|${UPDATE_ENV}|g" \
    -e "s|__ADMIN_ENV__|${ADMIN_ENV}|g" \
    -e "s|__UPDATE_CHANNEL__|${OPENCLAW_UPDATE_CHANNEL}|g" \
    -e "s|__APPSTACK__|${SCRIPT_PATH}|g" \
    "$UPDATE_WRAPPER"
  chmod 755 "$UPDATE_WRAPPER"

  if [[ ! -f "$UPDATE_ENV" ]]; then
    cat > "$UPDATE_ENV" <<'ENV_TEMPLATE'
# Переопределение Telegram для дайджеста, если wrapper не смог прочитать
# token/chat из ~/.openclaw/openclaw.json.
# TELEGRAM_BOT_TOKEN="123456:ABC..."
# TELEGRAM_CHAT_ID="123456789"
ENV_TEMPLATE
    chmod 600 "$UPDATE_ENV"
  fi

  log "Самопроверка OpenClaw"
  openclaw_cli backup create --help 2>&1 | grep -E -- '--verify|--output' || warn "В help backup create нет --verify/--output."
  openclaw_cli update --help 2>&1 | grep -E -- '--channel|--dry-run|--yes' || warn "В help update нет --channel/--dry-run."
  openclaw_cli health --json --timeout 5000 | jq -e '.ok == true' >/dev/null 2>&1 || warn "openclaw health не прошёл."
  ls -la "$BACKUP_DIR" 2>/dev/null || true
  if [[ -f "$OPENCLAW_HOME/openclaw.json" ]]; then
    jq -r '{
      botToken: (.channels?.telegram?.botToken | if . then "present" else "MISSING" end),
      allowFrom: (.channels?.telegram?.allowFrom // []),
      groups_keys: ((.channels?.telegram?.groups // {}) | keys)
    }' "$OPENCLAW_HOME/openclaw.json" 2>/dev/null || warn "Не удалось прочитать openclaw.json."
  fi

  if [[ "${OPENCLAW_UPDATE_ENABLED:-no}" == "yes" ]]; then
    pause "Сверь вывод. Enter — установить cron автообновления."
    ( crontab -l 2>/dev/null | grep -vF 'openclaw-update-wrapper.sh' | grep -vF 'CRON_TZ=' ; \
      echo "CRON_TZ=${CRON_TZ}" ; \
      echo "${OPENCLAW_UPDATE_CRON} ${UPDATE_WRAPPER} >> ${UPDATE_LOG} 2>&1" ) | crontab -
    ok "OpenClaw auto-update cron включён."
  else
    warn "OpenClaw auto-update выключен: только weekly update-check и ручной запуск wrapper."
  fi
  finish 5
  pause "Проверь: crontab -l | grep openclaw-update-wrapper. Enter — далее."
}

step_6() {
  guard 6 || return 0
  log "ШАГ 6: Caddy reverse proxy для ${OPENCLAW_DOMAIN} → 127.0.0.1:${OPENCLAW_PORT}"
  warn "WPP использует ${CADDYFILE}. Добавляем отдельный site-блок; layer4 не нужен."
  [[ -f "$CADDYFILE" ]] || die "Caddyfile не найден: ${CADDYFILE}"

  cp -a "$CADDYFILE" "${CADDYFILE}.before-openclaw.$(date +%Y%m%d-%H%M%S)"

  local py_status=0
  python3 - "$CADDYFILE" "$OPENCLAW_DOMAIN" "$OPENCLAW_PORT" <<'PYCADDY' || py_status=$?
import re
import sys
from pathlib import Path

path = Path(sys.argv[1])
domain = sys.argv[2]
port = sys.argv[3]
text = path.read_text(encoding="utf-8")

marker = re.compile(r"\n?# OPENCLAW CADDY BEGIN\n.*?\n# OPENCLAW CADDY END\n?", re.S)
text = marker.sub("\n", text)

# Caddy: при отсутствии SNI использовать сертификат/сайт OpenClaw.
lines = text.splitlines(keepends=True)
global_start = next((i for i, line in enumerate(lines) if line.strip() == "{"), None)
if global_start is None:
    text = "{\n    default_sni " + domain + "\n}\n\n" + text
else:
    depth = 0
    global_end = None
    for i in range(global_start, len(lines)):
        depth += lines[i].count("{") - lines[i].count("}")
        if depth == 0:
            global_end = i
            break
    if global_end is None:
        print("BAD_GLOBAL_BLOCK")
        raise SystemExit(3)
    body = [line for line in lines[global_start + 1:global_end]
            if not re.match(r"^\s*default_sni\b", line)]
    body.insert(0, "    default_sni " + domain + "\n")
    lines[global_start + 1:global_end] = body
    text = "".join(lines)

if re.search(r"(?m)^\s*" + re.escape(domain) + r"\s*\{\s*$", text):
    print("EXISTING_BLOCK")
    raise SystemExit(2)

block = f"""# OPENCLAW CADDY BEGIN
{domain} {{
    encode zstd gzip
    reverse_proxy 127.0.0.1:{port} {{
        header_up X-Forwarded-For {{remote_host}}
        header_up X-Real-IP {{remote_host}}
    }}
}}
# OPENCLAW CADDY END
"""
text = text.rstrip() + "\n\n" + block
path.write_text(text, encoding="utf-8")
print("OK")
PYCADDY
  if (( py_status == 2 )); then
    warn "В Caddyfile уже есть site-блок для ${OPENCLAW_DOMAIN} без маркеров."
    warn "Проверь его вручную и перезапусти Шаг 6 после удаления дубликата."
    return 1
  elif (( py_status != 0 )); then
    warn "Не удалось обновить Caddyfile (код ${py_status})."
    return 1
  fi

  # noVNC: отдельный домен. По умолчанию public + Basic Auth.
  # В режиме tailscale публичный site-блок не добавляется.
  # noVNC-блок добавляем только если GhostDesk реально включён и его CA-файл
  # существует: иначе caddy validate падает на несуществующем
  # /opt/ghostdesk/tls/server.crt и валит весь Шаг 6.
  if [[ "${ENABLE_GHOSTDESK:-no}" == "yes" \
     && -n "${DESK_DOMAIN:-}" \
     && "${DESK_DOMAIN}" != "${OPENCLAW_DOMAIN}" \
     && "${DESK_ACCESS_MODE:-basic_auth}" == "basic_auth" \
     && -f "${GHOSTDESK_DATA_DIR}/tls/server.crt" ]]; then
    local desk_pass="${DESK_BASIC_AUTH_PASSWORD:-}" desk_hash
    if [[ -z "$desk_pass" && -f "$DESK_CREDENTIALS_FILE" ]]; then
      desk_pass=$(sed -n 's/^Password: //p' "$DESK_CREDENTIALS_FILE" 2>/dev/null | head -n1 || true)
    fi
    [[ -n "$desk_pass" ]] || desk_pass=$(openssl rand -base64 24 | tr -dc 'A-Za-z0-9' | head -c 24)
    DESK_BASIC_AUTH_PASSWORD="$desk_pass"
    desk_hash=$(caddy hash-password --plaintext "$desk_pass" 2>/dev/null || true)
    if [[ -z "$desk_hash" ]]; then
      warn "Не удалось создать bcrypt-хэш для noVNC Basic Auth."
      return 1
    fi

    local py_desk=0
    python3 - "$CADDYFILE" "$DESK_DOMAIN" "$GHOSTDESK_NOVNC_PORT" "$DESK_BASIC_AUTH_USER" "$desk_hash" "${GHOSTDESK_DATA_DIR}/tls/server.crt" <<'PYDESK' || py_desk=$?
import re
import sys
from pathlib import Path

path = Path(sys.argv[1]); domain = sys.argv[2]; port = sys.argv[3]
user = sys.argv[4]; password_hash = sys.argv[5]; ghostdesk_ca = sys.argv[6]
text = path.read_text(encoding="utf-8")
marker = re.compile(r"\n?# GHOSTDESK NOVNC BEGIN\n.*?\n# GHOSTDESK NOVNC END\n?", re.S)
text = marker.sub("\n", text).rstrip() + "\n"
block = f"""# GHOSTDESK NOVNC BEGIN
{domain} {{
    encode zstd gzip
    basic_auth {{
        {user} {password_hash}
    }}
    reverse_proxy 127.0.0.1:{port} {{
        transport http {{
            tls
            tls_trust_pool file {ghostdesk_ca}
            tls_server_name localhost
        }}
        header_up X-Forwarded-For {{remote_host}}
        header_up X-Real-IP {{remote_host}}
    }}
}}
# GHOSTDESK NOVNC END
"""
path.write_text(text + "\n" + block, encoding="utf-8")
PYDESK
    if (( py_desk != 0 )); then
      warn "Не удалось добавить noVNC site-блок в Caddyfile (код ${py_desk})."
      return 1
    fi
    umask 077
    {
      echo "GhostDesk noVNC"
      echo "URL: https://${DESK_DOMAIN}/"
      echo "Login: ${DESK_BASIC_AUTH_USER}"
      echo "Password: ${desk_pass}"
      echo "Mode: Basic Auth"
    } > "$DESK_CREDENTIALS_FILE"
    chmod 600 "$DESK_CREDENTIALS_FILE"
    ok "noVNC будет доступен: https://${DESK_DOMAIN}/ (Basic Auth)."
  elif [[ "${DESK_ACCESS_MODE:-}" == "tailscale" ]]; then
    warn "noVNC: выбран режим Tailscale — публичный Caddy-блок не добавляется."
    warn "Настрой позже: tailscale serve --bg --https=443 http://127.0.0.1:${GHOSTDESK_NOVNC_PORT}"
  elif [[ -n "${DESK_DOMAIN:-}" ]]; then
    warn "DESK_DOMAIN совпадает с OPENCLAW_DOMAIN — noVNC site-блок не добавлен."
  fi

  if ! caddy validate --config "$CADDYFILE" --adapter caddyfile; then
    warn "Caddyfile не прошёл validate. Восстанавливаю последнюю копию."
    cp -a "$(ls -1t "${CADDYFILE}".before-openclaw.* | head -1)" "$CADDYFILE"
    return 1
  fi

  # Gateway видит запросы от loopback-Caddy: разрешаем trusted proxy и задаём origin.
  # Через oc_config_mutate: gateway в этот момент может быть остановлен или
  # не иметь слушателя — прямой вызов падал с "No local mutation was attempted".
  oc_config_mutate config set gateway.trustedProxies '["127.0.0.1","::1"]' --strict-json \
    || warn "Не удалось записать gateway.trustedProxies."
  oc_config_mutate config set gateway.publicOrigin "https://${OPENCLAW_DOMAIN}" \
    || warn "Не удалось записать gateway.publicOrigin."
  local allowed_origins_json
  allowed_origins_json=$(jq -n --arg origin "https://${OPENCLAW_DOMAIN}" '[$origin]')
  oc_config_mutate config set gateway.controlUi.allowedOrigins "$allowed_origins_json" --strict-json \
    || warn "Не удалось записать gateway.controlUi.allowedOrigins."
  openclaw_service_restart || warn "Gateway не перезапустился после настройки trusted proxy."

  systemctl reload caddy || systemctl restart caddy
  sleep 2
  local code
  code=$(curl -sS --max-time 15 -o /dev/null -w '%{http_code}' "https://${OPENCLAW_DOMAIN}/" 2>/dev/null || echo 000)
  if [[ "$code" =~ ^[234][0-9][0-9]$ ]]; then
    ok "https://${OPENCLAW_DOMAIN}/ отвечает HTTP ${code}."
  else
    warn "HTTPS пока не отвечает (HTTP ${code}) — проверь DNS, сертификат и journalctl -u caddy."
  fi
  finish 6
  pause "Проверь https://${OPENCLAW_DOMAIN}. Enter — далее."
}

step_7() {
  guard 7 || return 0
  log "ШАГ 7: Docker Engine + Compose plugin (зависимость GhostDesk)"
  pause "Docker нужен для GhostDesk. Продолжить?"

  local id codename repo_distro
  # shellcheck disable=SC1091
  . /etc/os-release
  id="${ID:-ubuntu}"
  codename="${VERSION_CODENAME:-}"
  case "$id" in
    ubuntu) repo_distro="ubuntu" ;;
    debian) repo_distro="debian" ;;
    *) die "Поддерживаются Ubuntu/Debian. Обнаружено: ${id}" ;;
  esac
  [[ -n "$codename" ]] || die "Не удалось определить VERSION_CODENAME."

  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL "https://download.docker.com/linux/${repo_distro}/gpg" -o /etc/apt/keyrings/docker.asc
  chmod a+r /etc/apt/keyrings/docker.asc
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/${repo_distro} ${codename} stable" \
    > /etc/apt/sources.list.d/docker.list
  APT_UPDATED=0
  apt_prepare
  apt-get -o DPkg::Lock::Timeout=120 install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  systemctl enable --now docker
  docker --version
  docker compose version
  finish 7
  pause "Enter — далее."
}

install_ghostdesk_update_wrapper() {
  cat > "$GHOSTDESK_UPDATE_WRAPPER" <<'GDWRAPPER'
#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

IMAGE="__GHOSTDESK_IMAGE__"
DATA_DIR="__GHOSTDESK_DATA_DIR__"
CURRENT_FILE="__GHOSTDESK_CURRENT_IMAGE_FILE__"
LOG="__GHOSTDESK_UPDATE_LOG__"
APPSTACK_SCRIPT="__APPSTACK__"
MCP_PORT="__GHOSTDESK_MCP_PORT__"
NOVNC_PORT="__GHOSTDESK_NOVNC_PORT__"
ENV_FILE="/etc/openclaw-update.env"

exec 9>/var/lock/ghostdesk-update.lock
flock -n 9 || exit 0
log() { echo "[$(date +%Y-%m-%dT%H:%M:%S%z)] $*" | tee -a "$LOG"; }

telegram_notify() {
  local msg="$1" token="" chat=""
  if [[ -f "$ENV_FILE" ]]; then
    # shellcheck disable=SC1090
    source "$ENV_FILE"
    token="${TELEGRAM_BOT_TOKEN:-}"
    chat="${TELEGRAM_CHAT_ID:-}"
  fi
  [[ -n "$token" && -n "$chat" ]] || return 0
  curl -fsS -X POST "https://api.telegram.org/bot${token}/sendMessage" \
    --data-urlencode "chat_id=${chat}" \
    --data-urlencode "text=${msg}" >/dev/null 2>&1 || true
}

start_container() {
  local image="$1"
  if [[ ! -d "${DATA_DIR}/home/.config/sway" ]]; then
    local seed="ghostdesk-seed-$$"
    docker rm -f "$seed" >/dev/null 2>&1 || true
    docker create --name "$seed" "$image" >/dev/null
    mkdir -p "${DATA_DIR}/home"
    docker cp "${seed}:/home/agent/." "${DATA_DIR}/home/" || true
    docker rm -f "$seed" >/dev/null 2>&1 || true
    chown -R 1000:1000 "${DATA_DIR}/home"
  fi
  docker rm -f ghostdesk >/dev/null 2>&1 || true
  docker run -d \
    --name ghostdesk \
    --restart unless-stopped \
    --cap-add SYS_ADMIN \
    --shm-size 2g \
    --env-file "${DATA_DIR}/ghostdesk.env" \
    -p "127.0.0.1:${MCP_PORT}:3000" \
    -p "127.0.0.1:${NOVNC_PORT}:6080" \
    -v "${DATA_DIR}/home:/home/agent" \
    -v "${DATA_DIR}/tls/server.crt:/etc/ghostdesk/tls/server.crt:ro" \
    -v "${DATA_DIR}/tls/server.key:/etc/ghostdesk/tls/server.key:ro" \
    "$image" >/dev/null
}

wait_health() {
  local i
  for i in $(seq 1 45); do
    if curl -fsS --cacert "${DATA_DIR}/tls/server.crt" \
         "https://127.0.0.1:${MCP_PORT}/health/ready" >/dev/null 2>&1; then
      local vnc_code
      vnc_code=$(curl -sS --max-time 5 -o /dev/null -w '%{http_code}' \
        --cacert "${DATA_DIR}/tls/server.crt" \
        "https://127.0.0.1:${NOVNC_PORT}/" 2>/dev/null || true)
      vnc_code="${vnc_code:-000}"
      [[ "$vnc_code" =~ ^[234][0-9][0-9]$ ]] && return 0
    fi
    sleep 2
  done
  return 1
}

previous=$(cat "$CURRENT_FILE" 2>/dev/null || docker inspect --format '{{.Image}}' ghostdesk 2>/dev/null || true)
log "GhostDesk update: previous=${previous:-none}"
if ! timeout 900 docker pull "$IMAGE" >>"$LOG" 2>&1; then
  log "docker pull не удался"
  telegram_notify "GhostDesk: не удалось скачать новый образ. Текущий контейнер не тронут."
  exit 1
fi
new=$(docker image inspect --format '{{.Id}}' "$IMAGE" 2>/dev/null || true)
[[ -n "$new" ]] || { log "Не удалось определить image id"; exit 1; }

if [[ -n "$previous" && "$new" == "$previous" ]]; then
  log "Образ не изменился: ${new}"
  exit 0
fi

log "Запускаю новый образ ${new}"
if ! start_container "$new" || ! wait_health; then
  log "Новый GhostDesk не прошёл health-check — откат"
  docker logs ghostdesk >>"$LOG" 2>&1 || true
  if [[ -n "$previous" ]]; then
    if start_container "$previous" && wait_health; then
      log "Откат на ${previous} успешен"
      telegram_notify "GhostDesk: обновление не удалось, выполнен откат на предыдущий образ."
      exit 1
    fi
  fi
  telegram_notify "GhostDesk: обновление не удалось, автоматический откат тоже не прошёл. Нужна проверка."
  exit 1
fi

printf '%s\n' "$new" > "$CURRENT_FILE"
chmod 600 "$CURRENT_FILE"
[[ -x "$APPSTACK_SCRIPT" ]] && bash "$APPSTACK_SCRIPT" --versions-sync >/dev/null 2>&1 || true
log "GhostDesk обновлён: ${previous:-none} -> ${new}"
telegram_notify "GhostDesk обновлён: ${previous:-none} -> ${new}"
GDWRAPPER

  sed -i \
    -e "s|__GHOSTDESK_IMAGE__|${GHOSTDESK_IMAGE}|g" \
    -e "s|__GHOSTDESK_DATA_DIR__|${GHOSTDESK_DATA_DIR}|g" \
    -e "s|__GHOSTDESK_CURRENT_IMAGE_FILE__|${GHOSTDESK_CURRENT_IMAGE_FILE}|g" \
    -e "s|__GHOSTDESK_UPDATE_LOG__|${GHOSTDESK_UPDATE_LOG}|g" \
    -e "s|__GHOSTDESK_MCP_PORT__|${GHOSTDESK_MCP_PORT}|g" \
    -e "s|__GHOSTDESK_NOVNC_PORT__|${GHOSTDESK_NOVNC_PORT}|g" \
    -e "s|__APPSTACK__|${SCRIPT_PATH}|g" \
    "$GHOSTDESK_UPDATE_WRAPPER"
  chmod 755 "$GHOSTDESK_UPDATE_WRAPPER"
  install -m 0600 /dev/null "$GHOSTDESK_UPDATE_LOG"

  if [[ "${GHOSTDESK_UPDATE_ENABLED:-yes}" == "yes" ]]; then
    ( crontab -l 2>/dev/null | grep -vF 'ghostdesk-update-wrapper.sh' | grep -vF 'CRON_TZ=' ; \
      echo "CRON_TZ=${CRON_TZ}" ; \
      echo "${GHOSTDESK_UPDATE_CRON:-0 6 * * 0} ${GHOSTDESK_UPDATE_WRAPPER} >> ${GHOSTDESK_UPDATE_LOG} 2>&1" ) | crontab -
    ok "GhostDesk auto-update установлен: ${GHOSTDESK_UPDATE_CRON}."
  else
    warn "GhostDesk auto-update отключён в answers."
  fi
}

ghostdesk_seed_home() {
  local seed="ghostdesk-seed-$$"
  [[ -d "${GHOSTDESK_DATA_DIR}/home/.config/sway" ]] && return 0
  log "Заполняю /home/agent из образа GhostDesk (bind-mount не делает это автоматически)."
  docker rm -f "$seed" >/dev/null 2>&1 || true
  docker create --name "$seed" "$GHOSTDESK_IMAGE" >/dev/null || return 1
  install -d -m 0755 "${GHOSTDESK_DATA_DIR}/home"
  docker cp "${seed}:/home/agent/." "${GHOSTDESK_DATA_DIR}/home/" || {
    docker rm -f "$seed" >/dev/null 2>&1 || true
    return 1
  }
  docker rm -f "$seed" >/dev/null 2>&1 || true
  chown -R 1000:1000 "${GHOSTDESK_DATA_DIR}/home"
}

ghostdesk_diagnostics() {
  local out="${STATUS_LOG_DIR}/ghostdesk-install.log"
  mkdir -p "$STATUS_LOG_DIR"
  {
    echo "===== $(date -Is) GhostDesk diagnostics ====="
    docker ps -a --filter name=ghostdesk || true
    echo "--- inspect ---"
    docker inspect ghostdesk \
      --format 'status={{.State.Status}} restarting={{.State.Restarting}} exit={{.State.ExitCode}} oom={{.State.OOMKilled}} error={{.State.Error}}' 2>&1 || true
    echo "--- logs ---"
    docker logs --tail 200 ghostdesk 2>&1 || true
  } | tee -a "$out"
  warn "Диагностика сохранена: ${out}"
}

ghostdesk_wait_ready() {
  local i state
  for i in $(seq 1 60); do
    state=$(docker inspect ghostdesk --format '{{.State.Status}}' 2>/dev/null || echo missing)
    case "$state" in
      restarting|exited|dead|missing)
        warn "GhostDesk container state=${state} — ждать health/ready бессмысленно."
        return 1
        ;;
    esac
    if curl -fsS --max-time 3 --cacert "${GHOSTDESK_DATA_DIR}/tls/server.crt" \
         "https://127.0.0.1:${GHOSTDESK_MCP_PORT}/health/ready" >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  return 1
}

step_8() {
  guard 8 || return 0
  log "ШАГ 8: GhostDesk (Docker, TLS + token, loopback)"
  warn "Образ: ${GHOSTDESK_IMAGE}"
  warn "MCP: 127.0.0.1:${GHOSTDESK_MCP_PORT}/mcp, noVNC: 127.0.0.1:${GHOSTDESK_NOVNC_PORT}"
  pause "Продолжить?"

  mkdir -p "$GHOSTDESK_DATA_DIR" "${GHOSTDESK_DATA_DIR}/tls" "${GHOSTDESK_DATA_DIR}/home"

  docker pull "$GHOSTDESK_IMAGE" >/dev/null || die "Не удалось скачать образ GhostDesk: ${GHOSTDESK_IMAGE}"
  ghostdesk_seed_home || die "Не удалось заполнить /home/agent из образа GhostDesk."

  # Локальный самоподписанный сертификат нужен, чтобы GhostDesk включил TLS+auth.
  if [[ ! -s "${GHOSTDESK_DATA_DIR}/tls/server.crt" || ! -s "${GHOSTDESK_DATA_DIR}/tls/server.key" ]]; then
    openssl req -x509 -nodes -newkey rsa:2048 -sha256 -days 3650 \
      -keyout "${GHOSTDESK_DATA_DIR}/tls/server.key" \
      -out "${GHOSTDESK_DATA_DIR}/tls/server.crt" \
      -subj "/CN=localhost" \
      -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" \
      -addext "basicConstraints=critical,CA:TRUE" \
      -addext "extendedKeyUsage=serverAuth"
  fi
  chown 1000:1000 "${GHOSTDESK_DATA_DIR}/tls/server.key"
  chmod 600 "${GHOSTDESK_DATA_DIR}/tls/server.key"
  chmod 644 "${GHOSTDESK_DATA_DIR}/tls/server.crt"

  # Добавляем локальный CA в системное хранилище: Node/Gateway сможет доверять MCP.
  cp "${GHOSTDESK_DATA_DIR}/tls/server.crt" /usr/local/share/ca-certificates/ghostdesk-local.crt
  update-ca-certificates >/dev/null 2>&1 || true

  local token vnc_password
  token=$(openssl rand -hex 32)
  vnc_password=$(openssl rand -hex 16)
  umask 077
  cat > "${GHOSTDESK_DATA_DIR}/ghostdesk.env" <<EOF
GHOSTDESK_AUTH__TOKEN=${token}
GHOSTDESK_VNC_PASSWORD=${vnc_password}
GHOSTDESK_IDLE__TIMEOUT_SECS=0
GHOSTDESK_MCP__ALLOWED_HOSTS=localhost,127.0.0.1,::1
TZ=${CRON_TZ}
LANG=en_US.UTF-8
EOF
  chmod 600 "${GHOSTDESK_DATA_DIR}/ghostdesk.env"
  chown -R 1000:1000 "${GHOSTDESK_DATA_DIR}/home"

  docker rm -f ghostdesk >/dev/null 2>&1 || true
  docker run -d \
    --name ghostdesk \
    --restart unless-stopped \
    --cap-add SYS_ADMIN \
    --shm-size 2g \
    --env-file "${GHOSTDESK_DATA_DIR}/ghostdesk.env" \
    -p "127.0.0.1:${GHOSTDESK_MCP_PORT}:3000" \
    -p "127.0.0.1:${GHOSTDESK_NOVNC_PORT}:6080" \
    -v "${GHOSTDESK_DATA_DIR}/home:/home/agent" \
    -v "${GHOSTDESK_DATA_DIR}/tls/server.crt:/etc/ghostdesk/tls/server.crt:ro" \
    -v "${GHOSTDESK_DATA_DIR}/tls/server.key:/etc/ghostdesk/tls/server.key:ro" \
    "$GHOSTDESK_IMAGE"

  if ghostdesk_wait_ready; then
    ok "GhostDesk готов: TLS + MCP health/ready."
  else
    ghostdesk_diagnostics
    die "GhostDesk не прошёл health/ready. Шаг 8 не отмечен как выполненный."
  fi

  local vnc_code
  vnc_code=$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' \
    --cacert "${GHOSTDESK_DATA_DIR}/tls/server.crt" \
    "https://127.0.0.1:${GHOSTDESK_NOVNC_PORT}/" 2>/dev/null || true)
  vnc_code="${vnc_code:-000}"
  if [[ "$vnc_code" =~ ^[234][0-9][0-9]$ ]]; then
    ok "noVNC отвечает локально: HTTPS ${vnc_code}."
  else
    ghostdesk_diagnostics
    die "noVNC локально не отвечает (HTTP ${vnc_code}). Шаг 8 не отмечен как выполненный."
  fi

  # Чтобы Node в Gateway доверял локальному сертификату GhostDesk.
  set_env_var "$GATEWAY_ENV" "NODE_EXTRA_CA_CERTS" "${GHOSTDESK_DATA_DIR}/tls/server.crt"
  openclaw_service_restart
  sleep 2

  warn "MCP token: ${token}"
  warn "VNC password: ${vnc_password}"
  warn "noVNC смотри через SSH-туннель: ssh -L ${GHOSTDESK_NOVNC_PORT}:127.0.0.1:${GHOSTDESK_NOVNC_PORT} root@<server>"
  warn "Сохрани их вне сервера. Файл: ${GHOSTDESK_DATA_DIR}/ghostdesk.env"

  if confirm "Зарегистрировать GhostDesk в OpenClaw MCP сейчас?"; then
    local mcp_json
    mcp_json=$(jq -n \
      --arg url "https://127.0.0.1:${GHOSTDESK_MCP_PORT}/mcp" \
      --arg auth "Bearer ${token}" \
      '{url: $url, transport: "streamable-http", headers: {Authorization: $auth}}')
    local mcp_ok=0 attempt
    for attempt in 1 2 3 4 5; do
      if openclaw_cli mcp set ghostdesk "$mcp_json"; then
        mcp_ok=1
        break
      fi
      warn "OpenClaw занят или MCP-регистрация не прошла (попытка ${attempt}/5), жду 10 секунд."
      sleep 10
    done
    if (( mcp_ok )); then
      ok "GhostDesk добавлен в mcp.servers как ghostdesk."
      openclaw_cli mcp reload >/dev/null 2>&1 || true
    else
      warn "Автоматическая регистрация не удалась — добавь вручную через openclaw mcp set (URL и токен выше)."
    fi
  fi

  # GhostDesk MCP заменяет встроенный browser-плагин OpenClaw.
  # Иначе Doctor ругается на отсутствие Chromium/DISPLAY и пустой профиль openclaw.
  if [[ "${ENABLE_NATIVE_BROWSER:-no}" != "yes" ]]; then
    log "Native browser отключён: браузерные задачи идут через GhostDesk MCP."

    # Плагин browser выключаем и убираем из allowlist, чтобы Doctor не проверял
    # Chromium/DISPLAY для неиспользуемой подсистемы.
    openclaw_cli config set plugins.entries.browser.enabled false >/dev/null 2>&1 \
      || warn "Не удалось выключить plugins.entries.browser.enabled."

    local allow_json new_allow
    allow_json=$(openclaw_cli config get plugins.allow --json 2>/dev/null || true)
    if [[ -n "$allow_json" ]] && jq -e 'type == "array"' >/dev/null 2>&1 <<<"$allow_json"; then
      new_allow=$(jq -c '[.[] | select(. != "browser")]' <<<"$allow_json")
      openclaw_cli config set plugins.allow "$new_allow" --strict-json >/dev/null 2>&1 \
        || warn "Не удалось убрать browser из plugins.allow."
    fi

    openclaw_cli config unset browser >/dev/null 2>&1 || true

    # Явно выключаем legacy relay auth: иначе Doctor показывает default=true.
    openclaw_cli config set browser.extensionRelay.allowLegacyAuth false >/dev/null 2>&1 \
      || warn "Не удалось записать browser.extensionRelay.allowLegacyAuth=false."
  fi

  local current_image
  current_image=$(docker inspect --format '{{.Image}}' ghostdesk 2>/dev/null || true)
  if [[ -n "$current_image" ]]; then
    printf '%s\n' "$current_image" > "$GHOSTDESK_CURRENT_IMAGE_FILE"
    chmod 600 "$GHOSTDESK_CURRENT_IMAGE_FILE"
  fi
  install_ghostdesk_update_wrapper

  docker ps --filter name=ghostdesk
  finish 8
  pause "Проверь: docker logs ghostdesk; curl --cacert ... https://127.0.0.1:3000/health/ready. Enter — далее."
}

# =============================================================================
#  5. ЧАСТЬ B — КЛЮЧИ И ИНТЕГРАЦИИ
# =============================================================================

show_b_checklist() {
  echo
  echo "================= ЧАСТЬ B: ЧТО ПОНАДОБИТСЯ ================="
  echo "  9  clawstash : S3-бакет + пароль шифрования"
  echo " 10  restic    : S3 endpoint, repo, пароль, AWS-ключи"
  echo " 11  модели    : провайдеры, baseUrl, apiKey, модели"
  echo " 12  Groq      : GROQ_API_KEY + @openclaw/groq-provider"
  echo " 13  MCP       : Todoist, Google OAuth, Nova, Яндекс, Telethon"
  echo "============================================================"
  echo
}

step_9() {
  guard 9 || return 0
  log "ШАГ 9: clawstash — бэкап ~/.openclaw в S3"
  warn "clawstash бэкапит только ~/.openclaw. Остальное — Шаг 10."
  pause "Установить clawstash и запустить setup? Enter."
  run_as_openclaw bash -c "npm install -g clawstash"
  run_as_openclaw bash -c "clawstash setup"
  run_as_openclaw bash -lc 'clawstash status' 2>/dev/null \
    && ok "clawstash установлен." || warn "clawstash status не отработал — проверь вручную."
  run_as_openclaw bash -lc 'clawstash daemon status' 2>/dev/null \
    || warn "clawstash daemon не активен — проверь clawstash daemon install."
  run_as_openclaw bash -lc 'clawstash doctor' 2>/dev/null \
    || warn "clawstash doctor нашёл замечания."
  finish 9
  pause "Enter — далее."
}

step_10() {
  guard 10 || return 0
  log "ШАГ 10: restic для /opt/ghostdesk, конфигов и env-файлов"
  ensure_packages restic
  warn "~/.openclaw сюда не входит — его бэкапит clawstash."

  ensure_answers_for_step 10 || return 0
  local repo="${RESTIC_REPOSITORY:-}" password="${RESTIC_PASSWORD:-}" \
        aws_id="${RESTIC_AWS_ACCESS_KEY_ID:-}" aws_secret="${RESTIC_AWS_SECRET_ACCESS_KEY:-}" \
        aws_region="${RESTIC_AWS_DEFAULT_REGION:-ru-central1}"
  [[ -n "$repo" && -n "$password" ]] || { warn "RESTIC_REPOSITORY/RESTIC_PASSWORD не заданы."; return 0; }

  umask 077
  {
    printf 'RESTIC_REPOSITORY=%q\n' "$repo"
    printf 'RESTIC_PASSWORD=%q\n' "$password"
    printf 'AWS_ACCESS_KEY_ID=%q\n' "$aws_id"
    printf 'AWS_SECRET_ACCESS_KEY=%q\n' "$aws_secret"
    printf 'AWS_DEFAULT_REGION=%q\n' "$aws_region"
  } > "$RESTIC_ENV"
  chmod 600 "$RESTIC_ENV"

  cat > "$RESTIC_SCRIPT" <<'RESTIC_SCRIPT'
#!/usr/bin/env bash
set -Eeuo pipefail
# shellcheck disable=SC1091
source /etc/restic.env
BACKUP_PATHS=()
for p in \
  /opt/ghostdesk /etc/restic.env /etc/openclaw-gateway.env \
  /etc/openclaw-update.env /etc/systemd/system/openclaw-gateway.service \
  /usr/local/bin/restic-backup.sh /usr/local/bin/openclaw-update-wrapper.sh \
  /root/wpp-install-summary.txt /var/log/wpp-install.log \
  /etc/fail2ban/jail.local /etc/caddy /etc/systemd/system \
  /etc/web-proxy-panel /var/lib/tproxy-panel /opt/tproxy-panel \
  /etc/tproxy-server /srv/tproxy-site /etc/mtproxy /opt/web-panel-proxy \
  /opt/ytdlp.env /var/lib/application-stack/state.list ; do
  [[ -e "$p" ]] && BACKUP_PATHS+=("$p")
done
crontab -l > /tmp/root-crontab.txt 2>/dev/null || true
BACKUP_PATHS+=(/tmp/root-crontab.txt)
dpkg --get-selections > /tmp/dpkg-selections.txt
BACKUP_PATHS+=(/tmp/dpkg-selections.txt)

restic backup "${BACKUP_PATHS[@]}" --tag extra
restic forget --keep-daily 7 --keep-weekly 5 --keep-monthly 6 --prune
RESTIC_SCRIPT
  chmod 700 "$RESTIC_SCRIPT"

  # shellcheck disable=SC1090
  source "$RESTIC_ENV"
  export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_DEFAULT_REGION
  if ! restic snapshots >/dev/null 2>&1; then
    confirm "Репозиторий restic ещё не инициализирован. Выполнить restic init?" && restic init || warn "Без init cron-задание будет падать."
  fi

  ( crontab -l 2>/dev/null | grep -vF 'restic-backup.sh' | grep -vF 'CRON_TZ=' ; \
    echo "CRON_TZ=${CRON_TZ}" ; \
    echo "0 4 * * * ${RESTIC_SCRIPT} >> ${RESTIC_LOG} 2>&1" ) | crontab -

  confirm "Запустить первый restic-бэкап сейчас?" && { "$RESTIC_SCRIPT" || warn "Первый бэкап завершился с ошибкой."; }
  finish 10
  pause "Проверь: crontab -l | grep restic; restic snapshots. Enter — далее."
}

step_11() {
  guard 11 || return 0
  log "ШАГ 11: провайдеры моделей (интерактивный цикл)"
  local PROBE_MAX_TOKENS=1
  warn "Probe отправляет реальный запрос провайдеру и расходует токены."
  warn "Лимит: --probe-max-tokens=${PROBE_MAX_TOKENS} (best effort; reasoning-модель может вернуть format-ошибку)."
  warn "Проверяется только подключение к провайдеру; модели по отдельности не проверяются."
  warn "На время probe Gateway будет остановлен: probe требует эксклюзивного владения state."
  pause "Enter — начать."

  # timezone для агента
  if openclaw_cli config set agents.defaults.userTimezone "$CRON_TZ" >/dev/null 2>&1; then
    ok "agents.defaults.userTimezone=${CRON_TZ}."
  else
    warn "Не удалось записать userTimezone."
  fi

  local -a provider_ids=() model_refs=()
  local PROVIDER_ID BASEURL APIKEY MODEL_JSON MID MNAME PROVIDER_JSON added=0
  while true; do
    read -r -p "ID провайдера (yandexgpt / lowrouter / custom; 'готово' — выход): " PROVIDER_ID || true
    [[ "${PROVIDER_ID:-}" == "готово" ]] && break
    [[ -z "${PROVIDER_ID:-}" ]] && { warn "Пустой ID — пропускаю."; continue; }

    read -r -p "baseUrl (например https://api.lowrouter.ru/v1): " BASEURL || true
    read -r -s -p "apiKey для ${PROVIDER_ID}: " APIKEY || true; echo
    [[ -n "${BASEURL:-}" && -n "${APIKEY:-}" ]] || { warn "baseUrl/apiKey пусты — пропускаю."; continue; }

    MODEL_JSON="[]"
    # Провайдер из реестра: роли выбираются из recommended, после ввода
    # ключа доступен весь живой каталог; модели проверяются и получают compat.
    if command -v providers_exists >/dev/null 2>&1 && providers_exists "$PROVIDER_ID" \
       && command -v build_models_from_registry >/dev/null 2>&1; then
      if MODEL_JSON=$(build_models_from_registry "$PROVIDER_ID" "$APIKEY"); then
        while IFS= read -r MID; do
          [[ -n "$MID" ]] && model_refs+=("${PROVIDER_ID}/${MID}")
        done < <(jq -r '.[].id' <<<"$MODEL_JSON")
        ok "Модели из реестра: $(jq length <<<"$MODEL_JSON")"
        PROVIDER_JSON=$(jq -n --arg baseUrl "$BASEURL" --argjson models "$MODEL_JSON" \
          '{baseUrl: $baseUrl, api: "openai-completions", apiKey: "__KEY__", models: $models}')
        PROVIDER_JSON=$(jq --arg k "$APIKEY" '.apiKey = $k' <<<"$PROVIDER_JSON")
        if openclaw_cli config set "models.providers.${PROVIDER_ID}" "$PROVIDER_JSON" --strict-json --merge; then
          ok "Провайдер ${PROVIDER_ID} добавлен (реестр)."
          provider_ids+=("$PROVIDER_ID"); added=$((added + 1))
        else
          warn "Не удалось записать провайдера ${PROVIDER_ID}."
        fi
        echo
        pause "Enter — добавить ещё провайдера."
        continue
      fi
      warn "Выбор из реестра не завершён — перехожу к ручному вводу моделей."
    fi
    echo "  Модели провайдера ${PROVIDER_ID}:"
    while true; do
      read -r -p "  ID модели ('готово' — закончить): " MID || true
      [[ "${MID:-}" == "готово" ]] && break
      [[ -z "${MID:-}" ]] && { warn "  Пустой ID — пропускаю."; continue; }
      read -r -p "  Отображаемое имя: " MNAME || true
      [[ -z "${MNAME:-}" ]] && MNAME="$MID"
      MODEL_JSON=$(jq --arg id "$MID" --arg name "$MNAME" '. + [{"id": $id, "name": $name}]' <<<"$MODEL_JSON")
      model_refs+=("${PROVIDER_ID}/${MID}")
    done

    if [[ "$MODEL_JSON" == "[]" ]]; then
      warn "У провайдера ${PROVIDER_ID} нет моделей — пропускаю."
      continue
    fi

    PROVIDER_JSON=$(jq -n \
      --arg baseUrl "$BASEURL" --arg apiKey "$APIKEY" --argjson models "$MODEL_JSON" \
      '{baseUrl: $baseUrl, api: "openai-completions", apiKey: $apiKey, models: $models}')

    if openclaw_cli config set "models.providers.${PROVIDER_ID}" "$PROVIDER_JSON" --strict-json --merge; then
      ok "Провайдер ${PROVIDER_ID} добавлен."
      provider_ids+=("$PROVIDER_ID")
      added=$((added + 1))
    else
      warn "openclaw config set не сработал — пробую прямое слияние через jq."
      local json="${OPENCLAW_HOME}/openclaw.json" tmp
      tmp=$(mktemp)
      if [[ -f "$json" ]] && jq --arg id "$PROVIDER_ID" --argjson p "$PROVIDER_JSON" \
           '.models.providers[$id] = $p' "$json" > "$tmp"; then
        chown "$OPENCLAW_USER:$OPENCLAW_USER" "$tmp"; chmod 600 "$tmp"; mv "$tmp" "$json"
        ok "Провайдер ${PROVIDER_ID} добавлен напрямую в openclaw.json."
        provider_ids+=("$PROVIDER_ID")
        added=$((added + 1))
      else
        rm -f "$tmp"; warn "Не удалось добавить провайдера ${PROVIDER_ID}."; continue
      fi
    fi
    echo
    pause "Enter — добавить ещё провайдера."
  done

  if (( added == 0 )); then
    warn "Провайдеры не добавлены — шаг не отмечен."
    return 0
  fi

  echo "Доступные модели:"
  printf '  %s\n' "${model_refs[@]}"
  local default_model
  read -r -p "Модель по умолчанию (provider/model, Enter — не менять): " default_model || true
  if [[ -n "${default_model:-}" ]]; then
    openclaw_cli models set "$default_model" || warn "openclaw models set не сработал."
  fi

  # --- Модель для распознавания изображений (vision / image understanding) ---
  # Это НЕ генерация картинок. Для генерации используется capability image providers.
  local image_model image_fallback
  read -r -p "Vision-модель для картинок (provider/model, Enter — не менять): " image_model || true
  if [[ -n "${image_model:-}" ]]; then
    openclaw_cli config set agents.defaults.imageModel.primary "$image_model" \
      || warn "Не удалось записать agents.defaults.imageModel.primary."
    read -r -p "Vision fallback (provider/model, Enter — пропустить): " image_fallback || true
    if [[ -n "${image_fallback:-}" ]]; then
      openclaw_cli models image-fallbacks add "$image_fallback" \
        || warn "Не удалось добавить image fallback."
    fi
    ok "Vision-модель: ${image_model}${image_fallback:+ (fallback: ${image_fallback})}."
  fi

  # Официальный probe требует эксклюзивного владения state — останавливаем Gateway.
  openclaw_service_stop
  sleep 2
  local pid probe_failed=0
  for pid in "${provider_ids[@]}"; do
    log "Probe провайдера ${pid} (max-tokens=${PROBE_MAX_TOKENS})..."
    if openclaw_cli models status --probe --probe-provider "$pid" \
         --probe-max-tokens "$PROBE_MAX_TOKENS" >> /var/log/openclaw-probe.log 2>&1; then
      ok "Провайдер ${pid} отвечает."
    else
      warn "Probe ${pid} не прошёл — смотри /var/log/openclaw-probe.log."
      probe_failed=1
    fi
  done
  # Doctor запускаем при остановленном Gateway, иначе часть state-проверок
  # недоступна. Политика external запрещает Doctor ставить user-сервис.
  run_as_openclaw env OPENCLAW_SERVICE_REPAIR_POLICY=external \
    "$OPENCLAW_BIN" doctor --fix || warn "doctor --fix завершился с замечаниями."
  openclaw_service_start
  sleep 3
  if openclaw_service_is_active; then
    ok "Gateway перезапущен."
  else
    warn "Gateway не активен — проверь journalctl -u openclaw-gateway."
  fi
  (( probe_failed )) && warn "Часть probe-проверок не прошла, но конфигурация сохранена."
  finish 11
  pause "Enter — далее."
}

step_12() {
  guard 12 || return 0
  log "ШАГ 12: Groq Whisper для голосовых"
  warn "Groq используется ТОЛЬКО как audio media provider, не как chat-модель."
  warn "Официальный плагин: @openclaw/groq-provider; ключ пишется в ${GATEWAY_ENV}."
  local key="${GROQ_API_KEY:-}" cfg_ok=0
  if [[ -z "$key" ]]; then
    if (( AUTO_MODE )); then
      warn "GROQ_API_KEY не задан — шаг пропущен."
      return 0
    fi
    read -r -s -p "GROQ_API_KEY (Enter — пропустить): " key || true; echo
  fi
  [[ -n "${key:-}" ]] || { warn "Пусто — шаг не отмечен."; return 0; }

  if ! openclaw_cli plugins list 2>/dev/null | grep -qi 'groq'; then
    openclaw_cli plugins install @openclaw/groq-provider || warn "Не удалось установить @openclaw/groq-provider."
  fi

  set_env_var "$GATEWAY_ENV" "GROQ_API_KEY" "$key"
  if openclaw_cli config set tools.media.audio.enabled true >/dev/null 2>&1; then
    cfg_ok=1
  else
    warn "Не удалось включить tools.media.audio.enabled."
  fi

  # Важно: не склеиваем stdout неудачного config get с fallback [].
  # Иначе на вход config set попадает два JSON-документа подряд.
  local raw_models="" models_json="[]"
  raw_models=$(openclaw_cli config get tools.media.models --json 2>/dev/null || true)
  if [[ -n "$raw_models" ]] && jq -e 'type == "array"' >/dev/null 2>&1 <<<"$raw_models"; then
    models_json=$(jq -c '.' <<<"$raw_models")
  elif [[ -f "$OPENCLAW_HOME/openclaw.json" ]] && jq -e '.tools.media.models | type == "array"' "$OPENCLAW_HOME/openclaw.json" >/dev/null 2>&1; then
    models_json=$(jq -c '.tools.media.models' "$OPENCLAW_HOME/openclaw.json")
  fi

  models_json=$(jq -c '
    if any(.[]; .provider == "groq" and ((.capabilities // []) | index("audio")))
    then .
    else . + [{"provider":"groq","capabilities":["audio"]}]
    end
  ' <<<"$models_json" 2>/dev/null || echo '[]')

  if ! jq -e 'type == "array"' >/dev/null 2>&1 <<<"$models_json"; then
    warn "Не удалось собрать корректный JSON для tools.media.models — ставлю только Groq."
    models_json='[{"provider":"groq","capabilities":["audio"]}]'
  fi

  if openclaw_cli config set tools.media.models "$models_json" --strict-json; then
    ok "tools.media.models обновлён (Groq только для audio)."
  else
    cfg_ok=0
    warn "Не удалось записать tools.media.models."
  fi

  # Groq не должен попасть в chat-провайдеры. Если запись уже есть — убираем.
  local groq_chat_cfg=""
  groq_chat_cfg=$(openclaw_cli config get models.providers.groq --json 2>/dev/null || true)
  if [[ -n "$groq_chat_cfg" ]] && jq -e 'type == "object"' >/dev/null 2>&1 <<<"$groq_chat_cfg"; then
    warn "Найден models.providers.groq — удаляю, чтобы Groq не использовался как chat-модель."
    openclaw_cli config unset models.providers.groq >/dev/null 2>&1 || true
  fi

  local primary_model=""
  primary_model=$(openclaw_cli config get agents.defaults.model.primary --json 2>/dev/null || true)
  if [[ "$primary_model" == *groq* ]]; then
    warn "Внимание: agents.defaults.model.primary указывает на Groq. Смени модель вручную."
  fi

  systemctl daemon-reload
  openclaw_service_restart
  sleep 3

  if openclaw_service_is_active; then
    ok "Gateway перезапущен с Groq."
  else
    warn "Gateway не активен — проверь journalctl -u openclaw-gateway."
    cfg_ok=0
  fi

  # Проверяем именно media-конфиг. Поле configured в `capability audio providers`
  # отражает наличие models.providers/plugin env в ТЕКУЩЕМ процессе CLI, а не
  # наличие записи tools.media.models, поэтому опираться на него нельзя.
  local verify_models
  verify_models=$(openclaw_cli config get tools.media.models --json 2>/dev/null || true)
  if jq -e '
    any(.[]; .provider == "groq" and ((.capabilities // []) | index("audio")))
  ' >/dev/null 2>&1 <<<"$verify_models"; then
    ok "tools.media.models содержит Groq audio-entry."
  else
    warn "В tools.media.models нет Groq audio-entry."
    cfg_ok=0
  fi

  local providers_output groq_line
  providers_output=$(openclaw_cli capability audio providers 2>/dev/null || true)
  groq_line=$(grep -E '"id"[[:space:]]*:[[:space:]]*"groq"' <<<"$providers_output" | head -n1 || true)
  if [[ -n "$groq_line" ]]; then
    echo "  ${groq_line}"
    ok "Groq присутствует в реестре audio providers."
  else
    warn "Groq не найден в openclaw capability audio providers."
    cfg_ok=0
  fi

  if (( cfg_ok == 1 )); then
    finish 12
  else
    warn "Шаг 12 не отмечен как выполненный — исправь замечания и запусти его снова."
  fi
  pause "Enter — далее."
}

validate_mcp_config() {
  local json bad=0
  json=$(openclaw_cli config get mcp.servers --json 2>/dev/null || true)
  if [[ -z "$json" ]] || ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$json"; then
    warn "Не удалось прочитать mcp.servers."
    return 1
  fi

  local name url transport
  while IFS=$'\t' read -r name url transport; do
    [[ -n "$name" ]] || continue

    # URL обязателен для http-транспортов и должен быть настоящим URL.
    if [[ "$transport" == "streamable-http" || "$transport" == "sse" || "$transport" == "http" ]]; then
      if [[ ! "$url" =~ ^https?://[^[:space:]]+$ ]]; then
        warn "MCP ${name}: некорректный url: ${url:-<пусто>}"
        bad=1
        continue
      fi
      if [[ "$url" =~ [[:space:]] || "$url" == *';'* ]]; then
        warn "MCP ${name}: в url попал текст инструкции, а не URL."
        bad=1
        continue
      fi
      # OAuth-серверы без DCR/CIMD не пройдут штатный login.
      if jq -e --arg n "$name" '.mcp.servers[$n].auth == "oauth"' >/dev/null 2>&1 <<<"$json"; then
        ok "MCP ${name}: ${url} (oauth)"
      else
        ok "MCP ${name}: ${url}"
      fi
    else
      ok "MCP ${name}: ${transport:-stdio}"
    fi
  done < <(jq -r '. | to_entries[] | [.key, (.value.url // ""), (.value.transport // "")] | @tsv' <<<"$json")

  (( bad == 0 )) || warn "Исправь mcp.servers перед запуском Gateway."
  return $bad
}

mcp_manual_oauth_guide() {
  cat <<'GUIDE'
MCP OAuth без Dynamic Client Registration
=========================================

Некоторые MCP-серверы (например VkusVill) не публикуют registration_endpoint
и не поддерживают client_id_metadata_document_supported. Штатный
`openclaw mcp login <name>` в этом случае падает с `unexpected`.

Порядок для такого сервера:

1. Получить у провайдера pre-registered OAuth client:
   client_id, client_secret, redirect_uri, scopes.

2. Положить креды в /etc/openclaw-gateway.env (root:root 0600):
   <PREFIX>_CLIENT_ID=...
   <PREFIX>_CLIENT_SECRET=...
   <PREFIX>_REDIRECT_URI=...
   <PREFIX>_SCOPES=...

3. Прописать в MCP-сервере redirectUrl и scope:
   openclaw config set mcp.servers.<name>.oauth.redirectUrl '<redirect_uri>'
   openclaw config set mcp.servers.<name>.oauth.scope '<scopes>'

4. Освободить порт redirect_uri (часто 3000), если он занят:
   openclaw gateway stop --force          # user-режим
   systemctl stop openclaw-gateway        # system-режим
   docker stop ghostdesk                  # если GhostDesk слушает 3000
   ss -lntp | grep ':3000' || echo free

5. Пройти authorization_code + PKCE:
   - открыть authorization_endpoint с client_id, redirect_uri, scope,
     code_challenge (S256) и state;
   - получить code на redirect_uri;
   - завершить вход:
       openclaw mcp login <name> --code '<code>' --issuer '<issuer>'

6. Вернуть сервисы:
   docker start ghostdesk
   openclaw gateway start                 # user-режим
   systemctl start openclaw-gateway       # system-режим

7. Проверить:
   openclaw mcp status --verbose
   openclaw mcp probe <name>
   journalctl --user-unit openclaw-gateway --since '5 minutes ago' | grep -i <name>
   # в system-режиме: journalctl -u openclaw-gateway

Если токен не обновляется (refresh), повторить шаг 5.

Важно про client_id/client_secret
---------------------------------
Client ID/Secret идентифицируют ПРИЛОЖЕНИЕ, а не пользователя. Они не дают
доступ к данным сами по себе: после их получения всё равно нужен
authorization_code flow, чтобы пользователь выдал доступ.

Так как в схеме OpenClaw нет полей client_id/client_secret для MCP OAuth,
рабочий вариант — локальный OAuth-прокси:

  OpenClaw -> http://127.0.0.1:8910/mcp -> https://mcp.vkusvill.ru/mcp
                    |
                    +-- хранит access/refresh token
                    +-- обновляет токен по refresh_token
                    +-- добавляет Authorization: Bearer

Тогда в конфиге MCP-сервера:

  mcp.servers.<name>.url       = http://127.0.0.1:8910/mcp
  mcp.servers.<name>.transport = streamable-http
  mcp.servers.<name>.auth      = unset
  mcp.servers.<name>.oauth     = unset

Прокси слушает только loopback, наружу не публикуется.
GUIDE
}

step_13() {
  guard 13 || return 0
  log "ШАГ 13: MCP-серверы (gog, todoist, nova, yacli, Telethon)"
  ensure_packages python3 python3-venv
  warn "MCP-серверы хранятся в mcp.servers и управляются через openclaw mcp add/set."
  warn "Проверить: openclaw mcp status --verbose; openclaw mcp list --json"
  warn "  gog — Google OAuth; todoist — API token;"
  warn "  yacli — пароль приложения; Telethon — API_ID/API_HASH + вход на сервере."
  warn "  amoCRM намеренно НЕ добавляется как MCP: используется прямой API-ключ в workspace."
  warn "  VkusVill — OAuth без DCR: pre-registered client + PKCE или локальный прокси."
  warn "  Инструкция: bash ${SCRIPT_PATH} --mcp-oauth-guide"
  warn "Telegram-агент только читает переписку, отправка — от имени бота."
  if openclaw_cli mcp list 2>/dev/null | grep -q 'ghostdesk'; then
    ok "GhostDesk уже зарегистрирован в MCP (Шаг 8)."
  else
    warn "GhostDesk не зарегистрирован. MCP URL: https://127.0.0.1:${GHOSTDESK_MCP_PORT}/mcp"
    warn "Токен находится в ${GHOSTDESK_DATA_DIR}/ghostdesk.env."
  fi
  validate_mcp_config || warn "Есть замечания в mcp.servers."
  pause "Настрой остальные MCP вручную по документации. Enter — отметить шаг."
  finish 13
}

step_14() {
  guard 14 || return 0
  log "ШАГ 14: веб-поиск"

  local provider="${WEB_SEARCH_PROVIDER:-none}"
  local plugin pkg key_var key_value base_url

  if [[ -z "$provider" ]]; then
    provider="none"
  fi

  if (( ! AUTO_MODE )); then
    echo
    echo "Провайдеры веб-поиска:"
    echo "  1) Tavily          — TAVILY_API_KEY"
    echo "  2) Perplexity      — PERPLEXITY_API_KEY"
    echo "  3) Brave           — BRAVE_API_KEY"
    echo "  4) Exa             — EXA_API_KEY"
    echo "  5) Firecrawl       — FIRECRAWL_API_KEY"
    echo "  6) DuckDuckGo      — без ключа"
    echo "  7) SearXNG         — self-hosted URL"
    echo "  0) не настраивать"
    local choice=""
    read -r -p "Выбор [${WEB_SEARCH_PROVIDER:-0}]: " choice || true
    case "${choice:-}" in
      1) provider="tavily" ;;
      2) provider="perplexity" ;;
      3) provider="brave" ;;
      4) provider="exa" ;;
      5) provider="firecrawl" ;;
      6) provider="duckduckgo" ;;
      7) provider="searxng" ;;
      0) provider="none" ;;
      "") : ;;
      *) warn "Неизвестный выбор — используется ${provider}." ;;
    esac
    WEB_SEARCH_PROVIDER="$provider"
    save_answers_var WEB_SEARCH_PROVIDER "$WEB_SEARCH_PROVIDER"
  fi

  if [[ "$provider" == "none" ]]; then
    warn "Веб-поиск не выбран (WEB_SEARCH_PROVIDER=none) — шаг пропущен."
    return 0
  fi

  case "$provider" in
    tavily)
      plugin="tavily"
      pkg="npm:@openclaw/tavily-plugin"
      key_var="TAVILY_API_KEY"
      key_value="${TAVILY_API_KEY:-}"
      ;;
    perplexity)
      plugin="perplexity"
      pkg="npm:@openclaw/perplexity-plugin"
      key_var="PERPLEXITY_API_KEY"
      key_value="${PERPLEXITY_API_KEY:-}"
      ;;
    brave)
      plugin="brave"
      pkg="npm:@openclaw/brave-plugin"
      key_var="BRAVE_API_KEY"
      key_value="${BRAVE_API_KEY:-}"
      ;;
    exa)
      plugin="exa"
      pkg="npm:@openclaw/exa-plugin"
      key_var="EXA_API_KEY"
      key_value="${EXA_API_KEY:-}"
      ;;
    firecrawl)
      plugin="firecrawl"
      pkg="npm:@openclaw/firecrawl-plugin"
      key_var="FIRECRAWL_API_KEY"
      key_value="${FIRECRAWL_API_KEY:-}"
      ;;
    duckduckgo)
      plugin="duckduckgo"
      pkg="npm:@openclaw/duckduckgo-plugin"
      key_var=""
      key_value=""
      ;;
    searxng)
      plugin="searxng"
      pkg="npm:@openclaw/searxng-plugin"
      key_var=""
      key_value=""
      base_url="${SEARXNG_BASE_URL:-}"
      ;;
    *)
      die "Неизвестный WEB_SEARCH_PROVIDER=${provider}. Допустимо: tavily, perplexity, brave, exa, firecrawl, duckduckgo, searxng."
      ;;
  esac

  if [[ -n "$key_var" && -z "$key_value" ]]; then
    if (( AUTO_MODE )); then
      warn "${key_var} не задан — шаг 14 пропущен."
      return 0
    fi
    read -r -s -p "${key_var}: " key_value || true
    echo
  fi

  [[ -z "$key_var" || -n "$key_value" ]] || {
    warn "Пустой ${key_var} — шаг 14 не выполнен."
    return 0
  }

  if [[ "$provider" == "searxng" && -z "$base_url" ]]; then
    if (( AUTO_MODE )); then
      warn "SEARXNG_BASE_URL не задан — шаг 14 не выполнен."
      return 0
    fi
    read -r -p "SearXNG base URL (https://searx.example.com): " base_url || true
    SEARXNG_BASE_URL="$base_url"
    save_answers_var SEARXNG_BASE_URL "$SEARXNG_BASE_URL"
  fi

  [[ "$provider" != "searxng" || -n "$base_url" ]] || {
    warn "SEARXNG_BASE_URL не задан — шаг 14 не выполнен."
    return 0
  }

  if ! openclaw_cli plugins list 2>/dev/null | grep -qi "$plugin"; then
    log "Устанавливаю плагин веб-поиска: ${pkg}"
    openclaw_cli plugins install "$pkg" || {
      warn "Не удалось установить ${pkg}."
      return 0
    }
  fi

  [[ -z "$key_var" ]] || set_env_var "$GATEWAY_ENV" "$key_var" "$key_value"

  openclaw_cli config set "plugins.entries.${plugin}.enabled" true >/dev/null 2>&1 \
    || warn "Не удалось включить plugins.entries.${plugin}.enabled."
  openclaw_cli config set tools.web.search.enabled true >/dev/null 2>&1 \
    || warn "Не удалось включить tools.web.search.enabled."
  openclaw_cli config set tools.web.search.provider "$provider" >/dev/null 2>&1 \
    || warn "Не удалось записать tools.web.search.provider."

  if [[ "$provider" == "searxng" ]]; then
    openclaw_cli config set "plugins.entries.${plugin}.config.webSearch.baseUrl" "$base_url" \
      >/dev/null 2>&1 || warn "Не удалось записать SearXNG baseUrl."
  fi

  # Если plugins.allow не пуст, добавляем плагин в разрешённые.
  local allow_json
  allow_json=$(openclaw_cli config get plugins.allow --json 2>/dev/null || true)
  if [[ -n "$allow_json" ]] && jq -e 'type == "array" and length > 0' >/dev/null 2>&1 <<<"$allow_json"; then
    allow_json=$(jq -c --arg p "$plugin" 'if index($p) then . else . + [$p] end' <<<"$allow_json")
    openclaw_cli config set plugins.allow "$allow_json" --strict-json >/dev/null 2>&1 \
      || warn "Не удалось обновить plugins.allow."
  fi

  openclaw_service_restart >/dev/null 2>&1 || true
  sleep 5

  if openclaw_cli config validate >/dev/null 2>&1; then
    ok "Веб-поиск настроен: provider=${provider}, plugin=${plugin}."
  else
    warn "Конфиг после настройки веб-поиска содержит замечания."
  fi

  finish 14
  pause "Enter — далее."
}

step_15() {
  guard 15 || return 0
  log "ШАГ 15: runtime tools для workspace OpenClaw"

  if [[ "${OPENCLAW_INSTALL_RUNTIME_TOOLS:-yes}" != "yes" ]]; then
    warn "OPENCLAW_INSTALL_RUNTIME_TOOLS != yes — шаг пропущен."
    return 0
  fi

  ensure_packages python3 python3-pip python3-venv ffmpeg sqlite3

  local uv_bin=""
  local uv_python="${OPENCLAW_UV_PYTHON_VERSION:-3.15}"
  local uv_tools="${OPENCLAW_UV_TOOLS:-yt-dlp}"
  local py_tools="${OPENCLAW_PYTHON_TOOLS:-telethon python-socks[asyncio] pypdf}"
  local ws_mcp="${OPENCLAW_WORKSPACE_MCP_PACKAGE:-workspace-mcp}"

  if command -v uv >/dev/null 2>&1; then
    uv_bin="$(command -v uv)"
  elif [[ -x /usr/local/bin/uv ]]; then
    uv_bin="/usr/local/bin/uv"
  fi

  if [[ -z "$uv_bin" ]]; then
    log "Устанавливаю uv system-wide в /usr/local/bin..."
    curl -LsSf https://astral.sh/uv/install.sh \
      | env UV_INSTALL_DIR=/usr/local/bin UV_NO_MODIFY_PATH=1 sh \
      || warn "uv installer завершился с ошибкой."
    uv_bin="/usr/local/bin/uv"
  fi

  if [[ -x "$uv_bin" ]]; then
    ok "uv установлен: $uv_bin"
    if [[ -n "$uv_python" ]]; then
      run_as_openclaw bash -lc "\"$uv_bin\" python install '$uv_python'" \
        || warn "uv python install ${uv_python} не удался."
    fi
    # --upgrade идемпотентен: ставит отсутствующий tool и обновляет существующий.
    local tool
    for tool in $uv_tools; do
      run_as_openclaw bash -lc "\"$uv_bin\" tool install --upgrade '$tool'" \
        && ok "uv tool: $tool" || warn "uv tool install ${tool} не удался."
    done
    if [[ -n "$ws_mcp" ]]; then
      run_as_openclaw bash -lc "\"$uv_bin\" tool install --upgrade '$ws_mcp'" \
        && ok "uv tool: $ws_mcp" \
        || warn "Не удалось установить ${ws_mcp}; уточни точное имя пакета workspace-mcp."
    fi
  else
    warn "uv не установлен — python-инструменты через uv пропущены."
  fi

  # Библиотеки, которые импортируются workspace-скриптами напрямую.
  run_as_openclaw bash -lc \
    "python3 -m pip install --user --break-system-packages -U $py_tools" \
    || run_as_openclaw bash -lc \
      "python3 -m pip install --user -U $py_tools" \
    || warn "pip user install не удался. Проверь python3-pip/ensurepip."

  run_as_openclaw bash -lc '
    set +e
    echo "uv: $(command -v uv || echo missing)"
    echo "yt-dlp: $(command -v yt-dlp || echo missing)"
    echo "workspace-mcp: $(command -v workspace-mcp || echo missing)"
    python3 - <<"PY"
mods = ["telethon", "python_socks", "pypdf", "yt_dlp"]
for name in mods:
    try:
        __import__(name)
        print(name + ": ok")
    except Exception as e:
        print(name + ": missing (" + type(e).__name__ + ")")
PY
  ' || true

  finish 15
  pause "Enter — далее."
}


# =============================================================================
#  ПАМЯТЬ: EMBEDDINGS ДЛЯ MEMORY SEARCH
# =============================================================================

# OpenClaw хранит настройки памяти в одном из нескольких мест в зависимости
# от версии. Пишем только туда, где путь принимается схемой (--strict-json
# валидирует путь и значение, поэтому неверный путь не будет записан).
oc_memory_set() {
  local key="$1" value="$2" base
  # Порядок важен: в OpenClaw 2026.x память живёт в top-level memory.search,
  # но в некоторых сборках встречается agents.defaults.memory.search.
  for base in \
    "memory.search" \
    "agents.defaults.memory.search" \
    "agents.defaults.memorySearch"
  do
    if openclaw_cli config set "${base}.${key}" "$value" --strict-json >/dev/null 2>&1; then
      printf '%s\n' "$base"
      return 0
    fi
  done
  return 1
}

# Добавить embedding-модель в каталог провайдера (идемпотентно).
oc_register_embedding_model() {
  local provider="$1" model_id="$2" model_name="$3" ctx="${4:-8192}"
  local cur new
  cur=$(openclaw_cli config get "models.providers.${provider}.models" --json 2>/dev/null || true)
  if ! jq -e 'type == "array"' >/dev/null 2>&1 <<<"${cur:-}"; then
    cur='[]'
  fi
  new=$(jq -c --arg id "$model_id" --arg name "$model_name" --argjson ctx "$ctx" '
    if any(.[]; .id == $id) then .
    else . + [{id: $id, name: $name, contextWindow: $ctx}]
    end
  ' <<<"$cur")
  openclaw_cli config set "models.providers.${provider}.models" "$new" --strict-json >/dev/null 2>&1
}


# =============================================================================
#  OLLAMA — локальный резерв embeddings
# =============================================================================

# Ставим НЕ в Docker и НЕ под пользователем openclaw.
#  - systemd system service: стартует без логина, управляется cgroup-лимитами;
#  - отдельный системный пользователь ollama: не имеет доступа
#    к /home/openclaw/.openclaw и секретам Gateway;
#  - слушает только 127.0.0.1:11434.
install_ollama_native() {
  # $1 — имя модели, под которым её должен видеть OpenClaw.
  # По умолчанию это MEMORY_SEARCH_MODEL (например timeweb/bge-m3),
  # потому что fallback-провайдер получает ровно memory.search.model.
  local want_model="${1:-${MEMORY_SEARCH_MODEL:-bge-m3}}"

  if command -v ollama >/dev/null 2>&1 && systemctl cat ollama.service >/dev/null 2>&1; then
    ok "Ollama уже установлен: $(ollama --version 2>/dev/null | head -n1)"
  else
    log "Устанавливаю Ollama (native, systemd system service)."
    if curl -fsSL https://ollama.com/install.sh -o /tmp/ollama-install.sh; then
      sh /tmp/ollama-install.sh || { warn "Ollama installer завершился с ошибкой."; rm -f /tmp/ollama-install.sh; return 1; }
      rm -f /tmp/ollama-install.sh
    else
      warn "Не удалось скачать ollama install.sh."
      return 1
    fi
  fi

  # cgroup-лимиты: при нехватке RAM ядро убивает Ollama, а не Gateway.
  install -d -m 0755 /etc/systemd/system/ollama.service.d
  cat > /etc/systemd/system/ollama.service.d/limits.conf <<'EOF'
[Service]
MemoryHigh=2G
MemoryMax=2560M
CPUQuota=200%
Nice=10
OOMScoreAdjust=500
EOF
  chmod 0644 /etc/systemd/system/ollama.service.d/limits.conf

  # OLLAMA_KEEP_ALIVE: как долго держать модель в памяти после запроса.
  # OLLAMA_CONTEXT_LENGTH: bge-m3 держит 8192 токена; дефолт Ollama 4096
  # обрезает длинные чанки, из-за чего часть эмбеддингов считается по усечённому
  # тексту. 8192 = нативное окно модели.
  local keep_alive="${MEMORY_OLLAMA_KEEP_ALIVE:-5m}"
  local ctx_len="${MEMORY_OLLAMA_CONTEXT_LENGTH:-8192}"
  cat > /etc/systemd/system/ollama.service.d/keepalive.conf <<EOF
[Service]
Environment=OLLAMA_KEEP_ALIVE=${keep_alive}
Environment=OLLAMA_CONTEXT_LENGTH=${ctx_len}
EOF
  chmod 0644 /etc/systemd/system/ollama.service.d/keepalive.conf

  systemctl daemon-reload
  systemctl enable --now ollama >/dev/null 2>&1 || true
  systemctl restart ollama
  sleep 3

  if ! systemctl is-active --quiet ollama; then
    warn "Ollama не запустился — проверь journalctl -u ollama."
    return 1
  fi

  # Модель тянем через API: CLI от root писал бы в /root/.ollama,
  # а сервис читает /usr/share/ollama/.ollama/models.
  log "Загружаю bge-m3 в Ollama (может занять время)."
  curl -sS --max-time 1800 http://127.0.0.1:11434/api/pull \
    -H 'Content-Type: application/json' \
    -d '{"model":"bge-m3","stream":false}' >/dev/null \
    || { warn "Не удалось загрузить bge-m3."; return 1; }

  # Fallback-провайдер OpenClaw передаёт ровно memory.search.model.
  # Значит в Ollama должна существовать модель с ТЕМ ЖЕ именем, что у primary.
  # Для Timeweb это "timeweb/bge-m3": Ollama допускает namespace/model,
  # поэтому создаём копию bge-m3 под этим именем. Blobs общие, диск не растёт.
  local dims
  dims=$(ollama_embed_dims "$want_model")
  if [[ "$dims" == "1024" ]]; then
    ok "Ollama: модель ${want_model} уже доступна (1024 dims)."
  else
    log "Создаю в Ollama модель ${want_model} из bge-m3."
    curl -sS http://127.0.0.1:11434/api/copy \
      -H 'Content-Type: application/json' \
      -d "{\"source\":\"bge-m3\",\"destination\":\"${want_model}\"}" >/dev/null 2>&1 \
      || warn "Не удалось создать ${want_model}."

    dims=$(ollama_embed_dims "$want_model")
    [[ "$dims" == "1024" ]] \
      && ok "Ollama ${want_model}: 1024 dims." \
      || warn "Ollama ${want_model} вернул размерность: ${dims:-?}"
  fi

  ok "Ollama готов как резерв embeddings (127.0.0.1:11434)."
  return 0
}

# Размерность эмбеддинга через OpenAI-совместимый endpoint Ollama.
ollama_embed_dims() {
  local model="$1"
  curl -sS --max-time 60 http://127.0.0.1:11434/v1/embeddings \
    -H 'Content-Type: application/json' \
    -d "{\"model\":\"${model}\",\"input\":\"probe\"}" 2>/dev/null \
  | jq -r '.data[0].embedding | length' 2>/dev/null || true
}

# Регистрирует OpenAI-совместимый провайдер поверх Ollama /v1.
# Нужен потому, что встроенный провайдер "ollama" жёстко требует
# nomic-embed-text (768 dims) и игнорирует memory.search.model.
# Ollama /v1/embeddings может не поддерживать параметр "dimensions",
# который OpenClaw передаёт из memory.search.outputDimensionality.
# Проверяем фактическим запросом: 200 -> поддерживает, иначе нет.
ollama_accepts_dimensions() {
  local model="$1" dims="$2" code
  code=$(curl -sS --max-time 60 -o /dev/null -w '%{http_code}' \
    http://127.0.0.1:11434/v1/embeddings \
    -H 'Content-Type: application/json' \
    -d "{\"model\":\"${model}\",\"input\":\"probe\",\"dimensions\":${dims}}" 2>/dev/null || echo 000)
  [[ "$code" == "200" ]]
}

register_ollama_fallback_provider() {
  local model="$1"
  # timeoutSeconds: CPU-инференс bge-m3 на длинном чанке может идти
  # несколько секунд. Без явного таймаута OpenClaw обрывает запрос,
  # а Ollama пишет в лог 400 (client cancelled) — выглядит как ошибка валидации.
  local timeout_s="${MEMORY_OLLAMA_TIMEOUT_SECONDS:-180}"
  openclaw_cli config set models.providers.ollama-fallback \
    "{\"api\":\"openai-completions\",\"baseUrl\":\"http://127.0.0.1:11434/v1\",\"apiKey\":\"ollama-local\",\"timeoutSeconds\":${timeout_s},\"models\":[{\"id\":\"${model}\",\"name\":\"BGE-M3 (Ollama)\"}],\"request\":{\"allowPrivateNetwork\":true}}" \
    --strict-json --merge >/dev/null 2>&1 \
    && ok "models.providers.ollama-fallback: ${model} @ 127.0.0.1:11434/v1 (timeout ${timeout_s}s)." \
    || warn "Не удалось записать models.providers.ollama-fallback."
}

# Локальный GGUF-эмбеддер без внешнего сервиса (без Ollama).
# OpenClaw умеет считать эмбеддинги встроенным managed-рантаймом:
# provider=local + memory.search.local.modelPath.
# Каталог /var/lib/openclaw/embed-models читается пользователем openclaw,
# но недоступен остальным.
ensure_local_gguf() {
  # FP16 по умолчанию: векторы максимально близки к облачному bge-m3
  # (cosine ~0.9999), цена — ~1.1 GB RSS при загрузке в fallback.
  # Для экономии RAM: MEMORY_SEARCH_GGUF_FLAVOR=Q8_0 (~605 MB) или Q4_K_M (~417 MB).
  local flavor="${MEMORY_SEARCH_GGUF_FLAVOR:-FP16}"
  local path="${1:-${MEMORY_SEARCH_GGUF_PATH:-/var/lib/openclaw/embed-models/bge-m3-${flavor}.gguf}}"
  local url="${2:-${MEMORY_SEARCH_GGUF_URL:-https://huggingface.co/gpustack/bge-m3-GGUF/resolve/main/bge-m3-${flavor}.gguf}}"
  local dir
  dir=$(dirname "$path")

  if [[ -f "$path" && $(stat -c%s "$path" 2>/dev/null || echo 0) -gt 100000000 ]]; then
    ok "GGUF уже на месте: ${path} ($(du -h "$path" | cut -f1))."
  else
    log "Скачиваю GGUF: ${url}"
    install -d -m 0755 "$dir"
    if ! curl -fL --retry 3 --retry-delay 5 -C - --max-time 3600 \
         -o "$path" "$url"; then
      warn "Не удалось скачать GGUF."
      return 1
    fi
    ok "GGUF скачан: ${path} ($(du -h "$path" | cut -f1))."
  fi

  chown -R root:"$OPENCLAW_USER" "$dir" 2>/dev/null || true
  chmod 0755 "$dir"
  chmod 0644 "$path"
  printf '%s\n' "$path"
}

# Дешёвая проверка fallback: НЕ переиндексирует корпус.
# `memory status --deep` делает ровно один embedding-запрос (embeddingProbe),
# поэтому fallback проверяется за секунды, а не за часы CPU-инференса.
memory_fallback_selftest() {
  local agent="${1:-main}"
  local probe_url="${2:-https://api.timeweb.ai/v1-broken}"
  local orig_url orig_fb

  orig_url=$(openclaw_cli config get memory.search.remote.baseUrl 2>/dev/null \
    | tr -d '"' || true)
  orig_fb=$(openclaw_cli config get memory.search.fallback 2>/dev/null \
    | tr -d '"' || true)

  if [[ -z "$orig_url" || "$orig_url" == *"ok":* ]]; then
    warn "Не удалось прочитать memory.search.remote.baseUrl."
    return 1
  fi
  if [[ -z "$orig_fb" || "$orig_fb" == "none" ]]; then
    warn "memory.search.fallback не настроен — тестировать нечего."
    return 1
  fi

  log "Self-test fallback: ${orig_fb}, ломаю primary на ${probe_url}"
  # memory status --deep — offline-only: требует эксклюзивного владения state,
  # поэтому Gateway обязательно останавливаем (это же делает openclaw_stop_for_offline).
  openclaw_stop_for_offline

  openclaw_cli config set memory.search.remote.baseUrl "\"${probe_url}\"" --strict-json \
    >/dev/null 2>&1 || { warn "Не удалось подменить baseUrl."; openclaw_start_after_offline; return 1; }

  local out rc=0
  out=$(openclaw_cli memory status --agent "$agent" --deep --json 2>&1) || rc=$?

  # всегда возвращаем рабочий URL
  openclaw_cli config set memory.search.remote.baseUrl "\"${orig_url}\"" --strict-json \
    >/dev/null 2>&1 || warn "Не удалось вернуть baseUrl=${orig_url} — проверь вручную!"
  openclaw_start_after_offline || warn "Gateway не поднялся после self-test."

  local probe_ok switched
  # Форма вывода memory status --deep --json зависит от контекста:
  # с --agent и живым Gateway — объект, offline — массив. Обрабатываем оба.
  probe_ok=$(printf '%s' "$out" | jq -r '
    (if type == "array" then (.[0] // {}) else . end)
    | (.embeddingProbe.ok // .status.custom.embeddingProbe.ok // "unknown")
  ' 2>/dev/null || echo unknown)
  switched=$(printf '%s' "$out" | grep -ciE 'switched to fallback|fallback provider' || true)

  echo
  if [[ "$probe_ok" == "true" || "$switched" -gt 0 ]]; then
    ok "Fallback ${orig_fb} работает: probe=${probe_ok}, fallback-переключений=${switched}."
    return 0
  fi

  warn "Fallback не подтверждён: probe=${probe_ok}, rc=${rc}."
  printf '%s\n' "$out" | tail -15
  return 1
}

# Реранкер Timeweb: POST https://api.timeweb.ai/v1/rerank
# Плагин "rerank" в OpenClaw — это Decision model, т.е. провайдер с api=rerank,
# а не встроенный этап memory.search. Регистрируем его как модель-провайдера,
# чтобы агент мог вызывать реранк как решение/инструмент.
rerank_probe() {
  local model="${1:-${MEMORY_RERANK_MODEL:-timeweb/bge-reranker-v2-m3}}"
  local key="${2:-}"
  [[ -n "$key" ]] || key=$(openclaw_admin_secret TIMEWEB_AI_KEY)
  [[ -n "$key" ]] || { warn "TIMEWEB_AI_KEY не найден."; return 1; }

  local out
  out=$(curl -sS --max-time 60 https://api.timeweb.ai/v1/rerank \
    -H "Authorization: Bearer ${key}" \
    -H 'Content-Type: application/json' \
    -d "{\"model\":\"${model}\",\"query\":\"probe\",\"documents\":[\"a\",\"b\"]}" 2>/dev/null) || true

  printf '%s' "$out" | jq -e '.results | length > 0' >/dev/null 2>&1
}

# Плагин "rerank" регистрирует provider с id ровно "rerank"
# (RERANK_PROVIDER_ID) и отдельный decision-провайдер.
# Важно: поле "api" тут НЕ используется — в enum models.providers.*.api
# значения "rerank" нет (это chat-адаптеры). Реранк — decision-модель,
# которую плагин помечает через inference.decision.
register_rerank_provider() {
  local model="${1:-${MEMORY_RERANK_MODEL:-timeweb/bge-reranker-v2-m3}}"
  local base="${MEMORY_RERANK_BASE_URL:-https://api.timeweb.ai/v1}"
  local key_id="${MEMORY_RERANK_API_KEY_ID:-TIMEWEB_AI_KEY}"

  local payload
  payload=$(jq -cn \
    --arg base "$base" \
    --arg id "$model" \
    '{baseUrl: $base, models: [{id: $id, name: "BGE Reranker v2 m3 (Timeweb)"}]}')

  if ! openclaw_cli config set models.providers.rerank "$payload" \
       --strict-json --merge --dry-run >/dev/null 2>&1; then
    warn "Dry-run models.providers.rerank не прошёл. Проверь вручную:"
    warn "  openclaw config set models.providers.rerank '$payload' --strict-json --merge --dry-run"
    return 1
  fi

  openclaw_cli config set models.providers.rerank "$payload" \
    --strict-json --merge >/dev/null 2>&1 \
    || { warn "Не удалось записать models.providers.rerank."; return 1; }

  openclaw_cli config set models.providers.rerank.apiKey \
    --ref-provider store --ref-source store --ref-id "$key_id" >/dev/null 2>&1 \
    || warn "Не удалось привязать apiKey rerank к store:${key_id}."

  openclaw_cli config validate >/dev/null 2>&1 \
    || { warn "config validate не прошёл после регистрации реранкера."; return 1; }

  # Плагин rerank сам подбирает имя поля documents/input/texts
  # (documentsFieldByUrl в decision-provider.runtime.js), поэтому
  # OpenAI-совместимый /rerank от Timeweb подходит без адаптера.
  #
  # Важно: `models list` показывает chat-модели, а decision-провайдер
  # может в него не попадать. Поэтому проверяем рекурсивно по JSON
  # и не считаем отсутствие в списке ошибкой.
  # models list --all --json возвращает
  #   {count, models:[{key,name,...}], providerOutcomes:[{provider,status}]}
  # providerOutcomes — МАССИВ объектов, не словарь. Реранкер ищем по
  # ключу каталога "rerank/<model>".
  local listed="0"
  if openclaw_cli models list --all --json >/dev/null 2>&1; then
    listed=$(openclaw_cli models list --all --json 2>/dev/null \
      | jq -r '[.models // [] | .[] | select((.key // "") | startswith("rerank/"))] | length' \
        2>/dev/null || echo 0)
  fi

  if [[ "${listed:-0}" -gt 0 ]]; then
    ok "Реранкер в каталоге: rerank/${model} @ ${base}."
  else
    warn "Провайдер записан, но rerank/… в каталоге не виден."
    warn "Проверь плагин: openclaw plugins list | grep -i rerank"
    warn "Каталог обновляется только offline: systemctl --user stop openclaw-gateway,"
    warn "затем openclaw models refresh (требует эксклюзивного владения state)."
  fi
  return 0
}

step_16() {
  guard 16 || return 0
  log "ШАГ 16: embeddings для memory search"

  local provider="${MEMORY_SEARCH_PROVIDER:-none}"
  local model="${MEMORY_SEARCH_MODEL:-}"
  local embed_base="${MEMORY_SEARCH_BASE_URL:-}"
  local embed_key_id="${MEMORY_SEARCH_API_KEY_ID:-TIMEWEB_AI_KEY}"
  local embed_dims="${MEMORY_SEARCH_DIMENSIONS:-}"
  local fb="${MEMORY_SEARCH_FALLBACK:-auto}"

  if [[ "$provider" == "none" ]]; then
    warn "MEMORY_SEARCH_PROVIDER=none — semantic-поиск по памяти отключён."
    openclaw_cli config set memory.search.provider '"none"' --strict-json >/dev/null 2>&1 \
      && ok "memory.search.provider=none." \
      || warn "Не удалось записать memory.search.provider — проверь схему."
    finish 16
    pause "Enter — далее."
    return 0
  fi

  local cfg_backup
  cfg_backup=$(mktemp)
  cp -a "$OPENCLAW_HOME/openclaw.json" "$cfg_backup" 2>/dev/null || true

  # provider принимает только фиксированный enum:
  # openai, openai-compatible, gemini, voyage, mistral, bedrock, deepinfra,
  # github-copilot, lmstudio, ollama, local
  case "$provider" in
    timeweb)
      provider="openai-compatible"
      [[ -n "$model" ]] || model="timeweb/bge-m3"
      [[ -n "$embed_base" ]] || embed_base="https://api.timeweb.ai/v1"
      embed_key_id="TIMEWEB_AI_KEY"
      embed_dims="${embed_dims:-1024}"
      ;;
    ollama)
      [[ -n "$model" ]] || model="bge-m3"
      embed_base=""
      embed_key_id=""
      install_ollama_native "$model" || { warn "Ollama недоступен — шаг не выполнен."; rm -f "$cfg_backup"; return 1; }
      ;;
    local)
      local gguf
      gguf=$(ensure_local_gguf) || { warn "GGUF недоступен — шаг не выполнен."; rm -f "$cfg_backup"; return 1; }
      openclaw_cli config set memory.search.local.modelPath "\"${gguf}\"" --strict-json \
        || { warn "Не удалось записать memory.search.local.modelPath."; rm -f "$cfg_backup"; return 1; }
      embed_base=""
      embed_key_id=""
      model=""
      ;;
    openai|openai-compatible|lmstudio|gemini|voyage|mistral)
      [[ -n "$model" ]] || { warn "MEMORY_SEARCH_MODEL не задан."; rm -f "$cfg_backup"; return 0; }
      ;;
    *)
      warn "Неизвестный MEMORY_SEARCH_PROVIDER=${provider}."
      rm -f "$cfg_backup"
      return 0
      ;;
  esac

  openclaw_cli config set memory.search.enabled true --strict-json >/dev/null 2>&1 || true
  oc_config_mutate config set memory.search.provider "\"${provider}\"" --strict-json \
    || { warn "Схема не приняла memory.search.provider=${provider}."; rm -f "$cfg_backup"; return 1; }
  if [[ -n "$model" ]]; then
    openclaw_cli config set memory.search.model "\"${model}\"" --strict-json \
      || warn "Не удалось записать memory.search.model=${model}."
  fi

  if [[ -n "$embed_base" ]]; then
    openclaw_cli config set memory.search.remote.baseUrl "\"${embed_base}\"" --strict-json \
      || warn "Не удалось записать memory.search.remote.baseUrl."
  fi

  if [[ -n "$embed_key_id" ]]; then
    openclaw_cli config set memory.search.remote.apiKey \
      --ref-provider store --ref-source store --ref-id "$embed_key_id" \
      || warn "Не удалось привязать memory.search.remote.apiKey к store:${embed_key_id}."
  fi

  # outputDimensionality OpenClaw передаёт как "dimensions" и primary, и fallback.
  # Если Ollama его не принимает — не ставим вовсе: bge-m3 и так отдаёт 1024.
  local dims_ok="yes"
  if [[ -n "$embed_dims" && -n "$model" ]] \
     && curl -sS --max-time 3 http://127.0.0.1:11434/api/tags >/dev/null 2>&1; then
    if ! ollama_accepts_dimensions "$model" "$embed_dims"; then
      warn "Ollama не принимает dimensions=${embed_dims} — outputDimensionality не задаю."
      dims_ok="no"
    fi
  fi

  if [[ -n "$embed_dims" && "$dims_ok" == "yes" ]]; then
    openclaw_cli config set memory.search.outputDimensionality "$embed_dims" --strict-json \
      || warn "Не удалось записать memory.search.outputDimensionality."
  fi

  # Fallback.
  # Вариант A (ollama-fallback): OpenAI-совместимый провайдер поверх Ollama /v1.
  #   Встроенный провайдер "ollama" жёстко требует nomic-embed-text (768 dims)
  #   и игнорирует memory.search.model, поэтому используем свой провайдер.
  # Вариант B (local): managed GGUF внутри Gateway, без внешнего сервиса.
  #   Требует, чтобы память индекса и модель совпадали по размерности (1024).
  local fallback_ready="no"

  case "$fb" in
    ollama|ollama-fallback)
      if curl -sS --max-time 3 http://127.0.0.1:11434/api/tags >/dev/null 2>&1; then
        install_ollama_native "$model" && fallback_ready="yes"
        [[ "$fallback_ready" == "yes" ]] && register_ollama_fallback_provider "$model"
        fb="ollama-fallback"
      else
        warn "Ollama недоступен — fallback не включён."
        fb="none"
      fi
      ;;
    local)
      local gguf_fb
      if gguf_fb=$(ensure_local_gguf); then
        openclaw_cli config set memory.search.local.modelPath "\"${gguf_fb}\"" --strict-json \
          >/dev/null 2>&1 || warn "Не удалось записать memory.search.local.modelPath."
        fallback_ready="yes"
      else
        warn "GGUF недоступен — fallback не включён."
        fb="none"
      fi
      ;;
    auto)
      # Порядок: Ollama (проверенный путь) -> local GGUF -> none.
      if [[ "$provider" == "openai-compatible" && -n "$model" ]] \
         && curl -sS --max-time 3 http://127.0.0.1:11434/api/tags >/dev/null 2>&1; then
        install_ollama_native "$model" && fallback_ready="yes"
        [[ "$fallback_ready" == "yes" ]] && register_ollama_fallback_provider "$model"
        fb="ollama-fallback"
      elif [[ "$provider" == "openai-compatible" ]]; then
        local gguf_auto
        if gguf_auto=$(ensure_local_gguf); then
          openclaw_cli config set memory.search.local.modelPath "\"${gguf_auto}\"" --strict-json \
            >/dev/null 2>&1 || warn "Не удалось записать memory.search.local.modelPath."
          fallback_ready="yes"
          fb="local"
        else
          fb="none"
        fi
      else
        fb="none"
      fi
      ;;
    none|"")
      fb="none"
      ;;
    *)
      warn "Неизвестный MEMORY_SEARCH_FALLBACK=${fb} — ставлю none."
      fb="none"
      ;;
  esac

  openclaw_cli config set memory.search.fallback "\"${fb}\"" --strict-json >/dev/null 2>&1 \
    && ok "memory.search.fallback=${fb}." \
    || warn "Не удалось записать memory.search.fallback."

  if ! openclaw_cli config validate >/dev/null 2>&1; then
    warn "config validate не прошёл — откатываю openclaw.json."
    if [[ -s "$cfg_backup" ]]; then
      cp -a "$cfg_backup" "$OPENCLAW_HOME/openclaw.json"
      chown "$OPENCLAW_USER:$OPENCLAW_USER" "$OPENCLAW_HOME/openclaw.json"
      chmod 600 "$OPENCLAW_HOME/openclaw.json"
    fi
    rm -f "$cfg_backup"
    return 1
  fi
  rm -f "$cfg_backup"

  ok "memory.search: provider=${provider}, model=${model}${embed_base:+, baseUrl=${embed_base}}, fallback=${fb}."

  # Полная переиндексация дорога: на CPU через Ollama это часы.
  # По умолчанию индексируем только main; остальных — по желанию.
  local reindex_agents="${MEMORY_REINDEX_AGENTS:-main}"
  if confirm "Переиндексировать сейчас (${reindex_agents})? На CPU может занять часы."; then
    openclaw_stop_for_offline
    local a
    for a in $reindex_agents; do
      echo "  === ${a} ==="
      openclaw_cli memory index --force --agent "$a" 2>&1 | tail -3 \
        || warn "Переиндексация ${a} не удалась."
    done
    openclaw_start_after_offline || warn "Gateway не поднялся после переиндексации."
  else
    warn "Переиндексация пропущена (это нормально: инкрементальный индекс догонит сам)."
    warn "Вручную: openclaw memory index --force --agent <id>"
  fi

  # Дешёвая проверка fallback вместо многочасовой переиндексации.
  if [[ "$fb" != "none" ]] && confirm "Проверить fallback (${fb}) одним probe-запросом?"; then
    memory_fallback_selftest main || true
  fi

  finish 16
  pause "Enter — далее."
}

# =============================================================================
#  5b. APPLICATION STACK: HOST / EDGE / SERVICES / OPERATIONS
# =============================================================================

normalize_stack_profile() {
  case "${STACK_PROFILE:-}" in
    openclaw-wpp|with-wpp)
      STACK_PROFILE="with-wpp"
      ENABLE_WPP="yes"
      EDGE_MODE="wpp"
      ;;
    openclaw|without-wpp)
      STACK_PROFILE="without-wpp"
      ENABLE_WPP="no"
      EDGE_MODE="standalone"
      ;;
  esac
  if [[ "${ENABLE_WPP:-yes}" == "yes" ]]; then
    STACK_PROFILE="with-wpp"
    EDGE_MODE="wpp"
  else
    STACK_PROFILE="without-wpp"
    EDGE_MODE="standalone"
  fi
}

stack_init_dirs() {
  install -d -m 0755 "$STACK_DIR" "$SERVICES_DIR"
  install -d -m 0700 "$SECRETS_DIR"
  install -d -m 0700 "$STATUS_DIR" "$STATUS_LOG_DIR"
}

# WPP 3.x (wpp_extra_protocols.reserve_hysteria_port) требует, чтобы Caddyfile
# начинался с "{". Комментарии/маркеры перед глобальным блоком ломают установку
# с "Не найден общий блок настроек Caddy". Переносим их внутрь блока.
caddyfile_normalize_for_wpp() {
  local f="${1:-$CADDYFILE}"
  [[ -f "$f" ]] || return 0
  python3 - "$f" <<'PYNORM'
import sys
from pathlib import Path
p = Path(sys.argv[1])
lines = p.read_text(encoding="utf-8").splitlines(keepends=True)
i = 0
while i < len(lines) and (not lines[i].strip() or lines[i].lstrip().startswith("#")):
    i += 1
if i == 0 or i >= len(lines) or lines[i].strip() != "{":
    raise SystemExit(0)
moved = [l for l in lines[:i] if l.lstrip().startswith("#")]
if not moved:
    raise SystemExit(0)
body = "".join("    " + l.lstrip() for l in moved)
new = lines[i] + body + "".join(lines[i + 1:])
p.write_text(new, encoding="utf-8")
print("NORMALIZED")
PYNORM
}

install_standalone_caddy() {
  log "EDGE: установка/проверка standalone Caddy"
  if command -v caddy >/dev/null 2>&1 && systemctl cat caddy.service >/dev/null 2>&1; then
    ok "Caddy уже установлен: $(caddy version 2>/dev/null | head -n1)"
  else
    ensure_packages debian-keyring debian-archive-keyring apt-transport-https curl
    install -d -m 0755 /usr/share/keyrings
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' \
      | gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' \
      > /etc/apt/sources.list.d/caddy-stable.list
    APT_UPDATED=0
    apt_prepare
    apt-get -o DPkg::Lock::Timeout=120 install -y caddy
  fi

  if [[ ! -s "$CADDYFILE" ]] || ! grep -qE '/wpp-api/|# APPLICATION STACK EDGE BEGIN' "$CADDYFILE"; then
    # Маркеры — ВНУТРИ глобального блока: WPP 3.x требует, чтобы файл
    # начинался с "{" (wpp_extra_protocols.reserve_hysteria_port),
    # иначе установка падает с "Не найден общий блок настроек Caddy".
    cat > "$CADDYFILE" <<EOF
{
    # APPLICATION STACK EDGE BEGIN
    ${ACME_EMAIL:+email $ACME_EMAIL}
    auto_https disable_redirects
    servers {
        protocols h1 h2
    }
    # APPLICATION STACK EDGE END
}
EOF
  fi
  chown root:caddy "$CADDYFILE" 2>/dev/null || true
  chmod 0640 "$CADDYFILE"
  caddy validate --config "$CADDYFILE" --adapter caddyfile
  systemctl enable --now caddy.service
  systemctl reload caddy.service 2>/dev/null || systemctl restart caddy.service
  ok "Edge Caddy готов."
}

edge_reconcile() {
  log "EDGE: reconcile Caddy-блоков Application Stack"
  ensure_packages python3
  FORCE_STEPS=1 run_steps 6
}

service_manifest_write() {
  local name="$1" json="$2"
  stack_init_dirs
  printf '%s\n' "$json" | jq . > "${SERVICES_DIR}/${name}.json"
  chmod 600 "${SERVICES_DIR}/${name}.json"
}

service_manifest_show() {
  local name="$1"
  if [[ -f "${SERVICES_DIR}/${name}.json" ]]; then
    jq . "${SERVICES_DIR}/${name}.json"
  else
    echo "Манифест ${name} не найден."
    return 1
  fi
}

host_install() {
  run_steps 1
}

host_check() {
  local issues=0
  for svc in ssh ufw fail2ban unattended-upgrades cron; do
    systemctl is-active --quiet "$svc" 2>/dev/null && ok "host: ${svc} active" || { warn "host: ${svc} не active"; issues=$((issues+1)); }
  done
  ufw status 2>/dev/null | grep -q 'Status: active' && ok "UFW active" || { warn "UFW не active"; issues=$((issues+1)); }
  [[ -f /var/run/reboot-required ]] && warn "Требуется reboot: /var/run/reboot-required"
  return "$issues"
}

openclaw_install() {
  run_steps 3 4
  install_openclaw_agent_wrapper
  install_root_openclaw_shim
}

wpp_install() {
  install_standalone_caddy
  run_steps 2
  edge_reconcile || true
  service_manifest_write wpp "$(jq -n \
    --arg version "$WPP_VERSION" --arg domain "$WPP_DOMAIN" \
    --arg roles "$WPP_ROLES" --arg ingress "$WPP_INGRESS_IP" \
    --arg exit_ip "$WPP_EXIT_SOURCE_IP" --arg access "$WPP_PANEL_ACCESS" \
    '{service:"wpp",version:$version,domains:{mode:"single",panel:$domain,vpn:$domain},roles:($roles|split(" ")),network:{ingress_ips:($ingress|split(",")|map(select(length>0))),exit_source_ip:$exit_ip},panel_access:{mode:$access},update_policy:"notify"}')"
}

ghostdesk_install() {
  run_steps 7 8
  edge_reconcile || true
  service_manifest_write ghostdesk "$(jq -n \
    --arg domain "$DESK_DOMAIN" --arg image "$GHOSTDESK_IMAGE" \
    '{service:"ghostdesk",kind:"docker",domain:$domain,upstream:"https://127.0.0.1:6080",image:$image,panel_access:"basic_auth",update_policy:"notify"}')"
}

stack_install_profile() {
  versions_apply_policy
  host_install
  install_standalone_caddy
  openclaw_install
  run_steps 15 || warn "Runtime tools завершились с замечаниями."
  if [[ "${ENABLE_WPP:-yes}" == "yes" ]]; then
    wpp_install
  fi
  if [[ "${ENABLE_GHOSTDESK:-yes}" == "yes" ]]; then
    ghostdesk_install
  fi
  edge_reconcile || true
  # Раньше профиль выполнял только шаги 1-4, 15, 2 и 8: обновление OpenClaw,
  # Docker, restic, провайдеры моделей, MCP, веб-поиск и память не настраивались
  # вовсе. Доводим стек до конца.
  local n
  for n in 5 7 10 11 13 14 16; do
    run_steps "$n" || warn "Шаг ${n} завершился с замечаниями."
  done
  [[ -n "${GROQ_API_KEY:-}" ]] && run_steps 12
  versions_sync || true
  install_update_check_cron
  install_runtime_update_cron || true
  ok "Установка профиля ${STACK_PROFILE} завершена."
}

versions_apply_policy() {
  case "${VERSION_POLICY:-tested}" in
    tested)
      if [[ -f "$VERSIONS_LOCK" ]]; then
        # shellcheck disable=SC1090
        source "$VERSIONS_LOCK"
        [[ -z "${WPP_VERSION:-}" ]] || WPP_VERSION="${WPP_VERSION#v}"
        ok "Политика versions=tested: используем ${VERSIONS_LOCK}."
      else
        warn "versions.lock отсутствует — будет установлена последняя доступная версия, затем lock будет создан."
      fi
      ;;
    latest)
      local latest_wpp
      latest_wpp=$(curl -fsSL --max-time 15 "https://api.github.com/repos/POLESNIESOVETI12/web-panel-proxy/tags?per_page=20" 2>/dev/null \
        | jq -r '.[].name' 2>/dev/null | sed 's/^v//' | sort -V | tail -1 || true)
      [[ -z "$latest_wpp" ]] || WPP_VERSION="$latest_wpp"
      GHOSTDESK_IMAGE_TAG="latest"
      GHOSTDESK_IMAGE="ghcr.io/yv17labs/ghostdesk:latest"
      warn "Политика versions=latest: WPP=${WPP_VERSION}, GhostDesk=latest."
      ;;
    *) die "Неизвестная VERSION_POLICY=${VERSION_POLICY}. Допустимо: tested | latest." ;;
  esac
}

versions_sync() {
  stack_init_dirs
  local oc="" wpp="" gd="" caddy=""
  command -v "$OPENCLAW_BIN" >/dev/null 2>&1 && oc=$(openclaw_cli --version 2>/dev/null | head -n1 || true)
  [[ -f /etc/web-proxy-panel/version ]] && wpp=$(cat /etc/web-proxy-panel/version 2>/dev/null || true)
  command -v docker >/dev/null 2>&1 && gd=$(docker image inspect "$GHOSTDESK_IMAGE" --format '{{.Id}}' 2>/dev/null || true)
  command -v caddy >/dev/null 2>&1 && caddy=$(caddy version 2>/dev/null | awk '{print $1}' || true)

  umask 077
  {
    echo "STACK_SCHEMA=1"
    echo "OPENCLAW_VERSION=$(printf '%q' "$oc")"
    echo "WPP_VERSION=$(printf '%q' "$wpp")"
    echo "GHOSTDESK_IMAGE=$(printf '%q' "$GHOSTDESK_IMAGE")"
    echo "GHOSTDESK_IMAGE_ID=$(printf '%q' "$gd")"
    echo "CADDY_VERSION=$(printf '%q' "$caddy")"
    echo "SYNCED_AT=$(printf '%q' "$(date +%Y-%m-%dT%H:%M:%S%z)")"
  } > "$INSTALLED_ENV"
  cp "$INSTALLED_ENV" "$VERSIONS_LOCK"
  chmod 600 "$INSTALLED_ENV" "$VERSIONS_LOCK"
  ok "Версии синхронизированы: ${INSTALLED_ENV}"
}

versions_show() {
  echo
  echo "Application Stack versions"
  echo "-------------------------"
  if [[ -f "$INSTALLED_ENV" ]]; then
    # shellcheck disable=SC1090
    source "$INSTALLED_ENV"
    printf 'OpenClaw:   %s\n' "${OPENCLAW_VERSION:-?}"
    printf 'WPP:        %s\n' "${WPP_VERSION:-?}"
    printf 'Caddy:      %s\n' "${CADDY_VERSION:-?}"
    printf 'GhostDesk:  %s\n' "${GHOSTDESK_IMAGE_ID:-${GHOSTDESK_IMAGE:-?}}"
    printf 'Synced:     %s\n' "${SYNCED_AT:-?}"
  else
    echo "Файл версий ещё не создан."
  fi
}

telegram_stack_notify() {
  local msg="$1" token="" chat=""
  if [[ -f "$UPDATE_ENV" ]]; then
    # shellcheck disable=SC1090
    source "$UPDATE_ENV"
    token="${TELEGRAM_BOT_TOKEN:-}"
    chat="${TELEGRAM_CHAT_ID:-}"
  fi
  [[ -n "$token" && -n "$chat" ]] || return 0
  curl -fsS -X POST "https://api.telegram.org/bot${token}/sendMessage" \
    --data-urlencode "chat_id=${chat}" --data-urlencode "text=${msg}" >/dev/null 2>&1 || true
}

update_check() {
  stack_init_dirs
  local wpp_latest="" oc_latest="" gd_digest="" checked
  checked=$(date +%Y-%m-%dT%H:%M:%S%z)

  wpp_latest=$(curl -fsSL --max-time 15 "https://api.github.com/repos/POLESNIESOVETI12/web-panel-proxy/tags?per_page=20" 2>/dev/null \
    | jq -r '.[].name' 2>/dev/null | sed 's/^v//' | sort -V | tail -1 || true)
  oc_latest=$(curl -fsSL --max-time 15 "https://registry.npmjs.org/openclaw/latest" 2>/dev/null \
    | jq -r '.version // empty' 2>/dev/null || true)
  if command -v docker >/dev/null 2>&1; then
    gd_digest=$(docker buildx imagetools inspect "$GHOSTDESK_IMAGE" --format '{{json .Manifest}}' 2>/dev/null \
      | jq -r '.digest // empty' 2>/dev/null || true)
  fi

  local current_oc="" current_wpp=""
  if [[ -f "$INSTALLED_ENV" ]]; then
    # shellcheck disable=SC1090
    source "$INSTALLED_ENV"
    current_oc="${OPENCLAW_VERSION:-}"
    current_wpp="${WPP_VERSION:-}"
  fi
  current_oc=$(sed -E 's/.*([0-9]{4}\.[0-9]+\.[0-9]+).*/\1/' <<<"$current_oc" 2>/dev/null || true)
  current_wpp="${current_wpp#v}"

  jq -n --arg checked "$checked" --arg wpp "$wpp_latest" --arg oc "$oc_latest" --arg gd "$gd_digest" \
    --arg current_wpp "$current_wpp" --arg current_oc "$current_oc" \
    '{checked_at:$checked, current:{openclaw:$current_oc,wpp:$current_wpp}, available:{openclaw:$oc, wpp:$wpp, ghostdesk_digest:$gd}}' > "$UPDATES_JSON"
  chmod 600 "$UPDATES_JSON"

  local msg="Application Stack: проверка обновлений"
  msg+=$'\n'"OpenClaw: ${current_oc:-?} → ${oc_latest:-?}"
  msg+=$'\n'"WPP: ${current_wpp:-?} → ${wpp_latest:-?}"
  msg+=$'\n'"GhostDesk digest: ${gd_digest:-?}"
  msg+=$'\n'$'\n'"Ничего не обновлялось автоматически. Проверь: appstack update-plan"
  telegram_stack_notify "$msg"
  ok "Проверка обновлений завершена: ${UPDATES_JSON}"
}

update_plan() {
  if [[ -f "$UPDATES_JSON" ]]; then
    jq . "$UPDATES_JSON"
  else
    warn "Нет ${UPDATES_JSON}. Сначала: update-check"
  fi
}

install_update_check_cron() {
  ( crontab -l 2>/dev/null | grep -vF 'application-stack.sh --update-check' | grep -vF 'CRON_TZ=' ; \
    echo "CRON_TZ=${CRON_TZ}" ; \
    echo "${UPDATE_CHECK_CRON} bash ${SCRIPT_PATH} --update-check >> ${STATUS_LOG_DIR}/update-check.log 2>&1" ) | crontab -
  ok "Weekly update-check установлен: ${UPDATE_CHECK_CRON}."
}

install_runtime_update_cron() {
  if [[ "${RUNTIME_UPDATE_ENABLED:-no}" != "yes" ]]; then
    ( crontab -l 2>/dev/null | grep -vF 'application-stack.sh --runtime-update' ) | crontab - 2>/dev/null || true
    ok "Автообновление runtime tools отключено (RUNTIME_UPDATE_ENABLED=no)."
    return 0
  fi
  ( crontab -l 2>/dev/null | grep -vF 'application-stack.sh --runtime-update' ; \
    echo "${RUNTIME_UPDATE_CRON} bash ${SCRIPT_PATH} --runtime-update >> ${STATUS_LOG_DIR}/runtime-update.log 2>&1" ) | crontab -
  ok "Cron обновления runtime tools установлен: ${RUNTIME_UPDATE_CRON}."
}

# =============================================================================
#  RUNTIME UPDATE (часть ПО обновляется от пользователя openclaw)
# =============================================================================

# Остановить Gateway и дождаться освобождения state.
# Нужно для offline-операций: plugins update, models auth, doctor --fix.
openclaw_stop_for_offline() {
  openclaw_service_stop
  local i
  for i in $(seq 1 30); do
    if ! openclaw_service_is_active; then
      break
    fi
    sleep 1
  done
  # Дать воркерам и spawn-broker завершиться.
  sleep 3
  local alive
  alive=$(ps -eo args= 2>/dev/null | grep '/opt/openclaw/.*openclaw.*gateway' | grep -vc grep || true)
  if [[ "${alive:-0}" -gt 0 ]]; then
    warn "Остались процессы OpenClaw (${alive}) — жду ещё 10 секунд."
    sleep 10
  fi
}

openclaw_start_after_offline() {
  openclaw_service_start
  local i
  for i in $(seq 1 45); do
    if openclaw_cli health --json --timeout 2000 2>/dev/null | jq -e '.ok == true' >/dev/null 2>&1; then
      ok "Gateway снова healthy."
      return 0
    fi
    sleep 2
  done
  warn "Gateway не прошёл health-check за 90 секунд — проверь журнал службы (system или --user)."
  return 1
}

# Обновление runtime-инструментов.
# ВАЖНО: uv tools, pip --user и workspace-скрипты живут в домашнем каталоге
# openclaw, поэтому обновляются строго от пользователя openclaw.
# uv-бинарник системный (/usr/local/bin), но tool-окружения — пользовательские.
openclaw_runtime_update() {
  stack_init_dirs
  log "Обновление runtime-инструментов OpenClaw"

  local uv_bin="" uv_tools="${OPENCLAW_UV_TOOLS:-yt-dlp}"
  local py_tools="${OPENCLAW_PYTHON_TOOLS:-telethon python-socks[asyncio] pypdf}"
  local ws_mcp="${OPENCLAW_WORKSPACE_MCP_PACKAGE:-workspace-mcp}"
  local failures=0

  if command -v uv >/dev/null 2>&1; then
    uv_bin="$(command -v uv)"
  elif [[ -x /usr/local/bin/uv ]]; then
    uv_bin="/usr/local/bin/uv"
  fi

  # --- 1. uv self update (системный бинарник, от root) ---
  if [[ -n "$uv_bin" ]]; then
    if "$uv_bin" self update >/dev/null 2>&1; then
      ok "uv обновлён: $("$uv_bin" --version 2>/dev/null | head -n1)"
    else
      warn "uv self update не удался (возможно, установлен не через self-installer)."
    fi
  else
    warn "uv не найден — обновление uv tools пропущено."
  fi

  # --- 2. uv tools от пользователя openclaw ---
  if [[ -n "$uv_bin" ]]; then
    local tool
    for tool in $uv_tools "$ws_mcp"; do
      [[ -n "$tool" ]] || continue
      if run_as_openclaw bash -lc "\"$uv_bin\" tool upgrade '$tool'" >/dev/null 2>&1; then
        ok "uv tool обновлён: ${tool}"
      else
        warn "uv tool upgrade ${tool} не удался (возможно, не установлен)."
        failures=$((failures + 1))
      fi
    done
  fi

  # --- 3. pip --user от пользователя openclaw ---
  # PEP 668: на Ubuntu/Debian системный pip требует --break-system-packages
  # для --user-установок. Пробуем сначала безопасный вариант.
  if run_as_openclaw bash -lc \
       "python3 -m pip install --user --break-system-packages -U $py_tools" >/dev/null 2>&1 \
     || run_as_openclaw bash -lc \
       "python3 -m pip install --user -U $py_tools" >/dev/null 2>&1; then
    ok "pip user-пакеты обновлены: ${py_tools}"
  else
    warn "pip user-обновление не удалось — проверь python3-pip/ensurepip."
    failures=$((failures + 1))
  fi

  # --- 4. Плагины OpenClaw (offline-only) ---
  log "Обновление плагинов OpenClaw (требует остановки Gateway)."
  openclaw_stop_for_offline
  if openclaw_cli plugins update --all >>/var/log/openclaw-plugins-update.log 2>&1; then
    ok "Плагины OpenClaw обновлены. Лог: /var/log/openclaw-plugins-update.log"
  else
    warn "plugins update --all завершился с ошибкой. Лог: /var/log/openclaw-plugins-update.log"
    failures=$((failures + 1))
  fi
  openclaw_start_after_offline || failures=$((failures + 1))

  # --- 5. Итоговая проверка ---
  log "Проверка после обновления:"
  run_as_openclaw bash -lc '
    set +e
    echo "  uv:            $(command -v uv || echo missing)"
    echo "  yt-dlp:        $(command -v yt-dlp || echo missing)"
    echo "  workspace-mcp: $(command -v workspace-mcp || echo missing)"
    python3 - <<"PY"
mods = ["telethon", "python_socks", "pypdf", "yt_dlp"]
for name in mods:
    try:
        __import__(name)
        print("  " + name + ": ok")
    except Exception as e:
        print("  " + name + ": missing (" + type(e).__name__ + ")")
PY
  ' || true

  if (( failures > 0 )); then
    warn "Обновление завершено с замечаниями (${failures})."
    return 1
  fi
  ok "Все runtime-инструменты обновлены."
  return 0
}

# =============================================================================
#  6. КРАСИВОЕ МЕНЮ
# =============================================================================

run_steps() {
  local n rc
  local -a names=(
    "" "База ОС" "Web Panel Proxy" "OpenClaw" "systemd unit" "Обновление OpenClaw"
    "Caddy reverse proxy" "Docker" "GhostDesk" "clawstash" "restic"
    "Провайдеры моделей" "Groq Whisper" "MCP-серверы" "Веб-поиск" "Runtime tools" "Память (embeddings)"
  )
  for n in "$@"; do
    [[ "$n" =~ ^[0-9]+$ ]] || continue
    if is_done "$n" && (( ! FORCE_STEPS )); then
      status_step_skip "$n"
      if (( AUTO_MODE )); then
        warn "Шаг ${n} уже выполнен — пропускаю."
      else
        "step_${n}"
      fi
      continue
    fi
    if ! ensure_answers_for_step "$n"; then
      status_step_finish "$n" failed "не хватает ответов"
      warn "Шаг ${n} не запущен: не хватает обязательных ответов."
      return 1
    fi
    status_step_start "$n" "${names[$n]}"
    set +e
    "step_${n}"
    rc=$?
    set -e
    if (( rc == 0 )); then
      status_step_finish "$n" ok ""
    else
      status_step_finish "$n" failed "код ${rc}; смотри лог"
      # Снимаем отметку: иначе следующий запуск решит, что шаг выполнен.
      state_forget "$n"
      warn "Шаг ${n} завершился с кодом ${rc}."
      return "$rc"
    fi
  done
}

migration_get_passphrase() {
  local mode="${1:-import}" p1 p2
  if [[ -n "${MIGRATION_PASSPHRASE:-}" ]]; then
    export MIGRATION_PASSPHRASE
    return 0
  fi
  [[ -t 0 ]] || die "MIGRATION_PASSPHRASE не задан, а терминал недоступен."
  read -r -s -p "Пароль migration-архива: " p1 || true
  echo
  [[ -n "$p1" ]] || die "Пустой пароль недопустим."
  if [[ "$mode" == "export" ]]; then
    read -r -s -p "Повтори пароль: " p2 || true
    echo
    [[ "$p1" == "$p2" ]] || die "Пароли не совпадают."
  fi
  MIGRATION_PASSPHRASE="$p1"
  export MIGRATION_PASSPHRASE
}

migration_export() {
  ensure_base_packages
  command -v openssl >/dev/null 2>&1 || die "Для migration-export нужен openssl."
  [[ -x "$OPENCLAW_BIN" ]] || die "OpenClaw не установлен: ${OPENCLAW_BIN}"

  migration_get_passphrase export
  local stamp workdir backup_dir archive bundle manifest src_ver
  stamp=$(date +%Y%m%d-%H%M%S)
  install -d -m 0700 "$MIGRATION_OUTPUT_DIR" "${STACK_DIR}/migrations"
  workdir=$(mktemp -d "${STACK_DIR}/migrations/export.XXXXXX")
  chmod 0711 "$workdir"
  backup_dir="${workdir}/openclaw-backup"
  install -d -o "$OPENCLAW_USER" -g "$OPENCLAW_USER" -m 0700 "$backup_dir"

  log "Создаю verified backup OpenClaw..."
  if ! openclaw_cli backup create --verify --output "$backup_dir" >>"${STATUS_LOG_DIR}/migration-export.log" 2>&1; then
    rm -rf "$workdir"
    die "openclaw backup create завершился ошибкой. Лог: ${STATUS_LOG_DIR}/migration-export.log"
  fi
  archive=$(find "$backup_dir" -maxdepth 1 -type f \( -name '*.tar.gz' -o -name '*.tgz' \) -printf '%p\n' 2>/dev/null | sort | tail -n1 || true)
  [[ -n "$archive" && -f "$archive" ]] || { rm -rf "$workdir"; die "Не найден backup-архив OpenClaw."; }

  [[ -f "$GATEWAY_ENV" ]] && cp -a "$GATEWAY_ENV" "${workdir}/openclaw-gateway.env"
  [[ -f "$UPDATE_ENV" ]] && cp -a "$UPDATE_ENV" "${workdir}/openclaw-update.env"
  [[ -f "$VERSIONS_LOCK" ]] && cp -a "$VERSIONS_LOCK" "${workdir}/versions.lock"
  [[ -f "$INSTALLED_ENV" ]] && cp -a "$INSTALLED_ENV" "${workdir}/installed.env"

  src_ver=$(openclaw_cli --version 2>/dev/null | head -n1 || true)
  manifest="${workdir}/migration-manifest.json"
  jq -n \
    --arg schema "1" \
    --arg created_at "$(date -Is)" \
    --arg source_host "$(hostname -f 2>/dev/null || hostname)" \
    --arg openclaw_version "$src_ver" \
    --arg backup_file "$(basename "$archive")" \
    --arg openclaw_domain "${OPENCLAW_DOMAIN:-}" \
    --arg wpp_domain "${WPP_DOMAIN:-}" \
    --arg desk_domain "${DESK_DOMAIN:-}" \
    --arg gateway_port "${OPENCLAW_PORT:-18789}" \
    --arg appstack_version "1" \
    '{
      schema: ($schema|tonumber),
      created_at: $created_at,
      source_host: $source_host,
      openclaw_version: $openclaw_version,
      backup_file: $backup_file,
      domains: {openclaw:$openclaw_domain, wpp:$wpp_domain, ghostdesk:$desk_domain},
      gateway_port: ($gateway_port|tonumber)
    }' > "$manifest"
  chmod 600 "$manifest"
  ( cd "$workdir" && sha256sum "$(basename "$archive")" > backup.sha256 )

  bundle="${MIGRATION_OUTPUT_DIR}/openclaw-migration-$(hostname -s 2>/dev/null || hostname)-${stamp}.tar.gz.enc"
  log "Шифрую migration-bundle..."
  if ! tar -C "$workdir" -czf - . | \
       openssl enc -aes-256-cbc -pbkdf2 -salt -pass env:MIGRATION_PASSPHRASE -out "$bundle"; then
    rm -rf "$workdir"
    die "Не удалось зашифровать migration-bundle."
  fi
  chmod 600 "$bundle"
  ( cd "$(dirname "$bundle")" && sha256sum "$(basename "$bundle")" > "$(basename "$bundle").sha256" )
  rm -rf "$workdir"

  ok "Migration-bundle создан: ${bundle}"
  ok "SHA-256: $(cut -d' ' -f1 "${bundle}.sha256")"
  echo
  echo "Передача на новый сервер:"
  echo "  scp ${bundle} root@NEW_SERVER:/root/"
  echo "  scp ${bundle}.sha256 root@NEW_SERVER:/root/"
  echo
  echo "Импорт на новом сервере:"
  echo "  bash ${SCRIPT_PATH} --migrate-import /root/$(basename "$bundle")"
}

migration_import() {
  local bundle="${MIGRATION_BUNDLE:-}"
  [[ -n "$bundle" && -f "$bundle" ]] || die "Migration-bundle не найден: ${bundle:-<не задан>}"
  ensure_base_packages
  command -v openssl >/dev/null 2>&1 || die "Для migration-import нужен openssl."
  if [[ -f "${bundle}.sha256" ]]; then
    ( cd "$(dirname "$bundle")" && sha256sum -c "$(basename "$bundle").sha256" ) \
      || die "SHA-256 migration-bundle не совпадает."
  fi
  migration_get_passphrase import

  local stamp workdir backup env_src manifest src_ver stage restored_home
  local old_home old_env new_token env_tmp
  stamp=$(date +%Y%m%d-%H%M%S)
  install -d -m 0700 "${STACK_DIR}/migrations"
  workdir=$(mktemp -d "${STACK_DIR}/migrations/import.XXXXXX")
  chmod 0711 "$workdir"

  log "Расшифровываю migration-bundle..."
  if ! openssl enc -d -aes-256-cbc -pbkdf2 -pass env:MIGRATION_PASSPHRASE -in "$bundle" | \
       tar -C "$workdir" -xzf -; then
    rm -rf "$workdir"
    die "Не удалось расшифровать migration-bundle."
  fi

  manifest="${workdir}/migration-manifest.json"
  [[ -f "$manifest" ]] || { rm -rf "$workdir"; die "В bundle нет migration-manifest.json."; }
  env_src="${workdir}/openclaw-gateway.env"
  [[ -f "$env_src" ]] || { rm -rf "$workdir"; die "В bundle нет openclaw-gateway.env."; }
  backup=$(find "$workdir" -type f \( -name '*.tar.gz' -o -name '*.tgz' \) ! -name '*.sha256' -printf '%p\n' 2>/dev/null | head -n1 || true)
  [[ -n "$backup" && -f "$backup" ]] || { rm -rf "$workdir"; die "В bundle нет OpenClaw backup-архива."; }
  src_ver=$(jq -r '.openclaw_version // "unknown"' "$manifest")

  if [[ ! -x "$OPENCLAW_BIN" ]]; then
    warn "OpenClaw не установлен — выполняю базовую установку."
    host_install
    openclaw_install
  fi
  if [[ ! -f /etc/systemd/system/openclaw-gateway.service ]]; then
    run_steps 4
  fi

  openclaw_service_stop 2>/dev/null || true
  sleep 2
  stage="${RESTORE_STAGE_ROOT}/migration-${stamp}"
  install -d -m 0755 "$RESTORE_STAGE_ROOT"
  install -d -o "$OPENCLAW_USER" -g "$OPENCLAW_USER" -m 0700 "$stage"

  log "Проверяю и распаковываю OpenClaw backup..."
  local archive_copy="${workdir}/openclaw-backup.tar.gz"
  cp -a "$backup" "$archive_copy"
  chown "$OPENCLAW_USER:$OPENCLAW_USER" "$archive_copy"
  chmod 600 "$archive_copy"
  if ! openclaw_cli backup restore "$archive_copy" --target "$stage"; then
    rm -rf "$workdir" "$stage"
    openclaw_service_start 2>/dev/null || true
    die "openclaw backup restore завершился ошибкой."
  fi
  restored_home=$(find "$stage" -type f -name openclaw.json -printf '%d %h\n' 2>/dev/null | sort -n | head -n1 | cut -d' ' -f2- || true)
  [[ -n "$restored_home" && -f "${restored_home}/openclaw.json" ]] || {
    rm -rf "$workdir" "$stage"
    openclaw_service_start 2>/dev/null || true
    die "В восстановленном состоянии не найден openclaw.json."
  }

  old_home="${OPENCLAW_HOME}.before-migration-${stamp}"
  old_env="${GATEWAY_ENV}.before-migration-${stamp}"
  [[ ! -e "$OPENCLAW_HOME" ]] || mv "$OPENCLAW_HOME" "$old_home"
  [[ ! -f "$GATEWAY_ENV" ]] || cp -a "$GATEWAY_ENV" "$old_env"

  if ! cp -a "$restored_home" "$OPENCLAW_HOME"; then
    [[ ! -d "$old_home" ]] || mv "$old_home" "$OPENCLAW_HOME"
    rm -rf "$workdir" "$stage"
    openclaw_service_start 2>/dev/null || true
    die "Не удалось скопировать восстановленный state."
  fi
  chown -R "$OPENCLAW_USER:$OPENCLAW_USER" "$OPENCLAW_HOME"

  # Переносим env, но не тащим NODE_EXTRA_CA_CERTS от чужого GhostDesk.
  env_tmp=$(mktemp)
  grep -v '^NODE_EXTRA_CA_CERTS=' "$env_src" > "$env_tmp" 2>/dev/null || true
  if [[ -f /opt/ghostdesk/tls/server.crt ]]; then
    echo "NODE_EXTRA_CA_CERTS=/opt/ghostdesk/tls/server.crt" >> "$env_tmp"
  fi
  install -m 0600 "$env_tmp" "$GATEWAY_ENV"
  rm -f "$env_tmp"
  [[ ! -f "${workdir}/openclaw-update.env" ]] || install -m 0600 "${workdir}/openclaw-update.env" "$UPDATE_ENV"
  new_token=$(sed -n 's/^OPENCLAW_GATEWAY_TOKEN=//p' "$GATEWAY_ENV" 2>/dev/null | head -n1 || true)

  openclaw_cli config validate >/dev/null 2>&1 \
    || warn "config validate после миграции нашёл замечания."
  run_as_openclaw env \
    OPENCLAW_GATEWAY_TOKEN="$new_token" \
    OPENCLAW_SERVICE_REPAIR_POLICY=external \
    "$OPENCLAW_BIN" doctor --fix \
    || warn "doctor --fix завершился с замечаниями."

  systemctl daemon-reload
  openclaw_service_enable >/dev/null 2>&1 || true
  openclaw_service_start

  local i ready=0
  for i in $(seq 1 30); do
    if openclaw_cli health --json --timeout 2000 2>/dev/null | jq -e '.ok == true' >/dev/null 2>&1; then
      ready=1; break
    fi
    sleep 2
  done

  if (( ! ready )); then
    warn "Gateway после миграции не healthy — откат."
    openclaw_service_stop 2>/dev/null || true
    rm -rf "$OPENCLAW_HOME"
    [[ ! -d "$old_home" ]] || mv "$old_home" "$OPENCLAW_HOME"
    if [[ -f "$old_env" ]]; then
      mv -f "$old_env" "$GATEWAY_ENV"
    else
      rm -f "$GATEWAY_ENV"
    fi
    openclaw_service_start 2>/dev/null || true
    rm -rf "$workdir" "$stage"
    die "Миграция не прошла health-check; выполнен откат."
  fi

  openclaw_service_restart >/dev/null 2>&1 || true
  install_openclaw_agent_wrapper
  install_root_openclaw_shim
  [[ ! -f "${workdir}/versions.lock" ]] || cp -a "${workdir}/versions.lock" "$VERSIONS_LOCK"
  versions_sync || true
  rm -rf "$workdir" "$stage"

  ok "OpenClaw мигрирован. Source version: ${src_ver}."
  warn "Старое состояние: ${old_home}"
  warn "Старый env: ${old_env}"
  warn "Проверь домены, Caddy, Telegram и MCP: bash ${SCRIPT_PATH} --status"
  warn "GhostDesk не входит в OpenClaw-migration. MCP ghostdesk при необходимости перенеси отдельно."
}

# =============================================================================
#  S3/RCLONE RESTORE
# =============================================================================

restore_s3_load_settings() {
  local passphrase=""
  local cli_run="${RESTORE_S3_RUN_ID:-}"
  local cli_mode="${RESTORE_S3_MODE:-}"
  local cli_prefix="${RESTORE_S3_PREFIX:-}"
  local cli_endpoint="${RESTORE_S3_ENDPOINT:-}"
  local cli_bucket="${RESTORE_S3_BUCKET:-}"
  local cli_region="${RESTORE_S3_REGION:-}"
  local cli_access="${RESTORE_S3_ACCESS_KEY:-}"
  local cli_secret="${RESTORE_S3_SECRET_KEY:-}"
  local cli_passphrase="${RESTORE_S3_PASSPHRASE:-}"

  [[ -r "$RESTORE_S3_ENV" ]] || die "Не найден ${RESTORE_S3_ENV}. Создай env-файл с RESTORE_S3_* переменными."

  # shellcheck disable=SC1090
  set -a
  source "$RESTORE_S3_ENV"
  set +a

  RESTORE_S3_RUN_ID="${cli_run:-${RESTORE_S3_RUN_ID:-}}"
  RESTORE_S3_MODE="${cli_mode:-${RESTORE_S3_MODE:-full}}"
  RESTORE_S3_PREFIX="${cli_prefix:-${RESTORE_S3_PREFIX:-openclaw/backups}}"
  RESTORE_S3_ENDPOINT="${cli_endpoint:-${RESTORE_S3_ENDPOINT:-}}"
  RESTORE_S3_BUCKET="${cli_bucket:-${RESTORE_S3_BUCKET:-}}"
  RESTORE_S3_REGION="${cli_region:-${RESTORE_S3_REGION:-${RESTIC_AWS_DEFAULT_REGION:-ru-1}}}"
  RESTORE_S3_RCLONE_REGION="${RESTORE_S3_RCLONE_REGION:-${RESTORE_S3_REGION}}"
  [[ "$RESTORE_S3_RCLONE_REGION" == "auto" ]] && RESTORE_S3_RCLONE_REGION=""
  RESTORE_S3_ACCESS_KEY="${cli_access:-${RESTORE_S3_ACCESS_KEY:-${RESTIC_AWS_ACCESS_KEY_ID:-}}}"
  RESTORE_S3_SECRET_KEY="${cli_secret:-${RESTORE_S3_SECRET_KEY:-${RESTIC_AWS_SECRET_ACCESS_KEY:-}}}"
  RESTORE_S3_PASSPHRASE="${cli_passphrase:-${RESTORE_S3_PASSPHRASE:-}}"

  RESTORE_S3_ACCESS_KEY="${RESTORE_S3_ACCESS_KEY:-${RESTIC_AWS_ACCESS_KEY_ID:-}}"
  RESTORE_S3_SECRET_KEY="${RESTORE_S3_SECRET_KEY:-${RESTIC_AWS_SECRET_ACCESS_KEY:-}}"
  RESTORE_S3_REGION="${RESTORE_S3_REGION:-${RESTIC_AWS_DEFAULT_REGION:-ru-1}}"
  RESTORE_S3_PREFIX="${RESTORE_S3_PREFIX:-openclaw/backups}"
  RESTORE_S3_MODE="${RESTORE_S3_MODE:-full}"

  case "$RESTORE_S3_MODE" in
    full|data|config|sqlite|secrets|staging) ;;
    *) die "Неизвестный RESTORE_S3_MODE=${RESTORE_S3_MODE}. Допустимо: full, data, config, sqlite, secrets, staging." ;;
  esac

  [[ -n "${RESTORE_S3_RUN_ID:-}" ]] || die "RESTORE_S3_RUN_ID не задан."
  [[ "$RESTORE_S3_RUN_ID" =~ ^[A-Za-z0-9._-]+$ ]] || die "Некорректный RESTORE_S3_RUN_ID."
  [[ -n "${RESTORE_S3_ENDPOINT:-}" ]] || die "RESTORE_S3_ENDPOINT не задан."
  [[ -n "${RESTORE_S3_BUCKET:-}" ]] || die "RESTORE_S3_BUCKET не задан."
  [[ -n "${RESTORE_S3_ACCESS_KEY:-}" ]] || die "S3 access key не задан."
  [[ -n "${RESTORE_S3_SECRET_KEY:-}" ]] || die "S3 secret key не задан."

  RCLONE_BIN="${RCLONE_BIN:-$(command -v rclone 2>/dev/null || true)}"
  [[ -x "$RCLONE_BIN" ]] || die "rclone не найден. Установи пакет rclone."

  # Пароль нужен только для зашифрованных run. Режим станет известен после
  # чтения manifest; здесь только подхватываем значение из окружения.
  passphrase="${RESTORE_S3_PASSPHRASE:-${EXPORT_PASSPHRASE:-}}"
  EXPORT_PASSPHRASE="$passphrase"
  export EXPORT_PASSPHRASE

  export RCLONE_CONFIG_OPENCLAW_RESTORE_TYPE=s3
  export RCLONE_CONFIG_OPENCLAW_RESTORE_PROVIDER=Other
  export RCLONE_CONFIG_OPENCLAW_RESTORE_ENDPOINT="$RESTORE_S3_ENDPOINT"
  [[ -n "$RESTORE_S3_RCLONE_REGION" ]] && export RCLONE_CONFIG_OPENCLAW_RESTORE_REGION="$RESTORE_S3_RCLONE_REGION"
  export RCLONE_CONFIG_OPENCLAW_RESTORE_ACCESS_KEY_ID="$RESTORE_S3_ACCESS_KEY"
  export RCLONE_CONFIG_OPENCLAW_RESTORE_SECRET_ACCESS_KEY="$RESTORE_S3_SECRET_KEY"
  export RCLONE_CONFIG_OPENCLAW_RESTORE_FORCE_PATH_STYLE=true

  S3_RESTORE_REMOTE="openclaw_restore:${RESTORE_S3_BUCKET}/${RESTORE_S3_PREFIX}/${RESTORE_S3_RUN_ID}"
  S3_RESTORE_FLAGS=(
    --retries 20
    --low-level-retries 50
    --timeout 300s
    --contimeout 60s
    --s3-no-check-bucket
  )
}

restore_s3_object_exists() {
  local obj="$1"
  "$RCLONE_BIN" lsf "${S3_RESTORE_REMOTE}/${obj}" --files-only \
    "${S3_RESTORE_FLAGS[@]}" 2>/dev/null | grep -q .
}

restore_s3_copy() {
  local obj="$1" dest="$2"
  restore_s3_object_exists "$obj" || die "В S3-бэкапе нет обязательного объекта: ${obj}"
  "$RCLONE_BIN" copyto "${S3_RESTORE_REMOTE}/${obj}" "$dest" \
    "${S3_RESTORE_FLAGS[@]}" >/dev/null
}

restore_s3_decrypt_tar() {
  local src="$1" dest="$2"
  install -d -m 0700 "$dest"
  # Файлы без .enc — незашифрованные архивы (BACKUP_ENCRYPTION=none).
  if [[ "$src" == *.enc ]]; then
    openssl enc -d -aes-256-cbc -pbkdf2 -pass env:EXPORT_PASSPHRASE -in "$src" \
      | tar -xzf - -C "$dest"
  else
    tar -xzf "$src" -C "$dest"
  fi
}

restore_s3_reassemble_chunks() {
  local manifest="$1" chunks_dir="$2" out="$3"
  python3 - "$manifest" "$chunks_dir" "$out" <<'PYREASSEMBLE'
import hashlib
import json
import sys
from pathlib import Path

manifest_path = Path(sys.argv[1])
chunks_dir = Path(sys.argv[2])
out_path = Path(sys.argv[3])

data = json.loads(manifest_path.read_text())
chunk_doc = data.get("chunks") or {}
parts = chunk_doc.get("chunks") if isinstance(chunk_doc, dict) else None
if not isinstance(parts, list) or not parts:
    raise SystemExit("manifest.json: пустой список chunks")

total = 0
with out_path.open("wb") as out:
    for index, part in enumerate(parts):
        name = part.get("object")
        expected_size = int(part.get("bytes", -1))
        expected_sha = part.get("sha256", "")
        if not name:
            raise SystemExit(f"chunk[{index}]: нет object")
        path = chunks_dir / name
        if not path.is_file():
            raise SystemExit(f"chunk[{index}]: нет файла {path}")

        size = path.stat().st_size
        if size != expected_size:
            raise SystemExit(f"{name}: size={size}, ожидался {expected_size}")

        digest = hashlib.sha256()
        with path.open("rb") as src:
            while True:
                block = src.read(1024 * 1024)
                if not block:
                    break
                digest.update(block)
                out.write(block)
        if expected_sha and digest.hexdigest() != expected_sha:
            raise SystemExit(f"{name}: SHA-256 не совпадает")
        total += size

expected_total = int(chunk_doc.get("total_encrypted_bytes", total))
if total != expected_total:
    raise SystemExit(f"total bytes={total}, ожидалось {expected_total}")
print(f"CHUNKS_OK parts={len(parts)} bytes={total}")
PYREASSEMBLE
}

restore_s3_sanitize_config() {
  local source_cfg="$1" target_cfg="$2" manifest="$3" out_cfg="$4"
  python3 - "$source_cfg" "$target_cfg" "$manifest" "$out_cfg" "${OPENCLAW_DOMAIN:-}" "${DEFAULT_MODEL:-}" <<'PYSANITIZE'
import json
import sys
from pathlib import Path
from urllib.parse import urlparse

source_path, target_path, manifest_path, out_path, target_domain, preferred_default = sys.argv[1:7]

def load(path):
    try:
        return json.loads(Path(path).read_text())
    except Exception:
        return {}

def host_of(value):
    if not isinstance(value, str) or not value.strip():
        return None
    try:
        parsed = urlparse(value if "://" in value else "http://" + value)
        return parsed.hostname
    except Exception:
        return None

source = load(source_path)
target = load(target_path)
manifest = load(manifest_path)
profile = manifest.get("source_profile") or {}
policy = profile.get("policy") or {}
stale_hosts = set(policy.get("stale_platform_hosts") or [])
stale_proxies = set(policy.get("stale_proxy_hosts") or [])

removed_providers = set()
for row in profile.get("model_providers") or []:
    pid = row.get("id")
    host = row.get("base_url_host")
    if pid and (row.get("classification") == "platform_managed" or host in stale_hosts):
        removed_providers.add(pid)

removed_plugins = {"perplexity"}
for row in profile.get("plugin_endpoints") or []:
    if row.get("classification") == "platform_managed":
        removed_plugins.add(row.get("plugin"))

src_models = source.get("models") or {}
src_providers = src_models.get("providers") or {}
src_providers = {
    pid: p for pid, p in src_providers.items()
    if pid not in removed_providers and host_of((p or {}).get("baseUrl")) not in stale_hosts
}

tgt_models = target.get("models") or {}
tgt_providers = tgt_models.get("providers") or {}
for pid, provider in tgt_providers.items():
    if pid not in removed_providers:
        src_providers[pid] = provider

source["models"] = src_models
source["models"]["providers"] = src_providers

# Keep target infrastructure values.
src_gateway = source.get("gateway") or {}
tgt_gateway = target.get("gateway") or {}
for key in ("mode", "bind", "port", "publicOrigin", "trustedProxies"):
    if key in tgt_gateway:
        src_gateway[key] = tgt_gateway[key]
src_gateway["controlUi"] = src_gateway.get("controlUi") or {}
tgt_control = tgt_gateway.get("controlUi") or {}
if tgt_control.get("allowedOrigins"):
    src_gateway["controlUi"]["allowedOrigins"] = tgt_control["allowedOrigins"]
if tgt_control.get("basePath"):
    src_gateway["controlUi"]["basePath"] = tgt_control["basePath"]
source["gateway"] = src_gateway

# Target Telegram credentials and target plugin install set win.
src_channels = source.get("channels") or {}
tgt_channels = target.get("channels") or {}
if tgt_channels.get("telegram"):
    src_channels["telegram"] = tgt_channels["telegram"]
source["channels"] = src_channels

src_plugins = source.get("plugins") or {}
src_entries = src_plugins.get("entries") or {}
for plugin in removed_plugins:
    src_entries.pop(plugin, None)
tgt_entries = ((target.get("plugins") or {}).get("entries") or {})
for plugin, entry in tgt_entries.items():
    if plugin not in removed_plugins:
        src_entries[plugin] = entry
src_plugins["entries"] = src_entries
source["plugins"] = src_plugins

# Preserve independent MCP servers from target; GhostDesk must be re-added for target.
src_mcp = source.get("mcp") or {}
src_servers = src_mcp.get("servers") or {}
src_servers.pop("ghostdesk", None)
for name, server in (((target.get("mcp") or {}).get("servers") or {})).items():
    if name.lower() != "ghostdesk":
        src_servers[name] = server
src_mcp["servers"] = src_servers
source["mcp"] = src_mcp

# Remove stale proxy values from all channel/plugin settings.
def scrub_proxies(obj):
    if isinstance(obj, dict):
        for key in list(obj.keys()):
            value = obj.get(key)
            if isinstance(value, str) and key.lower() in ("proxy", "proxyurl", "proxy_url"):
                if host_of(value) in stale_proxies:
                    obj.pop(key, None)
                    continue
            scrub_proxies(value)
    elif isinstance(obj, list):
        for item in obj:
            scrub_proxies(item)

scrub_proxies(source.get("channels") or {})
scrub_proxies(source.get("plugins") or {})

# Build valid model refs after provider sanitization.
valid_refs = set()
for pid, provider in src_providers.items():
    for model in ((provider or {}).get("models") or []):
        mid = model.get("id") if isinstance(model, dict) else None
        if mid:
            valid_refs.add(f"{pid}/{mid}")

target_default = ""
try:
    target_default = (((target.get("agents") or {}).get("defaults") or {}).get("model") or {}).get("primary") or ""
except Exception:
    target_default = ""

preferred = preferred_default.strip()
if preferred and preferred not in valid_refs:
    preferred = ""
if target_default and target_default not in valid_refs:
    target_default = ""

agents = source.get("agents") or {}
defaults = agents.get("defaults") or {}
model_cfg = defaults.get("model") or {}
primary = model_cfg.get("primary") or ""
if primary not in valid_refs:
    model_cfg["primary"] = preferred or target_default or ""
if not model_cfg.get("primary"):
    model_cfg.pop("primary", None)
fallbacks = model_cfg.get("fallbacks")
if isinstance(fallbacks, list):
    model_cfg["fallbacks"] = [r for r in fallbacks if r in valid_refs]
defaults["model"] = model_cfg
agents["defaults"] = defaults
source["agents"] = agents

Path(out_path).write_text(json.dumps(source, indent=2, ensure_ascii=False) + "\n")
report = {
    "schema": 1,
    "removed_providers": sorted(removed_providers),
    "removed_plugins": sorted(p for p in removed_plugins if p),
    "removed_mcp": ["ghostdesk"],
    "stale_platform_hosts": sorted(stale_hosts),
    "stale_proxy_hosts": sorted(stale_proxies),
    "default_model": model_cfg.get("primary"),
}
Path(str(out_path) + ".report.json").write_text(json.dumps(report, indent=2) + "\n")
print("SANITIZE_OK", json.dumps(report, ensure_ascii=False))
PYSANITIZE
  chown "$OPENCLAW_USER:$OPENCLAW_USER" "$out_cfg" 2>/dev/null || true
  chmod 600 "$out_cfg"
}

restore_s3_merge_secrets() {
  local secrets_dir="$1"
  local src="${secrets_dir}/openclaw-secrets.env"
  local tmp key value merged=0

  [[ -f "$src" ]] || return 0
  [[ -f "$GATEWAY_ENV" ]] || install -m 0600 /dev/null "$GATEWAY_ENV"

  tmp=$(mktemp)
  cp -a "$GATEWAY_ENV" "$tmp"
  chmod 600 "$tmp"

  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "$line" || "$line" == \#* ]] && continue
    [[ "$line" == *=* ]] || continue
    key="${line%%=*}"
    value="${line#*=}"
    case "$key" in
      OPENCLAW_GATEWAY_TOKEN|NODE_EXTRA_CA_CERTS) continue ;;
    esac
    [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
    if ! grep -q "^${key}=" "$tmp"; then
      printf '%s=%s\n' "$key" "$value" >> "$tmp"
      merged=$((merged + 1))
    fi
  done < "$src"

  install -m 0600 "$tmp" "$GATEWAY_ENV"
  rm -f "$tmp"
  (( merged == 0 )) || ok "Из secrets snapshot добавлено отсутствующих переменных: ${merged}."
}

restore_s3_disable_invalid_automations() {
  local tmp report
  tmp=$(mktemp)
  report="${OPENCLAW_HOME}/restore-s3-automations-report.json"

  openclaw_cli automations list --all --json > "$tmp" 2>/dev/null || {
    rm -f "$tmp"
    warn "Не удалось прочитать automations после S3 restore."
    return 0
  }

  python3 - "$OPENCLAW_HOME/openclaw.json" "$tmp" "$report" > /tmp/restore-s3-automation-ids.txt <<'PYAUTO'
import json
import sys
from pathlib import Path

cfg_path, jobs_path, report_path = sys.argv[1:4]
try:
    cfg = json.loads(Path(cfg_path).read_text())
except Exception:
    cfg = {}
try:
    raw = json.loads(Path(jobs_path).read_text())
except Exception:
    raw = []
jobs = raw if isinstance(raw, list) else raw.get("jobs", raw.get("items", []))

valid = set()
for pid, provider in (((cfg.get("models") or {}).get("providers")) or {}).items():
    for model in ((provider or {}).get("models") or []):
        mid = model.get("id") if isinstance(model, dict) else None
        if mid:
            valid.add(f"{pid}/{mid}")

default_model = ""
try:
    default_model = (((cfg.get("agents") or {}).get("defaults") or {}).get("model") or {}).get("primary") or ""
except Exception:
    pass

rows = []
disable_ids = []
for job in jobs:
    if not job.get("enabled"):
        continue
    payload = job.get("payload") or {}
    if payload.get("kind") != "agentTurn":
        continue
    model = payload.get("model") or default_model
    if model and model in valid:
        rows.append({"id": job.get("id"), "name": job.get("name"), "model": model, "action": "keep"})
    else:
        rows.append({"id": job.get("id"), "name": job.get("name"), "model": model, "action": "disable"})
        if job.get("id"):
            disable_ids.append(job.get("id"))

Path(report_path).write_text(json.dumps({
    "schema": 1,
    "valid_models": sorted(valid),
    "default_model": default_model,
    "jobs": rows,
}, indent=2, ensure_ascii=False) + "\n")

for job_id in disable_ids:
    print(job_id)
PYAUTO

  local job_id count=0
  while IFS= read -r job_id; do
    [[ -n "$job_id" ]] || continue
    if openclaw_cli automations disable "$job_id" >/dev/null 2>&1; then
      count=$((count + 1))
      warn "Automation ${job_id} отключена: нет валидной модели."
    else
      warn "Не удалось отключить automation ${job_id}."
    fi
  done < /tmp/restore-s3-automation-ids.txt

  rm -f "$tmp" /tmp/restore-s3-automation-ids.txt
  ok "Automations без валидной модели отключены: ${count}. Отчёт: ${report}"
}

# Возвращает ~/.secrets из архива: права 0700 на каталог, 0600 на файлы.
restore_s3_apply_home_secrets() {
  local src="$1"
  [[ -d "$src" ]] || return 0
  [[ -n "$(find "$src" -maxdepth 1 -type f 2>/dev/null | head -1)" ]] || return 0

  local dst="/home/${OPENCLAW_USER}/.secrets"
  local stamp backup=""
  stamp=$(date +%Y%m%d-%H%M%S)
  if [[ -d "$dst" ]]; then
    backup="${dst}.before-restore-${stamp}"
    cp -a "$dst" "$backup" || warn "Не удалось сделать backup ${dst}."
  fi

  install -d -o "$OPENCLAW_USER" -g "$OPENCLAW_USER" -m 0700 "$dst"
  cp -a "$src/." "$dst/" || { warn "Не удалось скопировать home secrets."; return 1; }
  chown -R "$OPENCLAW_USER:$OPENCLAW_USER" "$dst" 2>/dev/null || true
  chmod 0700 "$dst"
  find "$dst" -maxdepth 1 -type f -exec chmod 0600 {} + 2>/dev/null || true

  ok "~/.secrets восстановлен: $(find "$dst" -maxdepth 1 -type f | wc -l) файлов${backup:+, backup: ${backup}}."
  return 0
}

restore_s3_apply() {
  local work="$1" stage="$2"
  local stamp backup_live health_ok=0 token
  local mode="$RESTORE_S3_MODE"

  [[ "$mode" != "staging" ]] || return 0

  if [[ "$mode" == "secrets" ]]; then
    openclaw_service_stop 2>/dev/null || true
    sleep 3
    [[ -d "${work}/secrets" ]] && restore_s3_merge_secrets "${work}/secrets"
    [[ -d "${work}/home-secrets" ]] && restore_s3_apply_home_secrets "${work}/home-secrets"
    openclaw_service_start 2>/dev/null || true
    ok "Secrets восстановлены без изменения state/config."
    return 0
  fi

  stamp=$(date +%Y%m%d-%H%M%S)
  backup_live="${OPENCLAW_HOME}.before-s3-restore-${stamp}"

  openclaw_service_stop 2>/dev/null || true
  sleep 3

  if [[ -d "$OPENCLAW_HOME" ]]; then
    cp -a "$OPENCLAW_HOME" "$backup_live"
  fi

  case "$mode" in
    full)
      [[ -f "${stage}/openclaw.json" ]] || die "В основном архиве нет openclaw.json."
      if [[ -d "$OPENCLAW_HOME" ]]; then
        rm -rf "$OPENCLAW_HOME"
      fi
      install -d -o "$OPENCLAW_USER" -g "$OPENCLAW_USER" -m 0700 "$OPENCLAW_HOME"
      cp -a "${stage}/." "$OPENCLAW_HOME/"
      if [[ -d "${work}/sqlite" ]]; then
        cp -a "${work}/sqlite/." "$OPENCLAW_HOME/"
      fi
      restore_s3_sanitize_config "${OPENCLAW_HOME}/openclaw.json" "${backup_live}/openclaw.json" \
        "${work}/manifest.json" "${work}/openclaw.sanitized.json"
      mv "${work}/openclaw.sanitized.json" "${OPENCLAW_HOME}/openclaw.json"
      cp -a "${work}/openclaw.sanitized.json.report.json" \
        "${OPENCLAW_HOME}/restore-s3-report.json" 2>/dev/null || true
      ;;
    data)
      [[ -d "$stage" ]] || die "Нет staging-каталога для data restore."
      local entry
      for entry in "$stage"/* "$stage"/.[!.]* "$stage"/..?*; do
        [[ -e "$entry" ]] || continue
        case "$(basename "$entry")" in
          openclaw.json|openclaw.json.bak*) continue ;;
        esac
        cp -a "$entry" "$OPENCLAW_HOME/"
      done
      if [[ -d "${work}/sqlite" ]]; then
        cp -a "${work}/sqlite/." "$OPENCLAW_HOME/"
      fi
      ;;
    config)
      [[ -f "${work}/config/openclaw.json" ]] || die "В config snapshot нет openclaw.json."
      restore_s3_sanitize_config "${work}/config/openclaw.json" "${backup_live}/openclaw.json" \
        "${work}/manifest.json" "${work}/openclaw.sanitized.json"
      mv "${work}/openclaw.sanitized.json" "${OPENCLAW_HOME}/openclaw.json"
      cp -a "${work}/openclaw.sanitized.json.report.json" \
        "${OPENCLAW_HOME}/restore-s3-report.json" 2>/dev/null || true
      ;;
    sqlite)
      [[ -d "${work}/sqlite" ]] || die "SQLite snapshot не распакован."
      cp -a "${work}/sqlite/." "$OPENCLAW_HOME/"
      ;;
  esac

  chown -R "$OPENCLAW_USER:$OPENCLAW_USER" "$OPENCLAW_HOME"
  find "$OPENCLAW_HOME" -type d -name client -o -type d -name control 2>/dev/null | while read -r d; do
    chmod 0700 "$d" 2>/dev/null || true
  done
  [[ ! -f "${OPENCLAW_HOME}/openclaw.json" ]] || chmod 600 "${OPENCLAW_HOME}/openclaw.json"

  if [[ -d "${work}/secrets" ]]; then
    restore_s3_merge_secrets "${work}/secrets"
  fi

  token=$(sed -n 's/^OPENCLAW_GATEWAY_TOKEN=//p' "$GATEWAY_ENV" 2>/dev/null | head -n1 || true)
  run_as_openclaw env OPENCLAW_GATEWAY_TOKEN="$token" \
    OPENCLAW_SERVICE_REPAIR_POLICY=external \
    "$OPENCLAW_BIN" doctor --fix || warn "doctor --fix завершился с замечаниями."

  systemctl daemon-reload
  openclaw_service_enable >/dev/null 2>&1 || true
  openclaw_service_start

  local i
  for i in $(seq 1 30); do
    if openclaw_cli health --json --timeout 2000 2>/dev/null | jq -e '.ok == true' >/dev/null 2>&1; then
      health_ok=1
      break
    fi
    sleep 2
  done

  if (( ! health_ok )); then
    warn "Gateway после S3 restore не healthy — откат."
    openclaw_service_stop 2>/dev/null || true
    rm -rf "$OPENCLAW_HOME"
    if [[ -d "$backup_live" ]]; then
      mv "$backup_live" "$OPENCLAW_HOME"
    fi
    openclaw_service_start 2>/dev/null || true
    die "S3 restore не прошёл health-check; live-состояние восстановлено."
  fi

  restore_s3_disable_invalid_automations || true
  ok "S3 restore завершён. Старое состояние: ${backup_live}"
}

# --- Инспекция последнего staging-restore без изменения live -----------------
restore_s3_last_stage() {
  local marker="${RESTORE_STAGE_ROOT}/LAST_STAGING"
  [[ -f "$marker" ]] || return 1
  local work
  work=$(head -n1 "$marker" 2>/dev/null || true)
  [[ -n "$work" && -d "$work" ]] || return 1
  printf '%s\n' "$work"
}

restore_s3_inspect() {
  local work="${1:-}"
  [[ -n "$work" ]] || work=$(restore_s3_last_stage || true)
  if [[ -z "$work" || ! -d "$work" ]]; then
    warn "Staging не найден. Сначала: --restore-s3 RUN_ID --restore-s3-mode staging"
    warn "Или укажи путь: --restore-s3-inspect /var/lib/openclaw-restore/s3-staging-..."
    return 1
  fi

  local stage="${work}/stage"
  log "Staging: ${work}"
  du -sh "$work" 2>/dev/null | sed 's/^/    размер: /'

  echo
  log "Каталоги:"
  local d
  for d in stage sqlite config secrets home-secrets; do
    if [[ -d "${work}/${d}" ]]; then
      printf '    %-14s %-8s %s\n' "$d" "$(du -sh "${work}/${d}" 2>/dev/null | cut -f1)" "OK"
    else
      printf '    %-14s %-8s %s\n' "$d" "-" "нет"
    fi
  done

  echo
  log "Ключевые файлы основного архива (${stage}):"
  local f
  for f in openclaw.json MEMORY.md AGENTS.md; do
    [[ -f "${stage}/${f}" ]] \
      && printf '    %-28s OK (%s байт)\n' "$f" "$(stat -c '%s' "${stage}/${f}")" \
      || printf '    %-28s нет\n' "$f"
  done
  [[ -d "${stage}/agents" ]] \
    && printf '    %-28s %s агентов\n' "agents/" "$(find "${stage}/agents" -maxdepth 1 -mindepth 1 -type d | wc -l)"

  echo
  log "MCP-серверы в восстановленном openclaw.json:"
  if [[ -f "${stage}/openclaw.json" ]]; then
    jq -r '.mcp.servers // {} | keys[]' "${stage}/openclaw.json" 2>/dev/null | sed 's/^/    /' \
      || warn "не удалось прочитать mcp.servers"
  fi

  echo
  log "~/.secrets (home-secrets):"
  if [[ -d "${work}/home-secrets" ]]; then
    find "${work}/home-secrets" -maxdepth 1 -type f -printf '    %f (%s байт)\n' 2>/dev/null | sort
  else
    echo "    нет"
  fi

  echo
  log "Проверка целостности SQLite (PRAGMA quick_check):"
  local db checked=0 bad=0
  while IFS= read -r db; do
    [[ -n "$db" ]] || continue
    local res
    res=$(sqlite3 "$db" 'PRAGMA quick_check;' 2>&1 | head -n1)
    checked=$((checked+1))
    if [[ "$res" == "ok" ]]; then
      printf '    %-52s ok\n' "${db#${work}/}"
    else
      printf '    %-52s %s\n' "${db#${work}/}" "$res"
      bad=$((bad+1))
    fi
  done < <(find "${work}/stage" "${work}/sqlite" -type f -name '*.sqlite' 2>/dev/null | sort -u)

  if (( checked == 0 )); then
    warn "SQLite-базы не найдены (возможно, sqlite-снапшот не скачивался)."
  elif (( bad == 0 )); then
    ok "Все ${checked} баз прошли quick_check."
  else
    warn "Базы с ошибками: ${bad} из ${checked}."
  fi

  echo
  log "Шифрование (из manifest):"
  if [[ -f "${work}/manifest.json" ]]; then
    jq -r '.encryption | "    mode=\(.mode // "aes")" + (if .passphrase_fingerprint then " fingerprint=\(.passphrase_fingerprint)" else "" end)' \
      "${work}/manifest.json" 2>/dev/null || true
    jq -r '"    sqlite_status=\(.sqlite_status // "?")  consistency=\(.consistency // "?")  home_secrets=\(.home_secrets // "?")"' \
      "${work}/manifest.json" 2>/dev/null || true
  fi

  echo
  warn "Live-состояние не изменялось. Удалить staging: --restore-s3-cleanup"
  return 0
}

# Удаление всех staging-каталогов (live не затрагивается).
restore_s3_cleanup() {
  local root="${RESTORE_STAGE_ROOT}"
  if [[ ! -d "$root" ]]; then
    ok "Staging-каталогов нет."
    return 0
  fi

  local -a dirs=()
  while IFS= read -r d; do
    [[ -n "$d" ]] && dirs+=("$d")
  done < <(find "$root" -maxdepth 1 -mindepth 1 -type d -name 's3-*' 2>/dev/null)

  if [[ ${#dirs[@]} -eq 0 ]]; then
    ok "Staging-каталогов нет."
    return 0
  fi

  log "Будут удалены:"
  local d
  for d in "${dirs[@]}"; do
    printf '    %-60s %s\n' "$d" "$(du -sh "$d" 2>/dev/null | cut -f1)"
  done

  confirm "Удалить staging-каталоги?" || { warn "Отменено."; return 0; }
  for d in "${dirs[@]}"; do
    rm -rf "$d" && ok "Удалён: $d"
  done
  rm -f "${root}/LAST_STAGING" 2>/dev/null || true
  return 0
}

restore_s3() {
  local work stage stamp mode

  ensure_packages rclone openssl jq
  restore_s3_load_settings
  # mode берём ПОСЛЕ load_settings: значение может прийти из env-файла.
  mode="$RESTORE_S3_MODE"

  [[ -x "$OPENCLAW_BIN" ]] || die "OpenClaw не установлен. Сначала выполни установку."

  # Проверка юнита нужна только для режимов, которые меняют live-состояние.
  # staging — read-only: он лишь распаковывает бэкап в отдельный каталог,
  # поэтому может работать даже на «чистой» машине без установленного сервиса.
  if [[ "$mode" != "staging" ]]; then
    local svc_mode unit_path
    svc_mode=$(openclaw_detect_service_mode)
    if [[ "$svc_mode" == "user" ]]; then
      unit_path="/home/${OPENCLAW_USER}/.config/systemd/user/openclaw-gateway.service"
    else
      unit_path="/etc/systemd/system/openclaw-gateway.service"
    fi
    [[ -f "$unit_path" ]] || die "Нет ${unit_path} (режим ${svc_mode}). Сначала выполни установку."
  fi

  stamp=$(date +%Y%m%d-%H%M%S)
  install -d -m 0700 "$RESTORE_STAGE_ROOT"
  work=$(mktemp -d "${RESTORE_STAGE_ROOT}/s3-${mode}-${stamp}.XXXXXX")
  chmod 700 "$work"
  stage="${work}/stage"
  install -d -m 0700 "$stage"

  log "S3 restore: run=${RESTORE_S3_RUN_ID} mode=${mode}"
  log "Remote: ${S3_RESTORE_REMOTE}"

  "$RCLONE_BIN" lsf "${S3_RESTORE_REMOTE}/" --files-only --max-depth 1 \
    "${S3_RESTORE_FLAGS[@]}" >/dev/null 2>&1 \
    || die "S3 run недоступен: ${S3_RESTORE_REMOTE}"

  restore_s3_copy "manifest.json" "${work}/manifest.json"
  jq -e '.run_id and (.chunks.chunks | type == "array")' "${work}/manifest.json" >/dev/null \
    || die "manifest.json не содержит chunks."

  # Режим шифрования берём из manifest: aes (по умолчанию для старых run) или none.
  local enc_mode enc_suffix
  enc_mode=$(jq -r '.encryption.mode // "aes"' "${work}/manifest.json" 2>/dev/null || echo aes)
  case "$enc_mode" in
    aes)  enc_suffix=".enc" ;;
    none) enc_suffix=""; warn "Бэкап НЕ зашифрован (encryption.mode=none)." ;;
    *) die "Неизвестный encryption.mode=${enc_mode} в manifest." ;;
  esac

  if [[ "$enc_mode" == "aes" && -z "$EXPORT_PASSPHRASE" ]]; then
    [[ -t 0 ]] || die "Пароль S3-архива не задан. Укажи RESTORE_S3_PASSPHRASE в ${RESTORE_S3_ENV}."
    read -r -s -p "Пароль S3-архива: " EXPORT_PASSPHRASE || true
    echo
    [[ -n "$EXPORT_PASSPHRASE" ]] || die "Пустой пароль S3-архива."
    export EXPORT_PASSPHRASE
  fi

  # Сверяем пароль с отпечатком ДО скачивания гигабайтов.
  local fp_remote fp_local
  fp_remote=$(jq -r '.encryption.passphrase_fingerprint // empty' "${work}/manifest.json" 2>/dev/null || true)
  if [[ "$enc_mode" == "none" ]]; then
    :
  elif [[ -n "$fp_remote" ]]; then
    fp_local=$(python3 - "$EXPORT_PASSPHRASE" <<'PYFP' 2>/dev/null
import hashlib, sys
print(hashlib.pbkdf2_hmac('sha256', sys.argv[1].encode(), b'openclaw-s3-backup-verifier-v1', 200000, 16).hex())
PYFP
)
    if [[ "$fp_local" != "$fp_remote" ]]; then
      die "Пароль архивов не совпадает с manifest (${fp_local} != ${fp_remote}). Restore отменён до скачивания."
    fi
    ok "Пароль архивов совпадает с manifest."
  else
    warn "В manifest нет отпечатка пароля (старый формат) — проверка невозможна."
  fi

  case "$mode" in
    full|data|staging)
      restore_s3_copy "chunks/chunks.json" "${work}/chunks.json"
      install -d -m 0700 "${work}/chunks"
      "$RCLONE_BIN" copy "${S3_RESTORE_REMOTE}/chunks" "${work}/chunks" \
        --include 'part-*.bin' "${S3_RESTORE_FLAGS[@]}" >/dev/null \
        || die "Не удалось скачать chunks."
      cp "${work}/chunks.json" "${work}/chunks/chunks.json"
      restore_s3_reassemble_chunks "${work}/manifest.json" "${work}/chunks" "${work}/openclaw-backup.tar.gz${enc_suffix}"
      restore_s3_decrypt_tar "${work}/openclaw-backup.tar.gz${enc_suffix}" "$stage"
      ;;
  esac

  if [[ "$mode" == "full" || "$mode" == "data" || "$mode" == "sqlite" || "$mode" == "staging" ]]; then
    if restore_s3_object_exists "sqlite/openclaw-sqlite.tar.gz${enc_suffix}"; then
      restore_s3_copy "sqlite/openclaw-sqlite.tar.gz${enc_suffix}" "${work}/sqlite.tar.gz${enc_suffix}"
      restore_s3_decrypt_tar "${work}/sqlite.tar.gz${enc_suffix}" "${work}/sqlite"
    elif [[ "$mode" == "sqlite" ]]; then
      die "В S3-бэкапе нет sqlite snapshot."
    fi
  fi

  if [[ "$mode" == "full" || "$mode" == "config" || "$mode" == "staging" ]]; then
    if restore_s3_object_exists "config/openclaw-config.tar.gz${enc_suffix}"; then
      restore_s3_copy "config/openclaw-config.tar.gz${enc_suffix}" "${work}/config.tar.gz${enc_suffix}"
      restore_s3_decrypt_tar "${work}/config.tar.gz${enc_suffix}" "${work}/config"
    elif [[ "$mode" == "config" ]]; then
      die "В S3-бэкапе нет config snapshot."
    fi
  fi

  if [[ "$mode" == "full" || "$mode" == "data" || "$mode" == "secrets" || "$mode" == "staging" ]]; then
    if restore_s3_object_exists "secrets/openclaw-secrets.tar.gz${enc_suffix}"; then
      restore_s3_copy "secrets/openclaw-secrets.tar.gz${enc_suffix}" "${work}/secrets.tar.gz${enc_suffix}"
      restore_s3_decrypt_tar "${work}/secrets.tar.gz${enc_suffix}" "${work}/secrets"
    fi
    # ~/.secrets лежит вне .openclaw: без него не поднимется VkusVill MCP
    # и не заработает amoCRM long-lived token.
    if restore_s3_object_exists "secrets/home-secrets.tar.gz${enc_suffix}"; then
      restore_s3_copy "secrets/home-secrets.tar.gz${enc_suffix}" "${work}/home-secrets.tar.gz${enc_suffix}"
      restore_s3_decrypt_tar "${work}/home-secrets.tar.gz${enc_suffix}" "${work}/home-secrets"
    fi
  fi

  if [[ "$mode" == "staging" ]]; then
    # Маркер, чтобы каталог было легко найти: --restore-s3-stages
    printf '%s\n' "$work" > "${RESTORE_STAGE_ROOT}/LAST_STAGING"
    chmod 0600 "${RESTORE_STAGE_ROOT}/LAST_STAGING" 2>/dev/null || true

    ok "S3 restore staging готов."
    echo
    echo "  work (все распакованные объекты):"
    echo "      ${work}"
    echo "  stage (основной архив .openclaw):"
    echo "      ${stage}"
    echo "  sqlite:"
    echo "      ${work}/sqlite"
    echo "  config:"
    echo "      ${work}/config"
    echo "  secrets:"
    echo "      ${work}/secrets"
    echo "  home-secrets (~/.secrets):"
    echo "      ${work}/home-secrets"
    echo
    warn "Live-состояние не изменялось."
    warn "Проверить: bash $(basename "$0") --restore-s3-inspect"
    warn "Удалить:  rm -rf ${work}"
    return 0
  fi

  restore_s3_apply "$work" "$stage"

  if [[ "$RESTORE_S3_KEEP_STAGE" == "yes" ]]; then
    warn "Staging сохранён: ${work}"
  else
    rm -rf "$work"
  fi
}

restore_openclaw() {
  [[ -n "${RESTORE_ARCHIVE:-}" ]] || die "Не указан архив/каталог для восстановления."

  local src="$RESTORE_ARCHIVE" stamp stage restored_home live_config saved_config backup_live
  stamp=$(date +%Y%m%d-%H%M%S)
  stage="${RESTORE_STAGE_ROOT}/${stamp}"
  backup_live="${OPENCLAW_HOME}.before-restore-${stamp}"
  saved_config="/root/openclaw-config.before-restore-${stamp}.json"

  command -v jq >/dev/null 2>&1 || die "Для восстановления нужен jq (Шаг 1)."
  install -d -m 0755 "$RESTORE_STAGE_ROOT"
  openclaw_service_stop 2>/dev/null || true
  sleep 2

  if [[ -f "$OPENCLAW_HOME/openclaw.json" ]]; then
    cp -a "$OPENCLAW_HOME/openclaw.json" "$saved_config"
    chmod 600 "$saved_config"
  fi

  if [[ "$RESTORE_MODE" == "openclaw_archive" ]]; then
    [[ -f "$src" ]] || die "Архив не найден: ${src}"
    install -d -o "$OPENCLAW_USER" -g "$OPENCLAW_USER" -m 0700 "$stage"
    local archive_copy="${RESTORE_STAGE_ROOT}/source-${stamp}.tar.gz"
    cp -a "$src" "$archive_copy"
    chown "$OPENCLAW_USER:$OPENCLAW_USER" "$archive_copy"
    chmod 600 "$archive_copy"
    log "Проверка и распаковка OpenClaw backup..."
    if ! openclaw_cli backup restore "$archive_copy" --target "$stage"; then
      warn "openclaw backup restore не удался. Live-состояние не тронуто."
      openclaw_service_start 2>/dev/null || true
      return 1
    fi
    restored_home=$(find "$stage" -type f -name openclaw.json -printf '%d %h\n' 2>/dev/null | sort -n | head -n1 | cut -d' ' -f2- || true)
  elif [[ "$RESTORE_MODE" == "openclaw_dir" ]]; then
    [[ -d "$src" ]] || die "Каталог не найден: ${src}"
    if [[ -f "$src/openclaw.json" ]]; then
      restored_home="$src"
    elif [[ -f "$src/.openclaw/openclaw.json" ]]; then
      restored_home="$src/.openclaw"
    else
      restored_home=$(find "$src" -type f -name openclaw.json -printf '%d %h\n' 2>/dev/null | sort -n | head -n1 | cut -d' ' -f2- || true)
    fi
  else
    die "Неизвестный RESTORE_MODE=${RESTORE_MODE}"
  fi

  [[ -n "$restored_home" && -f "${restored_home}/openclaw.json" ]] \
    || die "В восстановленных данных не найден openclaw.json."

  log "Найден восстановленный state: ${restored_home}"
  warn "Текущее состояние будет сохранено в ${backup_live}"
  if ! (( AUTO_MODE )) && ! confirm "Заменить текущий ~/.openclaw восстановленным?"; then
    openclaw_service_start 2>/dev/null || true
    return 0
  fi

  mv "$OPENCLAW_HOME" "$backup_live"
  if ! cp -a "$restored_home" "$OPENCLAW_HOME"; then
    rm -rf "$OPENCLAW_HOME"
    mv "$backup_live" "$OPENCLAW_HOME"
    openclaw_service_start 2>/dev/null || true
    die "Не удалось скопировать восстановленный state; выполнен откат."
  fi
  chown -R "$OPENCLAW_USER:$OPENCLAW_USER" "$OPENCLAW_HOME"

  # Сохраняем новую инфраструктурную конфигурацию, но оставляем память,
  # сессии, workspace и MCP из восстановленного состояния.
  if [[ "${RESTORE_MERGE_CONFIG:-yes}" == "yes" && -s "$saved_config" ]]; then
    local merged
    merged=$(mktemp)
    if jq -s '
      .[0] as $old | .[1] as $new |
      $old
      | .gateway = ($new.gateway // $old.gateway)
      | .agents.defaults.userTimezone = ($new.agents.defaults.userTimezone // $old.agents.defaults.userTimezone)
      | .channels.telegram = ($new.channels.telegram // $old.channels.telegram)
      | .plugins = ($new.plugins // $old.plugins)
    ' "$OPENCLAW_HOME/openclaw.json" "$saved_config" > "$merged" 2>/dev/null; then
      chown "$OPENCLAW_USER:$OPENCLAW_USER" "$merged"; chmod 600 "$merged"
      mv "$merged" "$OPENCLAW_HOME/openclaw.json"
      ok "Инфраструктурная конфигурация объединена с восстановленной."
    else
      rm -f "$merged"
      warn "Не удалось объединить конфигурации — оставлен восстановленный openclaw.json."
    fi
  fi

  if ! openclaw_cli config validate >/dev/null 2>&1; then
    warn "openclaw config validate после восстановления нашёл замечания."
  fi
  run_as_openclaw env OPENCLAW_SERVICE_REPAIR_POLICY=external "$OPENCLAW_BIN" doctor --fix \
    || warn "doctor --fix после восстановления завершился с замечаниями."

  systemctl daemon-reload
  openclaw_service_start
  sleep 3
  if ! openclaw_cli health --json --timeout 20000 2>/dev/null | jq -e '.ok == true' >/dev/null 2>&1; then
    warn "Gateway после восстановления не healthy. Старое состояние: ${backup_live}"
    return 1
  fi
  ok "OpenClaw восстановлен и Gateway healthy."
  warn "Проверь провайдеров, Telegram и MCP: bash $SCRIPT_PATH --status; bash $SCRIPT_PATH"
  warn "Старое состояние сохранено: ${backup_live}"
  warn "Старый конфиг: ${saved_config}"
}

run_smoke_test() {
  local fail=0 code audit_json summary mode="${CHECK_MODE:-full}"
  if [[ "$mode" == "quick" ]]; then
    log "БЫСТРАЯ ПРОВЕРКА: сервисы, конфиг, HTTPS, контейнеры"
  else
    log "ПОЛНАЯ ПРОВЕРКА: сервисы, конфиг, security audit, HTTPS, модель"
  fi
  status_init

  for svc in openclaw-gateway.service caddy tproxy-panel docker; do
    if systemctl is-active --quiet "$svc" 2>/dev/null; then
      ok "${svc}: active"
    else
      warn "${svc}: не active"
      fail=1
    fi
  done

  if openclaw_cli health --json --timeout 15000 2>/dev/null | jq -e '.ok == true' >/dev/null 2>&1; then
    ok "OpenClaw health: ok"
  else
    warn "OpenClaw health: ошибка"
    fail=1
  fi

  if openclaw_cli config validate >/dev/null 2>&1; then
    ok "openclaw config validate: ok"
  else
    warn "openclaw config validate: есть замечания"
    fail=1
  fi

  if validate_mcp_config >/dev/null 2>&1; then
    ok "mcp.servers: конфигурация корректна"
  else
    warn "mcp.servers: есть некорректные записи (проверь url/transport)"
    fail=1
  fi

  if [[ "$mode" == "full" ]]; then
    audit_json=$(openclaw_cli security audit --json 2>/dev/null || true)
    summary=$(jq -c '.summary // empty' <<<"$audit_json" 2>/dev/null || true)
    if [[ -n "$summary" ]]; then
      echo "  security audit: ${summary}"
      if jq -e '(.critical // 0) > 0' <<<"$summary" >/dev/null 2>&1; then
        warn "security audit: есть critical findings"
        fail=1
      else
        ok "security audit: critical findings отсутствуют"
      fi
    else
      warn "security audit: не удалось получить JSON"
    fi
  fi

  caddy validate --config "$CADDYFILE" --adapter caddyfile >/dev/null 2>&1 \
    && ok "Caddyfile: validate ok" || { warn "Caddyfile: validate failed"; fail=1; }

  for url in "https://${OPENCLAW_DOMAIN}/" "https://${WPP_DOMAIN}/"; do
    code=$(curl -sS --max-time 15 -o /dev/null -w '%{http_code}' "$url" 2>/dev/null || echo 000)
    if [[ "$code" =~ ^[234][0-9][0-9]$ ]]; then
      ok "${url} → HTTP ${code}"
    else
      warn "${url} → HTTP ${code}"
      fail=1
    fi
  done
  if [[ -n "${DESK_DOMAIN:-}" && "${DESK_ACCESS_MODE:-}" == "basic_auth" ]]; then
    code=$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' "https://${DESK_DOMAIN}/" 2>/dev/null || echo 000)
    if [[ "$code" == "401" ]]; then
      ok "https://${DESK_DOMAIN}/ → HTTP 401 (Basic Auth работает)"
    else
      warn "https://${DESK_DOMAIN}/ → HTTP ${code} (ожидался 401)"
      fail=1
    fi
  fi

  if docker ps --format '{{.Names}}' 2>/dev/null | grep -qx ghostdesk; then
    docker inspect --format '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{end}}' ghostdesk 2>/dev/null | grep -qE '^running( healthy)?$' \
      && ok "GhostDesk container: running" || { warn "GhostDesk container: не healthy"; fail=1; }
  fi

  local model_primary=""
  model_primary=$(jq -r '.agents.defaults.model.primary // empty' "$OPENCLAW_HOME/openclaw.json" 2>/dev/null || true)
  if [[ "$mode" == "full" && "${SMOKE_TEST_MODEL:-yes}" == "yes" && -x "$OPENCLAW_BIN" ]]; then
    if [[ -z "$model_primary" || "$model_primary" == "null" || "$model_primary" == '""' ]]; then
      warn "Основная модель ещё не настроена — 1-token probe пропущен."
    else
      if openclaw_service_is_active; then
        warn "Для 1-token probe останавливаю Gateway."
        openclaw_service_stop || true
        sleep 2
      fi
      if openclaw_cli models status --probe --probe-max-tokens 1 >> /var/log/openclaw-probe.log 2>&1; then
        ok "Модель отвечает на 1-token probe."
      else
        warn "1-token probe не прошёл — смотри /var/log/openclaw-probe.log"
        fail=1
      fi
      openclaw_service_start || true
      sleep 3
      openclaw_cli health --json --timeout 15000 2>/dev/null | jq -e '.ok == true' >/dev/null 2>&1 \
        && ok "Gateway снова healthy." || { warn "Gateway не поднялся после smoke-test."; fail=1; }
    fi
  fi

  if (( fail == 0 )); then
    ok "Проверка стека пройдена."
    return 0
  fi
  warn "Проверка стека завершена с замечаниями."
  return 1
}

quick_check() { CHECK_MODE=quick run_smoke_test; }
full_check()  { CHECK_MODE=full run_smoke_test; }

security_audit_only() {
  log "SECURITY AUDIT"
  openclaw_cli security audit --json 2>/dev/null | jq . || warn "security audit не вернул JSON."
}

help_menu() {
  ui_width_init
  echo
  ui_top
  ui_row "КОМАНДЫ И ОБОЗНАЧЕНИЯ" "${C_BOLD}${C_CYAN}"
  ui_sep
  ui_row "  1-13        выполнить один или несколько шагов" "$C_WHITE"
  ui_row "  oc          OpenClaw + systemd unit + запуск Gateway" "$C_WHITE"
  ui_row "  a           выполнить всю часть A (шаги 1-8)" "$C_WHITE"
  ui_row "  b           выполнить всю часть B (шаги 9-13)" "$C_WHITE"
  ui_row "  all         выполнить все шаги подряд" "$C_WHITE"
  ui_row "  tz          заново выбрать CRON_TZ" "$C_WHITE"
  ui_row "  p           повторить pre-flight проверку" "$C_WHITE"
  ui_row "  s           статус установки" "$C_WHITE"
  ui_row "  sw          статус в режиме обновления" "$C_WHITE"
  ui_row "  t           smoke-test и security audit" "$C_WHITE"
  ui_row "  w           обновить WPP вручную" "$C_WHITE"
  ui_row "  g           обновить GhostDesk вручную" "$C_WHITE"
  ui_row "  d           выполнить этап(ы) в detached tmux" "$C_WHITE"
  ui_row "  wiz         обновить answers-файл" "$C_WHITE"
  ui_row "  auto        выполнить AUTO_STEPS из answers" "$C_WHITE"
  ui_row "  r           импорт ~/.openclaw из архива или папки" "$C_WHITE"
  ui_row "  q           выход" "$C_WHITE"
  ui_sep
  ui_row "  ${UI_MARK_DONE}  выполнено" "$C_GREEN"
  ui_row "  ${UI_MARK_NEXT}  следующий рекомендуемый шаг" "$C_YELLOW"
  ui_row "  ${UI_MARK_TODO}  ещё не выполнено" "$C_DIM"
  ui_bottom
  echo
  pause "Enter — вернуться в меню."
}

stack_status_json() {
  local host_ok=true edge_ok=false oc_ok=false wpp_ok=false gd_ok=false
  systemctl is-active --quiet ufw 2>/dev/null && systemctl is-active --quiet fail2ban 2>/dev/null || host_ok=false
  systemctl is-active --quiet caddy.service 2>/dev/null && edge_ok=true
  if openclaw_service_is_active 2>/dev/null; then
    openclaw_cli health --json --timeout 8000 2>/dev/null | jq -e '.ok == true' >/dev/null 2>&1 && oc_ok=true
  fi
  systemctl is-active --quiet tproxy-panel 2>/dev/null && wpp_ok=true
  docker ps --format '{{.Names}}' 2>/dev/null | grep -qx ghostdesk && gd_ok=true
  jq -n --argjson host "$host_ok" --argjson edge "$edge_ok" --argjson openclaw "$oc_ok" \
    --argjson wpp "$wpp_ok" --argjson ghostdesk "$gd_ok" \
    '{host:$host, edge:$edge, services:{openclaw:$openclaw,wpp:$wpp,ghostdesk:$ghostdesk}}'
}

stack_status() {
  ui_width_init
  local host_ok="✗" edge_ok="✗" oc_ok="✗" wpp_ok="✗" gd_ok="✗" caddy_ver="-" oc_ver="-" wpp_ver="-"
  if systemctl is-active --quiet ufw 2>/dev/null && systemctl is-active --quiet fail2ban 2>/dev/null; then host_ok="✓"; fi
  if systemctl is-active --quiet caddy.service 2>/dev/null; then edge_ok="✓"; caddy_ver=$(caddy version 2>/dev/null | awk '{print $1}'); fi
  if openclaw_service_is_active 2>/dev/null; then
    openclaw_cli health --json --timeout 8000 2>/dev/null | jq -e '.ok == true' >/dev/null 2>&1 && oc_ok="✓"
    oc_ver=$(openclaw_cli --version 2>/dev/null | head -n1 || true)
  fi
  if systemctl is-active --quiet tproxy-panel 2>/dev/null; then wpp_ok="✓"; fi
  [[ -f /etc/web-proxy-panel/version ]] && wpp_ver=$(cat /etc/web-proxy-panel/version 2>/dev/null || true)
  if docker ps --format '{{.Names}}' 2>/dev/null | grep -qx ghostdesk; then gd_ok="✓"; fi

  echo
  ui_top
  ui_row_lr "  APPLICATION STACK" "profile: ${STACK_PROFILE}" "${C_BOLD}${C_CYAN}"
  ui_row "  Host ${UI_BULLET} Edge ${UI_BULLET} Services ${UI_BULLET} Operations" "$C_DIM"
  ui_sep
  ui_row "  HOST       ${host_ok}   ufw/fail2ban/updates" "$C_WHITE"
  ui_row "  EDGE       ${edge_ok}   Caddy ${caddy_ver}" "$C_WHITE"
  ui_row "  OPENCLAW   ${oc_ok}   ${oc_ver:-не установлен}" "$C_WHITE"
  ui_row "  WPP        ${wpp_ok}   ${wpp_ver:-не установлен}" "$C_WHITE"
  ui_row "  GHOSTDESK  ${gd_ok}   noVNC ${DESK_DOMAIN:-loopback}" "$C_WHITE"
  ui_sep
  if [[ -f "$INSTALLED_ENV" ]]; then
    # shellcheck disable=SC1090
    source "$INSTALLED_ENV"
    ui_row "  versions: OC ${OPENCLAW_VERSION:-?} ${UI_BULLET} WPP ${WPP_VERSION:-?} ${UI_BULLET} Caddy ${CADDY_VERSION:-?}" "$C_DIM"
  else
    ui_row "  versions: ещё не синхронизированы" "$C_DIM"
  fi
  if [[ -f "$UPDATES_JSON" ]]; then
    ui_row "  updates: $(jq -c '.available // {}' "$UPDATES_JSON" 2>/dev/null || echo '?')" "$C_DIM"
  else
    ui_row "  updates: проверка ещё не выполнялась" "$C_DIM"
  fi
  ui_bottom
  echo
}

# =============================================================================
#  6b. МЕНЮ APPLICATION STACK
# =============================================================================

show_manifests() {
  stack_init_dirs
  shopt -s nullglob
  local files=("${SERVICES_DIR}"/*.json)
  if (( ${#files[@]} == 0 )); then
    echo "Манифестов сервисов пока нет."
  else
    for f in "${files[@]}"; do
      echo
      echo "===== $(basename "$f") ====="
      jq . "$f" 2>/dev/null || cat "$f"
    done
  fi
  shopt -u nullglob
}

restore_wizard_menu() {
  local path run mode c
  ui_menu "RESTORE OPENCLAW" "локальный архив, каталог или S3"     "1. Локальный .tar.gz"     "2. Каталог ~/.openclaw"     "3. S3 backup (openclaw-s3-backup.sh)"     ""     "0. Назад"
  ui_ask "Выбор:"; read -r -p "" c || true
  case "${c:-}" in
    1)
      read -r -p "Путь к .tar.gz: " path || true
      [[ -n "${path:-}" ]] || return 0
      RESTORE_MODE="openclaw_archive"; RESTORE_ARCHIVE="$path"; restore_openclaw
      ;;
    2)
      read -r -p "Путь к каталогу ~/.openclaw: " path || true
      [[ -n "${path:-}" ]] || return 0
      RESTORE_MODE="openclaw_dir"; RESTORE_ARCHIVE="$path"; restore_openclaw
      ;;
    3)
      read -r -p "RUN_ID (например host-20261204-183441): " run || true
      [[ -n "${run:-}" ]] || return 0
      read -r -p "Режим [full|data|config|sqlite|staging] (Enter=full): " mode || true
      RESTORE_MODE="s3"
      RESTORE_S3_RUN_ID="$run"
      RESTORE_S3_MODE="${mode:-full}"
      restore_s3
      ;;
    0|"") return 0 ;;
    *) warn "Нет такого пункта." ;;
  esac
}

host_menu() {
  local c
  while :; do
    ui_menu "HOST" "пакеты, безопасность, SSH, обновления"       "1. Первичная настройка: пакеты, UFW, fail2ban, SSH"       "2. Проверка хоста"       "3. Выполнить apt upgrade"       ""       "0. Назад"
    ui_ask "Выбор:"; read -r -p "" c || true
    case "${c:-}" in
      1) run_steps 1; pause ;;
      2) host_check; pause ;;
      3) ensure_base_packages; apt_upgrade_once; pause ;;
      0|"") return 0 ;;
      *) warn "Нет такого пункта." ;;
    esac
  done
}

edge_menu() {
  local c
  while :; do
    ui_menu "EDGE / CADDY" "TLS, SNI, домены и reconcile"       "1. Установить/проверить Caddy"       "2. Reconcile Caddy-блоков"       "3. Проверить Caddyfile"       "4. Показать домены"       ""       "0. Назад"
    ui_ask "Выбор:"; read -r -p "" c || true
    case "${c:-}" in
      1) install_standalone_caddy; pause ;;
      2) edge_reconcile; pause ;;
      3) caddy validate --config "$CADDYFILE" --adapter caddyfile; pause ;;
      4) grep -E '^[a-zA-Z0-9._-]+[[:space:]]*\{' "$CADDYFILE" 2>/dev/null || true; pause ;;
      0|"") return 0 ;;
      *) warn "Нет такого пункта." ;;
    esac
  done
}

wpp_settings_menu() {
  local c ans
  while :; do
    ui_menu "WPP SETTINGS" "роли, IP, домены и доступ"       "roles:           ${WPP_ROLES}"       "ingress_ips:     ${WPP_INGRESS_IP}"       "exit_source_ips: ${WPP_EXIT_SOURCE_IP}"       "panel_domain:    ${WPP_DOMAIN}"       "domain_mode:     ${WPP_DOMAIN_MODE}"       "panel_access:    ${WPP_PANEL_ACCESS}"       "node_api_allow:  ${WPP_NODE_API_ALLOW_CIDRS}"       ""       "1. Роли"       "2. Ingress IP"       "3. Exit source IP"       "4. Доступ к панели"       "5. Node API allow CIDR"       "6. Domain mode (single/experimental-split)"       "7. Сохранить манифест"       ""       "0. Назад"
    ui_ask "Выбор:"; read -r -p "" c || true
    case "${c:-}" in
      1) read -r -p "Роли (entry exit relay): " ans || true; [[ -n "${ans:-}" ]] && WPP_ROLES="$ans" && save_answers_var WPP_ROLES "$WPP_ROLES" ;;
      2) read -r -p "Ingress IP через запятую: " ans || true; [[ -n "${ans:-}" ]] && WPP_INGRESS_IP="$ans" && save_answers_var WPP_INGRESS_IP "$WPP_INGRESS_IP" ;;
      3) read -r -p "Exit source IP через запятую: " ans || true; [[ -n "${ans:-}" ]] && WPP_EXIT_SOURCE_IP="$ans" && save_answers_var WPP_EXIT_SOURCE_IP "$WPP_EXIT_SOURCE_IP" ;;
      4) echo "1 tailscale  2 ssh_only  3 ip_allow"; read -r -p "Выбор: " ans || true
         case "${ans:-1}" in 2) WPP_PANEL_ACCESS="ssh_only" ;; 3) WPP_PANEL_ACCESS="ip_allow" ;; *) WPP_PANEL_ACCESS="tailscale" ;; esac
         save_answers_var WPP_PANEL_ACCESS "$WPP_PANEL_ACCESS" ;;
      5) read -r -p "CIDR через запятую: " ans || true; WPP_NODE_API_ALLOW_CIDRS="$ans"; save_answers_var WPP_NODE_API_ALLOW_CIDRS "$WPP_NODE_API_ALLOW_CIDRS" ;;
      6) read -r -p "Domain mode (single/experimental-split): " ans || true; WPP_DOMAIN_MODE="${ans:-single}"; save_answers_var WPP_DOMAIN_MODE "$WPP_DOMAIN_MODE" ;;
      7) service_manifest_write wpp "$(jq -n --arg domain "$WPP_DOMAIN" --arg roles "$WPP_ROLES" \
            --arg ingress "$WPP_INGRESS_IP" --arg exit_ip "$WPP_EXIT_SOURCE_IP" \
            --arg access "$WPP_PANEL_ACCESS" --arg node_api "$WPP_NODE_API_ALLOW_CIDRS" \
            --arg dmode "$WPP_DOMAIN_MODE" \
            '{service:"wpp",domains:{mode:$dmode,panel:$domain,vpn:$domain},roles:($roles|split(" ")),network:{ingress_ips:($ingress|split(",")|map(select(length>0))),exit_source_ips:($exit_ip|split(",")|map(select(length>0)))},panel_access:{mode:$access},node_api:{allow_cidrs:($node_api|split(",")|map(select(length>0)))},protocols:{vless_xhttp:{enabled:true,tls:"caddy"},hysteria2:{enabled:true,port:443,udp:true},amneziawg:{enabled:false,udp:true}},update_policy:"notify"}')"; ok "Манифест WPP сохранён." ;;
      0|"") return 0 ;;
      *) warn "Нет такого пункта." ;;
    esac
  done
}

openclaw_settings_menu() {
  local c ans
  while :; do
    ui_menu "OPENCLAW SETTINGS" "агент, модели и интеграции"       "agent:     ${OPENCLAW_AGENT_NAME}"       "domain:    ${OPENCLAW_DOMAIN}"       "gateway:   ${OPENCLAW_PORT}"       "provider:  ${CUSTOM_PROVIDER_ID}"       "base_url:  ${CUSTOM_BASE_URL}"       "model:     ${CUSTOM_MODEL_ID}"       "default:   ${DEFAULT_MODEL}"       "telegram:  $([[ -n ${TELEGRAM_BOT_TOKEN:-} ]] && echo configured || echo not-configured)"       "groq:      $([[ -n ${GROQ_API_KEY:-} ]] && echo configured || echo not-configured)"       "websearch: ${WEB_SEARCH_PROVIDER}"       ""       "1. Agent name"       "2. Provider ID"       "3. Base URL"       "4. Model ID"       "5. API key"       "6. Default model"       "7. Telegram token"       "8. Telegram admin ID"       "9. Telegram groups"       "10. Groq API key"       "11. Настроить веб-поиск"       "12. Runtime tools (uv, ffmpeg, pip)"       ""       "0. Назад"
    ui_ask "Выбор:"; read -r -p "" c || true
    case "${c:-}" in
      1) read -r -p "Agent name: " ans || true; [[ -n "${ans:-}" ]] && OPENCLAW_AGENT_NAME="$ans" && save_answers_var OPENCLAW_AGENT_NAME "$OPENCLAW_AGENT_NAME" ;;
      2) read -r -p "Provider ID: " ans || true; [[ -n "${ans:-}" ]] && CUSTOM_PROVIDER_ID="$ans" && save_answers_var CUSTOM_PROVIDER_ID "$CUSTOM_PROVIDER_ID" ;;
      3) read -r -p "Base URL: " ans || true; [[ -n "${ans:-}" ]] && CUSTOM_BASE_URL="$ans" && save_answers_var CUSTOM_BASE_URL "$CUSTOM_BASE_URL" ;;
      4) read -r -p "Model ID: " ans || true; [[ -n "${ans:-}" ]] && CUSTOM_MODEL_ID="$ans" && save_answers_var CUSTOM_MODEL_ID "$CUSTOM_MODEL_ID" ;;
      5) read -r -s -p "API key: " ans || true; echo; [[ -n "${ans:-}" ]] && CUSTOM_API_KEY="$ans" && save_answers_var CUSTOM_API_KEY "$CUSTOM_API_KEY" ;;
      6) read -r -p "Default model: " ans || true; [[ -n "${ans:-}" ]] && DEFAULT_MODEL="$ans" && save_answers_var DEFAULT_MODEL "$DEFAULT_MODEL" ;;
      7) read -r -s -p "Telegram bot token: " ans || true; echo; [[ -n "${ans:-}" ]] && TELEGRAM_BOT_TOKEN="$ans" && save_answers_var TELEGRAM_BOT_TOKEN "$TELEGRAM_BOT_TOKEN" ;;
      8) read -r -p "Telegram admin user ID: " ans || true; [[ -n "${ans:-}" ]] && TELEGRAM_ADMIN_USER_ID="$ans" && save_answers_var TELEGRAM_ADMIN_USER_ID "$TELEGRAM_ADMIN_USER_ID" ;;
      9) read -r -p "Telegram group IDs (через запятую): " ans || true; TELEGRAM_GROUP_IDS="$ans"; save_answers_var TELEGRAM_GROUP_IDS "$TELEGRAM_GROUP_IDS" ;;
      10) read -r -s -p "Groq API key: " ans || true; echo; [[ -n "${ans:-}" ]] && GROQ_API_KEY="$ans" && save_answers_var GROQ_API_KEY "$GROQ_API_KEY" ;;
      11) run_steps 14; pause ;;
      12) run_steps 15; pause ;;
      0|"") return 0 ;;
      *) warn "Нет такого пункта." ;;
    esac
  done
}

ghostdesk_settings_menu() {
  local c ans
  while :; do
    ui_menu "GHOSTDESK SETTINGS" "Docker, MCP и noVNC"       "enabled: ${ENABLE_GHOSTDESK}"       "image:   ${GHOSTDESK_IMAGE}"       "noVNC:   ${DESK_DOMAIN}"       "auth:    ${DESK_ACCESS_MODE}"       ""       "1. Включить/выключить"       "2. Image tag"       "3. noVNC domain"       "4. noVNC access mode"       ""       "0. Назад"
    ui_ask "Выбор:"; read -r -p "" c || true
    case "${c:-}" in
      1) if [[ "$ENABLE_GHOSTDESK" == "yes" ]]; then ENABLE_GHOSTDESK="no"; else ENABLE_GHOSTDESK="yes"; fi; save_answers_var ENABLE_GHOSTDESK "$ENABLE_GHOSTDESK" ;;
      2) read -r -p "Image tag: " ans || true; [[ -n "${ans:-}" ]] && GHOSTDESK_IMAGE_TAG="$ans" && GHOSTDESK_IMAGE="ghcr.io/yv17labs/ghostdesk:${ans}" && save_answers_var GHOSTDESK_IMAGE_TAG "$GHOSTDESK_IMAGE_TAG" ;;
      3) read -r -p "noVNC domain: " ans || true; [[ -n "${ans:-}" ]] && DESK_DOMAIN="$ans" && save_answers_var DESK_DOMAIN "$DESK_DOMAIN" ;;
      4) echo "1 basic_auth  2 tailscale  3 none"; read -r -p "Выбор: " ans || true
         case "${ans:-1}" in 2) DESK_ACCESS_MODE="tailscale" ;; 3) DESK_ACCESS_MODE="none" ;; *) DESK_ACCESS_MODE="basic_auth" ;; esac
         save_answers_var DESK_ACCESS_MODE "$DESK_ACCESS_MODE" ;;
      0|"") return 0 ;;
      *) warn "Нет такого пункта." ;;
    esac
  done
}

install_choices_menu() {
  local ans
  ui_menu "УСТАНОВКА СЕРВИСОВ" "выберите дополнительные приложения"     "OpenClaw: устанавливается всегда"     ""     "Далее будут вопросы по WPP и GhostDesk."
  ui_ask "Устанавливать Web Panel Proxy? [Y/n]:"; read -r -p "" ans || true
  if [[ "${ans:-}" =~ ^([nNнН])$ ]]; then ENABLE_WPP="no"; else ENABLE_WPP="yes"; fi
  read -r -p "Устанавливать GhostDesk + noVNC? [Y/n]: " ans || true
  if [[ "${ans:-}" =~ ^([nNнН])$ ]]; then ENABLE_GHOSTDESK="no"; else ENABLE_GHOSTDESK="yes"; fi
  normalize_stack_profile
  ui_menu "ПРОВЕРКА ВЫБОРА" "перед установкой"     "Профиль: ${STACK_PROFILE}"     "WPP: ${ENABLE_WPP}"     "GhostDesk: ${ENABLE_GHOSTDESK}"     "Edge: ${EDGE_MODE}"
  confirm "Начать установку?" || return 0
  stack_install_profile
}

services_menu() {
  local c
  while :; do
    ui_menu "SERVICES" "приложения и их настройки"       "1. OpenClaw + systemd"       "2. Web Panel Proxy"       "3. GhostDesk + noVNC"       "4. Установить выбранные сервисы (интерактивно)"       "5. Показать манифесты сервисов"       ""       "6. Настройки WPP"       "7. Настройки OpenClaw"       "8. Настройки GhostDesk"       ""       "0. Назад"
    ui_ask "Выбор:"; read -r -p "" c || true
    case "${c:-}" in
      1) openclaw_install; pause ;;
      2) wpp_install; pause ;;
      3) ghostdesk_install; pause ;;
      4) install_choices_menu; pause ;;
      5) show_manifests; pause ;;
      6) wpp_settings_menu ;;
      7) openclaw_settings_menu ;;
      8) ghostdesk_settings_menu ;;
      0|"") return 0 ;;
      *) warn "Нет такого пункта." ;;
    esac
  done
}

operations_menu() {
  local c
  while :;do
    ui_menu "OPERATIONS" "эксплуатация, обновления и восстановление"       "1. Статус установки"       "2. Детальный статус этапов"       "3. Smoke-test + security audit"       "4. Проверить обновления"       "5. План обновлений"       ""       "6. Обновить WPP вручную"       "7. Обновить GhostDesk вручную"       "8. Восстановить OpenClaw из бэкапа"       "9. Логи"       "10. Перенос OpenClaw"       "11. Обновить runtime tools + плагины"       "12. Режим службы OpenClaw (user/system)"       "13. Память: embeddings (bge-m3 / ollama / none)"       ""       "0. Назад"
    ui_ask "Выбор:"; read -r -p "" c || true
    case "${c:-}" in
      1) stack_status; pause ;;
      2) status_watch ;;
      3) run_smoke_test; pause ;;
      4) update_check; pause ;;
      5) update_plan; pause ;;
      6) [[ -x "$WPP_UPDATE_WRAPPER" ]] && "$WPP_UPDATE_WRAPPER" || warn "WPP update wrapper не установлен."; pause ;;
      7) [[ -x "$GHOSTDESK_UPDATE_WRAPPER" ]] && "$GHOSTDESK_UPDATE_WRAPPER" || warn "GhostDesk update wrapper не установлен."; pause ;;
      8) restore_wizard_menu; pause ;;
      9) find "$STATUS_LOG_DIR" -maxdepth 1 -type f -printf '%f\n' 2>/dev/null | sort; pause ;;
      10) migration_menu ;;
      11) openclaw_runtime_update; pause ;;
      12) openclaw_service_mode_menu; pause ;;
      13) run_steps 16; pause ;;
      0|"") return 0 ;;
      *) warn "Нет такого пункта." ;;
    esac
  done
}

openclaw_service_mode_menu() {
  local c target
  echo
  echo "Текущий режим службы OpenClaw: ${OPENCLAW_SERVICE_MODE:-user}"
  echo
  echo "  1) user   — systemd --user + linger (веб-обновления работают штатно)"
  echo "  2) system — /etc/systemd/system unit (обновления вручную от root)"
  echo "  0) Назад"
  read -r -p "Выбор: " c || true
  case "${c:-}" in
    1) target="user" ;;
    2) target="system" ;;
    0|"") return 0 ;;
    *) warn "Нет такого пункта."; return 0 ;;
  esac
  openclaw_migrate_service_mode "$target"
}

settings_menu() {
  local c
  while :; do
    ui_menu "VERSIONS & ANSWERS" "параметры и версии стека"       "1. Wizard answers"       "2. Показать версии"       "3. Синхронизировать versions.lock"       "4. Показать answers без секретов"       "5. Сменить CRON_TZ"       ""       "0. Назад"
    ui_ask "Выбор:"; read -r -p "" c || true
    case "${c:-}" in
      1) wizard; load_answers; pause ;;
      2) versions_show; pause ;;
      3) versions_sync; pause ;;
      4) sed -E 's/^([A-Z_]*(TOKEN|KEY|PASSWORD|SECRET)[A-Z_]*)=.*/\1=<hidden>/' "$ANSWERS_FILE" 2>/dev/null || true; pause ;;
      5) CRON_TZ=""; choose_cron_tz; pause ;;
      6) echo "1 tested  2 latest"; read -r -p "Выбор [1]: " ans || true
         case "${ans:-1}" in 2) VERSION_POLICY="latest" ;; *) VERSION_POLICY="tested" ;; esac
         save_answers_var VERSION_POLICY "$VERSION_POLICY"; ok "VERSION_POLICY=${VERSION_POLICY}" ;;
      0|"") return 0 ;;
      *) warn "Нет такого пункта." ;;
    esac
  done
}

provisioning_menu() {
  local c
  while :; do
    ui_menu "PROVISIONING" "развёртывание сервера приложений" \
      "1. Базовая настройка сервера (Host)" \
      "2. Инфраструктура приложений (Caddy / Edge)" \
      "3. Установка и настройка сервисов" \
      "" \
      "0. Назад"
    ui_ask "Выбор:"; read -r -p "" c || true
    case "${c:-}" in
      1) host_menu ;;
      2) edge_menu ;;
      3) services_menu ;;
      0|"") return 0 ;;
      *) warn "Нет такого пункта." ;;
    esac
  done
}

manage_menu() {
  local c
  while :; do
    ui_menu "MANAGE" "управление установленным стеком" \
      "1. Общий статус стека" \
      "2. Состояние сервера" \
      "3. Инфраструктура и домены" \
      "4. Сервисы (OpenClaw / WPP / GhostDesk)" \
      "" \
      "0. Назад"
    ui_ask "Выбор:"; read -r -p "" c || true
    case "${c:-}" in
      1) stack_status; pause ;;
      2) host_check; pause ;;
      3) edge_menu ;;
      4) services_menu ;;
      0|"") return 0 ;;
      *) warn "Нет такого пункта." ;;
    esac
  done
}

migration_menu() {
  local c path
  while :; do
    ui_menu "OPENCLAW MIGRATION" "перенос OpenClaw между серверами" \
      "1. Экспорт с текущего сервера" \
      "2. Импорт на этот сервер" \
      "" \
      "Экспорт создаёт зашифрованный bundle:" \
      "  backup + openclaw-gateway.env + версии" \
      "Импорт восстанавливает state, env и запускает Gateway." \
      "" \
      "0. Назад"
    ui_ask "Выбор:"; read -r -p "" c || true
    case "${c:-}" in
      1)
        migration_export
        unset MIGRATION_PASSPHRASE
        pause
        ;;
      2)
        ui_ask "Путь к migration-bundle:"; read -r -p "" path || true
        if [[ -n "${path:-}" ]]; then
          MIGRATION_BUNDLE="$path"
          migration_import
          unset MIGRATION_PASSPHRASE
        else
          warn "Путь не указан."
        fi
        pause
        ;;
      0|"") return 0 ;;
      *) warn "Нет такого пункта." ;;
    esac
  done
}

maintenance_menu() {
  local c
  while :; do
    ui_menu "MAINTENANCE" "обслуживание, проверки и обновления" \
      "1. Быстрая диагностика" \
      "2. Полная диагностика" \
      "3. Security audit" \
      "4. Проверить обновления" \
      "5. План обновлений" \
      "" \
      "6. Обновить WPP вручную" \
      "7. Обновить GhostDesk вручную" \
      "8. Восстановить OpenClaw из бэкапа" \
      "9. Логи" \
      "10. Перенос OpenClaw на другой сервер" \
      "11. Обновить runtime tools + плагины" \
      "12. Режим службы OpenClaw (user/system)" \
      "13. Память: embeddings (bge-m3 / ollama / none)" \
      "" \
      "0. Назад"
    ui_ask "Выбор:"; read -r -p "" c || true
    case "${c:-}" in
      1) quick_check; pause ;;
      2) full_check; pause ;;
      3) security_audit_only; pause ;;
      4) update_check; pause ;;
      5) update_plan; pause ;;
      6) [[ -x "$WPP_UPDATE_WRAPPER" ]] && "$WPP_UPDATE_WRAPPER" || warn "WPP update wrapper не установлен."; pause ;;
      7) [[ -x "$GHOSTDESK_UPDATE_WRAPPER" ]] && "$GHOSTDESK_UPDATE_WRAPPER" || warn "GhostDesk update wrapper не установлен."; pause ;;
      8) restore_wizard_menu; pause ;;
      9) find "$STATUS_LOG_DIR" -maxdepth 1 -type f -printf '%f\n' 2>/dev/null | sort; pause ;;
      10) migration_menu ;;
      11) openclaw_runtime_update; pause ;;
      12) openclaw_service_mode_menu; pause ;;
      13) run_steps 16; pause ;;
      0|"") return 0 ;;
      *) warn "Нет такого пункта." ;;
    esac
  done
}

stack_menu() {
  local c
  while :; do
    ui_clear
    local host_mark="○" edge_mark="○" oc_mark="○" wpp_mark="○" gd_mark="○"
    systemctl is-active --quiet ufw 2>/dev/null && host_mark="✓"
    systemctl is-active --quiet caddy.service 2>/dev/null && edge_mark="✓"
    openclaw_service_is_active 2>/dev/null && oc_mark="✓"
    systemctl is-active --quiet tproxy-panel 2>/dev/null && wpp_mark="✓"
    docker ps --format '{{.Names}}' 2>/dev/null | grep -qx ghostdesk && gd_mark="✓"

    echo
    ui_top
    ui_row "  APPLICATION STACK" "${C_BOLD}${C_CYAN}"
    ui_row "  Host ${host_mark}   Edge ${edge_mark}   OpenClaw ${oc_mark}   WPP ${wpp_mark}   GhostDesk ${gd_mark}" "$C_DIM"
    ui_row "  WPP: ${ENABLE_WPP} ${UI_BULLET} GhostDesk: ${ENABLE_GHOSTDESK} ${UI_BULLET} edge: ${EDGE_MODE} ${UI_BULLET} versions: ${VERSION_POLICY}" "$C_DIM"
    ui_sep
    ui_row "  1  Provisioning — развёртывание" "$C_WHITE"
    ui_row "  2  Manage — управление" "$C_WHITE"
    ui_row "  3  Maintenance — обслуживание" "$C_WHITE"
    ui_row "  4  Settings — настройки" "$C_WHITE"
    ui_sep
    ui_row "  0  Выход" "$C_DIM"
    ui_bottom
    ui_fill_bottom
    ui_ask "Выбор:"; read -r -p "" c || true
    case "${c:-}" in
      1) provisioning_menu ;;
      2) manage_menu ;;
      3) maintenance_menu ;;
      4) settings_menu ;;
      0|q|Q|"") echo "Выход."; return 0 ;;
      *) warn "Нет такого пункта." ;;
    esac
  done
}

# =============================================================================
#  7. ЗАПУСК
# =============================================================================

detach_self() {
  (( DETACH_MODE )) || return 0
  [[ -n "${APPLICATION_STACK_CHILD:-}" ]] && return 0
  (( WIZARD_MODE )) && die "--wizard нельзя запускать с --detach: wizard должен быть интерактивным."

  if ! command -v tmux >/dev/null 2>&1; then
    APT_UPDATED=0
    apt_prepare >/dev/null 2>&1 || true
    apt-get -o DPkg::Lock::Timeout=120 install -y tmux >/dev/null 2>&1 || die "Не удалось установить tmux для --detach."
  fi

  mkdir -p "$STATUS_LOG_DIR"
  local session="application-stack-$(date +%H%M%S)"
  local -a qargs=()
  local a
  for a in "$@"; do
    [[ "$a" == "--detach" ]] || qargs+=("$(printf '%q' "$a")")
  done

  tmux new-session -d -s "$session" \
    "cd $(printf '%q' "$PWD") && APPLICATION_STACK_CHILD=1 bash $(printf '%q' "$SCRIPT_PATH") ${qargs[*]} >>$(printf '%q' "${STATUS_LOG_DIR}/run-${session}.log") 2>&1"
  ok "Запущено в tmux: ${session}"
  echo "  Подключиться: tmux attach -t ${session}"
  echo "  Статус:       bash $(printf '%q' "$SCRIPT_PATH") --status"
  echo "  Лог:          ${STATUS_LOG_DIR}/run-${session}.log"
  exit 0
}

parse_cli "$@"
setup_ui
require_root
stack_init_dirs

if (( STATUS_MODE )); then
  if (( STATUS_WATCH )); then
    status_watch
  elif (( STATUS_JSON )); then
    stack_status_json
  else
    stack_status
  fi
  exit $?
fi

if [[ -f "$ANSWERS_FILE" ]]; then
  load_answers
fi
[[ -n "${SSH_PORT:-}" ]] || SSH_PORT=$(detect_ssh_port)

if (( WIZARD_MODE )); then
  wizard
  if [[ -z "${ACTION:-}" ]] && ! (( AUTO_MODE )); then
    echo
    echo "Дальше:"
    echo "  bash $SCRIPT_PATH --install --profile ${STACK_PROFILE} --answers $ANSWERS_FILE"
    exit 0
  fi
fi

case "${ACTION:-}" in
  versions)
    versions_show
    exit 0
    ;;
  versions-sync)
    versions_sync
    exit 0
    ;;
  update-check)
    ensure_base_packages
    update_check
    exit 0
    ;;
  runtime-update)
    ensure_base_packages
    openclaw_runtime_update
    exit $?
    ;;
  mcp-oauth-guide)
    mcp_manual_oauth_guide
    exit 0
    ;;
  memory-fallback-test)
    ensure_base_packages
    memory_fallback_selftest "${2:-main}"
    exit $?
    ;;
  rerank-setup)
    ensure_base_packages
    if rerank_probe; then
      ok "Timeweb /rerank отвечает."
      register_rerank_provider
      exit $?
    fi
    warn "Timeweb /rerank не ответил — проверь модель и ключ."
    exit 1
    ;;
  env-audit)
    ensure_base_packages
    openclaw_env_audit
    exit $?
    ;;
  harden-env)
    ensure_base_packages
    openclaw_env_harden
    exit $?
    ;;
  cleanup-leftovers)
    ensure_base_packages
    openclaw_leftovers_cleanup
    exit $?
    ;;
  mcp-secret-audit)
    ensure_base_packages
    openclaw_mcp_inline_secret_audit
    exit $?
    ;;
  harden-secrets-dir)
    ensure_base_packages
    openclaw_secrets_dir_harden
    exit $?
    ;;
  old-platform-scan)
    ensure_base_packages
    openclaw_old_platform_scan
    exit $?
    ;;
  purge-old-platform)
    ensure_base_packages
    openclaw_old_platform_purge
    exit $?
    ;;
  skill-env-harden)
    ensure_base_packages
    openclaw_skill_env_harden
    exit $?
    ;;
  skills-old-platform-fix)
    ensure_base_packages
    openclaw_skills_old_platform_fix
    exit $?
    ;;
  vkusvill-health)
    ensure_base_packages
    openclaw_vkusvill_proxy_health
    exit $?
    ;;
  vkusvill-proxy-install)
    ensure_base_packages
    install_vkusvill_proxy_service
    exit $?
    ;;
  amocrm-token-check)
    ensure_base_packages
    openclaw_amocrm_token_check
    exit $?
    ;;
  config-env-check)
    ensure_base_packages
    openclaw_config_env_check
    exit $?
    ;;
  restore-env-var)
    ensure_base_packages
    openclaw_restore_env_var_from_backup "$RESTORE_ENV_VAR_NAME" "$RESTORE_ENV_VAR_PICK"
    exit $?
    ;;
  ghostdesk-token-check)
    ensure_base_packages
    ghostdesk_token_check_action
    exit $?
    ;;
  ghostdesk-token-sync)
    ensure_base_packages
    openclaw_ghostdesk_token_sync
    exit $?
    ;;
  ghostdesk-token-rotate)
    ensure_base_packages
    openclaw_ghostdesk_token_rotate
    exit $?
    ;;
  ghostdesk-token-status)
    ensure_base_packages
    openclaw_ghostdesk_token_status
    exit $?
    ;;
  backup-env-init)
    ensure_base_packages
    backup_env_init
    exit $?
    ;;
  backup-env-check)
    ensure_base_packages
    backup_env_check
    exit $?
    ;;
  backup-passphrase-set)
    ensure_base_packages
    backup_passphrase_set
    exit $?
    ;;
  backup-passphrase-generate)
    ensure_base_packages
    backup_passphrase_generate
    exit $?
    ;;
  backup-passphrase-show)
    ensure_base_packages
    backup_passphrase_show
    exit $?
    ;;
  backup-passphrase-verify)
    ensure_base_packages
    backup_passphrase_verify "${2:-}"
    exit $?
    ;;
  backup-s3-run)
    ensure_base_packages
    backup_s3_run "${PASSTHRU_ARGS[@]}"
    exit $?
    ;;
  backup-s3-schedule)
    ensure_base_packages
    backup_s3_schedule
    exit $?
    ;;
  backup-s3-list)
    ensure_base_packages
    backup_s3_run --list-runs
    exit $?
    ;;
  backup-s3-prune)
    ensure_base_packages
    backup_s3_prune "${PASSTHRU_ARGS[@]}"
    exit $?
    ;;
  ghostdesk-token-recover)
    ensure_base_packages
    openclaw_ghostdesk_token_recover
    exit $?
    ;;
  env-perms-check)
    ensure_base_packages
    openclaw_env_permissions_check
    exit $?
    ;;
  service-mode)
    ensure_base_packages
    openclaw_migrate_service_mode "$OPENCLAW_SERVICE_MODE_CLI"
    exit $?
    ;;
  update-plan)
    update_plan
    exit 0
    ;;
  migrate-export)
    ensure_base_packages
    migration_export
    exit $?
    ;;
  migrate-import)
    ensure_base_packages
    migration_import
    exit $?
    ;;
  restore-s3-inspect)
    ensure_base_packages
    restore_s3_inspect "${RESTORE_S3_INSPECT_PATH:-}"
    exit $?
    ;;
  restore-s3-cleanup)
    ensure_base_packages
    restore_s3_cleanup
    exit $?
    ;;
  host)
    ensure_base_packages
    choose_cron_tz
    preflight_check
    run_steps 1
    exit $?
    ;;
  edge)
    ensure_base_packages
    install_standalone_caddy
    exit $?
    ;;
esac

if [[ "${RESTORE_MODE:-none}" != "none" ]]; then
  [[ -f "$ANSWERS_FILE" ]] && load_answers
  ensure_base_packages
  if [[ "$RESTORE_MODE" == "s3" ]]; then
    restore_s3
  else
    restore_openclaw
  fi
  exit $?
fi

if [[ "${ACTION:-}" == "install" ]] || { (( AUTO_MODE )) && [[ -z "${AUTO_STEPS:-}" ]]; }; then
  load_answers
  [[ -n "${CRON_TZ:-}" ]] || CRON_TZ="Europe/Moscow"
  detach_self "$@"
  ensure_base_packages
  choose_cron_tz
  preflight_check
  stack_install_profile
  exit $?
fi

if (( AUTO_MODE )) && [[ -n "${AUTO_STEPS:-}" ]]; then
  # Совместимость с пошаговым режимом для отладки
  load_answers
  [[ -n "${CRON_TZ:-}" ]] || CRON_TZ="Europe/Moscow"
  steps="$AUTO_STEPS"
  for n in $steps; do ensure_answers_for_step "$n" || exit 1; done
  status_set_mode auto
  detach_self "$@"
  ensure_base_packages
  choose_cron_tz
  preflight_check
  run_steps $steps
  exit $?
fi

if [[ -z "${TMUX:-}" && -z "${STY:-}" ]]; then
  warn "Для долгих операций используй tmux: tmux new -s application-stack"
  warn "Или запускай --install --detach."
fi

ensure_base_packages
choose_cron_tz
preflight_check
ui_alt_enter
stack_menu
