#!/usr/bin/env bash
# Каркас: цветной полноэкранный интерфейс, дерево выбора, статус, живые логи.
set -Euo pipefail
LOG=/tmp/appstack-engine/engine.log
HERE=$(cd "$(dirname "$0")" && pwd)
for _lib in providers.sh registry.sh profile_save.sh keys.sh; do
  if [[ -r "$HERE/$_lib" ]]; then . "$HERE/$_lib"; fi
done
registry_load 2>/dev/null || true


command -v tput >/dev/null 2>&1 && [[ -n "${TERM:-}" ]] && { rows=$(tput lines 2>/dev/null || echo 24); cols=$(tput cols 2>/dev/null || echo 80); } || { rows=24; cols=80; }
(( rows < 18 )) && rows=18
rows=$((rows-1))
(( cols < 60 )) && cols=60
STATE_H=2; STATUS_H=1; LOG_H=6

C_R=$'\e[0m'; C_B=$'\e[1m'; C_D=$'\e[2m'
C_GRN=$'\e[32m'; C_YEL=$'\e[33m'; C_RED=$'\e[31m'; C_CYN=$'\e[36m'; C_MAG=$'\e[35m'
C_BG=$'\e[48;5;236m'; C_REV=$'\e[7m'; C_W=$'\e[97m'

# дерево: G|заголовок | I|метка | D|глубина | K|ключ
# группы сворачиваются стрелкой вправо
mapfile -t tree < <(build_tree)
sel=()
collapsed=()
for _i in "${!tree[@]}"; do
  IFS='|' read -r _k _ _ _ <<<"${tree[$_i]}"
  if [[ "$_k" == "I" ]]; then sel[$_i]=1; else sel[$_i]=0; fi
  collapsed[$_i]=0
done
cur=1
scroll=0
STATUS=""
SPIN=("⠋" "⠙" "⠹" "⠸" "⠼" "⠴" "⠦" "⠧" "⠇" "⠏")
SPIN_IDX=0
TAB=0
SCUR=0
PROVIDER_IDX=0
SET_N=13

build_vis() {
  vis=(); local i sd=-1 k l d key _
  for ((i=0; i<${#tree[@]}; i++)); do
    IFS='|' read -r k l d key _ <<<"${tree[$i]}"
    (( sd >= 0 && d > sd )) && continue
    sd=-1
    vis+=("$i")
    if [[ "$k" == "G" && ${collapsed[$i]} -eq 1 ]]; then sd=$d; fi
  done
}
vis_pos() { local i; for i in "${!vis[@]}"; do [[ "${vis[$i]}" == "$1" ]] && { echo "$i"; return; }; done; echo -1; }

hcount() { case "$1" in desk) echo 3;; prov) echo 3;; embed) echo 3;; edge) echo 2;; *) echo 1;; esac; }
put() { printf '\e[%d;%dH%s\e[K' "$1" "$2" "$3"; }
vis_cut() {
  local t="$1" w="$2"
  t=$(printf '%s' "$t" | sed -e 's/\x1b\[[0-9;]*[a-zA-Z]//g')
  printf '%s' "${t:0:$w}"
}
hline() { local n=$2 s=""; while ((n-->0)); do s+="─"; done; put "$1" "$3" "$s"; }
cleanup() { tput rmcup 2>/dev/null||true; tput cnorm 2>/dev/null||true; }
trap cleanup EXIT
pad() { printf '%-*s' "$1" "$2"; }



# --- восстановление выбора из профиля ---------------------------------------
load_profile() {
  local p="${PROFILE_FILE:-/etc/appstack/profile.yaml}"
  [[ -r "$p" ]] || return 0
  local wpp oc n8n tgp bk i k l d key _
  wpp=$(awk '/^  vpn:/{f=1} f&&/enabled:/{print $2; exit}' "$p")
  oc=$(awk '/^  openclaw:/{f=1} f&&/enabled:/{print $2; exit}' "$p")
  n8n=$(awk '/^    n8n:/{print $2; exit}' "$p")
  tgp=$(awk '/^    tgproxy:/{print $2; exit}' "$p")
  bk=$(awk '/^  backup:/{f=1} f&&/enabled:/{print $2; exit}' "$p")
  for ((i=0;i<${#tree[@]};i++)); do
    IFS='|' read -r k l d key _ <<<"${tree[$i]}"
    [[ "$k" != "I" ]] && continue
    case "$key" in
      wpp) [[ "$wpp" == "true" ]] && sel[$i]=1 || sel[$i]=0 ;;
      openclaw) [[ "$oc" == "true" ]] && sel[$i]=1 || sel[$i]=0 ;;
      n8n) [[ "$n8n" == "true" ]] && sel[$i]=1 || sel[$i]=0 ;;
      tgproxy) [[ "$tgp" == "true" ]] && sel[$i]=1 || sel[$i]=0 ;;
      s3) [[ "$bk" == "true" ]] && sel[$i]=1 || sel[$i]=0 ;;
    esac
  done
  log_profile_loaded=1
}

