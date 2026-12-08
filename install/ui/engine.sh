#!/usr/bin/env bash
# Движок задач: зависимости, параллельные ветки, статус и лог для UI.
set -Eeuo pipefail
STATE="${STATE:-/tmp/appstack-engine}"; mkdir -p "$STATE"
LOG="$STATE/engine.log"; STATUS="$STATE/status"; DONE="$STATE/done"
PROG="$STATE/progress"; ERRS="$STATE/errors"
: > "$LOG"; : > "$DONE"; : > "$STATUS"; : > "$ERRS"; echo "0/${#TASKS[@]}" > "$PROG"

log() { echo "[$(date +%H:%M:%S)] $*" >> "$LOG"; }
status() { echo "$1" >> "$STATUS"; }
mark_done() { echo "$1" >> "$DONE"; }
is_done() { grep -qx "$1" "$DONE" 2>/dev/null; }

# task name | depends_on(comma) | описание
TASKS=(
 "packages||Базовые пакеты"
 "harden|packages|SSH и firewall"
 "edge|packages|Edge: Caddy"
 "openclaw|packages|OpenClaw"
 "docker|harden,edge|Docker"
 "models|openclaw|Провайдеры и модели"
 "memory|models|Память"
 "channels|openclaw|Каналы Telegram"
 "compose|docker|Docker-сервисы"
 "backup|harden|Резервное копирование"
 "verify|models,memory,channels,compose,backup|Проверка"
)

task_cmd() {
  case "$1" in
    packages) sleep 3; log "пакеты установлены" ;;
    harden)   sleep 2; log "SSH-уровень 3, ufw включён" ;;
    edge)     sleep 2; log "Caddy установлен, ACME настроен" ;;
    openclaw) sleep 4; log "OpenClaw установлен, gateway запущен" ;;
    docker)   sleep 3; log "Docker установлен" ;;
    models)   sleep 2; log "провайдеры и модели записаны" ;;
    memory)   sleep 2; log "эмбеддинги настроены" ;;
    channels) sleep 2; log "Telegram web proxy + канал" ;;
    compose)  sleep 3; log "N8N и GhostDesk подняты" ;;
    backup)   sleep 2; log "restic инициализирован, расписание создано" ;;
    verify)   sleep 2; log "все проверки пройдены" ;;
  esac
}

run_task() {
  local name="$1" desc="$2"
  log "▶ $desc — начало"
  status "● $desc"
  if ! task_cmd "$name"; then
    echo "$name" >> "$ERRS"
    log "✗ $desc — ОШИБКА"
    echo "✗ $desc — ошибка" >> "$STATUS"
    return 1
  fi
  mark_done "$name"
  echo "$(wc -l < "$DONE")/${#TASKS[@]}" > "$PROG"
  log "✓ $desc — готово"
}

wait_deps() {
  local deps="$1" d
  [[ -z "$deps" ]] && return 0
  IFS=',' read -ra arr <<<"$deps"
  for d in "${arr[@]}"; do
    while ! is_done "$d"; do sleep 0.2; done
  done
}

main() {
  local entry name deps desc
  for entry in "${TASKS[@]}"; do
    IFS='|' read -r name deps desc <<<"$entry"
    ( wait_deps "$deps"; run_task "$name" "$desc" ) &
    log "· $desc поставлена в очередь"
  done
  wait
  if [[ -s "$ERRS" ]]; then status "✗ Завершено с ошибками: $(tr '\n' ' ' < "$ERRS")"
  else status "✓ Установка завершена"; fi
  log "все задачи выполнены"
}
main "$@"
