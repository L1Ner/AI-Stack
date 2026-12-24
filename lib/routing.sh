#!/usr/bin/env bash
# Локальный прокси маршрутизации RouterAI (provider.order в теле запроса).
#   aistack models routing on|off|status
# OpenClaw в managed-режиме не пробрасывает params.provider в тело запроса,
# поэтому baseUrl провайдера routerai переключается на 127.0.0.1:8099,
# а прокси добавляет "provider": {...} для моделей из /etc/aistack/routerai-routing.json.

RP_SERVICE=/etc/systemd/system/aistack-routerai-proxy.service
RP_ROUTING=/etc/aistack/routerai-routing.json
RP_PORT="${AISTACK_ROUTERAI_PROXY_PORT:-8099}"
RP_UPSTREAM="https://routerai.ru/api/v1"
RP_LOCAL="http://127.0.0.1:${RP_PORT}/api/v1"

rp__py() {
  local root; root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
  printf '%s/lib/routerai_proxy.py' "$root"
}

rp__set_baseurl() {
  local url="$1"
  oc_cli config set models.providers.routerai.baseUrl "\"$url\"" --strict-json >/dev/null 2>&1
}

rp__current_baseurl() {
  python3 - "$(oc_json_path)" <<'PY' 2>/dev/null || true
import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception: raise SystemExit
print((((d.get('models') or {}).get('providers') or {}).get('routerai') or {}).get('baseUrl') or '')
PY
}

rp_install_unit() {
  local py; py=$(rp__py)
  cat > "$RP_SERVICE" <<UNIT
[Unit]
Description=AI-Stack RouterAI routing proxy (provider.order by cache hit rate)
Documentation=man:aistack(1)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=/usr/bin/python3 $py --port ${RP_PORT} --config ${RP_ROUTING}
Restart=always
RestartSec=2
NoNewPrivileges=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
  systemctl enable --now aistack-routerai-proxy.service >/dev/null 2>&1
  systemctl restart aistack-routerai-proxy.service >/dev/null 2>&1
}

models_routing() {
  case "${1:-status}" in
    on)
      install -d -m 755 /etc/aistack
      [[ -f "$RP_ROUTING" ]] || printf '{"models":{}}\n' > "$RP_ROUTING"
      rp_install_unit
      rp__set_baseurl "$RP_LOCAL" || { echo "✗ не удалось изменить baseUrl routerai" >&2; return 1; }
      sleep 1
      if systemctl is-active --quiet aistack-routerai-proxy.service && ss -ltn 2>/dev/null | grep -q ":${RP_PORT} "; then
        echo "✓ прокси маршрутизации RouterAI включён: 127.0.0.1:${RP_PORT}"
        echo "  baseUrl routerai: $(rp__current_baseurl)"
        echo "  маршруты: $RP_ROUTING"
        echo "  заполнить порядок: aistack models cache-rank --apply"
      else
        echo "⚠ прокси не поднялся — см. journalctl -u aistack-routerai-proxy" >&2
        return 1
      fi
      ;;
    off)
      rp__set_baseurl "$RP_UPSTREAM" >/dev/null 2>&1 || true
      systemctl disable --now aistack-routerai-proxy.service >/dev/null 2>&1 || true
      rm -f "$RP_SERVICE"
      systemctl daemon-reload
      echo "✓ прокси выключен, baseUrl routerai: $(rp__current_baseurl)"
      ;;
    status|"")
      echo "Маршрутизация RouterAI (прокси)"
      echo "────────────────────────────────────────────"
      echo "  сервис: $(systemctl is-active aistack-routerai-proxy.service 2>/dev/null || echo нет) / $(systemctl is-enabled aistack-routerai-proxy.service 2>/dev/null || echo нет)"
      echo "  порт ${RP_PORT}: $(ss -ltn 2>/dev/null | grep -c ":${RP_PORT} " || true) слушателей"
      echo "  baseUrl routerai: $(rp__current_baseurl)"
      if [[ -r "$RP_ROUTING" ]]; then
        python3 - "$RP_ROUTING" <<'PY'
import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception: print('  маршруты: не читаются'); raise SystemExit
ms=d.get('models') or {}
print('  маршрутов в файле:', len(ms))
for m,v in list(ms.items())[:8]:
    print('   %-44s %s' % (m[:44], ' → '.join(v.get('order') or [])))
PY
      else
        echo "  файл маршрутов: $RP_ROUTING (нет)"
      fi
      ;;
    *) echo "использование: aistack models routing on|off|status" >&2; return 1 ;;
  esac
}
