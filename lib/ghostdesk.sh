#!/usr/bin/env bash
# GhostDesk: реквизиты доступа (домен, логин, VNC-пароль, MCP-токен).
# Пароль хранится в /opt/ghostdesk/ghostdesk.env (его использует контейнер)
# и дублируется в /etc/appstack/secrets.yaml (для генерации basic_auth Caddy).

_gs_env() {  # _gs_env <имя переменной>
  local f=/opt/ghostdesk/ghostdesk.env
  [[ -r "$f" ]] || return 1
  sed -n "s/^${1}=//p" "$f" 2>/dev/null | head -1
}

_gs_domain() {
  local d
  d=$(sed -n 's/^[[:space:]]*ghostdesk:[[:space:]]*//p' /etc/appstack/web.yaml 2>/dev/null | head -1 | sed 's/^"//; s/"$//')
  [[ -n "$d" ]] && printf '%s' "$d"
}

ghostdesk_creds() {
  local show_pass=1
  [[ "${1:-}" == "--hide" ]] && show_pass=0

  if [[ ! -r /opt/ghostdesk/ghostdesk.env ]]; then
    echo "✗ GhostDesk не установлен: нет /opt/ghostdesk/ghostdesk.env" >&2
    echo "  установить: appstack → 1) Сервисы → 3) GhostDesk → 2) Установить" >&2
    return 1
  fi

  local vnc token dom scheme state
  vnc=$(_gs_env GHOSTDESK_VNC_PASSWORD)
  token=$(_gs_env GHOSTDESK_AUTH__TOKEN)
  dom=$(_gs_domain)
  scheme=http
  [[ -f /opt/ghostdesk/tls/server.crt ]] && scheme=https

  # состояние контейнера
  state="не запущен"
  if command -v docker >/dev/null 2>&1; then
    local st
    st=$(docker inspect ghostdesk --format '{{.State.Status}}' 2>/dev/null || true)
    [[ -n "$st" ]] && state="$st"
  fi

  echo "GhostDesk — доступ"
  echo "────────────────────────────────────────────"
  printf '  состояние:  %s\n' "$state"
  if [[ -n "$dom" ]]; then
    printf '  адрес:      https://%s\n' "$dom"
  else
    printf '  адрес:      (домен не задан; локально %s://127.0.0.1:6080)\n' "$scheme"
  fi
  printf '  логин:      desk\n'
  if (( show_pass )); then
    printf '  пароль:     %s\n' "${vnc:-—}"
  else
    printf '  пароль:     ••••••••  (скрыт)\n'
  fi
  echo
  echo "  noVNC (внутри): тот же пароль"
  echo "  MCP-токен:      ${token:0:8}…  (только для OpenClaw, не для входа)"
  echo
  echo "  файл: /opt/ghostdesk/ghostdesk.env"
}

# сменить VNC-пароль: пересоздаёт контейнер и basic_auth
ghostdesk_set_password() {
  local newpass="${1:-}"
  if [[ -z "$newpass" ]]; then
    echo "использование: appstack ghostdesk password <новый-пароль>" >&2
    return 1
  fi
  [[ -r /opt/ghostdesk/ghostdesk.env ]] || { echo "GhostDesk не установлен" >&2; return 1; }

  # 1) env-файл
  if grep -q '^GHOSTDESK_VNC_PASSWORD=' /opt/ghostdesk/ghostdesk.env; then
    sed -i.bak "s|^GHOSTDESK_VNC_PASSWORD=.*|GHOSTDESK_VNC_PASSWORD=${newpass}|" /opt/ghostdesk/ghostdesk.env
  else
    printf 'GHOSTDESK_VNC_PASSWORD=%s\n' "$newpass" >> /opt/ghostdesk/ghostdesk.env
  fi
  chmod 600 /opt/ghostdesk/ghostdesk.env
  echo "→ пароль обновлён в ghostdesk.env"

  # 2) secrets.yaml (для basic_auth)
  if grep -q '^GHOSTDESK_VNC_PASSWORD:' /etc/appstack/secrets.yaml 2>/dev/null; then
    sed -i.bak "s|^GHOSTDESK_VNC_PASSWORD:.*|GHOSTDESK_VNC_PASSWORD: ${newpass}|" /etc/appstack/secrets.yaml
  else
    printf 'GHOSTDESK_VNC_PASSWORD: %s\n' "$newpass" >> /etc/appstack/secrets.yaml
  fi
  chmod 600 /etc/appstack/secrets.yaml
  echo "→ пароль обновлён в secrets.yaml"

  # 3) пересоздать контейнер (env читается при старте)
  if command -v docker >/dev/null 2>&1 && docker inspect ghostdesk >/dev/null 2>&1; then
    docker rm -f ghostdesk >/dev/null 2>&1 || true
    echo "→ контейнер удалён, пересоздаю через движок…"
    local ui; ui=$(cd "$(dirname "${BASH_SOURCE[0]}")/../install/ui" && pwd)
    ( echo ghostdesk > /tmp/appstack-engine/selected
      rm -f /tmp/appstack-engine/status /tmp/appstack-engine/done
      bash "$ui/engine.sh" >/dev/null 2>&1 )
    echo "→ контейнер пересоздан"
  fi

  # 4) обновить Caddy (basic_auth)
  echo "→ обновляю Caddyfile…"
  local ui2; ui2=$(cd "$(dirname "${BASH_SOURCE[0]}")/../install/ui" && pwd)
  ( export APPSTACK_NO_MAIN=1; set +u
    cd "$ui2" || exit 1
    source ./menu.sh >/dev/null 2>&1
    type caddy_sync >/dev/null 2>&1 && caddy_sync ) || echo "  ⚠ caddy_sync не выполнен"

  echo
  echo "✓ готово. Новый пароль:"
  ghostdesk_creds
}
