#!/usr/bin/env bash
# Preflight (R7): проверка доступности критичного минимума хостов
# ДО установки. Не блокирует — предупреждает и даёт решить.
#
#   aistack preflight                     всё по текущей конфигурации
#   aistack preflight --provider routerai
#   aistack preflight --s3 https://s3.twcstorage.ru
#   aistack preflight --profile ai        хосты для профиля
#   aistack preflight --json

PF_TIMEOUT="${AISTACK_PF_TIMEOUT:-8}"
PF_QUIET=0
PF_ETC="${AISTACK_ETC:-/etc/aistack}"
PF_RESULTS=()      # "status|host|what|hint"
PF_FAIL=0
PF_WARN=0

# pf_out <строка...> — печатает, если не тихий режим
pf_out() { (( PF_QUIET )) && return 0; printf '%s\n' "$*"; }

# ── низкоуровневые проверки ────────────────────────────────────────
pf_dns() {  # pf_dns <host> → 0 если резолвится
  local h="$1"
  getent hosts "$h" >/dev/null 2>&1 && return 0
  python3 -c "import socket,sys; socket.getaddrinfo(sys.argv[1],443)" "$h" >/dev/null 2>&1
}

pf_tcp() {  # pf_tcp <host> [port] → 0 если TCP открыт (IPv4 first)
  local h="$1" p="${2:-443}" ip
  # getent hosts может отдать IPv6 первым — /dev/tcp по нему виснет.
  # Берём IPv4 через getent ahostsv4, иначе — хост как есть.
  ip=$(getent ahostsv4 "$h" 2>/dev/null | awk '{print $1; exit}')
  [[ -n "$ip" ]] || ip="$h"
  timeout "$PF_TIMEOUT" bash -c "cat < /dev/null > /dev/tcp/$ip/$p" 2>/dev/null
}

# pf_http <url> — HTTP-код (000 при ошибке)
pf_http() {
  local url="$1"
  curl -s -o /dev/null -w '%{http_code}' --max-time "$PF_TIMEOUT" "$url" 2>/dev/null || echo "000"
}

# pf_check <host> <что> <обязателен:1|0> [порт] [подсказка]
pf_check() {
  local host="$1" what="$2" required="${3:-1}" port="${4:-443}" hint="${5:-}"
  local st="✗" note="$hint"
  if ! pf_dns "$host"; then
    note="DNS не резолвится${hint:+ · $hint}"
  elif ! pf_tcp "$host" "$port"; then
    note="TCP $port закрыт${hint:+ · $hint}"
  else
    st="✓"; note=""
  fi
  if [[ "$st" == "✓" ]]; then
    pf_out "$(printf '  %s %-28s %s' "$st" "$host" "$what")"
  elif [[ "$required" == "1" ]]; then
    pf_out "$(printf '  %s %-28s %s  → %s' "$st" "$host" "$what" "$note")"
    PF_FAIL=$((PF_FAIL+1))
  else
    pf_out "$(printf '  ⚠ %-28s %s  → %s' "$host" "$what" "$note")"
    PF_WARN=$((PF_WARN+1))
    st="⚠"
  fi
  PF_RESULTS+=("$st|$host|$what|$note")
}

# ── провайдер: HTTP /models ────────────────────────────────────────
pf_provider() {
  local pid="${1:?провайдер}"
  local root="${AISTACK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
  local f="$root/providers.d/$pid.json" base=""
  if [[ -r "$f" ]]; then
    base=$(python3 -c "import json;print(json.load(open('$f')).get('baseUrl',''))" 2>/dev/null)
  fi
  if [[ -z "$base" ]]; then
    pf_out "  ⚠ провайдер $pid: не найден в providers.d"
    PF_RESULTS+=("⚠|$pid|провайдер|не найден в providers.d"); PF_WARN=$((PF_WARN+1)); return 0
  fi
  local host; host=$(printf '%s' "$base" | sed -E 's#^https?://##; s#/.*$##')
  if ! pf_dns "$host"; then
    pf_out "  ✗ $host — провайдер $pid → DNS не резолвится"
    PF_RESULTS+=("✗|$host|провайдер $pid|DNS не резолвится"); PF_FAIL=$((PF_FAIL+1)); return 1
  fi
  local code; code=$(pf_http "${base%/}/models")
  case "$code" in
    200|401|403)
      pf_out "  ✓ $host — провайдер $pid (HTTP $code)"
      PF_RESULTS+=("✓|$host|провайдер $pid|HTTP $code") ;;
    000)
      pf_out "  ✗ $host — провайдер $pid → нет ответа"
      PF_RESULTS+=("✗|$host|провайдер $pid|нет ответа"); PF_FAIL=$((PF_FAIL+1)) ;;
    *)
      pf_out "  ⚠ $host — провайдер $pid → HTTP $code"
      PF_RESULTS+=("⚠|$host|провайдер $pid|HTTP $code"); PF_WARN=$((PF_WARN+1)) ;;
  esac
}

