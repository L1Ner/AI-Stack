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

  echo "Рабочие окружения агента (можно несколько одновременно)"
  echo "──────────────────────────────────────────────────────"
  printf '  %-12s %-10s MCP: %-4s %s\n' "встроенный" "$allow" "—"   "Chromium OpenClaw"
  printf '  %-12s %-10s MCP: %-4s %s\n' "ghostdesk"  "$ghost"  "$mcp_gh" "рабочий стол"
  printf '  %-12s %-10s MCP: %-4s %s\n' "obscura"    "$obscura" "$mcp_ob" "лёгкий браузер"
  echo
  echo "  ⓘ конфликта нет — можно держать включёнными несколько"
  echo "    включить/выключить: aistack desktop on|off <builtin|obscura|ghostdesk|hermes>"
}

bm_set() {
  local mode="${1:-}"
  case "$mode" in
    builtin|browser)
      bm_builtin_on
      echo "✓ встроенный браузер включён (агент работает в Chromium OpenClaw)"
      echo "  при необходимости: openclaw gateway restart" ;;
    ghostdesk)
      echo "✓ GhostDesk — рабочее окружение агента (встроенный браузер не выключается)"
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

# ── топология Chrome-расширения ─────────────────────────────────────
#   node   — расширение → локальный relay на этой машине (127.0.0.1:18799)
#            → node-воркер → удалённый gateway (browser-node)
#   direct — расширение → gateway напрямую (wss://host/browser/extension)
#   local  — расширение → локальный gateway на этой же машине

# origin удалённого gateway из локального конфига (без пути)
bm_remote_origin() {
  python3 - "$(oc_json_path)" <<'PY' 2>/dev/null
import json,sys
from urllib.parse import urlparse
try: d=json.load(open(sys.argv[1]))
except Exception: raise SystemExit
u=((d.get('gateway') or {}).get('remote') or {}).get('url') or ''
if u:
    p=urlparse(u)
    if p.scheme and p.netloc: print(f'{p.scheme}://{p.netloc}')
PY
}

# JSON от `openclaw browser extension pair` → строка pairing
bm__pair_field() {
  python3 -c "
import json,sys
s=sys.stdin.read(); i=s.find('{')
if i<0: raise SystemExit
try: d=json.loads(s[i:])
except Exception: raise SystemExit
v=d.get(sys.argv[1]) if len(sys.argv)>1 else d.get('pairingString')
print(v if v is not None else '')" "$1" 2>/dev/null
}

# bm_pair_string [node|direct|local] — печатает pairing-строку
bm_pair_string() {
  local topo="${1:-}"
  if [[ -z "$topo" ]]; then
    if oc_is_remote; then topo=node; else topo=local; fi
  fi
  local out=""
  case "$topo" in
    node|browser-node)
      # browser-node pairing генерируется на устройстве с Chrome (remote-клиент):
      # токен там — локальный relay-токен этого устройства
      if ! oc_is_remote; then
        echo "browser-node pairing генерируется на устройстве с Chrome (Mac, remote-клиент)." >&2
        echo "на Mac: aistack browser pair node" >&2
        return 1
      fi
      out=$(oc_cli browser extension pair --json 2>/dev/null || true) ;;
    direct|direct-remote)
      # direct-remote pairing генерируется на gateway: токен — серверный relay-токен
      if oc_is_remote; then
        echo "direct-remote pairing нужно получать на gateway (там серверный relay-токен)." >&2
        echo "на сервере: aistack browser pair direct wss://<ваш-домен>" >&2
        return 1
      fi
      local og="${2:-}"
      [[ -n "$og" ]] || og=$(bm_remote_origin)
      if [[ -z "$og" ]]; then
        local dom
        dom=$(env_get "$GATEWAY_ENV" OPENCLAW_DOMAIN 2>/dev/null || true)
        [[ -n "$dom" ]] || dom=$(env_get "$(oc_state)/gateway.systemd.env" OPENCLAW_DOMAIN 2>/dev/null || true)
        [[ -n "$dom" ]] && og="wss://${dom#https://}"
      fi
      [[ -n "$og" ]] || { echo "не найден gateway.remote.url — укажи origin: aistack browser pair direct wss://<host>" >&2; return 1; }
      out=$(oc_cli browser extension pair --gateway-url "$og" --json 2>/dev/null || true) ;;
    local)
      if oc_is_remote; then
        echo "local pairing — только для gateway на этой же машине." >&2
        echo "на Mac: aistack browser pair node   (browser-node)" >&2
        return 1
      fi
      out=$(oc_cli browser extension pair --local-gateway --json 2>/dev/null || true) ;;
    *)
      echo "использование: aistack browser pair [node|direct|local]" >&2; return 1 ;;
  esac
  local s
  s=$(printf '%s' "$out" | bm__pair_field pairingString)
  [[ -n "$s" ]] || { echo "не удалось получить pairing-строку (openclaw browser extension pair)" >&2; return 1; }
  printf '%s\n' "$s"
}

