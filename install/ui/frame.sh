#!/usr/bin/env bash
# Каркас: цветной полноэкранный интерфейс, дерево выбора, статус, живые логи.
set -Eeuo pipefail
LOG=/tmp/appstack-frame.log; : > "$LOG"

rows=$(tput lines 2>/dev/null || echo 24); cols=$(tput cols 2>/dev/null || echo 80)
(( rows < 18 )) && rows=18
(( cols < 60 )) && cols=60
STATE_H=5; STATUS_H=1; LOG_H=6

C_R=$'\e[0m'; C_B=$'\e[1m'; C_D=$'\e[2m'
C_GRN=$'\e[32m'; C_YEL=$'\e[33m'; C_RED=$'\e[31m'; C_CYN=$'\e[36m'; C_MAG=$'\e[35m'
C_BG=$'\e[48;5;236m'; C_W=$'\e[97m'

# дерево: 1 = группа, 2 = пункт, префикс отображения
tree=(
 "1|Сервисы||"
 "2|Web Panel Proxy (VPN-панель)|1|wpp"
 "2|GhostDesk (рабочий стол)|1|desk"
 "2|OpenClaw (AI-агент)|1|openclaw"
 "1|Дополнительно||"
 "2|Резервное копирование|5|backup"
 "2|Мониторинг|5|mon"
)
sel=(0 1 0 1 0 1 0); cur=0
STATUS=""
put() { printf '\e[%d;%dH%s' "$1" "$2" "$3"; }
hline() { local n=$2 s=""; while ((n-->0)); do s+="─"; done; put "$1" "$3" "$s"; }
cleanup() { tput rmcup 2>/dev/null||true; tput cnorm 2>/dev/null||true; }
trap cleanup EXIT
pad() { printf '%-*s' "$1" "$2"; }


# --- реальные проверки для панели состояния (3 строки) ----------------------
STATE_LINES=()
collect_state() {
  STATE_LINES=()
  local cpu cores virt ram avail swap dline port443 tun arm inst arch
  # CPU: короткая модель + ядра + тип виртуализации
  cpu=$(awk -F: '/model name/{print $2; exit}' /proc/cpuinfo 2>/dev/null | sed 's/^ *//' | awk '{print $1}' | cut -c1-14)
  cores=$(nproc 2>/dev/null || echo "?")
  virt=$(systemd-detect-virt 2>/dev/null || echo "?")
  # RAM и swap (swap — только факт наличия)
  ram=$(awk '/MemTotal/{printf "%d",$2/1024}' /proc/meminfo 2>/dev/null || echo 0)
  avail=$(awk '/MemAvailable/{printf "%d",$2/1024}' /proc/meminfo 2>/dev/null || echo 0)
  swap=$(awk '/SwapTotal/{printf "%d",$2/1024}' /proc/meminfo 2>/dev/null || echo 0)
  local swaptxt="${C_RED}нет${C_R}"; (( swap > 0 )) && swaptxt="${C_GRN}есть${C_R}"
  # Диск: свободно/занято + тип носителя
  local dfree dpct rota dtype
  read -r dfree dpct <<<"$(df -Ph / 2>/dev/null | awk 'NR==2{print $4, $5}')"
  rota=$(lsblk -dno ROTA 2>/dev/null | head -1)
  case "$rota" in 0) dtype="SSD";; 1) dtype="HDD";; *) dtype="?";; esac
  dline="Диск / ${dfree} своб (${dpct}) · ${dtype}"
  # Порт 443 — единственный, который важен
  if ss -ltn 2>/dev/null | awk '{print $4}' | grep -q ':443$'; then
    port443="${C_YEL}443 занят${C_R}"
  else
    port443="${C_GRN}443 своб${C_R}"
  fi
  # TUN/TAP
  if [[ -c /dev/net/tun ]] && { : <>/dev/net/tun; } 2>/dev/null; then tun="${C_GRN}VPN-модуль${C_R}"; else tun="${C_RED}VPN-модуль нет${C_R}"; fi
  # Чистый сервер
  inst=""
  [[ -d /opt/openclaw ]] && inst+="openclaw "
  [[ -d /opt/tproxy-panel ]] && inst+="wpp "
  [[ -d /opt/appstack ]] && inst+="appstack "
  [[ -f /etc/caddy/Caddyfile ]] && inst+="caddy "
  local insttxt; [[ -z "$inst" ]] && insttxt="${C_GRN}чистый${C_R}" || insttxt="${C_YEL}есть: ${inst}${C_R}"
  # Архитектура
  arch=$(uname -m)
  arm=""; [[ "$arch" != "x86_64" ]] && arm="  ${C_RED}✗ WPP${C_R} (только x86_64)"

  STATE_LINES+=("  ${C_GRN}✓${C_R} ${cpu} · ${cores}C · ${virt}    ${C_GRN}✓${C_R} RAM ${ram}/${avail} МБ · swap ${swap}МБ ${swaptxt}")
  STATE_LINES+=("  ${C_GRN}✓${C_R} ${dline}    ${port443}    ${insttxt}    ${tun}${arm}")
}

