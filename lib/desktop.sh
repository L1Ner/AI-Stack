#!/usr/bin/env bash
# Рабочее окружение агента: единый экран выбора.
# Варианты: встроенный браузер · Obscura · GhostDesk · Hermes desktop.
# Выбор хранится в /etc/aistack/browser.env (DESKTOP_MODE=...).

dk_env=/etc/aistack/browser.env

dk_current() {
  local m=""
  [[ -r "$dk_env" ]] && m=$(sed -n 's/^DESKTOP_MODE=//p' "$dk_env" 2>/dev/null | head -1)
  if [[ -z "$m" ]]; then
    # определяем по факту
    local allow
    allow=$(python3 -c "
import json
try:
    d=json.load(open('$(oc_state)/openclaw.json'))
    a=(d.get('plugins',{}) or {}).get('allow') or []
    print('1' if 'browser' in a else '0')
except Exception: print('0')" 2>/dev/null)
    if pgrep -f 'obscura mcp' >/dev/null 2>&1; then m=obscura
    elif [[ "$allow" == "1" ]]; then m=builtin
    elif [[ "$(docker inspect ghostdesk --format '{{.State.Status}}' 2>/dev/null)" == "running" ]]; then m=ghostdesk
    elif docker inspect hermes --format '{{.State.Status}}' 2>/dev/null | grep -q running; then m=hermes
    else m=""
    fi
  fi
  printf '%s' "$m"
}

dk_save() {
  mkdir -p /etc/aistack
  if grep -q '^DESKTOP_MODE=' "$dk_env" 2>/dev/null; then
    sed -i.bak "s|^DESKTOP_MODE=.*|DESKTOP_MODE=$1|" "$dk_env"; rm -f "$dk_env.bak"
  else
    printf 'DESKTOP_MODE=%s\n' "$1" >> "$dk_env"
  fi
  chmod 600 "$dk_env"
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

dk_status() {
  local cur; cur=$(dk_current)
  echo "Рабочее окружение агента"
  echo "──────────────────────────────────────────────────────────────"
  printf '  сейчас: %s\n\n' "${cur:-не выбрано}"
  printf '  %-11s %-9s %-7s %-7s %s\n' "вариант" "состояние" "RAM" "vision" "что даёт"
  # встроенный
  local allow
  allow=$(python3 -c "
import json
try:
    d=json.load(open('$(oc_state)/openclaw.json'))
    a=(d.get('plugins',{}) or {}).get('allow') or []
    print('включён' if 'browser' in a else 'выключен')
except Exception: print('?')" 2>/dev/null)
  printf '  %-11s %-9s %-7s %-7s %s\n' "встроенный" "$allow" "—" "иногда" "DOM, клики; только OpenClaw"
  # obscura
  local ob; ob=$(pgrep -f 'obscura mcp' >/dev/null 2>&1 && echo работает || echo нет)
  printf '  %-11s %-9s %-7s %-7s %s\n' "obscura" "$ob" "32 МБ" "нет" "браузер через MCP, 38 инструментов"
  # ghostdesk
  local gh; gh=$(docker inspect ghostdesk --format '{{.State.Status}}' 2>/dev/null || echo нет)
  printf '  %-11s %-9s %-7s %-7s %s\n' "ghostdesk" "$gh" "78 МБ" "да" "полный стол, 6 приложений, VNC"
  # hermes
  local he; he=$(docker inspect hermes --format '{{.State.Status}}' 2>/dev/null || echo нет)
  printf '  %-11s %-9s %-7s %-7s %s\n' "hermes" "$he" "512 МБ" "да" "стол Hermes, только Hermes"
  echo
  # конфликт: встроенный включён и GhostDesk запущен
  if [[ "$allow" == "включён" && "$gh" == "running" ]]; then
    echo "  ⚠ КОНФЛИКТ: встроенный браузер включён и GhostDesk запущен — они взаимоисключающие"
    echo "    выбрать один: aistack desktop builtin | ghostdesk"
  else
    echo "  ⓘ встроенный и GhostDesk взаимоисключающие"
  fi
  if [[ "$cur" == "ghostdesk" || "$cur" == "hermes" ]]; then
    if dk_vision_ok; then echo "  ✓ основная модель поддерживает vision"
    else echo "  ⚠ основная модель БЕЗ vision — выбранный стол не сможет «видеть» экран"; fi
  fi
  echo "  переключить: aistack desktop builtin|obscura|ghostdesk|hermes"
}

dk_check_vision() {
  local mode="$1"
  case "$mode" in ghostdesk|hermes) ;; *) return 0 ;; esac
  if ! dk_vision_ok; then
    echo "  ⚠ основная модель без vision — $mode не сможет «видеть» экран"
    echo "    смените модель: aistack models roles <vision-модель> …"
    echo "    или выберите obscura/builtin (они работают без vision)"
    return 1
  fi
  return 0
}

dk_set() {
  local mode="${1:-}"
  case "$mode" in
    builtin|browser)
      source "${AISTACK_ROOT}/lib/browser-mode.sh"
      if [[ "$(docker inspect ghostdesk --format '{{.State.Status}}' 2>/dev/null)" == "running" ]]; then
        echo "  ⚠ GhostDesk запущен — встроенный браузер и GhostDesk взаимоисключающие"
        echo "    остановить: aistack services stop ghostdesk"
      fi
      bm_builtin_on
      dk_save builtin
      echo "✓ встроенный браузер включён (plugins.allow: browser добавлен, остальные сохранены)"
      dk_check_vision builtin || true ;;
    obscura)
      dk_save obscura
      echo "✓ Obscura выбрана как браузер агента (остальные остаются доступны)"
      pgrep -f 'obscura mcp' >/dev/null 2>&1 || echo "  ⚠ запустите: aistack services start obscura"
      ;;
    ghostdesk)
      source "${AISTACK_ROOT}/lib/browser-mode.sh"
      bm_builtin_off
      dk_save ghostdesk
      echo "✓ встроенный браузер выключен — агент идёт в GhostDesk"
      [[ "$(docker inspect ghostdesk --format '{{.State.Status}}' 2>/dev/null)" == "running" ]] \
        || echo "  ⚠ запустите: aistack services start ghostdesk"
      dk_check_vision ghostdesk || return 1 ;;
    hermes)
      dk_save hermes
      echo "✓ Hermes desktop выбран"
      echo "  ⓘ работает только внутри Hermes (computer_use), другие агенты его не видят"
      dk_check_vision hermes || true ;;
    *)
      echo "использование: aistack desktop [builtin|obscura|ghostdesk|hermes]" >&2
      return 1 ;;
  esac
}