bm_pair() {
  local topo="${1:-}"
  if [[ -z "$topo" ]]; then
    if oc_is_remote; then topo=node; else topo=local; fi
  fi
  local s
  if [[ "$topo" == "direct" || "$topo" == "direct-remote" ]] && ! oc_is_remote && [[ -z "${2:-}" ]]; then
    echo "на сервере укажи публичный origin: aistack browser pair direct wss://<ваш-домен>" >&2
    return 1
  fi
  s=$(bm_pair_string "$topo" "${2:-}") || return 1
  echo "Pairing-строка ($topo):"
  echo
  echo "  $s"
  echo
  case "$topo" in
    node|browser-node)
      echo "  Топология browser-node: Chrome → локальный relay 127.0.0.1:18799 → node-воркер → gateway."
      echo "  1) на gateway включи: aistack browser topology node"
      echo "  2) вставь строку в popup расширения OpenClaw в Chrome"
      echo "  3) relay поднимется при первом browser-запросе к ноде (проверь: lsof -nP -iTCP:18799 -sTCP:LISTEN)" ;;
    direct|direct-remote)
      echo "  Топология direct-remote: Chrome → gateway напрямую (wss://.../browser/extension)."
      echo "  1) на gateway: aistack browser topology direct"
      echo "  2) вставь строку в popup расширения" ;;
    local)
      echo "  Топология local: Chrome → локальный gateway на этой машине."
      echo "  вставь строку в popup расширения" ;;
  esac
}

bm_topology_status() {
  local mode="" node="" remote=""
  mode=$(python3 - "$(oc_json_path)" <<'PY' 2>/dev/null
import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception: raise SystemExit
print(((d.get('gateway') or {}).get('nodes') or {}).get('browser',{}).get('mode',''))
PY
)
  node=$(python3 - "$(oc_json_path)" <<'PY' 2>/dev/null
import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception: raise SystemExit
print(((d.get('gateway') or {}).get('nodes') or {}).get('browser',{}).get('node',''))
PY
)
  echo "Топология Chrome-расширения"
  echo "──────────────────────────────────────────────────────"
  if oc_is_remote; then echo "  режим конфига: remote-клиент (gateway на другом хосте)"; else echo "  режим конфига: local (gateway на этой машине)"; fi
  echo "  gateway.nodes.browser: mode=${mode:-не задан (off)}${node:+ · node=$node}"
  echo "  pairing по умолчанию: $(if oc_is_remote; then echo node; else echo local; fi)"
  echo
  echo "  node   — Chrome → 127.0.0.1:18799 (локальный relay) → нода → gateway"
  echo "  direct — Chrome → gateway напрямую (wss://host/browser/extension)"
  echo "  local  — Chrome → локальный gateway"
  echo "  команды: aistack browser pair [node|direct|local] · aistack browser topology [node [нода]|direct]"
}

# bm_topology_set node [нода] | direct  — настраивает gateway (только на хосте gateway)
bm_topology_set() {
  local what="${1:-}"
  case "$what" in
    node|auto)
      local node="${2:-}"
      if oc_is_remote; then
        echo "  это настройка gateway — выполни её на сервере, где gateway.mode=local:" >&2
        echo "    aistack browser topology node${node:+ $node}" >&2
        return 1
      fi
      if [[ -n "$node" ]]; then
        oc_cli config set gateway.nodes.browser.mode manual >/dev/null 2>&1
        oc_cli config set gateway.nodes.browser.node "$node" >/dev/null 2>&1
        echo "✓ gateway.nodes.browser: mode=manual · node=$node"
      else
        oc_cli config set gateway.nodes.browser.mode auto >/dev/null 2>&1
        echo "✓ gateway.nodes.browser: mode=auto (первая подключённая нода с browser.proxy)"
      fi
      echo "  теперь на Mac: aistack browser pair node → вставь строку в popup расширения" ;;
    direct|off)
      if oc_is_remote; then
        echo "  это настройка gateway — выполни её на сервере:" >&2
        echo "    aistack browser topology direct" >&2
        return 1
      fi
      oc_cli config set gateway.nodes.browser.mode off >/dev/null 2>&1
      echo "✓ gateway.nodes.browser: mode=off (браузер — на самом gateway, direct-remote)"
      echo "  на Mac: aistack browser pair direct → вставь строку в popup расширения" ;;
    status|"")
      bm_topology_status ;;
    *)
      echo "использование: aistack browser topology [node [нода]|direct|status]" >&2; return 1 ;;
  esac
}
