#!/usr/bin/env bash
# Переключение провайдера веб-поиска агента.
# В OpenClaw tools.web.search поддерживает ОДИН провайдер за раз (поля fallback нет),
# поэтому переключение — явное: tavily (основной) ↔ searxng (локальный резерв).

search_provider_current() {
  python3 -c "
import json
try:
    d=json.load(open('${OPENCLAW_HOME:-/home/openclaw}/.openclaw/openclaw.json'))
    print(d.get('tools',{}).get('web',{}).get('search',{}).get('provider','') or '')
except Exception: print('')" 2>/dev/null
}

search_status() {
  local cur; cur=$(search_provider_current)
  echo "Веб-поиск агента"
  echo "────────────────────────────────────────────"
  printf '  сейчас: %s\n\n' "${cur:-не задан}"
  # Tavily
  local tav=0
  python3 -c "
import json,sys
try:
    d=json.load(open('${OPENCLAW_HOME:-/home/openclaw}/.openclaw/openclaw.json'))
    t=d.get('plugins',{}).get('entries',{}).get('tavily',{})
    k=t.get('config',{}).get('webSearch',{}).get('apiKey')
    sys.exit(0 if t.get('enabled') and k else 1)
except Exception: sys.exit(1)" 2>/dev/null && tav=1
  if (( tav )); then echo "  ✓ tavily — ключ настроен (основной)"; else echo "  ○ tavily — ключ не задан"; fi
  # SearXNG
  local sea=0
  [[ "$(docker inspect searxng --format '{{.State.Status}}' 2>/dev/null)" == "running" ]] && sea=1
  if (( sea )); then echo "  ✓ searxng — контейнер работает (локальный резерв)"; else echo "  ○ searxng — контейнер не запущен"; fi
  echo
  echo "  ⓘ OpenClaw использует один провайдер за раз — переключение вручную:"
  echo "    appstack search tavily    (основной)"
  echo "    appstack search searxng   (если Tavily недоступен)"
}

search_switch() {
  local to="${1:-}"
  case "$to" in
    tavily|searxng) ;;
    "") search_status; return 0 ;;
    *) echo "укажи: tavily | searxng" >&2; return 1 ;;
  esac

  local cur; cur=$(search_provider_current)
  if [[ "$cur" == "$to" ]]; then
    echo "→ уже используется $to"
    return 0
  fi

  # проверка готовности
  if [[ "$to" == "tavily" ]]; then
    local ok=0
    python3 -c "
import json,sys
try:
    d=json.load(open('${OPENCLAW_HOME:-/home/openclaw}/.openclaw/openclaw.json'))
    t=d.get('plugins',{}).get('entries',{}).get('tavily',{})
    sys.exit(0 if t.get('config',{}).get('webSearch',{}).get('apiKey') else 1)
except Exception: sys.exit(1)" 2>/dev/null && ok=1
    (( ok )) || { echo "✗ Tavily: ключ не настроен (OpenClaw → Настройки → Веб-поиск)" >&2; return 1; }
  else
    [[ "$(docker inspect searxng --format '{{.State.Status}}' 2>/dev/null)" == "running" ]] \
      || { echo "✗ SearXNG не запущен: appstack services start searxng" >&2; return 1; }
  fi

  echo "→ переключаю поиск на $to"
  local json
  if [[ "$to" == "searxng" ]]; then
    json='{"tools":{"web":{"search":{"enabled":true,"provider":"searxng"}}},"plugins":{"entries":{"searxng":{"enabled":true,"config":{"webSearch":{"baseUrl":"http://127.0.0.1:8888","categories":"general","language":"ru"}}}}}}'
    # плагин обязателен для searxng
    oc_cli plugins list 2>/dev/null | grep -q searxng || oc_cli plugins install @openclaw/searxng-plugin >/dev/null 2>&1 || true
  else
    json='{"tools":{"web":{"search":{"enabled":true,"provider":"tavily"}}},"plugins":{"entries":{"tavily":{"enabled":true}}}}'
  fi
  echo "$json" > /tmp/search.json
  if oc_cli config patch --file /tmp/search.json --dry-run >/dev/null 2>&1 \
     && oc_cli config patch --file /tmp/search.json >/dev/null 2>&1; then
    echo "  ✓ провайдер поиска: $to"
    oc_cli config patch --file /tmp/search.json >/dev/null 2>&1
    echo "  (применится сразу; при необходимости перезапустите gateway)"
    return 0
  fi
  echo "  ✗ не удалось переключить — см. логи" >&2
  return 1
}
