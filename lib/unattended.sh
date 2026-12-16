#!/usr/bin/env bash
# Неинтерактивная установка: облака (cloud-init), CI, автотесты.
# Все ответы берутся из окружения или answers-файла — вопросов не задаём.

ua_log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
ua_die() { printf '✗ %s\n' "$*" >&2; exit 1; }

# Читает answers-файл (KEY=VALUE) в окружение, не перетирая уже заданное.
ua_load_answers() {
  local f="${1:-}"
  [[ -n "$f" ]] || return 0
  [[ -r "$f" ]] || ua_die "answers-файл не читается: $f"
  local k v
  while IFS='=' read -r k v; do
    k="${k%%[[:space:]]*}"; k="${k#export }"
    [[ "$k" =~ ^[A-Z_][A-Z0-9_]*$ ]] || continue
    v="${v%\"}"; v="${v#\"}"
    [[ -n "${!k:-}" ]] || export "$k=$v"
  done < <(grep -vE '^\s*(#|$)' "$f" 2>/dev/null || true)
}

# Проверяет обязательные переменные.
ua_require() {
  local missing=()
  local v
  for v in "$@"; do [[ -n "${!v:-}" ]] || missing+=("$v"); done
  if (( ${#missing[@]} > 0 )); then
    ua_die "не заданы переменные: ${missing[*]}"
  fi
}

# Профили облаков: какие сервисы ставить и с какими значениями по умолчанию.
ua_apply_preset() {
  local p="${APPSTACK_PRESET:-}"
  case "$p" in
    minimal)
      : "${APPSTACK_SERVICES:=edge}"
      : "${AI_KEY:?AI_KEY обязателен для профиля minimal}"
      ;;
    ai)
      : "${APPSTACK_SERVICES:=packages edge harden docker openclaw memory search models stt tts ghostdesk}"
      ;;
    full)
      : "${APPSTACK_SERVICES:=packages edge harden docker openclaw memory search models stt tts ghostdesk n8n searxng ollama hermes backup}"
      ;;
    ""|custom)
      # custom: берём ровно то, что передал пользователь; дефолт только если пусто
      : "${APPSTACK_SERVICES:=packages edge harden docker openclaw}"
      ;;
    *)
      ua_die "неизвестный профиль APPSTACK_PRESET=$p (minimal|ai|full|custom)"
      ;;
  esac
  export APPSTACK_SERVICES
}

# Записывает профиль (домен, email) из переменных.
ua_write_profile() {
  local f=/etc/appstack/profile.yaml
  mkdir -p /etc/appstack
  {
    echo "profile:"
    echo "  server:"
    echo "    domain: ${APPSTACK_DOMAIN:-}"
    echo "    email: ${APPSTACK_EMAIL:-}"
  } > "$f"
  chmod 600 "$f"
}

# Записывает секреты из переменных <NAME>_KEY / <NAME>_TOKEN.
ua_write_secrets() {
  local f=/etc/appstack/secrets.yaml
  mkdir -p /etc/appstack
  : > "$f"
  chmod 600 "$f"
  local v name
  for v in AI_KEY TELEGRAM_BOT_TOKEN S3_ACCESS_KEY S3_SECRET_KEY RESTIC_PASSWORD; do
    name="${!v:-}"
    if [[ -n "$name" ]]; then
      printf '%s: %s\n' "$v" "$name" >> "$f" || true
    fi
  done
  return 0
}

# Точка входа: unattended-установка.
ua_run() {
  ua_log "AppStack: неинтерактивная установка"
  mkdir -p /tmp/appstack-engine
  ua_load_answers "${APPSTACK_ANSWERS:-}"
  ua_apply_preset
  ua_write_profile
  ua_write_secrets
  ua_log "профиль: ${APPSTACK_PRESET:-custom}"
  ua_log "сервисы: ${APPSTACK_SERVICES}"
  [[ -n "${APPSTACK_DOMAIN:-}" ]] && ua_log "домен: ${APPSTACK_DOMAIN}"
  # передаём выбор движку (каталог должен существовать ДО записи selected)
  mkdir -p /tmp/appstack-engine
  printf '%s\n' ${APPSTACK_SERVICES} > /tmp/appstack-engine/selected
  rm -f /tmp/appstack-engine/status /tmp/appstack-engine/done /tmp/appstack-engine/errors /tmp/appstack-engine/stopped
  local rc=0
  bash "${APPSTACK_ROOT}/install/ui/engine.sh" || rc=$?
  if [[ -s /tmp/appstack-engine/errors ]]; then
    ua_log "ошибки: $(tr '\n' ' ' < /tmp/appstack-engine/errors)"
    return 1
  fi
  ua_log "готово: $(tr '\n' ' ' < /tmp/appstack-engine/done 2>/dev/null)"
  return "$rc"
}
