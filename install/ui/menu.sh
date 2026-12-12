#!/usr/bin/env bash
# AppStack — текстовое меню: диагностика, сервисы, настройки, установка, проверка.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=""
for _c in "$HERE" "$HERE/../.." /opt/appstack /root/ui; do
  [[ -d "$_c/services.d" ]] && { ROOT=$(cd "$_c" && pwd); break; }
done
ROOT="${ROOT:-$HERE}"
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


# ── роли сервера ────────────────────────────────────────────────────
role_field() { local f="$1" k="$2"; sed -n "s/^$k:[[:space:]]*//p" "$f" | head -1 | tr -d '"'; }
role_opts()  { awk '/^options:/{o=1;next} o && /^  - id:/{id=$3} o && /^    name:/{sub(/^    name: */,"");print id"|"$0}' "$1"; }
role_files() {
  local f
  for f in "$ROOT/roles.d"/*.yaml; do
    [[ -r "$f" ]] || continue
    printf '%s\t%s\n' "$(sed -n 's/^order:[[:space:]]*//p' "$f" | head -1)" "$f"
  done | sort -n | cut -f2
}

declare -A ROLE_SEL      # "role:opt" = 1
ROLE_SEL["vpn:none"]=1
role_is_multi() { [[ "$(role_field "$1" multi)" == "true" ]]; }


add_with_deps() {
  local id="$1" f="$ROOT/services.d/$1.yaml" deps d
  [[ "${CHOSEN[$id]:-0}" == 1 ]] && return 0
  CHOSEN[$id]=1
  [[ -r "$f" ]] || return 0
  deps=$(sed -n 's/^deps:[[:space:]]*//p' "$f" | head -1 | tr -d '[]"')
  for d in ${deps//,/ }; do [[ -n "$d" ]] && add_with_deps "$d"; done
}

expand_roles() {
  local f r opt id
  for f in $(role_files); do
    r=$(role_field "$f" id)
    for key in "${!ROLE_SEL[@]}"; do
      [[ "$key" == "$r:"* && "${ROLE_SEL[$key]}" == 1 ]] || continue
      opt="${key#*:}"
      local inc; inc=$(awk -v o="$opt" '
        /^  - id:/{cur=$3} cur==o && /^    includes:/{sub(/^    includes: */,"");gsub(/[\[\]]/,"");print}' "$f")
      for id in ${inc//,/ }; do
        if [[ "$id" == "wpp" && -z "$(profile_get server.vpn_domain 2>/dev/null)" ]]; then
          echo "   ${WARN}⚠ Web Panel Proxy без домена VPN не установится — задайте его в настройках${R}"; sleep 2
        fi
        add_with_deps "$id"
      done
    done
  done
}


# что требуется сервису (человеческим языком)
req_label() {
  case "$1" in
    vpn_domain|server.vpn_domain) echo "домен VPN";;
    domain|server.domain) echo "домен";;
    acme_email|server.acme_email) echo "email";;
    *) echo "${1##*.}";;
  esac
}
req_missing() {
  local id="$1" d="$ROOT/services.d/$1.yaml" req key val
  [[ -r "$d" ]] || return 1
  req=$(sed -n 's/^requires:[[:space:]]*//p' "$d" | head -1 | sed 's/#.*//' | tr -d '" ')
  [[ -z "$req" ]] && return 1
  key="${req##*.}"
  val=$(profile_get "$req" 2>/dev/null)
  [[ -z "$val" ]] && { printf '%s' "$(req_label "$req")"; return 0; }
  return 1
}
role_state() {   # $1 = список сервисов варианта
  local id miss="" n=0
  for id in $1; do
    if want_missing=$(req_missing "$id"); then miss+="$want_missing, "; n=$((n+1)); fi
  done
  if (( n > 0 )); then printf '⏸ ждёт: %s' "${miss%, }"; return 0; fi
  return 1
}

menu_roles() {
  local f r n=0 a k opt name multi cur
  while :; do
    clear
    printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
    row "Роли сервера" "$B"
    if job_running; then
      row "⏳ идёт установка: $(tr ' ' ',' < "$ST/selected" 2>/dev/null | cut -c1-44)" "$WARN"
      row "   c — отменить (только если ещё не начались задачи)" "$DIM"
    fi
    hr
    n=0
    local curg=""
    for f in $(role_files); do
      r=$(role_field "$f" id); if role_is_multi "$f"; then multi=true; else multi=false; fi
      local g; g=$(role_field "$f" group)
      if [[ "$g" != "$curg" ]]; then
        row ""; case "$g" in
          network) row "  СЕТЕВЫЕ СЕРВИСЫ" "$C2" ;;
          ai)      row "  AI-СЕРВИСЫ" "$C2" ;;
          *)       row "  ПРОЧЕЕ" "$C2" ;;
        esac
        curg="$g"
      fi
      if [[ "$multi" == true ]]; then
        row "  $(role_field "$f" name)  ·  можно несколько" "$DIM"
      else
        row "  $(role_field "$f" name)  ·  только один" "$DIM"
      fi
      while IFS='|' read -r opt name; do
        n=$((n+1))
        if [[ "$multi" == true ]]; then
          if [[ "${ROLE_SEL[$r:$opt]:-0}" == 1 ]]; then
            local mk="" inc st
            inc=$(awk -v o="$opt" '/^  - id:/{cur=$3} cur==o && /^    includes:/{sub(/^    includes: */,"");gsub(/[\[\]]/,"");print}' "$f")
            if job_running; then mk=" ⏳"
            elif st=$(role_state "$inc"); then mk=" $st"
            fi
            row "    [x] $(printf '%2d' $n)) $name$mk" "$OK"
          else row "    [ ] $(printf '%2d' $n)) $name" "$DIM"; fi
        else
          if [[ "${ROLE_SEL[$r:$opt]:-0}" == 1 ]]; then
            local mk2="" inc2 st2
            inc2=$(awk -v o="$opt" '/^  - id:/{cur=$3} cur==o && /^    includes:/{sub(/^    includes: */,"");gsub(/[\[\]]/,"");print}' "$f")
            if job_running; then mk2=" ⏳"
            elif st2=$(role_state "$inc2"); then mk2=" $st2"
            fi
            row "    (•) $(printf '%2d' $n)) $name$mk2" "$OK"
          else row "    ( ) $(printf '%2d' $n)) $name" "$DIM"; fi
        fi
      done < <(role_opts "$f")
    done
    hr
    if job_running; then
      row "установка идёт в фоне · меняйте состав — новые задачи попадут в очередь" "$DIM"
    else
      row "⏸ — нужны настройки (пункт 2) · установка начнётся после них" "$DIM"
    fi
    row "номер — переключить · Enter — назад и применить"
    printf '%s╚%s╝%s\n\n   %s> %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$R"
    IFS= read -r a || break
    [[ -z "$a" ]] && break
    if [[ "$a" == "c" || "$a" == "C" ]]; then
      if job_running; then
        local pr; pr=$(cat "$ST/progress" 2>/dev/null || echo "0/0")
        if [[ "${pr%%/*}" == "0" ]]; then
          pkill -f "engine.sh" 2>/dev/null && echo "   ${WARN}установка отменена${R}" || echo "   ${NO}не удалось отменить${R}"
          printf 'отменено
' > "$ST/status"
        else
          echo "   ${NO}нельзя отменить: уже выполнено ${pr%%/*} задач${R}"
        fi
      else
        echo "   установка не запущена"
      fi
      sleep 2; continue
    fi
    if [[ "$a" =~ ^[0-9]+$ ]]; then
      n=0
      for f in $(role_files); do
        r=$(role_field "$f" id); if role_is_multi "$f"; then multi=true; else multi=false; fi
        while IFS='|' read -r opt name; do
          n=$((n+1))
          if (( a == n )); then
            if [[ "${ROLE_SEL[$r:$opt]:-0}" == 1 ]]; then
              ROLE_SEL[$r:$opt]=0
            else
              [[ "$multi" != "true" ]] && for k in "${!ROLE_SEL[@]}"; do [[ "$k" == "$r:"* ]] && ROLE_SEL[$k]=0; done
              ROLE_SEL[$r:$opt]=1
            fi
          fi
        done < <(role_opts "$f")
      done
    fi
  done
  expand_roles
  sel_ids > "$ST/selected" 2>/dev/null || true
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


# ── окружение openclaw ─────────────────────────────────────────────
oc() {
  local u; u=$(id -u openclaw 2>/dev/null || echo 1000)
  runuser -u openclaw -- env HOME=/home/openclaw USER=openclaw \
    XDG_RUNTIME_DIR=/run/user/$u DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$u/bus \
    PATH=/opt/openclaw/bin:/opt/openclaw/tools/node/bin:/usr/local/bin:/usr/bin:/bin \
    openclaw "$@"
}

prov_field() { local f="$1" k="$2"; python3 -c "import json,sys;print(json.load(open('$f')).get('$k',''))" 2>/dev/null; }

