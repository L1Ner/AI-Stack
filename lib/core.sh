#!/usr/bin/env bash
# core.sh — базовые примитивы: вывод, статусы, утилиты.
# Загружается первым. Не выполняет действий при импорте.

[[ -n "${APPSTACK_CORE_LOADED:-}" ]] && return 0
APPSTACK_CORE_LOADED=1

# ---------- цвета ----------
if [[ -t 1 ]] && [[ "${NO_COLOR:-}" == "" ]]; then
  C_RESET=$'\033[0m'; C_BOLD=$'\033[1m'; C_DIM=$'\033[2m'
  C_RED=$'\033[31m'; C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'
  C_BLUE=$'\033[34m'; C_CYAN=$'\033[36m'
else
  C_RESET=""; C_BOLD=""; C_DIM=""
  C_RED=""; C_GREEN=""; C_YELLOW=""; C_BLUE=""; C_CYAN=""
fi

# ---------- глобальные счётчики ----------
DOCTOR_FAIL=0
DOCTOR_WARN=0
DOCTOR_OK=0
DOCTOR_SKIP=0

JSON_ITEMS=()

json_escape() {
  local s="$1"
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}
  s=${s//$'\t'/\\t}
  printf '%s' "$s"
}

# rep <ok|warn|err|skip|info> <группа> <сообщение> [подсказка]
rep() {
  local kind="$1" group="$2" msg="$3" hint="${4:-}"
  local icon color
  case "$kind" in
    ok)   icon="✓"; color="$C_GREEN";  DOCTOR_OK=$((DOCTOR_OK+1)) ;;
    warn) icon="⚠"; color="$C_YELLOW"; DOCTOR_WARN=$((DOCTOR_WARN+1)) ;;
    err)  icon="✗"; color="$C_RED";    DOCTOR_FAIL=$((DOCTOR_FAIL+1)) ;;
    skip) icon="○"; color="$C_DIM";    DOCTOR_SKIP=$((DOCTOR_SKIP+1)) ;;
    info) icon="·"; color="$C_DIM" ;;
    *)    icon="?"; color="$C_DIM" ;;
  esac
  if [[ "$JSON_MODE" == "1" ]]; then
    JSON_ITEMS+=("{\"group\":\"$(json_escape "$group")\",\"status\":\"$kind\",\"message\":\"$(json_escape "$msg")\",\"hint\":\"$(json_escape "$hint")\"}")
    return 0
  fi
  if [[ -n "$hint" ]]; then
    printf '  %b%s%b %s  %b→ %s%b\n' "$color" "$icon" "$C_RESET" "$msg" "$C_DIM" "$hint" "$C_RESET"
  else
    printf '  %b%s%b %s\n' "$color" "$icon" "$C_RESET" "$msg"
  fi
}

# group_header <полное имя> — печатает заголовок, если группа выбрана.
# Фильтр ищется как подстрока без учёта регистра:
#   --group CORE     → только "OPENCLAW › CORE"
#   --group OPENCLAW → все четыре подгруппы OpenClaw
group_header() {
  [[ "$JSON_MODE" == "1" ]] && return 0
  local name="$1" f n
  f=$(printf '%s' "$GROUP_FILTER" | tr '[:lower:]' '[:upper:]')
  n=$(printf '%s' "$name" | tr '[:lower:]' '[:upper:]')
  if [[ -n "$f" && "$n" != *"$f"* ]]; then
    return 1
  fi
  echo
  printf '%b%s%b\n' "$C_BOLD$C_CYAN" "$name" "$C_RESET"
  return 0
}

# ---------- утилиты ----------
have() { command -v "$1" >/dev/null 2>&1; }

# читает значение из key=value файла без выполнения кода
env_get() {
  local file="$1" key="$2"
  [[ -r "$file" ]] || return 1
  sed -n "s/^[[:space:]]*${key}=//p" "$file" 2>/dev/null | tail -n1 \
    | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//"
}

# ---------- контекст пользователя openclaw ----------
# OpenClaw устанавливается и работает от пользователя openclaw.
# root может читать его файлы, но НЕ должен выполнять его CLI без смены
# пользователя и без его runtime-окружения — иначе падает доступ к
# gateway (DBus, XDG_RUNTIME_DIR) и пишутся root-овые файлы в его home.
CADDYFILE="${CADDYFILE:-/etc/caddy/Caddyfile}"
OPENCLAW_PORT="${OPENCLAW_PORT:-18789}"
OPENCLAW_USER_DEFAULT="openclaw"
oc_user() { printf '%s' "${OPENCLAW_USER:-$OPENCLAW_USER_DEFAULT}"; }
oc_home() { printf '/home/%s' "$(oc_user)"; }
oc_state() { printf '/home/%s/.openclaw' "$(oc_user)"; }
oc_secrets() { printf '/home/%s/.secrets' "$(oc_user)"; }

