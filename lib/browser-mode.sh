#!/usr/bin/env bash
# Выбор рабочего окружения агента (взаимоисключающий).
# Встроенный браузер OpenClaw — DOM/скриншоты, ничего не ставить.
# GhostDesk — полный рабочий стол по VNC + MCP.
# Obscura — лёгкий браузер на Rust через MCP (32 МБ, без Chromium).
# Steel — браузер через REST (тяжёлый, 722 МБ).

bm_state() {
  local state; state=$(oc_state)
  local allow browser ghost obscura steel
  allow=$(python3 -c "
import json
try:
    d=json.load(open('$state/openclaw.json'))
    a=(d.get('plugins',{}) or {}).get('allow') or []
    print('1' if 'browser' in a else '0')
except Exception: print('0')" 2>/dev/null)
  ghost=$(docker inspect ghostdesk --format '{{.State.Status}}' 2>/dev/null || echo "нет")
  obscura=$(pgrep -f "obscura mcp" >/dev/null 2>&1 && echo "работает" || echo "нет")
  steel=$(docker inspect steel --format '{{.State.Status}}' 2>/dev/null || echo "нет")
  local mcp_ob mcp_gh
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

  echo "Браузер агента"
  echo "──────────────────────────────────────────────────────"
  printf '  %-14s встроенный  %s\n' "browser:" "$([[ "$allow" == "1" ]] && echo 'включён' || echo 'выключен')"
  printf '  %-14s %-10s MCP: %s\n' "ghostdesk:" "$ghost" "$mcp_gh"
  printf '  %-14s %-10s MCP: %s\n' "obscura:" "$obscura" "$mcp_ob"
  printf '  %-14s %s\n' "steel:" "$steel"
  echo
  echo "  ⓘ встроенный браузер и GhostDesk — взаимоисключающие:"
  echo "    если разрешён browser, агент идёт в него, а не в GhostDesk"
}

bm_set() {
  local mode="${1:-}"
  local state; state=$(oc_state)
  case "$mode" in
    builtin|browser)
      # разрешаем плагин browser, отключаем внешние MCP-браузеры
      oc_cli config set plugins.allow '["telegram","openai","memory-core","groq","admin-http-rpc","document-extract","file-transfer","memory-wiki","workboard","skill-workshop","tavily","browser"]' --strict-json >/dev/null 2>&1
      echo "✓ встроенный браузер включён (агент работает в Chromium OpenClaw)"
      ;;
    ghostdesk)
      # запрещаем browser, чтобы агент шёл в GhostDesk
      oc_cli config set plugins.allow '["telegram","openai","memory-core","groq","admin-http-rpc","document-extract","file-transfer","memory-wiki","workboard","skill-workshop","tavily"]' --strict-json >/dev/null 2>&1
      echo "✓ встроенный браузер выключен — агент идёт в GhostDesk"
      [[ "$(docker inspect ghostdesk --format '{{.State.Status}}' 2>/dev/null)" == "running" ]] \
        || echo "  ⚠ GhostDesk не запущен: appstack services start ghostdesk"
      ;;
    obscura)
      echo "✓ Obscura как браузер агента"
      [[ "$(pgrep -f 'obscura mcp' >/dev/null 2>&1 && echo y)" == "y" ]] \
        || echo "  ⚠ Obscura не запущена: appstack services start obscura"
      ;;
    steel)
      echo "✓ Steel Browser как браузер агента"
      [[ "$(docker inspect steel --format '{{.State.Status}}' 2>/dev/null)" == "running" ]] \
        || echo "  ⚠ Steel не запущен: appstack services start steel"
      ;;
    *)
      echo "использование: appstack browser builtin|ghostdesk|obscura|steel" >&2
      return 1 ;;
  esac
}