# --- реальные проверки для панели состояния (3 строки) ----------------------
STATE_LINES=()
collect_state() {
  STATE_LINES=()
  local cpu cores virt ram avail swap dline port443 tun arm inst arch clock net dpct dtype
  # CPU: короткая модель + ядра + тип виртуализации
  cpu=$(awk -F: '/model name/{print $2; exit}' /proc/cpuinfo 2>/dev/null \
    | sed -e 's/^ *//' -e 's/Intel(R) //g' -e 's/AMD //g' -e 's/(R)//g' -e 's/(TM)//g' \
          -e 's/CPU //g' -e 's/@.*//' -e 's/ *$//' | cut -c1-22)
  cores=$(nproc 2>/dev/null || echo "?")
  virt=$(systemd-detect-virt 2>/dev/null || echo "?")
  # RAM и swap (swap — только факт наличия)
  ram=$(awk '/MemTotal/{printf "%d",$2/1024}' /proc/meminfo 2>/dev/null || echo 0)
  avail=$(awk '/MemAvailable/{printf "%d",$2/1024}' /proc/meminfo 2>/dev/null || echo 0)
  swap=$(awk '/SwapTotal/{printf "%d",$2/1024}' /proc/meminfo 2>/dev/null || echo 0)
  clock=$(timedatectl show -p NTPSynchronized --value 2>/dev/null || echo "?")
  net=$(curl -sS -o /dev/null --max-time 4 https://api.timeweb.ai 2>/dev/null && echo ok || echo нет)
  local swaptxt="${C_D}SWAP нет${C_R}"; (( swap > 0 )) && swaptxt="${C_GRN}SWAP ${swap}МБ${C_R}"
  # Диск: свободно/занято + тип носителя
  local dfree rota
  read -r dfree dpct <<<"$(df -Ph / 2>/dev/null | awk 'NR==2{print $4, $5}')"
  rota=$(lsblk -dno ROTA 2>/dev/null | head -1)
  case "$rota" in 0) dtype="SSD";; 1) dtype="HDD";; *) dtype="?";; esac
  dline="Диск / ${dfree} своб (${dpct}) · ${dtype}"
  # Порт 443 — единственный, который важен
  if ss -ltn 2>/dev/null | awk '{print $4}' | grep -q ':443$'; then
    port443="${C_YEL}:443 занят${C_R}"
  else
    port443="${C_GRN}:443 своб${C_R}"
  fi
  # TUN/TAP
  if [[ -c /dev/net/tun ]] && { : <>/dev/net/tun; } 2>/dev/null; then tun="${C_GRN}туннели${C_R}"; else tun="${C_RED}туннели нет${C_R}"; fi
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

  local warns=0
  (( ram < 2048 )) && warns=$((warns+1))
  [[ "$port443" == *"занят"* ]] && warns=$((warns+1))
  [[ "$inst" != "" ]] && warns=$((warns+1))
  local verdict
  if (( warns == 0 )); then verdict="${C_GRN}✓ готов к установке${C_R}"
  else verdict="${C_YEL}⚠ предупреждений: $warns${C_R}"; fi
  STATE_LINES+=("  ${C_GRN}⚙${C_R} ${cpu} · ◉${cores} · ${virt}   ${C_GRN}RAM${C_R} ${ram}/${avail} · ${swaptxt}   ${C_GRN}диск${C_R} ${dpct} ${dtype}    ${verdict}")
  STATE_LINES+=("  ${port443}   $([[ -z "$inst" ]] && echo "${C_GRN}чистый${C_R}" || echo "${C_YEL}есть: ${inst}${C_R}")   ${tun}   $([[ "$clock" == "yes" ]] && echo "${C_GRN}время${C_R}" || echo "${C_YEL}время${C_R}") · ${C_GRN}сеть${C_R} ${net}${arm}")
}

