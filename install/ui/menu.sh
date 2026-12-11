#!/usr/bin/env bash
# AppStack — главное меню: диагностика, живой статус, управление.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
for lib in registry.sh providers.sh profile_save.sh keys.sh; do [[ -r "$HERE/$lib" ]] && . "$HERE/$lib"; done
registry_load 2>/dev/null || true

B=$'\e[1m'; D=$'\e[2m'; R=$'\e[0m'
C1=$'\e[38;5;45m'; C2=$'\e[38;5;141m'; OK=$'\e[38;5;78m'; NO=$'\e[38;5;203m'
WARN=$'\e[38;5;214m'; DIM=$'\e[38;5;244m'
ST=/tmp/appstack-engine

# ── предусловия: минимум для самого меню ставим автоматически ──────────
preflight() {
  [[ $EUID -eq 0 ]] || { echo "нужен root"; exit 1; }
  local miss=()
  for c in curl jq gum; do command -v "$c" >/dev/null || miss+=("$c"); done
  if (( ${#miss[@]} )); then
    echo "${WARN}Устанавливаю минимум для меню: ${miss[*]}${R}"
    command -v apt-get >/dev/null && apt-get install -y -qq curl jq gum >/dev/null 2>&1
  fi
}

# ── диагностика (как в frame.sh) ───────────────────────────────────────
diag_cpu()  { awk -F': ' '/model name/{print $2; exit}' /proc/cpuinfo 2>/dev/null | sed 's/  */ /g' | cut -c1-24; }
diag_cores(){ nproc 2>/dev/null || echo "?"; }
diag_virt() { systemd-detect-virt 2>/dev/null || echo "—"; }
diag_ram()  { awk '/MemTotal/{t=$2}/MemAvailable/{a=$2}END{if(t>0)printf "%d/%d", (t-a)/1024, t/1024}' /proc/meminfo; }
diag_swap() { awk '/SwapTotal/{if($2==0)print "нет"; else printf "%dM", $2/1024}' /proc/meminfo; }
diag_disk() { df -h / 2>/dev/null | awk 'NR==2{gsub(/%/,"",$5);print $5}'; }
diag_443()  { if ss -ltn 2>/dev/null | grep -q ':443 '; then echo "${WARN}занят${R}"; else echo "свободен"; fi; }
diag_caddy(){ command -v caddy >/dev/null && echo "caddy" || echo ""; }
diag_tun()  { ip -o link show 2>/dev/null | grep -qE 'tun|wg' && echo "есть" || echo "нет"; }
diag_time() { timedatectl show -p NTPSynchronized --value 2>/dev/null | grep -q yes && echo "ok" || echo "?"; }
diag_net()  { timeout 3 curl -sI https://api.telegram.org >/dev/null 2>&1 && echo "ok" || echo "${WARN}нет${R}"; }

# ── статус движка ──────────────────────────────────────────────────────
job_running() { pgrep -f "engine.sh" >/dev/null 2>&1; }
bar() { local p=${1:-0} n=$(( ${1:-0} / 5 )) i out=""
  for ((i=0;i<20;i++)); do (( i<n )) && out+="█" || out+="░"; done; printf '%s' "$out"; }
diag_443_plain() { if ss -ltn 2>/dev/null | grep -q ':443 '; then echo "занят"; else echo "свободен"; fi; }
diag_net_plain() { timeout 3 curl -sI https://api.telegram.org >/dev/null 2>&1 && echo "ok" || echo "нет"; }
status_plain() {
  local prog st d t pct
  prog=$(cat "$ST/progress" 2>/dev/null || echo "0/1")
  d=${prog%%/*}; t=${prog##*/}; (( t==0 )) && t=1
  pct=$(( d*100/t ))
  st=$(tail -n1 "$ST/status" 2>/dev/null || true)
  if job_running; then printf '◐ Установка  [%s] %d%%  %s' "$(bar $pct)" "$pct" "${st:-…}"
  else printf '● Готово     [%s] 100%%  %s' "$(bar 100)" "${st:-ожидание}"; fi
}

status_line() {
  local prog st pct done_ total_
  prog=$(cat "$ST/progress" 2>/dev/null || echo "0/1")
  done_=${prog%%/*}; total_=${prog##*/}; (( total_==0 )) && total_=1
  pct=$(( done_*100/total_ ))
  st=$(tail -n1 "$ST/status" 2>/dev/null || true)
  if job_running; then
    printf '%s◐ Установка%s %s[%s]%s %d%%  %s' "$C2" "$R" "$C1" "$(bar $pct)" "$R" "$pct" "${st:-…}"
  else
    printf '%s● Готово%s      %s[%s]%s   %s' "$OK" "$R" "$DIM" "$(bar 100)" "$R" "${st:-нет данных}"
  fi
}

W=74
pad() { local t="$1" n=$(( W - ${#1} )); (( n < 0 )) && n=0; printf '%s%*s' "$t" "$n" ''; }
row() {
  local t="$1" col="${2:-}"
  if (( ${#t} > W )); then t="${t:0:$((W-1))}…"; fi
  local body; body=$(pad "$t")
  [[ -n "$col" ]] && body="${col}${body}${R}"
  printf '%s║%s %s %s║%s\n' "$C1" "$R" "$body" "$C1" "$R"
}
draw() {
  local cpu cores virt ram swap disk
  cpu=$(diag_cpu); cores=$(diag_cores); virt=$(diag_virt)
  ram=$(diag_ram); swap=$(diag_swap); disk=$(diag_disk)
  clear
  printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  row "AppStack · $(hostname -s)"
  row "${cpu} · x${cores} · ${virt}   RAM ${ram} · SWAP ${swap}   диск ${disk}%"
  row ":443 $(diag_443_plain) · есть: $(diag_caddy) · туннели $(diag_tun) · время $(diag_time) · сеть $(diag_net_plain)"
  printf '%s╠%s╣%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  local sp scol=""
  sp=$(status_plain)
  case "$sp" in
    ◐*) scol="$WARN" ;;
    ●*) scol="$OK" ;;
    *)   [[ "$sp" == *✗* ]] && scol="$NO" ;;
  esac
  row "$sp" "$scol"
  local l1 l2
  local _ts; _ts=$(date +%H:%M:%S)
  l1=$(grep -a '^\[' "$ST/engine.log" 2>/dev/null | tail -n 2 | sed -n 1p | cut -c1-66)
  l2=$(grep -a '^\[' "$ST/engine.log" 2>/dev/null | tail -n 1 | cut -c1-66)
  [[ -n "$l1" ]] || l1="[$_ts] —"
  [[ -n "$l2" ]] || l2="[$_ts] —"
  row "  ${l1:-—}"
  row "  ${l2:-—}"
  printf '%s╠%s╣%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  row "  1) Выбрать сервисы"
  row "  2) Настройки"
  row "  3) Запустить установку"
  row "  4) Проверка"
  row "  5) Лог"
  row "  6) Выход"
  printf '%s╚%s╝%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  if job_running; then
    printf '\n   %sУстановка идёт — доступны только Enter (обновить), 5 (лог), 6 (выход)%s\n' "$WARN" "$R"
  else
    printf '\n   %sномер + Enter · пустой Enter — обновить%s\n' "$DIM" "$R"
  fi
  printf '   %s> %s' "$C2" "$R"
}

update_status_only() { printf '\e[6;1H\e[K  %s' "$(status_line)"; }

preflight
if ! pgrep -f "engine.sh" >/dev/null 2>&1; then
  rm -f "$ST/status" "$ST/progress" 2>/dev/null || true
  echo "0/0" > "$ST/progress" 2>/dev/null || true
fi
trap 'stty sane 2>/dev/null; clear' EXIT
while :; do
  draw
  if IFS= read -r ans; then
    case "$ans" in
      1|2|3) if job_running; then echo "   ${WARN}Установка идёт — дождитесь завершения (Enter — обновить)${R}"; sleep 1; else
               echo; echo "   ${DIM}в разработке${R}"; sleep 1; fi ;;
      3) if job_running; then echo "   ${WARN}установка уже идёт${R}"; sleep 1
         else ids=$(for i in "${!REG_IDS[@]}"; do [[ "${REG_KIND[$i]}" == "service" ]] && printf '%s ' "${REG_IDS[$i]}"; done)
              mkdir -p "$ST"; printf '%s\n' $ids > "$ST/selected"
              setsid bash "$HERE/engine.sh" >"$ST/engine.log" 2>&1 </dev/null &
              echo "   ${OK}Установка запущена в фоне${R}"; sleep 1; fi ;;
      4) echo; mkdir -p "$ST"; printf 'verify\n' > "$ST/selected"; bash "$HERE/engine.sh" >/dev/null 2>&1
         tail -12 "$ST/engine.log" 2>/dev/null; echo; read -r _ ;;
      5) less "$ST/engine.log" 2>/dev/null || { echo "   лога нет"; sleep 1; } ;;
      6|q|Q) clear; exit 0 ;;
      "") : ;;
      *) : ;;
    esac
  fi
done
