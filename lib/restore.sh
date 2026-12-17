#!/usr/bin/env bash
# Применение восстановленного staging к серверу.
# На пустом сервере (нет /etc/aistack/secrets.yaml или нет данных) —
# применяем сразу. На рабочем — только по явному подтверждению.

restore_is_empty() {
  # сервер считается пустым, если нет ключевых данных
  [[ ! -f /etc/aistack/secrets.yaml ]] && return 0
  [[ ! -d /home/openclaw/.openclaw ]] && return 0
  return 1
}

# restore_apply <staging-dir>
restore_apply() {
  local src="${1:?укажи каталог staging}"
  [[ -d "$src" ]] || { echo "✗ нет каталога: $src" >&2; return 1; }

  echo "→ применяю восстановление из $src"
  local n=0

  # 1. /etc/aistack
  if [[ -d "$src/etc/aistack" ]]; then
    mkdir -p /etc/aistack
    cp -a "$src/etc/aistack/." /etc/aistack/ && n=$((n+1))
    echo "  ✓ /etc/aistack"
  fi

  # 2. /opt/aistack — только данные, не релизы
  if [[ -d "$src/opt/aistack" ]]; then
    mkdir -p /opt/aistack
    cp -a "$src/opt/aistack/." /opt/aistack/ 2>/dev/null && n=$((n+1))
    echo "  ✓ /opt/aistack"
  fi

  # 3. OpenClaw
  if [[ -d "$src/home/openclaw/.openclaw" ]]; then
    mkdir -p /home/openclaw/.openclaw
    cp -a "$src/home/openclaw/.openclaw/." /home/openclaw/.openclaw/ && n=$((n+1))
    chown -R openclaw:openclaw /home/openclaw/.openclaw 2>/dev/null || true
    echo "  ✓ /home/openclaw/.openclaw"
  fi

  # 4. Hermes
  if [[ -d "$src/root/.hermes" ]]; then
    mkdir -p /root/.hermes
    cp -a "$src/root/.hermes/." /root/.hermes/ && n=$((n+1))
    echo "  ✓ /root/.hermes"
  fi

  # 5. GhostDesk
  if [[ -d "$src/opt/ghostdesk" ]]; then
    mkdir -p /opt/ghostdesk
    cp -a "$src/opt/ghostdesk/." /opt/ghostdesk/ && n=$((n+1))
    echo "  ✓ /opt/ghostdesk"
  fi

  # 6. Docker-тома из tar.gz
  local tgz
  for tgz in "$src"/var/backups/aistack/*.tar.gz; do
    [[ -f "$tgz" ]] || continue
    local vol; vol=$(basename "$tgz" .tar.gz)
    if command -v docker >/dev/null 2>&1; then
      docker volume create "$vol" >/dev/null 2>&1 || true
      if docker run --rm -v "$vol":/data -v "$(dirname "$tgz")":/in:ro alpine \
           tar xzf "/in/$(basename "$tgz")" -C /data >>/tmp/aistack-restore.log 2>&1; then
        echo "  ✓ docker volume $vol"
        n=$((n+1))
      else
        echo "  ⚠ docker volume $vol не восстановлен"
      fi
    fi
  done

  # 7. SQLite-снимок OpenClaw
  if [[ -f "$src/tmp/aistack-main.sqlite" ]]; then
    local db=/home/openclaw/.openclaw/agents/main/agent/openclaw-agent.sqlite
    mkdir -p "$(dirname "$db")"
    cp -a "$src/tmp/aistack-main.sqlite" "$db" && chown openclaw:openclaw "$db" 2>/dev/null || true
    echo "  ✓ БД OpenClaw"
    n=$((n+1))
  fi

  echo "→ применено разделов: $n"
  return 0
}

# Интеллектуальный вход: пустой сервер → применить сразу, иначе staging
restore_smart() {
  local dst="${1:-}"
  if [[ -z "$dst" ]]; then
    evening=$(ls -dt /var/restore/* 2>/dev/null | head -1)
    dst="${evening:-}"
  fi
  [[ -n "$dst" && -d "$dst" ]] || { echo "✗ нет staging для применения" >&2; return 1; }
  if restore_is_empty; then
    echo "→ сервер пустой — применяю автоматически"
    restore_apply "$dst"
  else
    echo "→ сервер рабочий — только staging: $dst"
    echo "  применить вручную: aistack restore apply $dst"
    echo "  (будет перезаписано: /etc/aistack, /home/openclaw/.openclaw, тома)"
  fi
}
