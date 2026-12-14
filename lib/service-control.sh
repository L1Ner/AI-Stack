#!/usr/bin/env bash
# Управление сервисами: запуск/остановка/статус + автозапуск.
# GhostDesk — docker-контейнер, Ollama — systemd-служба.
# Остановка НЕ удаляет данные: они на диске (bind-mount / docker volume).

_svc_kind() {  # docker | systemd | unknown
  case "$1" in
    ghostdesk) echo docker ;;
    ollama)    echo systemd ;;
    n8n|searxng) echo docker ;;
    *)         echo unknown ;;
  esac
}

_svc_data() {  # где данные (для честного сообщения)
  case "$1" in
    ghostdesk) echo "/opt/ghostdesk/home" ;;
    ollama)    echo "/usr/share/ollama" ;;
    n8n)       echo "docker volume n8n_data" ;;
    searxng)   echo "/etc/appstack/searxng" ;;
    *)         echo "—" ;;
  esac
}

_svc_mem() {
  local id="$1" kind; kind=$(_svc_kind "$id")
  case "$kind" in
    docker)
      docker stats --no-stream --format '{{.MemUsage}}' "$id" 2>/dev/null | head -1 | cut -d/ -f1 | tr -d ' ' ;;
    systemd)
      local b; b=$(systemctl show "$id" -p MemoryCurrent --value 2>/dev/null)
      [[ -n "$b" && "$b" != "[not set]" && "$b" -gt 0 ]] 2>/dev/null && \
        awk -v b="$b" 'BEGIN{printf "%.0f MiB", b/1048576}' || echo "0 MiB" ;;
    *) echo "—" ;;
  esac
}

_svc_state() {
  local id="$1" kind; kind=$(_svc_kind "$id")
  case "$kind" in
    docker)
      docker inspect "$id" --format '{{.State.Status}}' 2>/dev/null | tr -d '\n' || echo "нет" ;;
    systemd)
      systemctl is-active "$id" 2>/dev/null || echo "inactive" ;;
    *) echo "неизвестно" ;;
  esac
}

_svc_autostart() {
  local id="$1" kind; kind=$(_svc_kind "$id")
  case "$kind" in
    docker)
      local p; p=$(docker inspect "$id" --format '{{.HostConfig.RestartPolicy.Name}}' 2>/dev/null)
      [[ "$p" == "unless-stopped" || "$p" == "always" ]] && echo "вкл" || echo "выкл" ;;
    systemd)
      systemctl is-enabled "$id" >/dev/null 2>&1 && echo "вкл" || echo "выкл" ;;
    *) echo "—" ;;
  esac
}

svc_status_one() {
  local id="$1"
  printf '  %-12s %-12s память: %-10s автозапуск: %-4s данные: %s\n' \
    "$id" "$(_svc_state "$id")" "$(_svc_mem "$id")" "$(_svc_autostart "$id")" "$(_svc_data "$id")"
}

svc_list() {
  echo "Сервисы"
  echo "──────────────────────────────────────────────────────────────────────"
  local id
  for id in ghostdesk ollama n8n searxng; do
    svc_status_one "$id"
  done
  echo
  echo "Остановка не удаляет данные: они на диске."
  echo "Автозапуск: appstack <сервис> autostart on|off"
}

svc_stop() {
  local id="${1:?сервис}" kind; kind=$(_svc_kind "$id")
  [[ "$kind" == unknown ]] && { echo "неизвестный сервис: $id" >&2; return 1; }
  local st; st=$(_svc_state "$id")
  if [[ "$st" == "exited" || "$st" == "inactive" || "$st" == "нет контейнера" ]]; then
    echo "→ $id уже остановлен"
    return 0
  fi
  local mem; mem=$(_svc_mem "$id")
  echo "→ останавливаю $id (освободится ~$mem)"
  case "$kind" in
    docker)  docker stop "$id" >/dev/null 2>&1 ;;
    systemd) systemctl stop "$id" >/dev/null 2>&1 ;;
  esac
  sleep 2
  echo "  состояние: $(_svc_state "$id")"
  echo "  данные целы: $(_svc_data "$id")"
  [[ "$id" == "ghostdesk" ]] && echo "  ⚠ MCP ghostdesk недоступен, пока контейнер остановлен"
  [[ "$id" == "ollama" ]] && echo "  ⚠ локальные модели недоступны, пока служба остановлена"
}

svc_start() {
  local id="${1:?сервис}" kind; kind=$(_svc_kind "$id")
  [[ "$kind" == unknown ]] && { echo "неизвестный сервис: $id" >&2; return 1; }
  echo "→ запускаю $id"
  case "$kind" in
    docker)
      docker start "$id" >/dev/null 2>&1 || { echo "  ✗ контейнер $id не создан — установите сервис" >&2; return 1; }
      local i=0
      while (( i < 20 )); do
        [[ "$(docker inspect "$id" --format '{{.State.Health.Status}}' 2>/dev/null)" == "healthy" ]] && break
        sleep 2; i=$((i+1))
      done ;;
    systemd)
      systemctl start "$id" >/dev/null 2>&1
      sleep 3 ;;
  esac
  echo "  состояние: $(_svc_state "$id")  память: $(_svc_mem "$id")"
}

svc_autostart_set() {
  local id="${1:?сервис}" mode="${2:?on|off}" kind; kind=$(_svc_kind "$id")
  [[ "$kind" == unknown ]] && { echo "неизвестный сервис: $id" >&2; return 1; }
  case "$mode" in
    on|off) ;;
    *) echo "укажи: on | off" >&2; return 1 ;;
  esac
  case "$kind" in
    docker)
      if [[ "$mode" == "on" ]]; then
        docker update --restart unless-stopped "$id" >/dev/null 2>&1
      else
        docker update --restart no "$id" >/dev/null 2>&1
      fi ;;
    systemd)
      if [[ "$mode" == "on" ]]; then systemctl enable "$id" >/dev/null 2>&1
      else systemctl disable "$id" >/dev/null 2>&1; fi ;;
  esac
  # запомнить в профиле
  if [[ -f /etc/appstack/profile.yaml ]]; then
    if grep -q "^  ${id}_autostart:" /etc/appstack/profile.yaml 2>/dev/null; then
      sed -i.bak "s|^  ${id}_autostart:.*|  ${id}_autostart: $mode|" /etc/appstack/profile.yaml
    else
      printf '  %s_autostart: %s\n' "$id" "$mode" >> /etc/appstack/profile.yaml
    fi
    rm -f /etc/appstack/profile.yaml.bak
  fi
  echo "✓ автозапуск $id: $mode (сейчас: $(_svc_autostart "$id"))"
}

# общая память: используется контейнерами/службами и свободно ли
svc_memory_report() {
  local total avail used
  total=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)
  avail=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
  used=$((total - avail))
  echo "Память сервера"
  echo "──────────────────────────────────────────────────────────"
  printf '  всего: %s МБ · занято: %s МБ · свободно: %s МБ\n' "$total" "$used" "$avail"
  echo
  local id
  for id in ghostdesk ollama n8n searxng; do
    local st; st=$(_svc_state "$id")
    [[ "$st" == "running" || "$st" == "active" ]] || continue
    printf '  %-12s %s\n' "$id" "$(_svc_mem "$id")"
  done
}