# ── S3 endpoint ────────────────────────────────────────────────────
pf_s3() {  # pf_s3 <endpoint-url>
  local ep="${1:?endpoint}" host
  host=$(printf '%s' "$ep" | sed -E 's#^https?://##; s#/.*$##')
  [[ -z "$host" ]] && return 1
  if pf_tcp "$host" 443; then
    pf_out "  ✓ $host — S3 endpoint"
    PF_RESULTS+=("✓|$host|S3|TCP 443")
  else
    pf_out "  ✗ $host — S3 endpoint → TCP 443 закрыт (проверьте whitelist IP)"
    PF_RESULTS+=("✗|$host|S3|TCP 443 закрыт"); PF_FAIL=$((PF_FAIL+1))
  fi
}

# ── определить, что нужно по конфигурации ──────────────────────────
pf_need() {  # pf_need <сервис> → 0 если сервис выбран/установлен
  local id="$1"
  if [[ -r "$PF_ETC/selected.list" ]] && grep -qx "$id" "$PF_ETC/selected.list" 2>/dev/null; then return 0; fi
  if [[ -r /tmp/aistack-engine/selected ]] && grep -qx "$id" /tmp/aistack-engine/selected 2>/dev/null; then return 0; fi
  # из профиля (profile.yaml services:)
  if [[ -r "$PF_ETC/profile.yaml" ]] && grep -qE "^[[:space:]]*- ${id}$" "$PF_ETC/profile.yaml" 2>/dev/null; then return 0; fi
  return 1
}

pf_detect_provider() {
  local cfg="${OPENCLAW_HOME:-/home/openclaw}/.openclaw/openclaw.json"
  [[ -r "$cfg" ]] || return 1
  python3 - "$cfg" <<'PYEOF' 2>/dev/null
import json, sys
try:
    d = json.load(open(sys.argv[1]))
    a = d.get('agents', {}).get('defaults', {}) or {}
    primary = ((a.get('model') or {}).get('primary') or '')
    if primary:
        print(primary.split('/')[0]); sys.exit(0)
    p = d.get('models', {}).get('providers') or {}
    for pid in p:
        if pid in ('ollama-fallback', 'rerank', 'groq'):
            continue
        print(pid); break
except Exception:
    pass
PYEOF
}

pf_detect_s3() {
  local f="$PF_ETC/secrets.yaml"
  [[ -r "$f" ]] || return 1
  sed -n 's/^S3_ENDPOINT:[[:space:]]*//p' "$f" | head -1 | tr -d '"'
}