prov_menu() {
  local files=() i=0 f n a
  local ru=() ww=()
  for f in "$ROOT/providers.d"/*.json; do
    [[ -r "$f" ]] || continue
    if prov_field "$f" tags | grep -q 'ru'; then ru+=("$f"); else ww+=("$f"); fi
  done
  files=("${ru[@]}" "${ww[@]}")
  while :; do
    clear
    printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
    row "Провайдер AI" "$B"; hr
    i=0; local grp=""
    for f in "${files[@]}"; do
      i=$((i+1))
      if prov_field "$f" tags | grep -q 'ru'; then curg="Российские"; else curg="Зарубежные"; fi
      if [[ "$curg" != "$grp" ]]; then row ""; row "  ${curg^^}" "$DIM"; grp="$curg"; fi
      row "  $(printf '%2d' $i)) $(prov_field "$f" name)   $(prov_field "$f" tags)"
    done
    row "  $(printf '%2d' $((i+1))) ) Свой (ввести вручную)"
    row "  $(printf '%2d' $((i+2))) ) Настроить позже"
    hr; row "Enter — назад"
    printf '%s╚%s╝%s\n\n   %s> %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$R"
    IFS= read -r a || return 0
    [[ -z "$a" ]] && return 0
    if [[ "$a" =~ ^[0-9]+$ ]]; then
      if (( a>=1 && a<=${#files[@]} )); then
        PROVIDER_FILE="${files[$((a-1))]}"
        PROVIDER_NAME=$(prov_field "$PROVIDER_FILE" name)
        PROVIDER_BASE=$(prov_field "$PROVIDER_FILE" baseUrl)
        PROVIDER_HINT=$(prov_field "$PROVIDER_FILE" howToGet)
        clear; printf '\n   %sⓘ %s%s\n\n   Enter — дальше' "$DIM" "$PROVIDER_HINT" "$R"; read -r _
        return 0
      elif (( a == ${#files[@]}+1 )); then
        printf '\n   baseUrl: '; IFS= read -r PROVIDER_BASE
        printf '   модель:  '; IFS= read -r PROVIDER_MODEL
        PROVIDER_NAME="Свой"; PROVIDER_HINT=""
        return 0
      else
        PROVIDER_NAME="Настроить позже"; return 0
      fi
    fi
  done
}

key_set_checked() {
  local k
  clear
  printf '\n   %sAPI-ключ для %s%s\n   ввод скрыт: ' "$B" "${PROVIDER_NAME:-провайдера}" "$R"
  IFS= read -rs k; echo
  [[ -z "$k" ]] && return 1
  keys_set TIMEWEB_AI_KEY "$k" >/dev/null 2>&1 || true
  if [[ -n "${PROVIDER_BASE:-}" ]]; then
    printf '   проверяю… '
    local code; code=$(timeout 15 curl -s -o /tmp/oc-models.json -w '%{http_code}' \
      -H "Authorization: Bearer $k" "${PROVIDER_BASE%/}/models" 2>/dev/null)
    if [[ "$code" == "200" ]]; then
      local n; n=$(python3 -c "import json;d=json.load(open('/tmp/oc-models.json'));print(len(d.get('data',d if isinstance(d,list) else [])))" 2>/dev/null || echo 0)
      printf '%s✓ ключ верный, моделей: %s%s\n' "$OK" "$n" "$R"
    else
      printf '%s✗ HTTP %s — ключ не подошёл%s\n' "$NO" "$code" "$R"
    fi
    printf '\n   Enter — дальше'; read -r _
  fi
  return 0
}

models_menu() {
  local n=0 id name a q="" shown=()
  local all_ids=()
  [[ -r /tmp/oc-models.json ]] || { clear; echo "   нет каталога — сначала проверьте ключ"; sleep 1; return 0; }
  local ids=()
  while IFS= read -r id; do all_ids+=("$id"); done < <(python3 -c "
import json
d=json.load(open('/tmp/oc-models.json'))
rows=d.get('data', d if isinstance(d,list) else [])
for m in rows[:30]: print(m.get('id') or m.get('name',''))
" 2>/dev/null)
  while :; do
    clear
    printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
    row "Модели ${PROVIDER_NAME}" "$B"; hr
    row "  0) ★ Одна кнопка — рекомендованная + fallback"
    row "  поиск: ${q:-*}   (введите текст, * — сброс)" "$DIM"
    n=0; shown=()
    for id in "${all_ids[@]}"; do
      [[ -n "$q" && "${id,,}" != *"${q,,}"* ]] && continue
      shown+=("$id"); n=$((n+1)); row "  $(printf '%2d' $n)) $id"
    done
    hr; row "Enter — назад"
    printf '%s╚%s╝%s\n\n   %s> %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$R"
    IFS= read -r a || return 0
    [[ -z "$a" ]] && return 0
    if [[ "$a" == "*" ]]; then q=""; continue; fi
    if [[ "$a" == "0" ]]; then
      MODELS_PRIMARY="${all_ids[0]:-}"; MODELS_FALLBACK="${all_ids[1]:-}"
      return 0
    elif [[ "$a" =~ ^[0-9]+$ ]] && (( a>=1 && a<=${#shown[@]} )); then
      MODELS_PRIMARY="${shown[$((a-1))]}"
      MODELS_FALLBACK="${all_ids[1]:-}"
      [[ "$MODELS_FALLBACK" == "$MODELS_PRIMARY" ]] && MODELS_FALLBACK="${all_ids[2]:-}"
      return 0
    elif [[ -n "$a" ]]; then
      q="$a"
    fi
  done
}

embeddings_menu() {
  local a
  clear
  printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  row "Эмбеддинги (память агента)" "$B"; hr
  row "  1) Удалённые (у провайдера)      ★ быстро"
  row "  2) Удалённые + локальные (Ollama)"
  row "  3) Только локальные               приватно"
  hr; row "Enter — оставить текущее"
  printf '%s╚%s╝%s\n\n   %s> %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$R"
  IFS= read -r a || return 0
  case "$a" in
    1) EMBED_MODE="remote" ;;
    2) EMBED_MODE="hybrid" ;;
    3) EMBED_MODE="local" ;;
  esac
}

apply_models() {
  [[ -n "${MODELS_PRIMARY:-}" ]] || return 0
  command -v oc >/dev/null 2>&1 || true
  local tmp=/tmp/oc-models.batch.json
  python3 - "$tmp" "${PROVIDER_BASE:-}" "${MODELS_PRIMARY}" "${MODELS_FALLBACK:-}" <<'PY' 2>/dev/null || true
import json,sys
out,base,primary,fallback=sys.argv[1],sys.argv[2],sys.argv[3],sys.argv[4]
batch=[{"path":"models.providers.custom","value":{"name":"custom","baseUrl":base,
        "apiKey":{"source":"store","provider":"store","id":"TIMEWEB_AI_KEY"},
        "models":[{"id":primary,"name":primary,"api":"openai-completions","input":["text"]}]}}]
json.dump(batch,open(out,"w"),ensure_ascii=False)
PY
  if oc config set --batch-file "$tmp" --dry-run >>"$ST/engine.log" 2>&1; then
    oc config set --batch-file "$tmp" >>"$ST/engine.log" 2>&1 && echo "   ${OK}модель применена${R}"
  else
    echo "   ${WARN}конфиг не применился — см. лог${R}"
  fi
  [[ -n "${MODELS_PRIMARY:-}" ]] && oc models set "$MODELS_PRIMARY" >>"$ST/engine.log" 2>&1 || true
  sleep 1
}

base_line() {
  local i id o=""
  for i in "${!REG_IDS[@]}"; do
    [[ "${REG_KIND[$i]}" == "base" ]] || continue
    o+="${REG_NAME[$i]}, "
  done
  printf 'база (всегда): %s' "${o%, }"
}

queue_line() {
  local sel prog i o=""
  sel=$(cat "$ST/selected" 2>/dev/null || echo "")
  prog=$(cat "$ST/progress" 2>/dev/null || echo "0/0")
  o="очередь: ${prog}"
  [[ -n "$sel" ]] && o+=" · $(echo $sel | tr ' ' ',' | cut -c1-42)"
  printf '%s' "$o"
}


# ── вопросы сервисов ────────────────────────────────────────────────
questions_for() {
  local id="$1" f="$ROOT/services.d/$id.yaml"
  [[ -r "$f" ]] || return 0
  awk '
    /^questions:/ {inq=1; next}
    inq && /^[a-zA-Z_]+:/ {inq=0}
    inq && /^  - key:/ {if(k!="")print k"|"t"|"st"|"p"|"w"|"o"|"src"|"v;
                       k=$3; t="string"; st=""; p=""; w=""; o=""; src=""; v=""; next}
    inq && /^    type:/ {t=$2}
    inq && /^    store:/ {st=$2}
    inq && /^    prompt:/ {sub(/^    prompt: */,""); gsub(/^"|"$/,""); p=$0}
    inq && /^    why:/ {sub(/^    why: */,""); gsub(/^"|"$/,""); w=$0}
    inq && /^    options:/ {sub(/^    options: */,""); o=$0}
    inq && /^    source:/ {sub(/^    source: */,""); gsub(/^"|"$/,""); src=$0}
    inq && /^    validate:/ {sub(/^    validate: */,""); gsub(/^"|"$/,""); v=$0}
    END {if(k!="")print k"|"t"|"st"|"p"|"w"|"o"|"src"|"v}
  ' "$f"
}

profile_set() {  # profile_set путь значение
  python3 - "$1" "$2" <<'PY' 2>/dev/null
import sys,os
path,val=sys.argv[1],sys.argv[2]
f="/etc/appstack/profile.yaml"
d={}
if os.path.exists(f):
    stack=[]
    for line in open(f):
        if not line.strip() or line.startswith("services:") or line.startswith("  - ") or line.startswith("updated:"): continue
        import re
        m=re.match(r'^(\s*)([A-Za-z0-9_]+):\s*(.*)$',line)
        if not m: continue
        ind=len(m.group(1)); k=m.group(2); v=m.group(3).strip().strip('"')
        while stack and stack[-1][0]>=ind: stack.pop()
        cur=d
        for _,kk in stack: cur=cur.setdefault(kk,{})
        if v: cur[k]=v
        else: stack.append((ind,k)); cur.setdefault(k,{})
parts=path.split("."); cur=d
for p in parts[:-1]: cur=cur.setdefault(p,{}) if isinstance(cur.get(p),dict) else cur.setdefault(p,{})
cur[parts[-1]]=val
def dump(o,ind=0):
    out=""
    for k,v in o.items():
        if isinstance(v,dict): out+=" "*ind+f"{k}:\n"+dump(v,ind+2)
        else: out+=" "*ind+f"{k}: {v}\n"
    return out
open(f,"w").write(dump(d))
PY
}