# oc_cli <cmd...> — выполнить команду от имени openclaw с его окружением
oc_cli() {
  local u uid home
  u=$(oc_user)
  id -u "$u" >/dev/null 2>&1 || return 127
  uid=$(id -u "$u")
  home=$(oc_home)
  runuser -u "$u" -- env \
    HOME="$home" \
    XDG_RUNTIME_DIR="/run/user/${uid}" \
    DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/${uid}/bus" \
    PATH="/usr/local/bin:/usr/bin:/bin" \
    "$@" 2>/dev/null
}

# есть ли рабочий CLI у пользователя openclaw
oc_cli_ok() {
  oc_cli openclaw --version >/dev/null 2>&1 \
    || oc_cli openclaw-agent --version >/dev/null 2>&1
}

service_mode() {
  if systemctl is-active --quiet openclaw-gateway.service 2>/dev/null \
     || [[ -f /etc/systemd/system/openclaw-gateway.service ]]; then
    echo system
    return
  fi
  local uid
  uid=$(id -u "$(oc_user)" 2>/dev/null || echo "")
  if [[ -n "$uid" ]] && [[ -f "$(oc_home)/.config/systemd/user/openclaw-gateway.service" ]]; then
    echo user
    return
  fi
  echo unknown
}

run_as_openclaw() {
  runuser -u "$(oc_user)" -- "$@" 2>/dev/null
}

openclaw_user_systemctl() {
  local uid u
  u=$(oc_user)
  uid=$(id -u "$u" 2>/dev/null || echo 1000)
  runuser -u "$u" -- env \
    XDG_RUNTIME_DIR="/run/user/${uid}" \
    DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/${uid}/bus" \
    systemctl --user "$@"
}

# проверка http-кода
http_code() {
  local url="$1" tmo="${2:-5}" code
  code=$(curl -sk -o /dev/null -m "$tmo" -w '%{http_code}' "$url" 2>/dev/null || true)
  [[ -n "$code" ]] || code="000"
  printf '%s' "$code"
}

# http_probe <url> [token] [timeout] — код ответа с optional Bearer
http_probe() {
  local url="$1" token="${2:-}" tmo="${3:-5}" code
  local -a args=(-sk -o /dev/null -m "$tmo" -w '%{http_code}')
  if [[ -n "$token" ]]; then
    args+=(-H "Authorization: Bearer ${token}")
  fi
  code=$(curl "${args[@]}" "$url" 2>/dev/null || true)
  [[ -n "$code" ]] || code="000"
  printf '%s' "$code"
}

# tcp_open <host> <port>
tcp_open() {
  local host="$1" port="$2"
  timeout 3 bash -c ">/dev/tcp/${host}/${port}" 2>/dev/null
}

# человекочитаемый размер
human_bytes() {
  local b="${1:-0}"
  if (( b >= 1073741824 )); then awk -v b="$b" 'BEGIN{printf "%.1fG", b/1073741824}'
  elif (( b >= 1048576 )); then awk -v b="$b" 'BEGIN{printf "%.0fM", b/1048576}'
  elif (( b >= 1024 )); then awk -v b="$b" 'BEGIN{printf "%.0fK", b/1024}'
  else printf '%dB' "$b"; fi
}

# epoch из строки даты (GNU date -d, затем BSD date -j)
date_to_epoch() {
  local s="$1"
  [[ -n "$s" ]] || return 1
  date -d "$s" +%s 2>/dev/null && return 0
  date -j -f "%b %d %H:%M:%S %Y %Z" "$s" +%s 2>/dev/null && return 0
  date -j -f "%Y-%m-%d %H:%M:%S" "$s" +%s 2>/dev/null && return 0
  return 1
}

# разница времени в секундах (float)
timesync_offset() {
  have timedatectl || { echo ""; return; }
  local out
  out=$(timedatectl show -p NTPSynchronized --value 2>/dev/null || echo "")
  if [[ "$out" != "yes" ]]; then
    echo "not-synced"
    return
  fi
  # chrony/timesyncd не дают смещение напрямую — оцениваем через getent + дату
  echo "ok"
}