# ── главная: pf_run [опции] ────────────────────────────────────────
pf_run() {
  local json=0 profile="" provider="" s3="" quiet=0
  PF_QUIET=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --json) json=1; PF_QUIET=1; shift ;;
      --profile) profile="${2:-}"; shift 2 ;;
      --provider) provider="${2:-}"; shift 2 ;;
      --s3) s3="${2:-}"; shift 2 ;;
      --quiet) quiet=1; PF_QUIET=1; shift ;;
      *) printf 'неизвестный аргумент: %s\n' "$1" >&2; return 2 ;;
    esac
  done

  PF_RESULTS=(); PF_FAIL=0; PF_WARN=0

  # ── набор проверок ──
  local need_pkgs=0 need_docker=0 need_models=0 need_tg=0 need_s3=0
  if [[ -n "$profile" ]]; then
    case "$profile" in
      minimal) need_pkgs=1 ;;
      ai)      need_pkgs=1; need_docker=1; need_models=1; need_tg=1 ;;
      full)    need_pkgs=1; need_docker=1; need_models=1; need_tg=1; need_s3=1 ;;
      custom)  need_pkgs=1; need_docker=1; need_models=1; need_tg=1 ;;
    esac
  else
    # по факту конфигурации
    need_pkgs=1; need_docker=1
    [[ -n "$provider" ]] || provider=$(pf_detect_provider || true)
    [[ -n "$provider" ]] && need_models=1
    [[ -r "$PF_ETC/secrets.yaml" ]] && grep -q '^TELEGRAM_BOT_TOKEN:' "$PF_ETC/secrets.yaml" 2>/dev/null && need_tg=1
    [[ -n "$s3" ]] || s3=$(pf_detect_s3 || true)
    [[ -n "$s3" ]] && need_s3=1
  fi
  [[ -n "$provider" ]] && [[ "$need_models" == "1" || -n "$provider" ]] && need_models=1
  [[ -n "$s3" ]] && need_s3=1

  pf_out 'Preflight: критичный минимум хостов'
  pf_out ''

  # GitHub — всегда
  pf_out '  Релизы и установка:'
  pf_check github.com "GitHub (релизы)" 1 443 "нужен для install.sh"
  pf_check raw.githubusercontent.com "GitHub raw" 0 443

  if (( need_pkgs )); then
    pf_out '  Пакеты:'
    # определяем ОС
    local osid=""; [[ -r /etc/os-release ]] && osid=$(. /etc/os-release 2>/dev/null; echo "${ID:-}")
    case "$osid" in
      debian) pf_check deb.debian.org "репозиторий Debian" 1 80 ;;
      ubuntu) pf_check archive.ubuntu.com "репозиторий Ubuntu" 1 80 ;;
      *)      pf_check deb.debian.org "репозиторий Debian" 0 80 ;;
    esac
  fi

  if (( need_docker )); then
    pf_out '  Docker:'
    pf_check registry-1.docker.io "Docker Hub" 0 443
  fi

  if (( need_models )) && [[ -n "$provider" ]]; then
    pf_out '  Провайдер моделей:'
    pf_provider "$provider"
  fi

  if (( need_tg )); then
    pf_out '  Telegram:'
    pf_check api.telegram.org "Telegram Bot API" 0 443
  fi

  if (( need_s3 )) && [[ -n "$s3" ]]; then
    pf_out '  Бэкап:'
    pf_s3 "$s3"
  fi

  # ── вывод ──
  if (( json )); then
    printf '['
    local i=0 r st host what note
    for r in "${PF_RESULTS[@]}"; do
      IFS='|' read -r st host what note <<< "$r"
      (( i > 0 )) && printf ','
      printf '{"status":"%s","host":"%s","what":"%s","note":"%s"}' "$st" "$host" "$what" "$note"
      i=$((i+1))
    done
    printf ']\n'
  else
    printf '\n'
    if (( PF_FAIL == 0 )); then
      printf '✓ критичные хосты доступны'
      (( PF_WARN > 0 )) && printf ' (предупреждений: %s)' "$PF_WARN"
      printf '\n'
    else
      printf '✗ недоступно хостов: %s' "$PF_FAIL"
      (( PF_WARN > 0 )) && printf ' · предупреждений: %s' "$PF_WARN"
      printf '\n'
    fi
  fi
  (( PF_FAIL == 0 )) && return 0 || return 1
}

# pf_gate [опции] — быстрая проверка перед установкой (интерактивно)
# Возвращает 0 — продолжать, 1 — отказаться.
pf_gate() {
  if pf_run "$@" --quiet >/dev/null 2>&1; then
    return 0
  fi
  printf '\n   ⚠ Часть хостов недоступна:\n'
  pf_run "$@" 2>/dev/null | grep -E '✗|⚠' | sed 's/^/   /'
  printf '\n   Продолжить установку всё равно? (y/N) '
  local a; IFS= read -r a || a=""
  [[ "$a" == "y" || "$a" == "Y" ]]
}