ask_question() {
  local key="$1" type="$2" store="$3" prompt="$4" why="$5" opts="$6" src="$7" val="$8"
  local a
  printf '\n   %s%s%s\n' "$B" "$prompt" "$R"
  [[ -n "$why" ]] && printf '   %sⓘ %s%s\n' "$DIM" "$why" "$R"
  local cur=""
  case "$store" in
    secrets.*) cur=$(keys_get "${store#secrets.}" 2>/dev/null) ;;
    profile.*) cur=$(profile_get "${store#profile.}" 2>/dev/null) ;;
  esac
  [[ -n "$cur" ]] && printf '   %sсейчас: %s%s\n' "$OK" "$cur" "$R"
  hr
  case "$type" in
    choice)
      [[ -n "$opts" ]] && printf '   %sварианты: %s%s\n' "$DIM" "$opts" "$R"
      printf '   %sEnter — пропустить · b — назад · q — выйти%s\n   %s> %s' "$DIM" "$R" "$C2" "$R"
      IFS= read -r a || a="" ;;
    secret)
      printf '   %sb — назад · q — выйти%s\n   %sввод скрыт> %s' "$DIM" "$R" "$C2" "$R"
      IFS= read -rs a; echo ;;
    *)
      printf '   %s> %s' "$C2" "$R"
      IFS= read -r a || a="" ;;
  esac
  [[ "$a" == "b" || "$a" == "B" ]] && return 1
  [[ "$a" == "q" || "$a" == "Q" ]] && return 2
  [[ -z "$a" ]] && return 0
  case "$store" in
    *domain*)
      if ! [[ "$a" =~ ^[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]]; then
        printf '\n   %s✗ не похоже на домен: %s%s\n   Enter — повторить' "$NO" "$a" "$R"; read -r _; return 0
      fi
      local ip me
      ip=$(getent hosts "$a" 2>/dev/null | awk '{print $1; exit}')
      me=$(timeout 5 curl -s https://api.ipify.org 2>/dev/null)
      if [[ -n "$ip" && -n "$me" && "$ip" != "$me" ]]; then
        printf '\n   %s⚠ домен указывает на %s, а сервер %s%s\n   всё равно сохранить? (y/n) ' "$WARN" "$ip" "$me" "$R"
        local ok; IFS= read -r ok
        [[ "$ok" == "y" || "$ok" == "Y" ]] || return 0
      fi ;;
    *email*)  [[ "$a" =~ ^[^@]+@[^@]+\.[A-Za-z]{2,}$ ]] || { printf '\n   %s✗ не похоже на email: %s%s\n   Enter — повторить' "$NO" "$a" "$R"; read -r _; return 0; } ;;
  esac
  case "$store" in
    secrets.*) keys_set "${store#secrets.}" "$a" >/dev/null 2>&1 || true ;;
    profile.*) profile_set "${store#profile.}" "$a" ;;
  esac
}


pending_setup() {
  local ids id line key type store prompt why opts src v n=0
  ids=$(sel_ids)
  for id in $ids; do
    while IFS= read -r line; do
      [[ -n "$line" ]] || continue
      IFS='|' read -r key type store prompt why opts src v <<<"$line"
      case "$store" in
        secrets.*) [[ -z "$(keys_get "${store#secrets.}" 2>/dev/null)" ]] && n=$((n+1)) ;;
        profile.*) [[ -z "$(profile_get "${store#profile.}" 2>/dev/null)" ]] && n=$((n+1)) ;;
      esac
    done < <(questions_for "$id")
  done
  echo "$n"
}



EMB_RE='(embed|bge|e5|gte|nomic|mxbai|jina)'
GEN_RE='(dall-e|dalle|flux|sdxl|stable-diffusion|midjourney|imagen|clip)'
VIS_RE='(vl|vision|4o|gemini|claude|llava|pixtral|qwen-vl)'


# ── провайдеры ──────────────────────────────────────────────────────
PROVYAML=/etc/appstack/providers.yaml
prov_list() { [[ -r "$PROVYAML" ]] || return 0; awk '/^  - id:/{id=$3} /^    endpoint:/{e=$2} /^    key:/{k=$2} id!=""{print id"|"e"|"k}' "$PROVYAML"; }
prov_add() { local id="$1" ep="$2" key="$3"; mkdir -p /etc/appstack; touch "$PROVYAML"
  if grep -q "^  - id: $id$" "$PROVYAML"; then
    python3 - "$PROVYAML" "$id" "$ep" <<'PY'
import sys,re
f,i,e=sys.argv[1],sys.argv[2],sys.argv[3]
s=open(f).read()
s=re.sub(r'(  - id: '+re.escape(i)+r'\n    endpoint: ).*', r'\g<1>'+e, s)
open(f,'w').write(s)
PY
  else
    [[ -s "$PROVYAML" ]] || echo "providers:" > "$PROVYAML"
    printf '  - id: %s\n    endpoint: %s\n    key: LLM_%s_KEY\n' "$id" "$ep" "${id^^}" >> "$PROVYAML"
  fi
}
prov_del() { local id="$1"; [[ -r "$PROVYAML" ]] || return 0
  python3 - "$PROVYAML" "$id" <<'PY'
import sys,re
f,i=sys.argv[1],sys.argv[2]
s=open(f).read()
s=re.sub(r'  - id: '+re.escape(i)+r'\n(    .*\n)*', '', s)
open(f,'w').write(s)
PY
}
materialize() { local id="$1" ep="$2"; local k; k=$(keys_get "LLM_${id^^}_KEY" 2>/dev/null)
  [[ -n "$k" && -n "$ep" ]] || return 0
  cat > /tmp/prov.patch.json <<JSON
{"models":{"providers":{"$id":{"name":"$id","baseUrl":"$ep","auth":"api-key","apiKey":{"source":"store","provider":"store","id":"LLM_${id^^}_KEY"}}}}}
JSON
  oc config patch --file /tmp/prov.patch.json --dry-run >>"$ST/engine.log" 2>&1 \
    && oc config patch --file /tmp/prov.patch.json >>"$ST/engine.log" 2>&1 && return 0
  return 1
}

menu_providers() {
  local a id ep k n
  while :; do
    clear
    printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
    row "Провайдеры" "$B"; hr
    row "  СВОИ" "$DIM"
    n=0
    while IFS='|' read -r id ep k; do
      [[ -n "$id" ]] || continue
      n=$((n+1))
      if [[ -n "$(keys_get "LLM_${id^^}_KEY" 2>/dev/null)" ]]; then
        row "   $(printf '%2d' $n)) $id  $ep  ✓ ключ · в конфиге" "$OK"
      else
        row "   $(printf '%2d' $n)) $id  $ep  ○ черновик" "$DIM"
      fi
    done < <(prov_list)
    (( n == 0 )) && row "   пока нет своих провайдеров" "$DIM"
    hr
    row "  ВСТРОЕННЫЕ (OpenClaw)" "$DIM"
    row "   Groq · Anthropic · OpenAI · Google · OpenRouter · GitHub Copilot" "$DIM"
    row "   ⓘ подключить ключом здесь или входом в интерфейсе OpenClaw" "$DIM"
    hr
    row "  a) добавить свой   b) подключить встроенный"
    row "  d) удалить         c) обновить каталог"
    printf '%s╚%s╝%s\n\n   %s> %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$R"
    IFS= read -r a || return 0
    case "$a" in
      "") return 0 ;;
      a|A) printf '\n   id провайдера (латиницей, напр. tw): '; IFS= read -r id
           [[ -z "$id" ]] && continue
           printf '   endpoint (https://…/v1): '; IFS= read -r ep
           printf '   API-ключ (скрыто): '; IFS= read -rs k; echo
           [[ -n "$k" ]] && keys_set "LLM_${id^^}_KEY" "$k" >/dev/null 2>&1
           prov_add "$id" "$ep" "$k"
           if materialize "$id" "$ep"; then echo "   ${OK}✓ провайдер записан в OpenClaw${R}"
           else echo "   ${WARN}⚠ не удалось записать в OpenClaw — см. лог${R}"; fi
           sleep 1 ;;
      b|B) printf '\n   1) Groq  2) Anthropic  3) OpenAI  4) Google  5) OpenRouter  6) GitHub Copilot\n   номер: '
           IFS= read -r a
           case "$a" in
             1) id=groq ;; 2) id=anthropic ;; 3) id=openai ;; 4) id=google ;; 5) id=openrouter ;; 6) id=github-copilot ;; *) continue ;;
           esac
           printf '\n   1) API-ключ   2) Вход через OpenClaw (OAuth)\n   выбор: '
           IFS= read -r a
           if [[ "$a" == "2" ]]; then
             clear; echo "   Запускаю вход для $id…"; echo
             oc models auth login "$id" || echo "   ${WARN}вход не завершён${R}"
             read -r _
           else
             printf '   API-ключ (скрыто): '; IFS= read -rs k; echo
             [[ -n "$k" ]] && keys_set "LLM_${id^^}_KEY" "$k" >/dev/null 2>&1 && echo "   ${OK}✓ ключ сохранён${R}"
             sleep 1
           fi ;;
      d|D) printf '\n   id для удаления: '; IFS= read -r id
           [[ -n "$id" ]] && prov_del "$id" && keys_unset "LLM_${id^^}_KEY" 2>/dev/null
           oc config unset "models.providers.$id" >>"$ST/engine.log" 2>&1 || true
           echo "   ${OK}удалён${R}"; sleep 1 ;;
      c|C) echo "   обновление каталогов — позже"; sleep 1 ;;
    esac
  done
}


