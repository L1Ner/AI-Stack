#!/usr/bin/env bash
# Рабочее окружение агента (взаимоисключающий выбор).
#   builtin   — встроенный Chromium OpenClaw (DOM + скриншоты, ничего не ставить)
#   ghostdesk — полный рабочий стол по VNC + MCP (клик, окна, приложения)
#   obscura   — лёгкий браузер на Rust через MCP (32 МБ, без Chromium)

bm_builtin_on() {
  oc_cli config set plugins.allow \
    '["telegram","openai","memory-core","groq","admin-http-rpc","document-extract","file-transfer","memory-wiki","workboard","skill-workshop","tavily","browser"]' \
    --strict-json >/dev/null 2>&1
}
bm_builtin_off() {
  oc_cli config set plugins.allow \
    '["telegram","openai","memory-core","groq","admin-http-rpc","document-extract","file-transfer","memory-wiki","workboard","skill-workshop","tavily"]' \
    --strict-json >/dev/null 2>&1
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
  echo "    переключить: appstack browser builtin|ghostdesk|obscura"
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
        || echo "  ⚠ GhostDesk не запущен: appstack services start ghostdesk" ;;
    obscura)
      echo "✓ Obscura как браузер агента (остальные остаются доступны)"
      pgrep -f 'obscura mcp' >/dev/null 2>&1 \
        || echo "  ⚠ Obscura не запущена: appstack services start obscura" ;;
    *)
      echo "использование: appstack browser builtin|ghostdesk|obscura" >&2
      return 1 ;;
  esac
}
