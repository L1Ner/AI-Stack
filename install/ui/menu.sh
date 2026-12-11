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

draw() {
  clear
  local cpu cores virt ram swap disk warn=0 c
  cpu=$(diag_cpu); cores=$(diag_cores); virt=$(diag_virt); ram=$(diag_ram); swap=$(diag_swap); disk=$(diag_disk)
  printf '%s╔══════════════════════════════════════════════════════════════════════╗%s\n' "$C1" "$R"
  printf '%s║%s  %s%sAppStack%s %s· %s%s%s   %s⚙%s %s · ◉%s · %s   %sRAM%s %s · %sSWAP%s %s   %sдиск%s %s%%   %s║%s\n' \
    "$C1" "$R" "$B" "$C2" "$R" "$DIM" "$R" "$(hostname -s)" "$DIM" "$R" "$DIM" "$cpu" "$cores" "$virt" "$DIM" "$R" "$ram" "$DIM" "$R" "$swap" "$DIM" "$R" "$disk" "$C1" "$R"
  printf '%s║%s  %s:443%s %s · %sесть:%s %s · %sтуннели%s %s · %sвремя%s %s · %sсеть%s %s          %s║%s\n' \
    "$C1" "$R" "$DIM" "$R" "$(diag_443)" "$DIM" "$R" "$(diag_caddy)" "$DIM" "$R" "$(diag_tun)" "$DIM" "$R" "$(diag_time)" "$DIM" "$R" "$(diag_net)" "$C1" "$R"
  printf '%s╚══════════════════════════════════════════════════════════════════════╝%s\n' "$C1" "$R"
  printf '\n  %s\n' "$(status_line)"
  printf '%s──────────────────────────────────────────────────────────────────────%s\n' "$DIM" "$R"
  printf '\n   %s1)%s Выбрать сервисы      %s(%s)%s\n' "$B" "$R" "$DIM" "${#REG_IDS[@]} доступно" "$R"
  printf '   %s2)%s Настройки сервера\n' "$B" "$R"
  printf '   %s3)%s Запустить установку\n' "$B" "$R"
  printf '   %s4)%s Проверка\n' "$B" "$R"
  printf '   %s5)%s Лог\n' "$B" "$R"
  printf '   %s6)%s Выход\n' "$B" "$R"
  printf '\n   %sномер + Enter · пустой Enter — обновить статус%s\n   %s> %s' "$DIM" "$R" "$C2" "$R"
}

update_status_only() { printf '\e[6;1H\e[K  %s' "$(status_line)"; }

preflight
trap 'stty sane 2>/dev/null; clear' EXIT
while :; do
  draw
  if IFS= read -r ans; then
    case "$ans" in
      1) echo; echo "   ${DIM}выбор сервисов — в разработке${R}"; sleep 1 ;;
      2) echo; echo "   ${DIM}настройки — в разработке${R}"; sleep 1 ;;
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