SLOTS="model imageModel voiceModel embedModel fallbacks utilityModel decisionModel imageGenModel pdfModel"
SLOT_MAIN_COUNT=4
slot_title() { case "$1" in
  model) echo "Основная модель (обязательно)";;
  fallbacks) echo "Резервные модели (fallbacks)";;
  utilityModel) echo "Вспомогательная (дешёвая)";;
  decisionModel) echo "Модель принятия решений";;
  imageModel) echo "Распознавание картинок";;
  imageGenModel) echo "Генерация картинок";;
  voiceModel) echo "Голос: распознавание (STT)";;
  pdfModel) echo "PDF-документы";;
  embedModel) echo "Модель эмбеддингов (память)";;
esac; }

all_models() {
  local f
  for f in /etc/appstack/model-catalogs/*.json; do
    [[ -r "$f" ]] || continue
    python3 - "$f" <<'PY' 2>/dev/null
import json,sys,os
d=json.load(open(sys.argv[1])); pid=os.path.basename(sys.argv[1]).split('.')[0]
rows=d.get('data', d if isinstance(d,list) else [])
for m in rows:
    i=m.get('id') or m.get('name')
    if i: print(f"{pid}/{i}")
PY
  done | sort -u
}


apply_slots() {
  local m f u d im ig v p e
  m=$(profile_get ai.model 2>/dev/null); f=$(profile_get ai.fallbacks 2>/dev/null)
  u=$(profile_get ai.utilityModel 2>/dev/null); d=$(profile_get ai.decisionModel 2>/dev/null)
  im=$(profile_get ai.imageModel 2>/dev/null); ig=$(profile_get ai.imageGenModel 2>/dev/null)
  v=$(profile_get ai.voiceModel 2>/dev/null); p=$(profile_get ai.pdfModel 2>/dev/null)
  [[ -z "$m" ]] && return 0
  python3 - "$m" "$f" "$u" "$d" "$im" "$ig" "$v" "$p" <<'PY' > /tmp/slots.patch.json 2>/dev/null
import json,sys
m,f,u,d,im,ig,v,p=sys.argv[1:9]
def slot(x):
    if not x: return None
    parts=[y for y in x.split(",") if y]
    return parts[0] if len(parts)==1 else {"primary":parts[0],"fallbacks":parts[1:]}
out={}
if m: out["model"]=slot(f if False else m) if not f else {"primary":m,"fallbacks":[y for y in f.split(",") if y]}
if u: out["utilityModel"]=u
if d: out["decisionModel"]=d
if im: out["imageModel"]=im
if ig: out["mediaModels"]={"image":ig}
if v: out["voiceModel"]=v
if p: out["pdfModel"]=p
json.dump({"agents":{"defaults":out}},open(1,"w"),ensure_ascii=False)
PY
  oc config patch --file /tmp/slots.patch.json --dry-run >>"$ST/engine.log" 2>&1 \
    && oc config patch --file /tmp/slots.patch.json >>"$ST/engine.log" 2>&1 \
    && return 0
  return 1
}

menu_slots() {
  local a slot ids=() q="" n mid w ok cur
  while :; do
    clear
    printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
    row "Модели по назначениям" "$B"
    row "номер — назначить · Enter — назад" "$DIM"
    hr
    n=0
    for slot in $SLOTS; do
      n=$((n+1))
      (( n == SLOT_MAIN_COUNT + 1 )) && { row ""; row "  Дополнительно (необязательно)" "$DIM"; }
      cur=$(profile_get "ai.$slot" 2>/dev/null)
      if [[ -n "$cur" ]]; then row "  ✓ $(printf '%2d' $n)) $(slot_title "$slot")  —  $cur" "$OK"
      else row "  ○ $(printf '%2d' $n)) $(slot_title "$slot")" "$DIM"; fi
    done
    hr; row "? — что значит каждый слот · c) обновить каталог" "$DIM"
    printf '%s╚%s╝%s\n\n   %s> %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$R"
    IFS= read -r a || return 0
    [[ -z "$a" ]] && return 0
    if [[ "$a" == "?" ]]; then
      clear
      printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
      row "Что значит каждый слот" "$B"; hr
      row "Основная      — с ней агент отвечает в чате. Обязательна." 
      row "Резервные     — включаются, если основная недоступна."
      row "Вспомогательная — дешёвая для служебного. НЕ обязательна."
      row "Решения       — почти никогда не нужна. НЕ обязательна."
      row "Распознавание картинок — читает изображения, которые вы прислали."
      row "Генерация картинок     — создаёт изображения по описанию."
      row "Голос (STT)   — превращает речь в текст."
      row "PDF           — разбирает PDF. Если не задана — используется"
      row "                модель распознавания картинок."
      row "Эмбеддинги    — память: поиск по прошлым разговорам. Смена → переиндексация."
      printf '%s╚%s╝%s\n\n   Enter — назад' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
      read -r _; continue
    fi
    if [[ "$a" == "c" ]]; then
      echo "   обновление каталога — позже"; sleep 1; continue
    fi
    [[ "$a" =~ ^[0-9]+$ ]] || continue
    slot=$(echo $SLOTS | cut -d' ' -f"$a")
    [[ -n "$slot" ]] || continue
    mapfile -t ids < <(all_models)
    if (( ${#ids[@]} == 0 )); then
      echo "   ${WARN}каталогов нет — сначала подключите провайдера и скачайте каталог${R}"; sleep 2; continue
    fi
    q=""
    while :; do
      clear
      printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
      row "$(slot_title "$slot")" "$B"
      row "каталог: все провайдеры, где введён ключ · поиск по названию" "$DIM"
      row "поиск: ${q:-*} · 0) ввести вручную · 9) не задавать" "$DIM"; hr
      n=0
      local recs; recs=$(sed -n '/^recommended:/,/^[a-z]/p' "$ROOT/presets/recommended-models.yaml" 2>/dev/null | grep -oE 'tw/[^ ]+' | tr '\n' ' ')
      for mid in $recs "${ids[@]}"; do
        ok=1; for w in $q; do [[ "${mid,,}" == *"${w,,}"* ]] || { ok=0; break; }; done
        (( ok )) || continue
        n=$((n+1)); (( n > 15 )) && continue
        if [[ " $recs " == *" $mid "* ]]; then row "  $(printf '%2d' $n)) ★ $mid"; continue; fi
        local base="${mid#*/}" dup
        dup=$(printf '%s\n' "${ids[@]}" | awk -F/ -v b="$base" '$NF==b' | wc -l)
        if (( dup > 1 )); then row "  $(printf '%2d' $n)) $mid  [${dup} провайдера]" "$DIM"
        else row "  $(printf '%2d' $n)) $mid"; fi
      done
      row "найдено: $n из ${#ids[@]}" "$DIM"
      printf '%s╚%s╝%s\n\n   %s> %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$R"
      IFS= read -r a || break
      [[ -z "$a" ]] && break
      [[ "$a" == "*" ]] && { q=""; continue; }
      if [[ "$a" == "9" ]]; then profile_set "ai.$slot" ""; break; fi
      if [[ "$a" == "0" ]]; then printf '   модель: '; IFS= read -r mid
        [[ -n "$mid" ]] && profile_set "ai.$slot" "$mid"; break; fi
      if [[ "$a" =~ ^[0-9]+$ ]]; then
        n=0
        for mid in "${ids[@]}"; do
          ok=1; for w in $q; do [[ "${mid,,}" == *"${w,,}"* ]] || { ok=0; break; }; done
          (( ok )) || continue; n=$((n+1))
          if (( n==a )); then
            if [[ "$slot" == "fallbacks" ]]; then
              local oldf; oldf=$(profile_get ai.fallbacks 2>/dev/null)
              profile_set ai.fallbacks "${oldf:+$oldf,}$mid"
            else
              profile_set "ai.$slot" "$mid"
            fi
            break
          fi
        done
        break
      fi
      q="$a"
    done
    apply_slots && echo "   ${OK}✓ применено в конфиг OpenClaw${R}" || echo "   ${WARN}⚠ не применено — см. лог${R}"
    if [[ "$slot" == "embedModel" ]]; then
      printf '   ⓘ локальный резерв (Ollama) добавит сервис в установку\n'
      printf '   включить локальную Ollama как резерв? (y/n) '; IFS= read -r _oll
      if [[ "$_oll" == "y" ]]; then
        ROLE_SEL["aux:ollama"]=1
        add_with_deps ollama 2>/dev/null || true
        printf 'ollama\n' >> "$ST/queue" 2>/dev/null || true
        profile_set ai.embed_local "nomic-embed-text" 2>/dev/null || true
        echo "   ${OK}✓ Ollama включена (nomic-embed-text)${R}"
      fi
      printf '   ⓘ локальный резерв (Ollama) добавит сервис в установку\n'
      printf '   добавить локальный резерв на Ollama? (y/n) '; IFS= read -r a
      if [[ "$a" == "y" ]]; then
        ROLE_SEL["local:ollama"]=1
        cat > /tmp/ollama.patch.json <<JSON
{"models":{"providers":{"ollama":{"name":"Ollama","baseUrl":"http://127.0.0.1:11434/v1","auth":"api-key","apiKey":"ollama","models":[{"id":"nomic-embed-text"},{"id":"bge-m3"}]}}}}
JSON
        oc config patch --file /tmp/ollama.patch.json --dry-run >>"$ST/engine.log" 2>&1 \
          && oc config patch --file /tmp/ollama.patch.json >>"$ST/engine.log" 2>&1 \
          && echo "   ${OK}✓ Ollama включена как локальный резерв${R}" \
          || echo "   ${WARN}⚠ не удалось добавить провайдера Ollama${R}"
      fi
      local prev; prev=$(profile_get ai.embed_prev 2>/dev/null)
      local newm; newm=$(profile_get ai.embedModel 2>/dev/null)
      if [[ -n "$prev" && "$prev" != "$newm" ]]; then
        clear
        printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
        row "Смена модели эмбеддингов" "$B"; hr
        row "  было:  $prev"
        row "  стало: $newm"
        row "  ⓘ проверяю совместимость векторов…" "$DIM"
        hr
        printf '%s╚%s╝%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
        echo
        echo "   память сейчас:"; oc memory status 2>/dev/null | sed 's/^/     /' | head -5
        echo
        if [[ -x "$ROOT/tools/embed-check.sh" ]]; then
          local pid1="${prev%%/*}" pid2="${newm%%/*}" ep1 ep2 k1 k2 m1 m2
          ep1=$(awk -v p="$pid1" '$0 ~ "- id: "p"$"{f=1} f&&/endpoint:/{print $2;exit}' "$PROVYAML" 2>/dev/null)
          ep2=$(awk -v p="$pid2" '$0 ~ "- id: "p"$"{f=1} f&&/endpoint:/{print $2;exit}' "$PROVYAML" 2>/dev/null)
          k1=$(keys_get "LLM_${pid1^^}_KEY" 2>/dev/null); k2=$(keys_get "LLM_${pid2^^}_KEY" 2>/dev/null)
          m1="${prev#*/}"; m2="${newm#*/}"
          if [[ -n "$ep1" && -n "$ep2" ]]; then
            "$ROOT/tools/embed-check.sh" "$ep1" "$k1" "$m1" "$ep2" "$k2" "$m2" --samples 5 2>/dev/null | tail -4 | sed 's/^/     /'
          else
            echo "     проверка недоступна: локальный провайдер или нет endpoint"
          fi
        fi
        echo
        printf '   пересобрать индекс памяти? (y/n) '; IFS= read -r a
        [[ "$a" == "y" ]] && oc memory index >>"$ST/engine.log" 2>&1 && echo "   ${OK}✓ индекс пересобран${R}"
      fi
      [[ -n "$newm" ]] && profile_set ai.embed_prev "$newm"
      printf '   пересобрать индекс памяти? (y/n) '; IFS= read -r a
      if [[ "$a" == "y" ]]; then oc memory index >>"$ST/engine.log" 2>&1 && echo "   ${OK}✓ индекс пересобран${R}"; fi
    fi
    sleep 1
  done
}

