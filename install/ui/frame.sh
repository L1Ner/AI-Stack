#!/usr/bin/env bash
# Каркас полноэкранного интерфейса: 3 панели, статусная строка, живой лог.
# Только UI: установка имитируется (очередь задач, часть — параллельно).
set -Eeuo pipefail
LOG=/tmp/appstack-frame.log
: > "$LOG"

rows=$(tput lines 2>/dev/null || echo 24)
cols=$(tput cols 2>/dev/null || echo 80)
STATE_H=6
STATUS_H=1
LOG_H=5

items=("Web Panel Proxy (VPN-панель)" "GhostDesk (рабочий стол)" "OpenClaw (AI-агент)" "Резервное копирование" "Мониторинг")
sel=(1 0 1 0 0)
cur=0

put() { printf '\e[%d;%dH%s' "$1" "$2" "$3"; }
hline() { local n=$2 s=""; while ((n-->0)); do s+="─"; done; put "$1" "$3" "$s"; }

cleanup() { tput rmcup 2>/dev/null || true; tput cnorm 2>/dev/null || true; }
trap cleanup EXIT

draw_state() {
  local r=1
  put $r 1 "┌─ СОСТОЯНИЕ СЕРВЕРА "
  hline $r $((cols-22)) 23
  put $r $cols "┐"
  local -a lines=(
    "✓ root               ✓ x86_64            ✓ страна: DE"
    "⚠ RAM 1962 МБ        ⚠ порт 443 занят    ✓ диск 16 ГБ"
    "✓ github.com          ✓ gum 2.0.2"
  )
  for ((r=2; r<STATE_H; r++)); do
    local t="${lines[$((r-2))]:-}"
    put $r 1 "│"
    put $r 2 "$(printf '%-*s' $((cols-3)) "$t")"
    put $r $cols "│"
  done
  put $STATE_H 1 "└"; hline $STATE_H $((cols-2)) 2; put $STATE_H $cols "┘"
}

draw_select() {
  local top=$((STATE_H+1)) bottom=$((rows-LOG_H-STATUS_H)) i r
  put $top 1 "┌─ ЧТО УСТАНОВИТЬ "
  hline $top $((cols-19)) 19
  put $top $cols "┐"
  for ((r=top+1; r<bottom; r++)); do
    i=$((r-top-1))
    local t=""
    if (( i < ${#items[@]} )); then
      local mark="[ ]"; (( sel[i] )) && mark="[x]"
      local ptr="  "; (( i == cur )) && ptr="> "
      t="$ptr$mark ${items[$i]}"
    fi
    put $r 1 "│"
    put $r 2 "$(printf '%-*s' $((cols-3)) "$t")"
    put $r $cols "│"
  done
  put $bottom 1 "└"; hline $bottom $((cols-2)) 2; put $bottom $cols "┘"
}

draw_status() {
  local r=$((rows-LOG_H))
  put $r 1 "$(printf '%-*s' $cols "${STATUS:-↑/↓ выбор · пробел отметить · Enter установить}")"
}

draw_logs() {
  local top=$((rows-LOG_H+1)) i=0 line
  while IFS= read -r line; do
    put $((top+i)) 1 "$(printf '%-*s' $cols "$line")"
    i=$((i+1)); (( i >= LOG_H-1 )) && break
  done < <(tail -n $((LOG_H-1)) "$LOG" 2>/dev/null)
}

draw() {
  draw_state; draw_select; draw_status; draw_logs
  put $rows 1 ""
}

# --- имитация установки: очередь + параллельные задачи ------------------------
sim_install() {
  STATUS="Установка…"; draw_status
  local -a q=("База ОС" "Web Panel Proxy" "OpenClaw" "Модели" "Память" "Бэкап" "Проверка")
  local n=${#q[@]} i=0
  for t in "${q[@]}"; do
    i=$((i+1))
    STATUS="● $t  ·  $i из $n  ·  $((i*100/n))%"
    echo "[$(date +%H:%M:%S)] $t — начало" >> "$LOG"
    draw_status; draw_logs
    sleep 1
    # часть задач выполняется параллельно
    if [[ "$t" == "OpenClaw" ]]; then
      ( sleep 1; echo "[$(date +%H:%M:%S)] (параллельно) загрузка моделей каталога" >> "$LOG" ) &
      ( sleep 2; echo "[$(date +%H:%M:%S)] (параллельно) проверка ключей" >> "$LOG" ) &
    fi
    echo "[$(date +%H:%M:%S)] $t — готово" >> "$LOG"
    draw_logs
    wait 2>/dev/null || true
  done
  STATUS="✓ Установка завершена. Профиль: /tmp/appstack-frame-profile.yaml"
  echo "[$(date +%H:%M:%S)] завершено" >> "$LOG"
  draw_status; draw_logs
}

tput smcup 2>/dev/null || true
tput civis 2>/dev/null || true
clear
draw
while :; do
  IFS= read -rsn1 k || k=""
  case "$k" in
    $'\e') read -rsn2 -t 0.1 e || e=""
           case "$e" in
             "[A") ((cur>0)) && cur=$((cur-1)) ;;
             "[B") ((cur<${#items[@]}-1)) && cur=$((cur+1)) ;;
           esac ;;
    " ") sel[$cur]=$(( 1 - sel[$cur] )) ;;
    "")  sim_install; break ;;
  esac
  draw
done
printf '\n'
