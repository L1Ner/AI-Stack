#!/usr/bin/env bash
# Движок задач: выбор из дерева, зависимости, параллельность, ошибки.
set -Eeuo pipefail
DRY=0; [[ "${1:-}" == "--dry-run" ]] && DRY=1
STATE="${STATE:-/tmp/appstack-engine}"; mkdir -p "$STATE"
LOG="$STATE/engine.log"; STATUS="$STATE/status"; DONE="$STATE/done"
PROG="$STATE/progress"; ERRS="$STATE/errors"; SKIP="$STATE/skipped"; STOP="$STATE/stopped"
SEL="$STATE/selected"
: > "$LOG"; : > "$DONE"; : > "$STATUS"; : > "$ERRS"; : > "$SKIP"; : > "$STOP"

log() { echo "[$(date +%H:%M:%S)] $*" >> "$LOG"; }
status() { echo "$1" >> "$STATUS"; }
is_done() { grep -qx "$1" "$DONE" 2>/dev/null; }
is_bad() { grep -qx "$1" "$ERRS" "$SKIP" 2>/dev/null; }
# базовые задачи выполняются всегда; остальные — если выбраны или нужны как зависимость
want() {
  case "$1" in packages|harden|edge) return 0 ;; esac
  [[ ! -s "$SEL" ]] && return 0
  if grep -qx "$1" "$SEL"; then return 0; fi
  # автоматически тянем зависимости выбранного
  local e n d c ds x
  for e in "${TASKS[@]}"; do
    IFS='|' read -r n d c ds <<<"$e"
    grep -qx "$n" "$SEL" || continue
    IFS=',' read -ra need <<<"$d"
    for x in "${need[@]}"; do if [[ "$x" == "$1" ]]; then return 0; fi; done
  done
  return 1
}

# имя | зависимости | критично | описание
TASKS=(
 "packages||1|Базовые пакеты"
 "harden|packages|1|SSH и firewall"
 "edge|packages|1|Edge"
 "openclaw|packages|1|OpenClaw"
 "wpp|edge|1|Web Panel Proxy"
 "docker|harden,edge|0|Docker"
 "models|openclaw|0|Провайдеры и модели"
 "memory|models|0|Память"
 "channels|openclaw|0|Каналы Telegram"
 "tgproxy|edge|0|Telegram Web Proxy"
 "compose|docker|0|Docker-сервисы"
 "backup|harden|0|Резервное копирование"
 "verify|models,memory,channels,compose,backup|0|Проверка"
)
echo "0/${#TASKS[@]}" > "$PROG"

task_cmd() {
  if (( DRY )); then log "[dry-run] $1: команды не выполняются"; sleep 0.3; return 0; fi
  case "$1" in
    packages) sleep 3; log "пакеты установлены" ;;
    harden)   sleep 2; log "SSH-уровень 3, ufw включён" ;;
    edge)     sleep 2; log "edge установлен, ACME настроен" ;;
    openclaw) sleep 4; log "OpenClaw установлен" ;;
    wpp)      sleep 3; log "WPP установлен, панель на localhost" ;;
    docker)   sleep 3; log "Docker установлен" ;;
    models)   sleep 2; log "провайдеры и модели записаны" ;;
    memory)   sleep 2; log "эмбеддинги настроены" ;;
    channels) sleep 2; log "Telegram канал настроен" ;;
    tgproxy)  sleep 2; log "Telegram web proxy поднят" ;;
    compose)  sleep 3; log "Docker-сервисы подняты" ;;
    backup)   sleep 2; log "restic инициализирован" ;;
    verify)   sleep 2; log "проверки пройдены" ;;
  esac
}

run_task() {
  local name="$1" desc="$2" crit="$3"
  log "▶ $desc — начало"; status "● $desc"
  if ! task_cmd "$name"; then
    echo "$name" >> "$ERRS"; log "✗ $desc — ОШИБКА"
    if [[ "$crit" == "1" ]]; then
      echo "$name" >> "$STOP"; status "✗ Критическая ошибка: $desc — установка остановлена"
    else
      status "⚠ $desc — ошибка, продолжаю"
    fi
    return 1
  fi
  echo "$name" >> "$DONE"
  echo "$(wc -l < "$DONE")/${#TASKS[@]}" > "$PROG"
  log "✓ $desc — готово"
}

wait_deps() {
  local deps="$1" d
  local -a arr=()
  if [[ -n "$deps" ]]; then IFS=',' read -ra arr <<<"$deps"; fi
  for d in ${arr[@]+"${arr[@]}"}; do
    if [[ -z "$d" ]]; then continue; fi
    while ! is_done "$d" && ! is_bad "$d"; do
      if [[ -s "$STOP" ]]; then return 1; fi
      sleep 0.2
    done
    if is_bad "$d"; then return 1; fi
  done
}

main() {
  local entry name deps crit desc
  for entry in "${TASKS[@]}"; do
    IFS='|' read -r name deps crit desc <<<"$entry"
    if ! want "$name"; then
      echo "$name" >> "$SKIP"; log "– $desc — не выбрано"; continue
    fi
    ( if ! wait_deps "$deps"; then
        echo "$name" >> "$SKIP"; log "– $desc — пропущено (зависимость не выполнена)"; exit 0
      fi
      run_task "$name" "$desc" "$crit" || exit 1 ) &
  done
  wait || true
  if [[ -s "$STOP" ]]; then log "остановлено критической ошибкой"
  elif [[ -s "$ERRS" ]]; then status "⚠ Завершено с предупреждениями: $(tr '\n' ' ' < "$ERRS")"
  elif [[ -s "$SKIP" ]]; then status "✓ Завершено, пропущено: $(tr '\n' ' ' < "$SKIP")"
  else status "✓ Установка завершена"; fi
  log "движок завершён"
}
main "$@"