provider_setup() {
  local ep key code ids=() mid a q="" n i mname
  local purpose="${1:-chat}"
  clear
  printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  row "Провайдер AI · шаг 1 из 5" "$B"
  row "Адрес провайдера" "$B"; hr
  row "ⓘ URL API моделей, обычно заканчивается на /v1" "$DIM"
  row "сейчас: $(keys_get LLM_ENDPOINT 2>/dev/null || echo —)" "$DIM"
  printf '%s╚%s╝%s\n\n   %s> %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$R"
  IFS= read -r ep; ep="${ep%/}"
  [[ -z "$ep" ]] && return 1
  keys_set LLM_ENDPOINT "$ep" >/dev/null 2>&1

  # проверка доступности endpoint
  code=$(timeout 10 curl -s -o /dev/null -w '%{http_code}' "$ep/models" 2>/dev/null)
  if [[ "$code" == "000" ]]; then
    printf '\n   %s✗ endpoint недоступен (нет ответа)%s\n   Enter — повторить' "$NO" "$R"; read -r _; return 1
  fi
  printf '\n   %s✓ endpoint отвечает (HTTP %s)%s\n' "$OK" "$code" "$R"

  # ключ
  printf '\n   API-ключ (ввод скрыт): '
  IFS= read -rs key; echo
  if [[ -z "$key" ]]; then
    printf '   %sпропущено — модели спросим позже%s\n' "$WARN" "$R"; sleep 1; return 0
  fi
  keys_set LLM_API_KEY "$key" >/dev/null 2>&1

  code=$(timeout 15 curl -s -o /tmp/oc-models.json -w '%{http_code}' \
           -H "Authorization: Bearer $key" "$ep/models" 2>/dev/null)
  if [[ "$code" == "200" ]]; then
    mkdir -p /etc/appstack/model-catalogs
    local h; h=$(printf '%s' "$ep" | sha1sum | cut -c1-12)
    cp /tmp/oc-models.json "/etc/appstack/model-catalogs/$h.json"
    mapfile -t ids < <(python3 -c "
import json;d=json.load(open('/tmp/oc-models.json'));rows=d.get('data',d if isinstance(d,list) else [])
print('\n'.join([m.get('id','') for m in rows if m.get('id')]))" 2>/dev/null)
    if (( ${#ids[@]} == 0 )); then
      printf '   %s⚠ провайдер вернул пустой список моделей%s\n' "$WARN" "$R"
      printf '   введите имя модели вручную: '
      IFS= read -r mname
      [[ -z "$mname" ]] && return 0
      ids=("$mname")
    else
      printf '   %s✓ ключ верный, моделей: %s%s\n' "$OK" "${#ids[@]}" "$R"
    fi
  else
    printf '   %s⚠ список моделей не получен (HTTP %s)%s\n' "$WARN" "$code" "$R"
    printf '   введите имя модели вручную: '
    IFS= read -r mname
    [[ -z "$mname" ]] && return 0
    ids=("$mname")
  fi

  # выбор основной модели
  while :; do
    clear
    printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
    row "Провайдер AI · шаг 4 из 5" "$B"
    row "Основная модель агента" "$B"; hr
    row "поиск: ${q:-*}   (слова через пробел, * — сброс)" "$DIM"
    row "  0) ввести имя модели вручную" "$DIM"
    n=0; local w ok shown=0 tag
    for mid in "${ids[@]}"; do
      ok=1
      for w in $q; do
        [[ "${mid,,}" == *"${w,,}"* ]] || { ok=0; break; }
      done
      (( ok )) || continue
      # для чата скрываем чистые эмбеддинги; для эмбеддингов — только они
      case "$purpose" in
        chat)  [[ "${mid,,}" =~ $EMB_RE || "${mid,,}" =~ $GEN_RE ]] && continue ;;
        embed) [[ "${mid,,}" =~ $EMB_RE ]] || continue ;;
        vision) [[ "${mid,,}" =~ $VIS_RE ]] || continue ;;
      esac
      n=$((n+1))
      (( n > 20 )) && continue          # ограничение вывода
      tag=""
      if [[ "${mid,,}" =~ $EMB_RE ]]; then tag=" ${C2}[E]${R}"
      elif [[ "${mid,,}" =~ $GEN_RE ]]; then tag=" ${NO}[G]${R}"
      elif [[ "${mid,,}" =~ $VIS_RE ]]; then tag=" ${WARN}[V]${R}"
      fi
      row "  $(printf '%2d' $n)) $mid$tag"
      shown=$((shown+1))
    done
    row "найдено: $n из ${#ids[@]}$( (( n > 20 )) && printf ' · показаны первые 20 — уточните поиск' )" "$DIM"
    [[ $n == 0 ]] && row "  ничего не найдено — * для сброса" "$WARN"
    printf '%s╚%s╝%s\n\n   %s> %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$R"
    IFS= read -r a || return 0
    [[ -z "$a" ]] && return 0
    [[ "$a" == "*" ]] && { q=""; continue; }
    if [[ "$a" == "0" ]]; then
      printf '\n   имя модели: '; IFS= read -r mname
      [[ -n "$mname" ]] && { MODELS_PRIMARY="$mname"; break; }
      continue
    fi
    if [[ "$a" =~ ^[0-9]+$ ]] && (( a>=1 && a<=n )); then
      n=0
      for mid in "${ids[@]}"; do
        ok=1
        for w in $q; do [[ "${mid,,}" == *"${w,,}"* ]] || { ok=0; break; }; done
        (( ok )) || continue
        n=$((n+1)); (( n==a )) && MODELS_PRIMARY="$mid"
      done
      break
    fi
    q="$a"
  done
  profile_set ai.model "${MODELS_PRIMARY:-}"
  keys_set LLM_MODEL "${MODELS_PRIMARY:-}" >/dev/null 2>&1

  printf '\n   %s✓ сохранено: %s · каталог выгружается целиком%s\n' "$OK" "${MODELS_PRIMARY:-—}" "$R"
  sleep 1
  return 0
}

service_summary() {
  local sid="$1" line filled=0 total=0 rest=""
  clear
  printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  row "Настройка: ${NAME_OF[$sid]:-$sid}" "$B"; hr
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    total=$((total+1))
    local key type store prompt why opts src v
    IFS='|' read -r key type store prompt why opts src v <<<"$line"
    local val=""
    case "$store" in
      secrets.*) val=$(keys_get "${store#secrets.}" 2>/dev/null) ;;
      profile.*) val=$(profile_get "${store#profile.}" 2>/dev/null) ;;
    esac
    if [[ -n "$val" ]]; then filled=$((filled+1)); row "  ✓ $prompt" "$OK"
    else row "  ○ $prompt" "$DIM"; rest+="    · $prompt"$'\n'; fi
  done < <(questions_for "$sid")
  hr
  row "Заполнено: $filled из $total"
  [[ -n "$rest" ]] && row "Осталось:" "$WARN"
  [[ -n "$rest" ]] && printf '%s' "$rest" | while IFS= read -r l; do row "$l" "$DIM"; done
  printf '%s╚%s╝%s\n\n   Enter — дальше' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  read -r _
}