clear_content() {
  local r
  for ((r=STATE_H+2; r<=rows-LOG_H-1; r++)); do
    put $r 1 "$(printf '%-*s' $cols '')"
  done
}

PROVIDERS=()
load_providers() {
  PROVIDERS=()
  local d="${PROVIDERS_DIR:-/home/user/Documents/Projects/appstack/providers.d}"
  [[ -d "$d" ]] || d="$(dirname "$0")/../..//providers.d"
  local f
  for f in "$d"/*.json; do
    [[ -r "$f" ]] || continue
    PROVIDERS+=("$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("name",sys.argv[1]))' "$f" 2>/dev/null)")
  done
  (( ${#PROVIDERS[@]} )) || PROVIDERS=("Timeweb" "RouterAI")
  PROVIDERS+=("Свой" "Настроить позже")
}

install_countdown() {
  local ids=("$@")
  local mins names
  mins=$(reg_minutes "${ids[@]}" 2>/dev/null || echo 0)
  names=$(reg_names "${ids[@]}" 2>/dev/null)
  put "$((rows-1))" 1 "${C_Y}Будет установлено: ${names} · ~${mins} мин · Enter — начать${C_R}"
  sleep 1
  local n
  for n in 3 2 1; do
    put "$((rows-1))" 1 "${C_Y}Старт через ${n}…  (Esc — отмена)${C_R}"
    sleep 1
  done
  put "$((rows-1))" 1 "${C_G}Установка началась · перейдите в «Настройки», можно менять остальное${C_R}"
}

reset_stale_state() {
  mkdir -p /tmp/appstack-engine 2>/dev/null || true
  if pgrep -f "/root/ui/engine.sh" >/dev/null 2>&1; then return 0; fi
  rm -f /tmp/appstack-engine/status /tmp/appstack-engine/errors \
        /tmp/appstack-engine/skipped /tmp/appstack-engine/stopped \
        /tmp/appstack-engine/running /tmp/appstack-engine/queue 2>/dev/null
  echo "0/14" > /tmp/appstack-engine/progress 2>/dev/null || true
}

build_selected() {
  local i kind label lvl k
  for i in "${!tree[@]}"; do
    IFS='|' read -r kind label lvl k _ <<<"${tree[$i]}"
    if [[ "$kind" == "I" ]] && (( ${sel[$i]:-0} )); then printf '%s ' "$k"; fi
  done
}

cascade_off() {
  local pid="$1" i kind label lvl k c
  for i in "${!tree[@]}"; do
    IFS='|' read -r kind label lvl k _ <<<"${tree[$i]}"
    for c in $(reg_children "$pid" 2>/dev/null); do
      if [[ "$k" == "$c" ]]; then sel[$i]=0; fi
    done
  done
}

save_profile_on_exit() {
  SELECTED=$(build_selected 2>/dev/null || true)
  if declare -F profile_save >/dev/null 2>&1; then
    profile_save >>"$LOG" 2>&1 || true
  fi
}
trap save_profile_on_exit EXIT

draw_state() {
  # Панели нет: две строки диагностики печатаются как обычный текст
  local r=1 i
  for ((i=0; i<${#STATE_LINES[@]}; i++)); do
    put $((r+i)) 1 "${STATE_LINES[$i]}"
  done
}

draw_buttons() {
  local r=$((rows-LOG_H-1))
  local running=0
  pgrep -f "/root/ui/engine.sh" >/dev/null 2>&1 && running=1
  local btn cnt=0 i k l d key _
  for ((i=0;i<${#tree[@]};i++)); do
    IFS='|' read -r k l d key _ <<<"${tree[$i]}"
    [[ "$k" == "I" ]] && (( sel[$i] )) && cnt=$((cnt+1))
  done
  if (( running )); then btn="${C_YEL}[ Добавить в очередь ]${C_R}"
  elif (( cnt == 0 )); then btn="${C_D}[ Начать установку ]${C_R}"
  else btn="${C_GRN}[ Начать установку ]${C_R}"; fi
  local hint="${C_D}s — старт · → Далее: настройки${C_R}"
  (( cnt == 0 )) && hint="${C_YEL}выберите хотя бы один сервис${C_R}"
  (( running )) && hint="${C_D}${cnt} в очереди · → Далее: настройки${C_R}"
  put $r 1 "$(printf '%-*s' $cols '')"
  put $r 2 " ${btn}    ${hint}"
}

draw_tabs() {
  local r=$((STATE_H+1)) t0 t1
  if (( TAB == 0 )); then t0="${C_REV} Установка ${C_R}"; t1="${C_D} Настройки ${C_R}"
  else t0="${C_D} Установка ${C_R}"; t1="${C_REV} Настройки ${C_R}"; fi
  local title="┌─ ${t0} │ ${t1} "
  put $r 1 "${C_CYN}${title}"
  local used=$(( 8 + 12 + 13 ))
  hline $r $((cols-used)) $((used+1))
  put $r $cols "${C_CYN}┐${C_R}"
}

set_edit() {
  local key="$1" cur="$2" title="$3" v
  if have_gum_tty; then
    v=$(gum input --header "$title" --value "$cur" 2>/dev/null) || return 1
  else
    printf '\n%s [%s]: ' "$title" "$cur" >&2; read -r v || return 1
  fi
  [[ -z "$v" ]] && return 1
  case "$key" in
    panel) PANEL_DOMAIN="$v" ;;
    vpn)   VPN_DOMAIN="$v" ;;
    email) ACME_EMAIL="$v" ;;
  esac
  local prof; prof="$(dirname "$0")/profile.sh"
  ( source "$prof"; profile_write "" "$PANEL_DOMAIN" "$VPN_DOMAIN" "$ACME_EMAIL" \
      "browser" "timeweb" "remote" "caddy" ) 2>/dev/null || true
  return 0
}
have_gum_tty() { command -v gum >/dev/null 2>&1 && [[ -t 0 && -t 1 ]]; }

draw_settings() {
  local _hint="Где взять: панель провайдера → API-ключи"
  if declare -F prov_load >/dev/null 2>&1; then
    (( ${#PROV_NAMES[@]} )) || prov_load 2>/dev/null || true
    local _i _cur="${PROVIDERS[${PROVIDER_IDX:-0}]}"
    for _i in "${!PROV_NAMES[@]}"; do
      if [[ "${PROV_NAMES[$_i]}" == "$_cur" && -n "${PROV_HINT[$_i]}" ]]; then _hint="${PROV_HINT[$_i]}"; fi
    done
  fi
  clear_content
  local top=$((STATE_H+1)) bottom=$((rows-LOG_H-2)) r i
  local -a lines=(
    "  Домены       panel: ${PANEL_DOMAIN:-vpn.example.com}"
    "               vpn:   ${VPN_DOMAIN:-node.example.com}"
    "  ACME email   ${ACME_EMAIL:-admin@example.com}"
    ""
    "  Провайдер AI  [ ${PROVIDERS[${PROVIDER_IDX:-0}]} ]   ⓘ Enter — сменить (список из реестра)",
    "  API-ключ      [ ••••••••••••••• ]",
    "                ⓘ ${_hint}",
    "  Модели       (•) Экономный ( ) Сбалансированный ( ) Максимум"
    "  Эмбеддинги   (•) Удалённые  ( ) Удалённые + Ollama ( ) Локальные"
    ""
    "  Бэкап        (•) S3        ( ) Нет"
    "  Бэкап время  03:00 ежедневно"
    ""
    "  SSH          (•) ключи + fail2ban ( ) пароль ( ) + port knocking"
    "  Сеть         (•) всё через edge   ( ) панели только Tailscale"
    ""
    "  ⏱ изменения сохраняются в профиль и применяются после установки"
  )
  (( SCUR < 0 )) && SCUR=0
  (( SCUR >= ${#lines[@]} )) && SCUR=0
  for ((r=top; r<bottom; r++)); do
    i=$((r-top))
    put $r 1 "${C_CYN}│${C_R}"
    if (( i == SCUR )); then
      local _w=$((cols-3)); local _t="${lines[$i]:-}"; _t="${_t%,}"; _t="${_t:0:$_w}"; put $r 2 "${C_REV}$(printf '%-*s' $_w "$_t")${C_R}"
    else
      local _w=$((cols-3)); local _t="${lines[$i]:-}"; _t="${_t%,}"; _t="${_t:0:$_w}"; put $r 2 "$(printf '%-*s' $_w "$_t")"
    fi
    put $r $cols "${C_CYN}│${C_R}"
  done
}

draw_tree() {
  clear_content
  local top=$((STATE_H+1)) bottom=$((rows-LOG_H-2)) r i
  draw_tabs
  build_vis
  local h=$((bottom-top-1))
  local cpos; cpos=$(vis_pos "$cur"); (( cpos < 0 )) && cpos=0
  if (( cpos < scroll )); then scroll=$cpos; fi
  if (( cpos >= scroll + h )); then scroll=$((cpos - h + 1)); fi
  for ((r=top+1; r<bottom; r++)); do
    local vi=$((scroll + r - top - 1))
    i=-1; local t=""
    if (( vi < ${#vis[@]} )); then i=${vis[$vi]}; fi
    if (( i >= 0 )); then
      IFS='|' read -r kind label depth key _ <<<"${tree[$i]}"
      local indent=""; local d; for ((d=0; d<depth; d++)); do indent+="  "; done
      if [[ "$kind" == "G" ]]; then
        local arrow="▾"; (( ${collapsed[$i]} )) && arrow="▸"
        t="${C_MAG}${C_B}${indent}${arrow} ${label}${C_R}"
      elif [[ "$kind" == "H" ]]; then
        local -a hopt
        case "$key" in
          desk)  hopt=("Браузер" "GhostDesk" "Android") ;;
          prov)  hopt=("Timeweb" "RouterAI" "Свой") ;;
          embed) hopt=("Удалённые" "Удалённые + Ollama" "Только локальные") ;;
          edge)  hopt=("Caddy" "Nginx") ;;
          *)     hopt=("—") ;;
        esac
        local hi chosen="${sel[$i]}" plaintxt=""
        for ((hi=0; hi<${#hopt[@]}; hi++)); do
          if (( hi == chosen )); then plaintxt+="(*) ${hopt[$hi]}   "
          else plaintxt+="( ) ${hopt[$hi]}   "; fi
        done
        # обрезаем ДО раскраски, чтобы не резать escape-последовательности
        local full="${indent}${label}: ${plaintxt}"
        local w=$((cols-6))
        full="${full:0:$w}"
        if (( i == cur )); then t="${C_CYN}${full}${C_R}"; else t="$full"; fi
      elif [[ "$kind" == "R" ]]; then
        local rmark="${C_D}( )${C_R}"; (( ${sel[$i]} )) && rmark="${C_GRN}(•)${C_R}"
        local rptr="${indent}  "; (( i == cur )) && rptr="${C_CYN}${indent}> ${C_R}"
        t="${rptr}${rmark} ${label}"
      else
        local mark="${C_D}[ ]${C_R}"; (( ${sel[$i]} )) && mark="${C_GRN}[x]${C_R}"
        local ptr="${indent}  "; (( i == cur )) && ptr="${C_CYN}${indent}> ${C_R}"
        local st="○"
        local est=/tmp/appstack-engine
        if [[ -s "$est/done" ]] && grep -qx "$key" "$est/done" 2>/dev/null; then st="✓"
        elif [[ -s "$est/errors" ]] && grep -qx "$key" "$est/errors" 2>/dev/null; then st="✗"
        elif [[ -s "$est/running" ]] && grep -qx "$key" "$est/running" 2>/dev/null; then st="${C_YEL}${SPIN[$((SPIN_IDX % 10))]}${C_R}"; fi
        t="${ptr}${st}${mark} ${label}"
      fi
    fi
    if (( i == cur )); then
      put $r 1 "${C_CYN}│${C_R}"; put $r 2 "${C_REV}$(printf '%-*s' $((cols-3)) "$t")${C_R}"; put $r $cols "${C_CYN}│${C_R}"
    else
      put $r 1 "${C_CYN}│${C_R}"; local _w=$((cols-3)); local _t="${t:0:$_w}"; put $r 2 "$(printf '%-*s' $_w "$_t")"; put $r $cols "${C_CYN}│${C_R}"
    fi
  done
  put $bottom 1 "${C_CYN}└${C_R}"; hline $bottom $((cols-2)) 2; put $bottom $cols "${C_CYN}┘${C_R}"
}

draw_status() {
  local r=$((rows-LOG_H))
  local prog pct=0 done=0 total=0 bar=""
  prog=$(cat /tmp/appstack-engine/progress 2>/dev/null || echo "0/0")
  done=${prog%%/*}; total=${prog##*/}
  if (( total > 0 )); then
    pct=$(( done * 100 / total ))
    local fill=$(( pct * 12 / 100 )) i
    bar="["
    for ((i=0;i<12;i++)); do (( i < fill )) && bar+="█" || bar+="░"; done
    bar+="] ${pct}%  "
  fi
  # без цветной плашки: тонкая линия-разделитель + акцентный текст
  put $r 1 "${C_CYN}$(pad "$cols" "─")${C_R}"
  put $r 1 "${C_B}${C_CYN} ▶ ${C_R}${bar}${STATUS:-↑/↓ выбор · пробел отметить · Enter установить}${C_R}"
}

