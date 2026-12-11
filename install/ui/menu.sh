#!/usr/bin/env bash
# AppStack — текстовое меню: диагностика, сервисы, настройки, установка, проверка.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
for lib in registry.sh providers.sh profile_save.sh keys.sh; do [[ -r "$HERE/$lib" ]] && . "$HERE/$lib"; done
registry_load 2>/dev/null || true
prov_load 2>/dev/null || true

B=$'\e[1m'; D=$'\e[2m'; R=$'\e[0m'
C1=$'\e[38;5;45m'; C2=$'\e[38;5;141m'; OK=$'\e[38;5;78m'
NO=$'\e[38;5;203m'; WARN=$'\e[38;5;214m'; DIM=$'\e[38;5;244m'
ST=/tmp/appstack-engine
W=74

preflight() {
  [[ $EUID -eq 0 ]] || { echo "нужен root"; exit 1; }
  local miss=() c
  for c in curl jq gum; do command -v "$c" >/dev/null || miss+=("$c"); done
  if (( ${#miss[@]} )); then
    echo "${WARN}Устанавливаю минимум: ${miss[*]}${R}"
    command -v apt-get >/dev/null && apt-get install -y -qq curl jq gum >/dev/null 2>&1
  fi
}

diag_cpu()  { awk -F': ' '/model name/{print $2; exit}' /proc/cpuinfo 2>/dev/null | sed 's/  */ /g' | cut -c1-22; }
diag_cores(){ nproc 2>/dev/null || echo "?"; }
diag_virt() { systemd-detect-virt 2>/dev/null || echo "—"; }
diag_ram()  { awk '/MemTotal/{t=$2}/MemAvailable/{a=$2}END{if(t>0)printf "%d/%d",(t-a)/1024,t/1024}' /proc/meminfo; }
diag_swap() { awk '/SwapTotal/{if($2==0)print "нет"; else printf "%dM",$2/1024}' /proc/meminfo; }
diag_disk() { df -h / 2>/dev/null | awk 'NR==2{gsub(/%/,"",$5);print $5}'; }
diag_443()  { ss -ltn 2>/dev/null | grep -q ':443 ' && echo "занят" || echo "свободен"; }
diag_caddy(){ command -v caddy >/dev/null && echo "caddy" || echo "нет"; }
diag_tun()  { ip -o link show 2>/dev/null | grep -qE 'tun|wg' && echo "есть" || echo "нет"; }
diag_time() { timedatectl show -p NTPSynchronized --value 2>/dev/null | grep -q yes && echo "ok" || echo "?"; }
diag_net()  { timeout 3 curl -sI https://api.telegram.org >/dev/null 2>&1 && echo "ok" || echo "нет"; }

job_running() { pgrep -f "engine.sh" >/dev/null 2>&1; }
bar() { local p=${1:-0} n=$(( ${1:-0} / 5 )) i o=""; for ((i=0;i<20;i++)); do (( i<n )) && o+="█" || o+="░"; done; printf '%s' "$o"; }

trunc() { local t="$1"; (( ${#t} > W )) && t="${t:0:$((W-1))}…"; printf '%s' "$t"; }
pad()   { local t="$1" n=$(( W - ${#1} )); (( n<0 )) && n=0; printf '%s%*s' "$t" "$n" ''; }
row()   { local t col="${2:-}"; t=$(trunc "$1"); local body; body=$(pad "$t")
          [[ -n "$col" ]] && body="${col}${body}${R}"
          printf '%s║%s %s %s║%s\n' "$C1" "$R" "$body" "$C1" "$R"; }
hr()    { printf '%s╠%s╣%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"; }

colored_log() {
  local line
  while IFS= read -r line; do
    case "$line" in
      *"✓"*) printf '%s%s%s\n' "$OK" "$line" "$R" ;;
      *"✗"*) printf '%s%s%s\n' "$NO" "$line" "$R" ;;
      *"⚠"*) printf '%s%s%s\n' "$WARN" "$line" "$R" ;;
      *"▶"*) printf '%s%s%s\n' "$C2" "$line" "$R" ;;
      *)     printf '%s\n' "$line" ;;
    esac
  done
}

status_plain() {
  local prog st d t pct
  prog=$(cat "$ST/progress" 2>/dev/null || echo "0/1")
  d=${prog%%/*}; t=${prog##*/}; (( t==0 )) && t=1
  pct=$(( d*100/t ))
  st=$(tail -n1 "$ST/status" 2>/dev/null || true)
  if job_running; then
    printf '◐ Установка  [%s] %d%%  %s' "$(bar $pct)" "$pct" "${st:-…}"
  elif [[ -n "$st" ]]; then
    printf '● Завершено  [%s] 100%%  %s' "$(bar 100)" "$st"
  else
    printf '○ Не запускалось  [%s] 0%%' "$(bar 0)"
  fi
}

# ─────────────── выбор сервисов ───────────────
ORDER=(); while read -r _k; do ORDER+=("$_k"); done < <(
  for i in "${!REG_IDS[@]}"; do
    k="${REG_KIND[$i]}"; [[ "$k" == "service" || "$k" == "config" ]] || continue
    printf '%s\t%s\n' "${REG_ORDER[$i]:-999}" "$i"
  done | sort -n | cut -f2)

declare -A CHOSEN NAME_OF GROUP_OF PARENT_OF
for i in "${!REG_IDS[@]}"; do
  id="${REG_IDS[$i]}"; NAME_OF[$id]="${REG_NAME[$i]}"; GROUP_OF[$id]="${REG_GROUP[$i]}"
  PARENT_OF[$id]="${REG_PARENT[$i]}"
  CHOSEN[$id]=0
done
for i in "${ORDER[@]}"; do
  id="${REG_IDS[$i]}"; [[ "${REG_KIND[$i]}" == "service" && "$id" != "upgrade" ]] && CHOSEN[$id]=1
done

sel_ids() { local i id o=""; for i in "${ORDER[@]}"; do id="${REG_IDS[$i]}"; [[ "${CHOSEN[$id]:-0}" == 1 ]] && o+="$id "; done; printf '%s' "$o"; }
count_sel(){ local n=0 i id; for i in "${ORDER[@]}"; do id="${REG_IDS[$i]}"; [[ "${CHOSEN[$id]:-0}" == 1 ]] && n=$((n+1)); done; echo "$n"; }

cascade_off() {
  local pid="$1" i id c
  for i in "${ORDER[@]}"; do
    id="${REG_IDS[$i]}"
    for c in $(reg_children "$pid" 2>/dev/null); do
      [[ "$id" == "$c" ]] && CHOSEN[$id]=0
    done
  done
}

toggle_idx() {
  local n="$1" id
  id="${REG_IDS[${ORDER[$((n-1))]}]}"
  if [[ "${CHOSEN[$id]:-0}" == 1 ]]; then CHOSEN[$id]=0; cascade_off "$id"; else CHOSEN[$id]=1; fi
}

parse_choice() {
  local a="${1//,/ }" tok from to k i id
  for tok in $a; do
    case "$tok" in
      all|ALL|все)   for i in "${ORDER[@]}"; do CHOSEN["${REG_IDS[$i]}"]=1; done ;;
      none|NONE|ничего) for i in "${ORDER[@]}"; do CHOSEN["${REG_IDS[$i]}"]=0; done ;;
      *-*) from="${tok%-*}"; to="${tok#*-}"
           if [[ "$from" =~ ^[0-9]+$ && "$to" =~ ^[0-9]+$ ]]; then
             for ((k=from;k<=to;k++)); do (( k>=1 && k<=${#ORDER[@]} )) && toggle_idx "$k"; done
           fi ;;
      *) [[ "$tok" =~ ^[0-9]+$ ]] && (( tok>=1 && tok<=${#ORDER[@]} )) && toggle_idx "$tok" ;;
    esac
  done
}

menu_services() {
  local n i id cur grp last=""
  while :; do
    clear
    printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
    row "Выбор сервисов" "$B"
    hr
    n=0
    for i in "${ORDER[@]}"; do
      id="${REG_IDS[$i]}"; grp="${GROUP_OF[$id]:-}"
      if [[ "$grp" != "$last" ]]; then
        [[ -n "$last" ]] && row ""
        row "  ${grp^^}" "$DIM"
        last="$grp"
      fi
      n=$((n+1))
      local mark ind
      [[ "${CHOSEN[$id]:-0}" == 1 ]] && mark="[x]" || mark="[ ]"
      if [[ -n "${PARENT_OF[$id]:-}" ]]; then ind="    "; else ind="  "; fi
      if [[ "${CHOSEN[$id]:-0}" == 1 ]]; then
        row "${ind}${mark} $(printf '%2d' $n)) ${NAME_OF[$id]}" "$OK"
      else
        row "${ind}${mark} $(printf '%2d' $n)) ${NAME_OF[$id]}" "$DIM"
      fi
    done
    hr
    row "Выбрано: $(count_sel) · ~$(reg_minutes $(sel_ids)) мин"
    printf '%s╚%s╝%s\n\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
    printf '   %sномера через пробел (5 7 9) · диапазон (5-9) · all / none · Enter — назад%s\n   %s> %s' "$DIM" "$R" "$C2" "$R"
    IFS= read -r cur || return 0
    [[ -z "$cur" ]] && return 0
    parse_choice "$cur"
  done
}

# ─────────────── настройки ───────────────
DOMAIN="${DOMAIN:-}"; ACME_EMAIL="${ACME_EMAIL:-}"
menu_provider() {
  local i n=1 a items=()
  while :; do
    clear
    printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
    row "Провайдер AI" "$B"; hr
    for i in "${!PROV_NAMES[@]}"; do row "  $(printf '%2d' $n)) ${PROV_NAMES[$i]}   ${PROV_TAGS[$i]}" ; items+=("$i"); n=$((n+1)); done
    hr; row "Enter — назад"
    printf '%s╚%s╝%s\n\n   %s> %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$R"
    IFS= read -r a || return 0
    [[ -z "$a" ]] && return 0
    if [[ "$a" =~ ^[0-9]+$ ]] && (( a>=1 && a<=${#PROV_NAMES[@]} )); then
      PROVIDER_IDX=$((a-1)); PROVIDER_NAME="${PROV_NAMES[$PROVIDER_IDX]}"
      keys_set PROVIDER_NAME "$PROVIDER_NAME" >/dev/null 2>&1 || true
      return 0
    fi
  done
}

menu_settings() {
  local a
  while :; do
    clear
    printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
    row "Настройки сервера" "$B"; hr
    row "  1) Домен          ${DOMAIN:-—}"
    row "  2) ACME email     ${ACME_EMAIL:-—}"
    row "  3) Провайдер AI   ${PROVIDER_NAME:-${PROV_NAMES[${PROVIDER_IDX:-0}]:-—}}"
    row "  4) API-ключ       $(keys_mask TIMEWEB_AI_KEY 2>/dev/null || echo —)"
    hr
    row "Enter — назад"
    printf '%s╚%s╝%s\n\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
    if job_running; then printf '   %sУстановка идёт — изменения применятся после завершения%s\n' "$WARN" "$R"; fi
    printf '   %s> %s' "$C2" "$R"
    IFS= read -r a || return 0
    case "$a" in
      "") return 0 ;;
      1) printf '\n   Домен: '; IFS= read -r DOMAIN ;;
      2) printf '\n   Email: '; IFS= read -r ACME_EMAIL ;;
      3) menu_provider ;;
      4) printf '\n   API-ключ (ввод скрыт): '; local k; IFS= read -rs k; echo
         [[ -n "$k" ]] && keys_set TIMEWEB_AI_KEY "$k" ;;
    esac
  done
}

# ─────────────── главное меню ───────────────
draw_main() {
  local cpu cores virt ram swap disk sp scol ts l1 l2
  cpu=$(diag_cpu); cores=$(diag_cores); virt=$(diag_virt)
  ram=$(diag_ram); swap=$(diag_swap); disk=$(diag_disk)
  clear
  printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  row "AppStack · $(hostname -s)" "$B"
  row "${cpu} · x${cores} · ${virt}   RAM ${ram} · SWAP ${swap}   диск ${disk}%"
  row ":443 $(diag_443) · caddy: $(diag_caddy) · туннели: $(diag_tun) · время: $(diag_time) · сеть: $(diag_net)"
  hr
  sp=$(status_plain); scol=""
  case "$sp" in ◐*) scol="$WARN" ;; ●*) scol="$OK" ;; *) [[ "$sp" == *✗* ]] && scol="$NO" ;; esac
  row "$sp" "$scol"
  ts=$(date +%H:%M:%S)
  l1=$(grep -a '^\[' "$ST/engine.log" 2>/dev/null | tail -n 2 | sed -n 1p | cut -c1-64)
  l2=$(grep -a '^\[' "$ST/engine.log" 2>/dev/null | tail -n 1 | cut -c1-64)
  row "${l1:-[$ts] —}" "$DIM"
  row "${l2:-[$ts] —}" "$DIM"
  hr
  row "  1) Выбрать сервисы        (выбрано: $(count_sel))"
  row "  2) Настройки сервера"
  row "  3) Запустить установку"
  row "  4) Проверка"
  row "  5) Лог"
  row "  6) Выход"
  printf '%s╚%s╝%s\n\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  if job_running; then
    printf '   %sУстановка идёт — можно менять выбор (попадёт в очередь) · Enter обновить · 5 лог · 6 выход%s\n' "$WARN" "$R"
  else
    printf '   %sномер + Enter · пустой Enter — обновить%s\n' "$DIM" "$R"
  fi
  printf '   %s> %s' "$C2" "$R"
}

preflight
mkdir -p "$ST"
if ! job_running; then rm -f "$ST/status" "$ST/progress"; echo "0/0" > "$ST/progress"; fi
trap 'stty sane 2>/dev/null; clear' EXIT

PROVIDER_IDX="${PROVIDER_IDX:-0}"
while :; do
  draw_main
  if IFS= read -r ans; then
    case "$ans" in
      1) menu_services
         if job_running; then
           sel_ids > "$ST/queue" 2>/dev/null || true
           echo "   ${OK}Добавлено в очередь: $(sel_ids)${R}"; sleep 1
         fi ;;
      2) menu_settings ;;
      3) if job_running; then echo "   ${WARN}установка уже идёт${R}"; sleep 1
         else
           ids=$(sel_ids)
           if [[ -z "$ids" ]]; then echo "   ${NO}не выбрано ни одного сервиса${R}"; sleep 1
           else
             printf '%s\n' $ids > "$ST/selected"
             SELECTED="$ids" PROVIDER_NAME="${PROV_NAMES[$PROVIDER_IDX]:-}" \
               DOMAIN="$DOMAIN" ACME_EMAIL="$ACME_EMAIL" profile_save >/dev/null 2>&1 || true
             setsid bash "$HERE/engine.sh" >"$ST/engine.log" 2>&1 </dev/null &
             echo "   ${OK}Установка запущена в фоне${R}"; sleep 1
           fi
         fi ;;
      4) mkdir -p "$ST"; printf 'verify\n' > "$ST/selected"
         bash "$HERE/engine.sh" >/dev/null 2>&1
         clear; printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         row "Проверка сервера" "$B"; hr
         tail -n 14 "$ST/engine.log" 2>/dev/null | colored_log
         printf '%s╚%s╝%s\n\n   Enter — назад' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         read -r _ ;;
      5) clear; printf '%sЛог установки (q — назад)%s\n\n' "$B" "$R"
         tail -n 40 "$ST/engine.log" 2>/dev/null | colored_log | less -R ;;
      6|q|Q) clear; exit 0 ;;
      "") : ;;
    esac
  fi
done