draw_state() {
  put 1 1 "${C_CYN}┌─ СОСТОЯНИЕ СЕРВЕРА ${C_R}"; hline 1 $((cols-23)) 23; put 1 $cols "${C_CYN}┐${C_R}"
  local -a L=("${STATE_LINES[@]:-}")
  local r
  for ((r=2; r<STATE_H; r++)); do
    put $r 1 "${C_CYN}│${C_R}"; put $r 2 "$(printf '%-*s' $((cols-3)) "${L[$((r-2))]:-}")"; put $r $cols "${C_CYN}│${C_R}"
  done
  put $STATE_H 1 "${C_CYN}└${C_R}"; hline $STATE_H $((cols-2)) 2; put $STATE_H $cols "${C_CYN}┘${C_R}"
}

draw_tree() {
  local top=$((STATE_H+1)) bottom=$((rows-LOG_H-STATUS_H-1)) r i
  put $top 1 "${C_CYN}┌─ ЧТО УСТАНОВИТЬ ${C_R}"; hline $top $((cols-20)) 20; put $top $cols "${C_CYN}┐${C_R}"
  for ((r=top+1; r<bottom; r++)); do
    i=$((r-top-1)); local t=""
    if (( i < ${#tree[@]} )); then
      IFS='|' read -r kind label parent key <<<"${tree[$i]}"
      if [[ "$kind" == "1" ]]; then
        t="${C_MAG}${C_B}${label}${C_R}"
      else
        local mark="${C_D}[ ]${C_R}"; (( ${sel[$i]} )) && mark="${C_GRN}[x]${C_R}"
        local ptr="    "; (( i == cur )) && ptr="${C_CYN}  > ${C_R}"
        t="${ptr}${mark} ${label}"
      fi
    fi
    put $r 1 "${C_CYN}│${C_R}"; put $r 2 "$(printf '%-*s' $((cols-3)) "$t")"; put $r $cols "${C_CYN}│${C_R}"
  done
  put $bottom 1 "${C_CYN}└${C_R}"; hline $bottom $((cols-2)) 2; put $bottom $cols "${C_CYN}┘${C_R}"
}

draw_status() {
  local r=$((rows-LOG_H))
  # без цветной плашки: тонкая линия-разделитель + акцентный текст
  put $r 1 "${C_CYN}$(pad "$cols" "─")${C_R}"
  put $r 1 "${C_B}${C_CYN} ▶ ${C_R}${STATUS:-↑/↓ выбор · пробел отметить · Enter установить}${C_R}"
}

draw_logs() {
  local top=$((rows-LOG_H+1)) r i=0 line
  put $top 1 "${C_CYN}┌─ ЛОГИ ${C_R}"; hline $top $((cols-9)) 9; put $top $cols "${C_CYN}┐${C_R}"
  for ((r=top+1; r<rows; r++)); do
    line=$(sed -n "$((i+1))p" <(tail -n $((LOG_H-2)) "$LOG" 2>/dev/null) 2>/dev/null || true)
    put $r 1 "${C_CYN}│${C_R}"; put $r 2 "${C_D}$(pad $((cols-3)) "${line}")${C_R}"; put $r $cols "${C_CYN}│${C_R}"
    i=$((i+1))
  done
  put $rows 1 "${C_CYN}└${C_R}"; hline $rows $((cols-2)) 2; put $rows $cols "${C_CYN}┘${C_R}"
}

draw() { draw_state; draw_tree; draw_status; draw_logs; }

sim_install() {
  local -a q=("База ОС" "Web Panel Proxy" "OpenClaw" "Модели" "Память" "Бэкап" "Проверка")
  local n=${#q[@]} i=0 t
  for t in "${q[@]}"; do
    i=$((i+1))
    STATUS=" ● $t · $i из $n · $((i*100/n))%"
    echo "[$(date +%H:%M:%S)] $t — начало" >> "$LOG"; draw_status; draw_logs
    sleep 1
    if [[ "$t" == "OpenClaw" ]]; then
      ( sleep 1; echo "[$(date +%H:%M:%S)] ↳ параллельно: каталог моделей" >> "$LOG" ) &
      ( sleep 2; echo "[$(date +%H:%M:%S)] ↳ параллельно: проверка ключей" >> "$LOG" ) &
    fi
    echo "[$(date +%H:%M:%S)] $t — готово" >> "$LOG"; draw_logs
    wait 2>/dev/null || true
  done
  STATUS=" ✓ Установка завершена · профиль /tmp/appstack-frame-profile.yaml"
  echo "[$(date +%H:%M:%S)] завершено" >> "$LOG"; draw_status; draw_logs
}

collect_state
tput smcup 2>/dev/null || true; tput civis 2>/dev/null || true; clear; draw
while :; do
  IFS= read -rsn1 k || k=""
  case "$k" in
    $'\e') read -rsn2 -t 0.1 e || e=""
           case "$e" in
             "[A") for ((j=cur-1;j>=0;j--)); do [[ "${tree[$j]%%|*}" == "2" ]] && { cur=$j; break; }; done ;;
             "[B") for ((j=cur+1;j<${#tree[@]};j++)); do [[ "${tree[$j]%%|*}" == "2" ]] && { cur=$j; break; }; done ;;
           esac ;;
    " ") sel[$cur]=$(( 1 - ${sel[$cur]} )) ;;
    "") sim_install; break ;;
  esac
  draw
done
printf '\n'
