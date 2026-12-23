#!/usr/bin/env bash
# core.sh — базовые примитивы: вывод, статусы, утилиты.
# Загружается первым. Не выполняет действий при импорте.

[[ -n "${AISTACK_CORE_LOADED:-}" ]] && return 0
AISTACK_CORE_LOADED=1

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
# R10: проблемы с приоритетами — "приоритет|группа|сообщение|подсказка"
#   crit  — ✗ КРИТИЧНО  (err)
#   imp   — ⚠ ВАЖНО     (warn)
#   minor — ○ МЕЛОЧЬ    (skip/info)
DOCTOR_PROBLEMS=()

# ---------- переносимые утилиты (GNU vs BSD/macOS) ----------
# mtime файла (epoch): GNU stat -c %Y, BSD stat -f %m
file_mtime() {
  local f="$1"
  stat -c %Y "$f" 2>/dev/null && return 0
  stat -f %m "$f" 2>/dev/null && return 0
  echo 0
}
# размер файла в байтах: GNU stat -c%s, BSD stat -f%z
file_size() {
  local f="$1"
  stat -c%s "$f" 2>/dev/null && return 0
  stat -f%z "$f" 2>/dev/null && return 0
  echo 0
}
# sed -i переносимо: GNU `sed -i`, BSD `sed -i ''`
sed_i() {
  local expr="$1" file="$2"
  if sed --version >/dev/null 2>&1; then sed -i "$expr" "$file"; else sed -i '' "$expr" "$file"; fi
}

# ---------- переносимые «ассоциативные массивы» (bash 3.2 не знает declare -A) ----------
# Имена переменных: <массив>__<ключ с заменой не-алфанумерики на _>.
#   aa_set CHOSEN web-search 1
#   aa_get CHOSEN web-search 0      → значение или default
#   aa_has CHOSEN web-search        → 0 если ключ есть
_aa_var() { printf '%s__%s' "$1" "$(printf '%s' "$2" | sed 's/[^A-Za-z0-9_]/_/g')"; }
aa_set() { local _v; _v=$(_aa_var "$1" "$2"); printf -v "$_v" '%s' "$3"; }
aa_has() { local _v; _v=$(_aa_var "$1" "$2"); [[ -n "${!_v+x}" ]]; }
aa_get() { local _v; _v=$(_aa_var "$1" "$2"); local _d="${3:-}"; printf '%s' "${!_v:-$_d}"; }
aa_del() { local _v; _v=$(_aa_var "$1" "$2"); unset "$_v" 2>/dev/null || true; }

# ---------- платформа и путь к конфигу OpenClaw ----------
is_macos() { [[ "$(uname -s 2>/dev/null)" == "Darwin" ]]; }

# Путь к openclaw.json: AISTACK_OC_JSON → OPENCLAW_HOME → /home/openclaw (Linux)
# → $HOME/.openclaw (macOS / локальный запуск).
oc_json_path() {
  if [[ -n "${AISTACK_OC_JSON:-}" ]]; then printf '%s' "$AISTACK_OC_JSON"; return 0; fi
  if [[ -n "${OPENCLAW_HOME:-}" ]]; then printf '%s/.openclaw/openclaw.json' "$OPENCLAW_HOME"; return 0; fi
  if [[ -r /home/openclaw/.openclaw/openclaw.json ]]; then
    printf '%s' /home/openclaw/.openclaw/openclaw.json; return 0
  fi
  printf '%s/.openclaw/openclaw.json' "${HOME:-$PWD}"
}

# Каталог состояния OpenClaw (где state/openclaw.sqlite)
oc_state_dir() {
  if [[ -n "${OPENCLAW_HOME:-}" ]]; then printf '%s/.openclaw/state' "$OPENCLAW_HOME"; return 0; fi
  if [[ -d /home/openclaw/.openclaw/state ]]; then printf '%s' /home/openclaw/.openclaw/state; return 0; fi
  printf '%s/.openclaw/state' "${HOME:-$PWD}"
}

# ---------- регистр строк (переносимо: bash 3.2 не знает ${x^^} / ${x,,}) ----------
up() { printf '%s' "${1:-}" | tr '[:lower:]' '[:upper:]'; }
lo() { printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]'; }

json_escape() {
  local s="$1"
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}
  s=${s//$'\t'/\\t}
  printf '%s' "$s"
}

# rep <ok|warn|err|skip|info> <группа> <сообщение> [подсказка]
# R10: приоритет по типу проверки (можно переопределить 5-м аргументом rep)
rep_priority() {
  case "${1:-}" in
    crit|imp|minor) printf '%s' "$1"; return 0 ;;
  esac
  case "${2:-}" in
    err)  printf 'crit' ;;
    warn) printf 'imp' ;;
    *)    printf 'minor' ;;
  esac
}

rep() {
  local kind="$1" group="$2" msg="$3" hint="${4:-}" prio_arg="${5:-}"
  local icon color prio
  prio=$(rep_priority "$prio_arg" "$kind")
  case "$kind" in
    ok)   icon="✓"; color="$C_GREEN";  DOCTOR_OK=$((DOCTOR_OK+1)) ;;
    warn) icon="⚠"; color="$C_YELLOW"; DOCTOR_WARN=$((DOCTOR_WARN+1)) ;;
    err)  icon="✗"; color="$C_RED";    DOCTOR_FAIL=$((DOCTOR_FAIL+1)) ;;
    skip) icon="○"; color="$C_DIM";    DOCTOR_SKIP=$((DOCTOR_SKIP+1)) ;;
    info) icon="·"; color="$C_DIM" ;;
    *)    icon="?"; color="$C_DIM" ;;
  esac
  # проблемы (err/warn) — в сводку «что сломано и почему»
  if [[ "$kind" == "err" || "$kind" == "warn" ]]; then
    DOCTOR_PROBLEMS+=("${prio}|${group}|${msg}|${hint}")
  fi
  if [[ "$JSON_MODE" == "1" ]]; then
    JSON_ITEMS+=("{\"group\":\"$(json_escape "$group")\",\"status\":\"$kind\",\"priority\":\"$prio\",\"message\":\"$(json_escape "$msg")\",\"hint\":\"$(json_escape "$hint")\"}")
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
oc_home() {
  local d; d=$(oc_state); printf '%s' "${d%/.openclaw}"
}
oc_state() {
  # Linux: /home/openclaw/.openclaw · macOS: $HOME/.openclaw
  local d; d=$(oc_state_dir 2>/dev/null || printf '/home/openclaw/.openclaw/state')
  printf '%s' "${d%/state}"
}
# oc_cli определён в lib/oc.sh — он запускает ИМЕННО ту версию OpenClaw,
# которой пользуется пользователь (git-install), а не root-овскую /opt/openclaw.
# Здесь оставляем только проверку доступности.

# есть ли рабочий CLI у пользователя openclaw
oc_cli_ok() {
  oc_cli --version >/dev/null 2>&1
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
  code=$(curl ${args[@]+"${args[@]}"} "$url" 2>/dev/null || true)
  [[ -n "$code" ]] || code="000"
  printf '%s' "$code"
}

# tcp_open <host> <port>
tcp_open() {
  local host="$1" port="$2"
  timeout 3 bash -c ">/dev/tcp/${host}/${port}" 2>/dev/null
}

# человекочитаемый размер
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