draw_logs() {
  local top=$((rows-LOG_H)) r i=0 line
  local pct=0 prog done total
  prog=$(cat /tmp/appstack-engine/progress 2>/dev/null || echo "0/0")
  done=${prog%%/*}; total=${prog##*/}
  if (( ${total:-0} > 0 )); then pct=$(( ${done:-0} * 100 / total )); fi
  local stage; stage=$(grep -v '^[[:space:]]*$' /tmp/appstack-engine/status 2>/dev/null | tail -n 1 | cut -c1-40)
  local stxt="${stage:-Готов к установке}"
  local left="┌─ ${stxt:0:34} "
  local barw=16 fill pctxt=" ${pct}% "
  fill=$(( pct * barw / 100 ))
  local bar="["; local k; for ((k=0;k<barw;k++)); do (( k < fill )) && bar+="█" || bar+="░"; done; bar+="]"
  local right="${bar}${pctxt}"
  local llen=${#left}; local rlen=${#right}
  local gap=$(( cols - llen - rlen - 1 ))
  (( gap < 1 )) && gap=1
  put $top 1 "${C_CYN}${left}$(printf '─%.0s' $(seq 1 $gap))${right}┐${C_R}"
  for ((r=top+1; r<rows; r++)); do
    line=$(sed -n "$((i+1))p" <(tail -n $((LOG_H-2)) "$LOG" 2>/dev/null) 2>/dev/null || true)
    put $r 1 "${C_CYN}│${C_R}"; put $r 2 "${C_D}$(pad $((cols-3)) "${line}")${C_R}"; put $r $cols "${C_CYN}│${C_R}"
    i=$((i+1))
  done
  put $rows 1 "${C_CYN}└${C_R}"; hline $rows $((cols-2)) 2; put $rows $cols "${C_CYN}┘${C_R}"
}

draw() { draw_state; draw_tree; draw_status; draw_logs; }

sim_install() {
  SELECTED=$(build_selected)
  if declare -F profile_save >/dev/null; then profile_save >>"$LOG" 2>&1 || true; fi
  local est=/tmp/appstack-engine
  rm -rf "$est"; mkdir -p "$est"; echo "0/13" > "$est/progress"
  : > "$est/engine.log"
  local est2=/tmp/appstack-engine
  : > "$est2/selected"
  local i k l d key _
  for ((i=0;i<${#tree[@]};i++)); do
    IFS='|' read -r k l d key _ <<<"${tree[$i]}"
    [[ "$k" != "I" ]] && continue
    (( sel[$i] )) || continue
    case "$key" in
      wpp) echo wpp >> "$est2/selected" ;;
      openclaw) echo openclaw >> "$est2/selected" ;;
      models) echo models >> "$est2/selected" ;;
      memory) echo memory >> "$est2/selected" ;;
      search) : ;;
      tg) echo channels >> "$est2/selected" ;;
      n8n) echo compose >> "$est2/selected" ;;
      tgproxy) echo tgproxy >> "$est2/selected" ;;
      s3) echo backup >> "$est2/selected" ;;
    esac
  done
  local prof; prof="$(dirname "$0")/profile.sh"
  local svc="" i k l d key _
  for ((i=0;i<${#tree[@]};i++)); do
    IFS='|' read -r k l d key _ <<<"${tree[$i]}"
    [[ "$k" == "I" ]] && (( sel[$i] )) && svc+="$key "
  done
  bash "$prof" 2>/dev/null || true
  ( source "$prof"; profile_write "$svc" "${PANEL_DOMAIN:-vpn.example.com}" "${VPN_DOMAIN:-node.example.com}" \
      "${ACME_EMAIL:-admin@example.com}" "browser" "timeweb" "remote" "caddy" ) 2>/dev/null || true
  local eng; eng="$(dirname "$0")/engine.sh"
  if command -v tmux >/dev/null 2>&1; then
    tmux new-session -d -s appstack-engine "bash '$eng'" 2>/dev/null || bash "$eng" &
  else
    bash "$eng" &
  fi
  local st last=""
  while :; do
    st=$(tail -n 1 "$est/status" 2>/dev/null || true)
    [[ -n "$st" ]] && STATUS=" $st"
    draw_logs || true
    if grep -q "Установка завершена" "$est/status" 2>/dev/null; then break; fi
    if ! pgrep -f "engine.sh" >/dev/null 2>&1 && [[ -s "$est/status" ]]; then break; fi
    sleep 1
  done
  tmux kill-session -t appstack-engine 2>/dev/null || true
  STATUS=" ✓ Установка завершена · лог: $est/engine.log"
  draw_logs || true
}

rm -f /tmp/appstack-engine/progress
collect_state
load_providers
reset_stale_state
load_profile
tput smcup 2>/dev/null || true; tput civis 2>/dev/null || true
  [[ -n "${TERM:-}" ]] && clear 2>/dev/null || printf '\033[H\033[2J\033[3J'
  draw
stty -echo -icanon min 0 time 1 2>/dev/null || true
while :; do
  SPIN_IDX=$((SPIN_IDX+1))
  if IFS= read -rsn1 k; then
    :
  else
    TICK=$(( ${TICK:-0} + 1 ))
    if (( TICK % 10 == 0 )); then draw_logs || true; fi
    continue
  fi
  case "$k" in
    $'\e') read -rsn2 -t 0.3 e || e=""
           if (( TAB == 1 )); then
             case "$e" in
               "[A") (( SCUR > 0 )) && SCUR=$((SCUR-1)) ;;
               "[B") (( SCUR < SET_N-1 )) && SCUR=$((SCUR+1)) ;;
             esac
             continue
           fi
           case "$e" in
             "[A") build_vis; cp=$(vis_pos "$cur"); if (( cp > 0 )); then cur=${vis[$((cp-1))]}; fi ;;
             "[B") build_vis; cp=$(vis_pos "$cur"); if (( cp < ${#vis[@]}-1 )); then cur=${vis[$((cp+1))]}; fi ;;
             "[C") IFS='|' read -r kind _ _ key _ <<<"${tree[$cur]}"
                    [[ "$kind" == "G" ]] && collapsed[$cur]=0
                    [[ "$kind" == "H" ]] && sel[$cur]=$(( (${sel[$cur]} + 1) % $(hcount "$key") )) ;;
             "[D") IFS='|' read -r kind _ _ key _ <<<"${tree[$cur]}"
                    [[ "$kind" == "G" ]] && collapsed[$cur]=1
                    [[ "$kind" == "H" ]] && sel[$cur]=$(( (${sel[$cur]} + 2) % 3 )) ;;
           esac ;;
    $'\t') TAB=$(( 1 - TAB )) ;;
    j|J) if (( TAB == 0 )); then build_vis; cp=$(vis_pos "$cur"); (( cp < ${#vis[@]}-1 )) && cur=${vis[$((cp+1))]}; else (( SCUR < SET_N-1 )) && SCUR=$((SCUR+1)); fi ;;
    u|U) if (( TAB == 0 )); then build_vis; cp=$(vis_pos "$cur"); (( cp > 0 )) && cur=${vis[$((cp-1))]}; else (( SCUR > 0 )) && SCUR=$((SCUR-1)); fi ;;
    b|B) sel[$cur]=$(( 1 - ${sel[$cur]} )) ;;
    s|S) if (( TAB == 0 )); then sim_install || true; fi ;;
    k|K) if (( TAB == 1 )); then
           _kv=""
           if declare -F have_gum_tty >/dev/null 2>&1 && have_gum_tty; then
             _kv=$(gum input --password --placeholder "API-ключ провайдера" 2>/dev/null) || _kv=""
           else
             printf '\nAPI-ключ: '; read -rs _kv || _kv=""
           fi
           if [[ -n "$_kv" ]] && declare -F keys_set >/dev/null 2>&1; then
             keys_set TIMEWEB_AI_KEY "$_kv" && echo "$(date -Is) ключ сохранён" >>"$LOG" 2>/dev/null || true
           fi
           clear_content
         fi ;;
    " ") IFS='|' read -r kind _ _ gkey _ <<<"${tree[$cur]}"
         if [[ "$kind" == "I" ]]; then
           sel[$cur]=$(( 1 - ${sel[$cur]} ))
           if (( ${sel[$cur]} == 0 )); then cascade_off "$gkey"; fi
         elif [[ "$kind" == "G" ]]; then collapsed[$cur]=$(( 1 - ${collapsed[$cur]} ))
         elif [[ "$kind" == "H" ]]; then sel[$cur]=$(( (${sel[$cur]} + 1) % $(hcount "$gkey") ))
         elif [[ "$kind" == "H" ]]; then
        local -a hopt
        case "$key" in
          desk)  hopt=("Браузер" "GhostDesk" "Android (позже)") ;;
          prov)  hopt=("Timeweb" "RouterAI" "Свой") ;;
          embed) hopt=("Удалённые" "Удалённые + Ollama" "Только локальные") ;;
          edge)  hopt=("Caddy" "Nginx") ;;
          *)     hopt=("—") ;;
        esac
        local hi chosen="${sel[$i]}" htxt=""
        for ((hi=0; hi<${#hopt[@]}; hi++)); do
          if (( hi == chosen )); then htxt+="${C_GRN}(•)${C_R} ${hopt[$hi]}   "
          else htxt+="${C_D}( )${C_R} ${hopt[$hi]}   "; fi
        done
stty sane 2>/dev/null || true
        local hptr="${indent}  "; (( i == cur )) && hptr="${C_CYN}${indent}> ${C_R}"
        t="${hptr}${label}: ${htxt}"
      elif [[ "$kind" == "R" ]]; then
           local j; for ((j=0;j<${#tree[@]};j++)); do
             IFS='|' read -r k2 _ _ g2 _ <<<"${tree[$j]}"
             [[ "$k2" == "R" && "$g2" == "$gkey" ]] && sel[$j]=0
           done
           sel[$cur]=1
         fi ;;
    "") if (( TAB == 1 )); then
           case "$SCUR" in
             0) set_edit panel "${PANEL_DOMAIN:-vpn.example.com}" "Домен панели" ;;
             2) set_edit vpn "${VPN_DOMAIN:-node.example.com}" "Домен VPN-узла" ;;
             4) set_edit email "${ACME_EMAIL:-admin@example.com}" "ACME email" ;;
             6) _pt=$((STATE_H+2)); _pb=$((rows-LOG_H-3)); _pn=""
                if _pn=$(prov_pick "$_pt" 2 "$((_pb-_pt))" "$((cols-4))"); then
                  _k=""
                  for _k in "${!PROVIDERS[@]}"; do
                    if [[ "${PROVIDERS[$_k]}" == "$_pn" ]]; then PROVIDER_IDX=$_k; fi
                  done
                fi
                clear_content
                echo "provider: ${PROVIDERS[$PROVIDER_IDX]}" >> /etc/appstack/profile.tmp 2>/dev/null || true ;;
           esac
           continue
         fi
         IFS='|' read -r kind _ _ key _ <<<"${tree[$cur]}"
         if [[ "$kind" == "G" ]]; then
           collapsed[$cur]=$(( 1 - ${collapsed[$cur]} ))
         else
           sim_install || true; break
         fi ;;
  esac
  if (( TAB == 0 )); then draw_tree || true; else draw_settings || true; draw_tabs || true; fi
  draw_buttons || true
  draw_logs || true
done
printf '\n'
