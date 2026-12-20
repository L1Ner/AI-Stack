#!/usr/bin/env bash
# Самопроверка aistack на живом сервере: что реально работает.
set -uo pipefail
# корень определяем от своего расположения (может быть /opt/aistack/current)
ROOT="${AISTACK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
AISTACK_BIN="$ROOT/aistack"
PASS=0; FAIL=0; SKIP=0
ok(){ printf '  \033[32m✓\033[0m %s\n' "$1"; PASS=$((PASS+1)); }
no(){ printf '  \033[31m✗\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
sk(){ printf '  \033[33m○\033[0m %s\n' "$1"; SKIP=$((SKIP+1)); }
has(){ command -v "$1" >/dev/null 2>&1; }

echo "=== 1. Точка входа ==="
# systemd есть только на Linux; на macOS проверки пропускаем
has_systemctl() { command -v systemctl >/dev/null 2>&1; }

has aistack || [[ -x $AISTACK_BIN ]] && ok "aistack найден" || no "aistack не найден"
$AISTACK_BIN version >/dev/null 2>&1 && ok "aistack version работает" || no "version не работает"
$AISTACK_BIN help >/dev/null 2>&1 && ok "aistack help работает" || no "help не работает"

echo "=== 2. База ==="
if has_systemctl; then systemctl is-active --quiet caddy && ok "Caddy активен" || no "Caddy не активен"; else sk "systemctl недоступен (macOS) — Caddy"; fi
if has_systemctl; then systemctl is-active --quiet docker && ok "Docker активен" || no "Docker не активен"; else sk "systemctl недоступен (macOS) — Docker"; fi
if has_systemctl; then systemctl is-active --quiet chrony && ok "chrony активен" || no "chrony не установлен"; else sk "systemctl недоступен (macOS) — chrony"; fi
timedatectl show -p NTPSynchronized --value 2>/dev/null | grep -q yes && ok "время синхронизировано" || no "время не синхронизировано"
[[ -f /etc/apt/preferences.d/aistack ]] && ok "apt pinning применён" || no "apt pinning отсутствует"
swapon --show 2>/dev/null | grep -q . && ok "swap есть" || sk "swap отсутствует"

echo "=== 3. OpenClaw ==="
if id openclaw >/dev/null 2>&1; then
  ok "пользователь openclaw есть"
  CFG=/home/openclaw/.openclaw/openclaw.json
  [[ -f "$CFG" ]] && ok "конфиг openclaw.json есть" || no "конфига нет"
  python3 -c "import json;json.load(open('$CFG'))" 2>/dev/null && ok "конфиг валиден" || no "конфиг невалиден"
  U=$(id -u openclaw)
  runuser -u openclaw -- env XDG_RUNTIME_DIR=/run/user/$U systemctl --user is-active openclaw-gateway >/dev/null 2>&1 \
    && ok "gateway активен" || no "gateway не активен"
  TOK=$(sed -n 's/^OPENCLAW_GATEWAY_TOKEN=//p' /home/openclaw/.openclaw/gateway.systemd.env 2>/dev/null | head -1)
  [[ -z "$TOK" ]] && TOK=$(python3 -c "
import json
try:
    d=json.load(open('/home/openclaw/.openclaw/openclaw.json'))
    t=d.get('gateway',{}).get('auth',{}).get('token')
    print(t if isinstance(t,str) else '')
except Exception: pass" 2>/dev/null)
  # токен может быть SecretRef — тогда открытый токен недоступен,
  # но gateway работает (loopback + store). Проверяем health без токена.
  if [[ -n "$TOK" ]]; then
    H=$(runuser -u openclaw -- env HOME=/home/openclaw XDG_RUNTIME_DIR=/run/user/$U \
      OPENCLAW_GATEWAY_TOKEN="$TOK" \
      PATH=/opt/openclaw/bin:/opt/openclaw/tools/node/bin:/usr/local/bin:/usr/bin:/bin \
      openclaw gateway health 2>&1)
  else
    H=$(runuser -u openclaw -- env HOME=/home/openclaw XDG_RUNTIME_DIR=/run/user/$U \
      PATH=/opt/openclaw/bin:/opt/openclaw/tools/node/bin:/usr/local/bin:/usr/bin:/bin \
      openclaw gateway health 2>&1)
  fi
  if grep -qi "OK" <<<"$H"; then
    ok "gateway health OK"
  elif grep -qi "reachable" <<<"$H"; then
    ok "gateway reachable (токен в SecretRef)"
  else
    no "gateway health: $(head -1 <<<"$H")"
  fi
  python3 -c "
import json,sys
d=json.load(open('$CFG'))
p=d.get('models',{}).get('providers',{})
sys.exit(0 if p else 1)" 2>/dev/null && ok "провайдеры объявлены" || no "провайдеров нет"
  python3 -c "
import json,sys
d=json.load(open('$CFG'))
m=d.get('agents',{}).get('defaults',{}).get('model',{})
m=m.get('primary') if isinstance(m,dict) else m
sys.exit(0 if m else 1)" 2>/dev/null && ok "основная модель назначена" || no "основная модель не назначена"
else
  no "пользователь openclaw отсутствует"
fi

echo "=== 4. Сервисы ==="
for c in ghostdesk n8n searxng; do
  docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$c" && ok "контейнер $c работает" || sk "$c не запущен"
done
if has_systemctl; then systemctl is-active --quiet ollama && ok "Ollama активна" || no "Ollama не активна"; else sk "systemctl недоступен (macOS) — ollama"; fi
curl -sf --max-time 3 http://127.0.0.1:3000/health/ready >/dev/null 2>&1 && ok "GhostDesk health" || sk "GhostDesk health недоступен"
curl -sf --max-time 3 http://127.0.0.1:5678 >/dev/null 2>&1 && ok "N8N отвечает" || sk "N8N не отвечает"
curl -sf --max-time 5 "http://127.0.0.1:8888/search?q=t&format=json" >/dev/null 2>&1 && ok "SearXNG JSON" || sk "SearXNG не отвечает"
curl -sf --max-time 3 http://127.0.0.1:11434/api/tags >/dev/null 2>&1 && ok "Ollama API" || sk "Ollama API недоступен"

echo "=== 5. HTTPS ==="
if [[ -r /etc/aistack/web.yaml ]]; then
  while IFS=':' read -r svc host; do
    svc=$(echo "$svc" | tr -d ' '); host=$(echo "$host" | tr -d ' "')
    [[ -z "$svc" || "$svc" == hosts || "$svc" == web || -z "$host" ]] && continue
    # для openclaw проверяем /health (на / он отдаёт 404 — это API, не сайт)
    if [[ "$svc" == "openclaw" ]]; then
      code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 12 "https://$host/health" 2>/dev/null)
      [[ "$code" == "200" ]] && ok "$svc: https://$host/health → $code" || no "$svc: /health → $code"
    else
      code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 12 "https://$host" 2>/dev/null)
      [[ "$code" =~ ^(200|301|302|401|403)$ ]] && ok "$svc: https://$host → $code" || no "$svc: https://$host → $code"
    fi
  done < /etc/aistack/web.yaml
else
  sk "web.yaml отсутствует"
fi

echo "=== 6. Механизмы установки ==="
[[ -f $ROOT/tools/check-deps.sh ]] && bash $ROOT/tools/check-deps.sh >/dev/null 2>&1 \
  && ok "зависимости реестра согласованы" || no "deps не согласованы"
[[ -f $ROOT/tools/check-tasks.sh ]] && bash $ROOT/tools/check-tasks.sh >/dev/null 2>&1 \
  && ok "реестр и TASKS согласованы" || no "реестр и TASKS расходятся"
grep -q "uninstall:" $ROOT/services.d/*.yaml 2>/dev/null && ok "uninstall объявлен" || sk "uninstall не объявлен"
python3 -c "
import json,sys
d=json.load(open('/home/openclaw/.openclaw/openclaw.json'))
sys.exit(0 if d.get('secrets',{}).get('providers',{}).get('store') else 1)" 2>/dev/null \
  && ok "secrets.providers.store есть" || no "secrets.providers.store нет"

echo
echo "────────────────────────────────"
printf "  итог: %d ok · %d ошибок · %d пропущено\n" "$PASS" "$FAIL" "$SKIP"
(( FAIL > 0 )) && exit 1
exit 0
