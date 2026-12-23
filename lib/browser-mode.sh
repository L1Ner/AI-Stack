#!/usr/bin/env bash
# Рабочее окружение агента (взаимоисключающий выбор).
#   builtin   — встроенный Chromium OpenClaw (DOM + скриншоты, ничего не ставить)
#   ghostdesk — полный рабочий стол по VNC + MCP (клик, окна, приложения)
#   obscura   — лёгкий браузер на Rust через MCP (32 МБ, без Chromium)

# plugins.allow как JSON-массив (пусто, если не задан)
bm__allow() {
  python3 - "$(oc_state)/openclaw.json" <<'PYA' 2>/dev/null
import json,sys
try:
    d=json.load(open(sys.argv[1]))
except Exception:
    sys.exit(0)
a=(d.get('plugins') or {}).get('allow')
if isinstance(a,list):
    print(json.dumps([x for x in a if isinstance(x,str)], ensure_ascii=False))
PYA
}

# Включить встроенный браузер.
# ВАЖНО: не перезаписывать plugins.allow целиком — там могут быть talk-voice,
# device-pair и другие плагины. Добавляем только "browser".
bm_builtin_on() {
  local cur
  cur=$(bm__allow || true)
  if [[ -n "$cur" && "$cur" != *'"browser"'* ]]; then
    cur=$(python3 -c "import json,sys; a=json.loads(sys.argv[1]); a.append('browser'); print(json.dumps(a,ensure_ascii=False))" "$cur")
    oc_cli config set plugins.allow "$cur" --strict-json >/dev/null 2>&1
  fi
  # включить запись плагина (штатно `plugins enable` на занятом gateway
  # зависает — пишем тот же ключ, что он меняет)
  oc_cli config set plugins.entries.browser.enabled true >/dev/null 2>&1 || true
}

# Выключить встроенный браузер: штатно + убрать "browser" из allow,
# сохранив остальные плагины.
bm_builtin_off() {
  oc_cli config set plugins.entries.browser.enabled false >/dev/null 2>&1 || true
  local cur
  cur=$(bm__allow || true)
  if [[ -n "$cur" && "$cur" == *'"browser"'* ]]; then
    cur=$(python3 -c "import json,sys; a=[x for x in json.loads(sys.argv[1]) if x!='browser']; print(json.dumps(a,ensure_ascii=False))" "$cur")
    oc_cli config set plugins.allow "$cur" --strict-json >/dev/null 2>&1
  fi
}

bm_state() {
  local state; state=$(oc_state)
  local allow ghost obscura mcp_ob mcp_gh
  allow=$(python3 -c "
import json
try:
    d=json.load(open('$state/openclaw.json'))
    a=(d.get('plugins',{}) or {}).get('allow') or []
    print('включён' if 'browser' in a else 'выключен')
except Exception: print('?')" 2>/dev/null)
  ghost=$(docker inspect ghostdesk --format '{{.State.Status}}' 2>/dev/null || echo "нет")
  obscura=$(pgrep -f "obscura mcp" >/dev/null 2>&1 && echo "работает" || echo "нет")
  mcp_ob=$(python3 -c "
import json
try:
    d=json.load(open('$state/openclaw.json'))
    print('да' if 'obscura' in (d.get('mcp',{}).get('servers') or {}) else 'нет')
except Exception: print('нет')" 2>/dev/null)
  mcp_gh=$(python3 -c "
import json
try:
    d=json.load(open('$state/openclaw.json'))
    print('да' if 'ghostdesk' in (d.get('mcp',{}).get('servers') or {}) else 'нет')
except Exception: print('нет')" 2>/dev/null)

  # что сейчас активно
  local active="встроенный"
  [[ "$allow" == "выключен" && "$ghost" == "running" ]] && active="ghostdesk"
  [[ "$obscura" == "работает" && "$mcp_ob" == "да" ]] && active="obscura"

  echo "Рабочее окружение агента"
  echo "──────────────────────────────────────────────────────"
  printf '  сейчас: %s\n\n' "$active"
  printf '  %-12s %-10s MCP: %-4s %s\n' "встроенный" "$allow" "—"   "Chromium OpenClaw"
  printf '  %-12s %-10s MCP: %-4s %s\n' "ghostdesk"  "$ghost"  "$mcp_gh" "рабочий стол"
  printf '  %-12s %-10s MCP: %-4s %s\n' "obscura"    "$obscura" "$mcp_ob" "лёгкий браузер"
  echo
  echo "  ⓘ встроенный и GhostDesk взаимоисключающие"
  echo "    переключить: aistack browser builtin|ghostdesk|obscura"
}

bm_set() {
  local mode="${1:-}"
  case "$mode" in
    builtin|browser)
      bm_builtin_on
      echo "✓ встроенный браузер включён (агент работает в Chromium OpenClaw)"
      echo "  при необходимости: openclaw gateway restart" ;;
    ghostdesk)
      bm_builtin_off
      echo "✓ встроенный браузер выключен — агент идёт в GhostDesk"
      [[ "$(docker inspect ghostdesk --format '{{.State.Status}}' 2>/dev/null)" == "running" ]] \
        || echo "  ⚠ GhostDesk не запущен: aistack services start ghostdesk" ;;
    obscura)
      echo "✓ Obscura как браузер агента (остальные остаются доступны)"
      pgrep -f 'obscura mcp' >/dev/null 2>&1 \
        || echo "  ⚠ Obscura не запущена: aistack services start obscura" ;;
    *)
      echo "использование: aistack browser builtin|ghostdesk|obscura" >&2
      return 1 ;;
  esac
}
