#!/usr/bin/env bash
# Рабочие окружения агента. Включить можно несколько одновременно —
# конфликта между ними нет (у агента может быть и встроенный браузер,
# и GhostDesk, и Obscura, и Hermes-стол).
#
#   builtin   — встроенный браузер OpenClaw (плагин browser: Chromium/Chrome)
#   obscura   — лёгкий браузер на Rust через MCP (32 МБ, без Chromium)
#   ghostdesk — полный рабочий стол по VNC + MCP (клик, окна, приложения)
#   hermes    — отдельный стол Hermes (Xvnc + cua-driver + Chromium)
#
# Состояние не хранится в «одном выборе»: оно вычисляется по факту
# (плагин browser, запущенные контейнеры/процессы).

dk_env=/etc/aistack/browser.env

# ── состояние каждого окружения ────────────────────────────────────
dk_builtin_on() {
  python3 - "$(oc_state)/openclaw.json" <<'PY' 2>/dev/null
import json,sys
try:
    d=json.load(open(sys.argv[1]))
except Exception:
    sys.exit(1)
p=(d.get('plugins') or {})
allow=[x for x in (p.get('allow') or []) if isinstance(x,str)]
ent=((p.get('entries') or {}).get('browser') or {})
ok = ('browser' in allow) and (ent.get('enabled') is not False)
sys.exit(0 if ok else 1)
PY
}
dk_ghostdesk_on() {
  [[ "$(docker inspect ghostdesk --format '{{.State.Status}}' 2>/dev/null)" == "running" ]]
}
dk_hermes_on() {
  [[ "$(docker inspect hermes --format '{{.State.Status}}' 2>/dev/null)" == "running" ]]
}
dk_obscura_on() {
  pgrep -f 'obscura mcp' >/dev/null 2>&1
}

# список включённых через пробел
dk_enabled_list() {
  local out=""
  dk_builtin_on   2>/dev/null && out+="builtin "
  dk_obscura_on   2>/dev/null && out+="obscura "
  dk_ghostdesk_on 2>/dev/null && out+="ghostdesk "
  dk_hermes_on    2>/dev/null && out+="hermes "
  printf '%s' "${out% }"
}

# совместимость: первое включённое (или пусто)
dk_current() {
  local l; l=$(dk_enabled_list)
  printf '%s' "${l%% *}"
}

# нужна ли vision-модель текущей основной модели
dk_vision_ok() {
  python3 -c "
import json,sys
try:
    d=json.load(open('$(oc_state)/openclaw.json'))
except Exception: sys.exit(1)
a=d.get('agents',{}).get('defaults',{})
prim=(a.get('model') or {}).get('primary') or ''
if '/' not in prim: sys.exit(1)
pid, mid = prim.split('/',1)
prov=d.get('models',{}).get('providers',{}).get(pid) or {}
for m in (prov.get('models') or []):
    if m.get('id')==mid:
        sys.exit(0 if any('image' in str(x).lower() for x in (m.get('input') or [])) else 1)
sys.exit(1)" 2>/dev/null
}

dk_row() {  # <имя> <вкл:0/1> <RAM> <vision> <описание>
  local name="$1" on="$2" state
  if [[ "$on" == "1" ]]; then state="включён"; else state="—"; fi
  printf '  %-11s %-9s %-7s %-7s %s\n' "$name" "$state" "$3" "$4" "$5"
}

dk_status() {
  local b=0 o=0 g=0 h=0
  dk_builtin_on   && b=1
  dk_obscura_on   && o=1
  dk_ghostdesk_on && g=1
  dk_hermes_on    && h=1

  echo "Рабочие окружения агента"
  echo "──────────────────────────────────────────────────────────────"
  local list; list=$(dk_enabled_list)
  printf '  включено: %s\n\n' "${list:-нет}"

  printf '  %-11s %-9s %-7s %-7s %s\n' "вариант" "состояние" "RAM" "vision" "что даёт"
  dk_row "builtin"   "$b" "—"      "иногда" "DOM, клики; Chrome/Chromium OpenClaw"
  dk_row "obscura"   "$o" "32 МБ"  "нет"    "браузер через MCP, 38 инструментов"
  dk_row "ghostdesk" "$g" "78 МБ"  "да"     "полный стол, 6 приложений, VNC"
  dk_row "hermes"    "$h" "512 МБ" "да"     "стол Hermes, только Hermes"
  echo
  echo "  ⓘ можно включать несколько одновременно — конфликта нет"
  if (( g == 1 || h == 1 )); then
    if dk_vision_ok; then echo "  ✓ основная модель поддерживает vision"
    else echo "  ⚠ основная модель БЕЗ vision — ghostdesk/hermes не смогут «видеть» экран"; fi
  fi
  echo "  включить: aistack desktop on <вариант> · выключить: aistack desktop off <вариант>"
}

# ── включение/выключение (без выключения остальных) ────────────────
dk_set() {
  local mode="${1:-}"
  case "$mode" in
    builtin|browser)
      source "${AISTACK_ROOT}/lib/browser-mode.sh"
      bm_builtin_on
      echo "✓ встроенный браузер включён (plugins.allow: browser добавлен, остальные сохранены)"
      [[ -f ~/.openclaw/credentials/browser-extension-relay.secret ]] 2>/dev/null || true
      echo "  Chrome-расширение подключается к gateway: openclaw browser extension pair --gateway-url wss://<host>"
      echo "  gateway должен быть перезапущен/подхватить config (обычно hot-reload)" ;;
    obscura)
      echo "✓ Obscura включена как один из браузеров агента"
      pgrep -f 'obscura mcp' >/dev/null 2>&1 || echo "  ⚠ процесс не запущен: aistack services start obscura" ;;
    ghostdesk)
      echo "✓ GhostDesk включён как рабочий стол агента (встроенный браузер не выключается)"
      dk_ghostdesk_on || echo "  ⚠ контейнер не запущен: aistack services start ghostdesk"
      if ! dk_vision_ok; then
        echo "  ⚠ основная модель без vision — экран GhostDesk не будет виден"
        echo "    смените модель: aistack models roles <vision-модель> …"
      fi ;;
    hermes)
      echo "✓ Hermes-стол включён (работает только внутри Hermes)"
      dk_hermes_on || echo "  ⚠ контейнер не запущен: aistack services start hermes"
      if ! dk_vision_ok; then echo "  ⚠ основная модель без vision — экран Hermes не будет виден"; fi ;;
    *)
      echo "использование: aistack desktop [status|on <вариант>|off <вариант>]" >&2
      echo "  варианты: builtin | obscura | ghostdesk | hermes" >&2
      return 1 ;;
  esac
}

dk_off() {
  local mode="${1:-}"
  case "$mode" in
    builtin|browser)
      source "${AISTACK_ROOT}/lib/browser-mode.sh"
      bm_builtin_off
      echo "✓ встроенный браузер выключен (остальные окружения не тронуты)" ;;
    obscura)
      echo "  Obscura выключается остановкой сервиса: aistack services stop obscura" ;;
    ghostdesk)
      echo "  GhostDesk выключается остановкой контейнера: aistack services stop ghostdesk" ;;
    hermes)
      echo "  Hermes выключается остановкой контейнера: aistack services stop hermes" ;;
    *)
      echo "использование: aistack desktop off builtin|obscura|ghostdesk|hermes" >&2
      return 1 ;;
  esac
}