menu_setup() {
  local ids id line key type store prompt why opts src v
  local scope="${1:-}"
  if [[ -n "$scope" ]]; then
    ids="$scope"
    local j; for j in "${!REG_IDS[@]}"; do
      [[ "${REG_PARENT[$j]:-}" == "$scope" ]] && ids+=" ${REG_IDS[$j]}"
    done
  else
    ids=$(sel_ids)
  fi
  if [[ -z "$ids" ]]; then clear; echo "   ${WARN}сначала выберите роли (пункт 1)${R}"; sleep 2; return; fi
  local qs=()
  # базовые сервисы тоже имеют вопросы (домен, email у Caddy)
  local i
  for i in "${!REG_IDS[@]}"; do
    [[ "${REG_KIND[$i]}" == "base" ]] && ids="$ids ${REG_IDS[$i]}"
  done
  for id in $ids; do
    while IFS= read -r line; do [[ -n "$line" ]] && qs+=("$id|$line"); done < <(questions_for "$id")
  done
  if (( ${#qs[@]} == 0 )); then clear; echo "   у выбранных сервисов нет настроек"; sleep 2; return; fi
  local a n cursvc v2 mswarn=""
  mswarn=$(cat "$ST/models_warn" 2>/dev/null || echo 0)
  ( if command -v openclaw >/dev/null 2>&1; then
      n=$(oc models status 2>/dev/null | grep -icE 'error|unauthorized|invalid' || true)
      echo "${n:-0}" > "$ST/models_warn"
    fi ) >/dev/null 2>&1 &
  while :; do
    clear
    printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
    row "Настройка выбранных сервисов" "$B"
    row "номер — ответить · Enter — назад" "$DIM"
    [[ "${mswarn:-0}" != "0" ]] && row "⚠ models status: есть проблемы с авторизацией" "$WARN"
    hr
    n=0; cursvc=""
    for line in "${qs[@]}"; do
      id="${line%%|*}"; rest="${line#*|}"
      IFS='|' read -r key type store prompt why opts src v <<<"$rest"
      if [[ "$id" != "$cursvc" ]]; then
        local note=""
        if mm=$(req_missing "$id"); then note="  ⏸ нужен: $mm"
        else
          local nd; nd=$(sed -n 's/^needs:[[:space:]]*//p' "$ROOT/services.d/$id.yaml" 2>/dev/null | head -1)
          [[ -n "$nd" ]] && note="  ⚠ без настроек не заработает"
        fi
        row ""; row "  ${NAME_OF[$id]:-$id}$note" "$C2"; cursvc="$id"
      fi
      n=$((n+1))
      v2=""
      case "$store" in
        secrets.*) v2=$(keys_get "${store#secrets.}" 2>/dev/null) ;;
        profile.*) v2=$(profile_get "${store#profile.}" 2>/dev/null) ;;
      esac
      if [[ -n "$v2" ]]; then
        [[ "$type" == "secret" ]] && v2="••••${v2: -4}"
        row "    ✓ $(printf '%2d' $n)) $prompt  —  $v2" "$OK"
      else
        row "    ○ $(printf '%2d' $n)) $prompt" "$DIM"
      fi
    done
    hr
    local filled=0
    for line in "${qs[@]}"; do
      rest="${line#*|}"
      IFS='|' read -r key type store prompt why opts src v <<<"$rest"
      case "$store" in
        secrets.*) [[ -n "$(keys_get "${store#secrets.}" 2>/dev/null)" ]] && filled=$((filled+1)) ;;
        profile.*) [[ -n "$(profile_get "${store#profile.}" 2>/dev/null)" ]] && filled=$((filled+1)) ;;
      esac
    done
    row "Заполнено: $filled из ${#qs[@]}"
    printf '%s╚%s╝%s\n\n   %s> %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$R"
    IFS= read -r a || return 0
    [[ -z "$a" ]] && return 0
    if [[ "$a" =~ ^[0-9]+$ ]] && (( a>=1 && a<=${#qs[@]} )); then
      line="${qs[$((a-1))]}"
      id="${line%%|*}"; rest="${line#*|}"
      IFS='|' read -r key type store prompt why opts src v <<<"$rest"
      if [[ "$key" == "providers" ]]; then
        menu_providers
      elif [[ "$key" == "models_slots" ]]; then
        menu_slots
      elif [[ "$key" == "provider" ]]; then
        provider_setup
      else
        STEP=$a; TOTAL=${#qs[@]}
        ask_question "$key" "$type" "$store" "$prompt" "$why" "$opts" "$src" ""
        if ! req_missing "$id" >/dev/null 2>&1; then
          local q; q=$(cat "$ST/queue" 2>/dev/null || true)
          [[ "$q" != *"$id"* ]] && printf '%s\n' "${q:+$q }$id" > "$ST/queue" 2>/dev/null || true
          job_running || echo "   ${OK}✓ требования выполнены — задача $id уйдёт в очередь${R}"
        fi
      fi
    fi
  done
}


# ─────────────── главное меню ───────────────
diag_time() {
  local tz
  tz=$(timedatectl show -p Timezone --value 2>/dev/null)
  [[ -z "$tz" ]] && tz=$(cat /etc/timezone 2>/dev/null)
  printf '%s' "${tz:-UTC}"
}
diag_caddy() {
  command -v caddy >/dev/null 2>&1 || { printf 'нет'; return; }
  systemctl is-active --quiet caddy 2>/dev/null && printf 'активен' || printf 'не активен'
}
diag_net() {
  local ok=0
  curl -s -o /dev/null -m 4 https://registry.npmjs.org/-/ping 2>/dev/null && ok=$((ok+1))
  curl -s -o /dev/null -m 4 https://api.telegram.org 2>/dev/null && ok=$((ok+1))
  curl -s -o /dev/null -m 4 https://github.com 2>/dev/null && ok=$((ok+1))
  printf '%s/3' "$ok"
}

user_tz_get() {
  local cached ip tz
  cached=$(profile_get server.user_tz 2>/dev/null)
  [[ -n "$cached" ]] && { printf '%s' "$cached"; return; }
  ip="${SSH_CLIENT%% *}"
  if [[ -n "$ip" ]]; then
    tz=$(curl -s -m 4 "https://ipinfo.io/$ip/timezone" 2>/dev/null)
  fi
  if [[ "$tz" == */* ]]; then
    profile_set server.user_tz "$tz" 2>/dev/null
    printf '%s' "$tz"
  fi
}
diag_time() {
  local st ut
  st=$(timedatectl show -p Timezone --value 2>/dev/null)
  [[ -z "$st" ]] && st=$(cat /etc/timezone 2>/dev/null)
  st="${st:-UTC}"
  ut=$(user_tz_get)
  if [[ -n "$ut" && "$ut" != "$st" ]]; then
    printf '%s · вы %s' "$st" "$ut"
  else
    printf '%s' "$st"
  fi
}

menu_service() {
  local a
  while :; do
    clear
    printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
    row "Диагностика" "$B"; hr
    row "  1) Обновить систему (apt upgrade)"
    row "  2) Обновления безопасности: $([ -f /etc/cron.d/appstack-auto ] && echo вкл || echo выкл)"
    row "  3) Версии компонентов"
    row "  4) Лог (с фильтром)"
    row "  5) Повторить упавшую задачу"
    row "  6) Домены сервисов"
    row "  7) Язык: ${APPSTACK_LANG:-ru}"
    row "  8) О программе"
    row "  0) Назад"
    printf '%s╚%s╝%s\n\n   %sВыбор [0-8]: %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$R"
    IFS= read -r a || return 0
    case "$a" in
      ""|0) return 0 ;;
      1) clear; echo "   обновляю систему…"; printf "upgrade\n" > "$ST/selected"; bash "$HERE/engine.sh" >/dev/null 2>&1
         grep -aE "✓|⚠" "$ST/engine.log" | tail -3; read -r _ ;;
      2) if [[ -f /etc/cron.d/appstack-auto ]]; then rm -f /etc/cron.d/appstack-auto; echo "   выключено"
         else printf '0 4 * * * root cd /root/ui && bash engine.sh >> /var/log/appstack-auto.log 2>&1\n' > /etc/cron.d/appstack-auto
              chmod 644 /etc/cron.d/appstack-auto; echo "   включено (04:00 по времени сервера)"; fi; sleep 2 ;;
      3) clear; printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         row "Версии компонентов" "$B"; hr
         row "  ОС:       $(. /etc/os-release; echo "$PRETTY_NAME")"
         row "  ядро:     $(uname -r)"
         row "  OpenClaw: $(oc --version 2>/dev/null | awk '{print $2}')"
         row "  Node:     $(node -v 2>/dev/null || echo —)"
         row "  Caddy:    $(caddy version 2>/dev/null | awk '{print $1}' || echo —)"
         row "  Docker:   $(docker --version 2>/dev/null | awk '{print $3}' | tr -d , || echo —)"
         row "  Ollama:   $(ollama --version 2>/dev/null | awk '{print $NF}' || echo —)"
         row "  restic:   $(restic version 2>/dev/null | awk '{print $2}' || echo —)"
         printf '%s╚%s╝%s\n\n   Enter — назад' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"; read -r _ ;;
      4) clear; printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         row "Лог" "$B"; hr
         row "  1) только ошибки"; row "  2) ошибки и предупреждения"; row "  3) всё"; row "  4) поиск"
         printf '%s╚%s╝%s\n\n   %s> %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$R"
         IFS= read -r a
         case "$a" in
           1) grep -a '✗' "$ST/engine.log" | colored_log | less -R ;;
           2) grep -aE '✗|⚠' "$ST/engine.log" | colored_log | less -R ;;
           3) colored_log < "$ST/engine.log" | less -R ;;
           4) printf '   слово: '; IFS= read -r a; grep -a -- "$a" "$ST/engine.log" | colored_log | less -R ;;
         esac ;;
      5) local bad bid; bad=$(grep -a '✗' "$ST/engine.log" 2>/dev/null | tail -1 | sed 's/.*✗ //; s/ —.*//')
         if [[ -z "$bad" ]]; then echo "   упавших задач нет"; sleep 2; continue; fi
         bid=""; for i in "${!REG_IDS[@]}"; do [[ "${REG_NAME[$i]}" == "$bad" ]] && bid="${REG_IDS[$i]}"; done
         [[ -z "$bid" ]] && { echo "   не нашёл задачу «$bad»"; sleep 2; continue; }
         printf '%s\n' "$bid" > "$ST/selected"; bash "$HERE/engine.sh" >/dev/null 2>&1
         grep -aE "✓|⚠|✗" "$ST/engine.log" | tail -4; read -r _ ;;
      6) clear; printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         row "Домены сервисов" "$B"; hr
         if [[ -r /etc/appstack/web.yaml ]]; then
           while IFS=':' read -r svc host; do
             svc=$(echo "$svc" | tr -d ' '); host=$(echo "$host" | tr -d ' "')
             [[ -z "$svc" || "$svc" == "hosts" || "$svc" == "web" ]] && continue
             [[ -z "$host" ]] && row "  $(printf '%-12s' "$svc") только localhost" "$DIM" || row "  $(printf '%-12s' "$svc") https://$host"
           done < /etc/appstack/web.yaml
         else row "  web.yaml не найден" "$WARN"; fi
         printf '%s╚%s╝%s\n\n   Enter — назад' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"; read -r _ ;;
      7) clear; printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         row "Язык" "$B"; hr; row "  1) Русский   2) English"
         printf '%s╚%s╝%s\n\n   %s> %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$R"
         IFS= read -r a; [[ "$a" == "1" ]] && APPSTACK_LANG=ru; [[ "$a" == "2" ]] && APPSTACK_LANG=en ;;
      8) clear; printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         row "О программе" "$B"; hr
         row "  AppStack — управление личным сервером"
         row "  версия: 0.3 · лицензия: личное использование"
         row "  документация: docs.openclaw.ai"
         printf '%s╚%s╝%s\n\n   Enter — назад' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"; read -r _ ;;
    esac
  done
}


menu_confirm_install() {
  local ids id name mins=0 ports="" a n=0
  ids=$(sel_ids)
  if [[ -z "$ids" ]]; then clear; echo "   ${WARN}сначала выберите роли (пункт 1)${R}"; sleep 2; return; fi
  for id in $ids; do
    n=$((n+1))
    local d="$ROOT/services.d/$id.yaml"
    local mm; mm=$(sed -n 's/^minutes:[[:space:]]*//p' "$d" 2>/dev/null | head -1)
    [[ -n "$mm" ]] && mins=$((mins+mm))
    local pp; pp=$(sed -n 's/^ports:[[:space:]]*//p' "$d" 2>/dev/null | head -1 | tr -d '[]"')
    [[ -n "$pp" ]] && ports+="$pp "
  done
  clear
  printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  row "Что изменится" "$B"; hr
  for id in $ids; do row "  • ${NAME_OF[$id]:-$id}"; done
  hr
  row "  Сервисов: $n   ·   время: ~${mins:-10} мин"
  row "  Порты: ${ports:-—}" "$DIM"
  row "  База (всегда): пакеты, SSH+firewall, Caddy" "$DIM"
  row "  Установка идёт в фоне — можно выйти из меню" "$DIM"
  hr
  row "  Enter — начать · 0 — назад" "$WARN"
  printf '%s╚%s╝%s\n\n   %s> %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$R"
  IFS= read -r a || return 0
  [[ "$a" == "0" || -n "$a" ]] && return 0
  sel_ids > "$ST/selected"
  setsid bash "$HERE/engine.sh" >/dev/null 2>&1 < /dev/null &
  echo "   ${OK}установка запущена в фоне${R}"; sleep 2
}

menu_queue() {
  local ids id name st a
  ids=$(sel_ids)
  clear
  printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  row "Очередь задач" "$B"; hr
  if [[ -z "$ids" ]]; then row "  ничего не выбрано" "$DIM"; else
    for id in $ids; do
      name="${NAME_OF[$id]:-$id}"
      if grep -qa "✓ $name — готово" "$ST/engine.log" 2>/dev/null; then st="✓ готово"
      elif job_running && grep -qa "→ $name" "$ST/engine.log" 2>/dev/null; then st="⏳ выполняется"
      elif grep -qa "⏸ $name — ждёт настройки" "$ST/engine.log" 2>/dev/null; then st="⏸ ждёт настройки"
      else st="○ в очереди"; fi
      row "  $(printf '%-28s' "$name") $st"
    done
  fi
  hr; row "прогресс: $(cat "$ST/progress" 2>/dev/null || echo 0/0)" "$DIM"
  printf '%s╚%s╝%s\n\n   Enter — назад' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  read -r _
}


menu_open() {
  local f=/etc/appstack/web.yaml svc host a
  clear
  printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  row "Открыть" "$B"; hr
  if [[ -r "$f" ]]; then
    while IFS=':' read -r svc host; do
      svc=$(echo "$svc" | tr -d ' ')
      host=$(echo "$host" | tr -d ' "')
      [[ -z "$svc" || "$svc" == "hosts" || "$svc" == "web" ]] && continue
      if [[ -z "$host" ]]; then
        row "  $(printf '%-12s' "$svc") только localhost" "$DIM"
      else
        row "  $(printf '%-12s' "$svc") https://$host" "$OK"
      fi
    done < "$f"
  else
    row "  web.yaml не найден — домены не настроены" "$WARN"
  fi
  hr
  row "  GhostDesk MCP   http://127.0.0.1:3000/mcp" "$DIM"
  row "  Ollama          http://127.0.0.1:11434" "$DIM"
  printf '%s╚%s╝%s\n\n   Enter — назад' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  read -r _
}


menu_baza() {
  local a
  while :; do
    clear
    printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
    row "База (инфраструктура)" "$B"; hr
    row "  Базовые пакеты   $([ -f /var/lib/dpkg/status ] && echo "✓ $(dpkg -l | grep -c '^ii') пакетов" || echo '✗ нет')"
    row "  SSH              $(systemctl is-active ssh 2>/dev/null) · пароль $([ -s /etc/ssh/sshd_config ] && grep -qi '^PasswordAuthentication no' /etc/ssh/sshd_config && echo выключен || echo включён)"
    row "  Firewall         ufw $(ufw status 2>/dev/null | head -1 | awk '{print $2}') · fail2ban $(systemctl is-active fail2ban 2>/dev/null)"
    row "  Caddy            $(caddy version 2>/dev/null | awk '{print $1}' || echo —) · $(systemctl is-active caddy 2>/dev/null)"
    row "  Docker           $(docker --version 2>/dev/null | awk '{print $3}' | tr -d , || echo —) · compose $(docker compose version 2>/dev/null | awk '{print $4}' || echo —)"
    hr
    row "  Enter — проверить заново · 0) Назад" "$DIM"
    printf '%s╚%s╝%s\n\n   %s> %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$R"
    IFS= read -r a || return 0
    [[ "$a" == "0" ]] && return 0
  done
}


svc_status() {
  local id="$1" name="${NAME_OF[$1]:-$1}" chk mm
  chk=$(sed -n 's/^check:[[:space:]]*//p' "$ROOT/services.d/$id.yaml" 2>/dev/null | head -1 | sed 's/^"//; s/"$//')
  if [[ -n "$chk" ]] && timeout 6 bash -c "$chk" >/dev/null 2>&1; then
    if mm=$(req_missing "$id"); then printf '◔ не настроен: %s' "$mm"; else printf '✓ работает'; fi
    return
  fi
  if grep -qa "✓ $name — готово" "$ST/engine.log" 2>/dev/null; then printf '◔ не настроен'; return; fi
  if job_running && grep -qa "$id" "$ST/selected" 2>/dev/null; then printf '⏳ установка'; return; fi
  if mm=$(req_missing "$id"); then printf '◔ не настроен: %s' "$mm"; return; fi
  printf '○ не установлен'
}

menu_services_list() {
  local a i n=0 id vn grp curg=""
  local ids=()
  for i in "${!REG_IDS[@]}"; do
    [[ "${REG_KIND[$i]}" == "service" ]] || continue
    [[ "${REG_IDS[$i]}" == "tgproxy" ]] && continue
    ids+=("${REG_IDS[$i]}")
  done
  while :; do
    clear
    printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
    row "Сервисы" "$B"; hr
    n=0
    for id in "${ids[@]}"; do
      grp=$(sed -n 's/^group:[[:space:]]*//p' "$ROOT/services.d/$id.yaml" 2>/dev/null | head -1 | tr -d '"')
      case "$grp" in
        vpn) grp="VPN" ;;
        ai)  grp="AI-АГЕНТЫ" ;;
        *)   grp="ДОПОЛНИТЕЛЬНЫЕ" ;;
      esac
      if [[ "$grp" != "$curg" ]]; then row ""; row "  $grp" "$C2"; curg="$grp"; fi
      n=$((n+1))
      printf '  %2d) %-22s %s\n' "$n" "${NAME_OF[$id]:-$id}" "$(svc_status "$id")"
    done
    hr
    row "  база: caddy $(systemctl is-active caddy 2>/dev/null) · docker $(systemctl is-active docker 2>/dev/null) · ssh $(systemctl is-active ssh 2>/dev/null)" "$DIM"
    row "  b) состояние базы · 0) Назад" "$DIM"
    printf '%s╚%s╝%s\n\n   %sВыбор [0-%d]: %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$n" "$R"
    IFS= read -r a || return 0
    [[ -z "$a" || "$a" == "0" ]] && return 0
    [[ "$a" == "b" || "$a" == "B" ]] && { menu_baza; continue; }
    if [[ "$a" =~ ^[0-9]+$ ]] && (( a>=1 && a<=n )); then menu_card "${ids[$((a-1))]}"; fi
  done
}

menu_card() {
  local id="$1" a qs=0 _l r rel
  local kids="$id" _j _files=()
  for _j in "${!REG_IDS[@]}"; do [[ "${REG_PARENT[$_j]:-}" == "$id" ]] && kids+=" ${REG_IDS[$_j]}"; done
  for _j in $kids; do [[ -r "$ROOT/services.d/$_j.yaml" ]] && _files+=("$ROOT/services.d/$_j.yaml"); done
  qs=$(awk '/^questions:/{f=1;next} f&&/^[a-zA-Z]/{f=0} f&&/^  - key:/{n++} END{print n+0}' "${_files[@]}" 2>/dev/null)
  while :; do
    clear
    printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
    local vn; vn=$(sed -n 's/^variant_name:[[:space:]]*//p' "$ROOT/services.d/$id.yaml" 2>/dev/null | head -1 | tr -d '"')
    row "${NAME_OF[$id]:-$id} · $(svc_status "$id")" "$B"
    local _miss; if _miss=$(req_missing "$id"); then row "  ⓘ чтобы заработал, заполните: $_miss" "$WARN"; fi
    [[ -n "$vn" ]] && row "реализация: $vn" "$DIM"
    hr
    row "  1) Настройки            ($qs вопросов)"
    row "  2) Установить / Обновить"
    row "  3) Статус и логи"
    row "  4) Бэкап"
    row "  5) Связанные сервисы"
    local vo; vo=$(sed -n 's/^variant_of:[[:space:]]*//p' "$ROOT/services.d/$id.yaml" 2>/dev/null | head -1 | tr -d '"')
    [[ -n "$vo" ]] && row "  6) Сменить реализацию"
    hr; row "  0) Назад" "$DIM"
    printf '%s╚%s╝%s\n\n   %sВыбор [0-5]: %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$R"
    IFS= read -r a || return 0
    case "$a" in
      ""|0) return 0 ;;
      1) menu_setup "$id"
         if mm=$(req_missing "$id"); then
           printf '\n   ⏸ для установки нужно: %s\n' "$mm"
           local rk; rk=$(sed -n 's/^requires:[[:space:]]*//p' "$ROOT/services.d/$id.yaml" | head -1 | sed 's/#.*//' | tr -d ' "')
           local qr; qr=$(questions_for "$id" | awk -F'|' -v k="$rk" '$1==k || $3 ~ k {print; exit}')
           if [[ -n "$qr" ]]; then
             IFS='|' read -r _k _t _s _p _w _o _src _v <<<"$qr"
             ask_question "$_k" "${_t:-string}" "$_s" "$_p" "$_w" "$_o" "$_src" ""
           else
             printf '   введите значение: '; local vv; IFS= read -r vv
             [[ -n "$vv" ]] && profile_set "server.$rk" "$vv"
           fi
           if ! req_missing "$id" >/dev/null 2>&1; then
             printf '   ${OK}✓ параметр задан — запускаю установку${R}\n'
             printf '%s\n' "$id" > "$ST/selected"
             setsid bash "$HERE/engine.sh" >/dev/null 2>&1 < /dev/null &
           fi
         fi ;;
      2) printf '%s\n' "$id" > "$ST/selected"
         setsid bash "$HERE/engine.sh" >/dev/null 2>&1 < /dev/null &
         echo "   ${OK}установка $id запущена в фоне${R}"; sleep 2 ;;
      3) clear; printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         row "Статус: $(svc_status "$id")"; hr
         grep -aE "✓|⚠|✗" "$ST/engine.log" 2>/dev/null | tail -10 | colored_log
         printf '%s╚%s╝%s\n\n   Enter — назад' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"; read -r _ ;;
      4) printf 'backup\n' > "$ST/selected"; bash "$HERE/engine.sh" >/dev/null 2>&1
         grep -aE "✓|⚠|✗" "$ST/engine.log" | tail -4; read -r _ ;;
      6) local vo2 alts=() _i2 _vn
         vo2=$(sed -n 's/^variant_of:[[:space:]]*//p' "$ROOT/services.d/$id.yaml" | head -1 | tr -d '"')
         for _i2 in "${!REG_IDS[@]}"; do
           _vn=$(sed -n 's/^variant_of:[[:space:]]*//p' "$ROOT/services.d/${REG_IDS[$_i2]}.yaml" 2>/dev/null | head -1 | tr -d '"')
           [[ "$_vn" == "$vo2" ]] && alts+=("${REG_IDS[$_i2]}")
         done
         clear; printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         row "Реализация VPN" "$B"; hr
         local _k=0; for _i2 in "${alts[@]}"; do _k=$((_k+1)); row "  $_k) ${NAME_OF[$_i2]:-$_i2}"; done
         printf '%s╚%s╝%s\n\n   %sВыбор: %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$R"
         IFS= read -r _vn
         if [[ "$_vn" =~ ^[0-9]+$ ]] && (( _vn>=1 && _vn<=${#alts[@]} )); then id="${alts[$((_vn-1))]}"; fi
         continue ;;
      5) clear; printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         row "Связанные сервисы" "$B"; hr
         rel=$(sed -n '/^relations:/,/^[a-z]/p' "$ROOT/services.d/$id.yaml" 2>/dev/null | grep -oE 'service: [a-z0-9-]+' | awk '{print $2}')
         if [[ -z "$rel" ]]; then row "  нет связей" "$DIM"; else for r in $rel; do row "  • ${NAME_OF[$r]:-$r} ($(svc_status "$r"))"; done; fi
         printf '%s╚%s╝%s\n\n   Enter — назад' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"; read -r _ ;;
    esac
  done
}


# ── мини-библиотека UI (рефакторинг) ────────────────────────────────
box() {                      # box "заголовок" "строка" "" "строка" ...
  local title="$1"; shift
  printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  row "$title" "$B"; hr
  local l
  for l in "$@"; do
    if [[ -z "$l" ]]; then hr; else row "$l"; fi
  done
  printf '%s╚%s╝%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
}
ask_num() {                  # ask_num "Выбор [0-9]: " -> REPLY
  local p="$1" v
  printf '%s%s%s' "$C2" "$p" "$R"
  IFS= read -r v || return 1
  [[ "$v" =~ ^[0-9]+$ ]] || { echo "   нет такого пункта"; sleep 1; REPLY=""; return 1; }
  REPLY="$v"
}
pause() { printf '\n   Enter — продолжить'; read -r _; }
run_action() {               # run_action функция [аргументы]
  "$@"; local rc=$?
  (( rc != 0 )) && { printf '%s⚠ действие завершилось с кодом %s%s\n' "$WARN" "$rc" "$R"; }
  return 0
}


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
  row "$(queue_line)" "$DIM"
  row "$(base_line)" "$DIM"
  local nw=0 nrun=0
  for i in "${!REG_IDS[@]}"; do
    [[ "${CHOSEN[${REG_IDS[$i]}]:-0}" == 1 ]] || continue
    if job_running; then nrun=$((nrun+1)); elif req_missing "${REG_IDS[$i]}" >/dev/null 2>&1; then nw=$((nw+1)); fi
  done
  (( nw > 0 )) && row "⏸ ждут настроек: $nw · ⏳ в работе: $nrun" "$WARN"
  hr
  row "  1) Сервисы"
  row "  2) База (инфраструктура)"
  local pend; pend=$(pending_setup)
  [[ "$pend" != "0" ]] && row "  ⚠ осталось настроить: $pend (пункт 2)" "$WARN"
  row "  3) Диагностика и обслуживание"
  row "  4) Открыть"
  row "  0) Выход"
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
      1) menu_services_list
         if job_running; then
           sel_ids > "$ST/queue" 2>/dev/null || true
           echo "   ${OK}Добавлено в очередь: $(sel_ids)${R}"; sleep 1
         fi ;;
      2) menu_baza ;;
      3) menu_service
         if job_running; then echo "   ${WARN}установка уже идёт${R}"; sleep 1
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
      v) mkdir -p "$ST"; printf 'verify\n' > "$ST/selected"
         bash "$HERE/engine.sh" >/dev/null 2>&1
         clear; printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         row "Проверка сервера" "$B"; hr
         tail -n 14 "$ST/engine.log" 2>/dev/null | colored_log
         printf '%s╚%s╝%s\n\n   Enter — назад' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         read -r _ ;;
      4|e|E) : ;;
      4) clear; printf '%sПроверка и диагностика%s\n\n' "$B" "$R"
         printf "verify\n" > "$ST/selected"
         bash "$HERE/engine.sh" >/dev/null 2>&1
         clear; printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         row "Проверка и диагностика" "$B"; hr
         grep -aE "✓|⚠|✗" "$ST/engine.log" 2>/dev/null | tail -14 | colored_log
         hr; row "порты: $(ss -ltn 2>/dev/null | grep -c LISTEN) слушают" "$DIM"
         row "диск: $(df -h / | awk "NR==2{print \$5}") · RAM: $(free -m | awk "/Mem:/{print \$3"/"\$2" MB"}")" "$DIM"
         printf '%s╚%s╝%s\n\n   Enter — назад' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         read -r _ ;;
      4) clear; printf '%sПроверка…%s\n' "$DIM" "$R"
         printf "verify\n" > "$ST/selected"
         bash "$HERE/engine.sh" >/dev/null 2>&1
         menu_service ;;
      4) menu_open ;;
      6) clear; printf '%sЛог установки (q — назад)%s\n\n' "$B" "$R"
         tail -n 40 "$ST/engine.log" 2>/dev/null | colored_log | less -R ;;
      e|E) clear; printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         row "Ошибка — последние строки" "$NO"; hr
         grep -a '✗\|⚠\|rror' "$ST/engine.log" 2>/dev/null | tail -10 | colored_log
         printf '%s╚%s╝%s\n\n   Enter — назад' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         read -r _ ;;
      4) clear; printf '%sПроверка…%s\n' "$DIM" "$R"
         printf "verify\n" > "$ST/selected"
         bash "$HERE/engine.sh" >/dev/null 2>&1
         menu_service ;;
      4) menu_open ;;
      6) clear; printf '%sЛог установки (q — назад)%s\n\n' "$B" "$R"
         tail -n 40 "$ST/engine.log" 2>/dev/null | colored_log | less -R ;;
      0|q|Q) clear; exit 0 ;;
      l|L) [[ "${APPSTACK_LANG:-ru}" == "ru" ]] && APPSTACK_LANG=en || APPSTACK_LANG=ru
           echo "   язык: $APPSTACK_LANG"; sleep 1 ;;
      "") : ;;
    esac
  fi
done
