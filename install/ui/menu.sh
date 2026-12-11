#!/usr/bin/env bash
# Красивое bash-меню по образцу 3X-UI_KIT: без ncurses, без raw-режима.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
for lib in registry.sh providers.sh profile_save.sh keys.sh; do [[ -r "$HERE/$lib" ]] && . "$HERE/$lib"; done
registry_load 2>/dev/null || true
prov_load 2>/dev/null || true

B=$'\e[1m'; D=$'\e[2m'; R=$'\e[0m'
C1=$'\e[38;5;45m'; C2=$'\e[38;5;141m'; OK=$'\e[38;5;78m'; NO=$'\e[38;5;203m'
WARN=$'\e[38;5;214m'; DIM=$'\e[38;5;244m'

declare -A CHOSEN
for i in "${!REG_IDS[@]}"; do
  [[ "${REG_KIND[$i]}" == "service" || "${REG_KIND[$i]}" == "config" ]] || continue
  CHOSEN["${REG_IDS[$i]}"]=0
  [[ "${REG_KIND[$i]}" == "service" && "${REG_IDS[$i]}" != "upgrade" ]] && CHOSEN["${REG_IDS[$i]}"]=1
done
ORDER=()
while read -r _k; do ORDER+=("$_k"); done < <(
  for i in "${!REG_IDS[@]}"; do
    k="${REG_KIND[$i]}"
    [[ "$k" == "service" || "$k" == "config" ]] || continue
    printf '%s\t%s\n' "${REG_ORDER[$i]:-999}" "$i"
  done | sort -n | cut -f2
)

names_of() { local id out=""; for i in "${!REG_IDS[@]}"; do [[ "${REG_IDS[$i]}" == "$1" ]] && out="${REG_NAME[$i]}"; done; echo "$out"; }
sel_ids()  { local i; for i in "${ORDER[@]}"; do [[ "${CHOSEN[${REG_IDS[$i]}]:-0}" == 1 ]] && printf '%s ' "${REG_IDS[$i]}"; done; }

draw() {
  clear
  printf '%s\n' "${C1}╔══════════════════════════════════════════════════════════════════════╗${R}"
  printf '%s\n' "${C1}║${R}  ${B}${C2}AppStack${R} ${DIM}· личный AI-сервер${R}                                  ${C1}║${R}"
  printf '%s\n' "${C1}╚══════════════════════════════════════════════════════════════════════╝${R}"
  echo
  local n=1 i id mark col
  for i in "${ORDER[@]}"; do
    id="${REG_IDS[$i]}"
    if [[ "${CHOSEN[$id]:-0}" == 1 ]]; then mark="${OK}[x]${R}"; else mark="${DIM}[ ]${R}"; fi
    if [[ "${REG_KIND[$i]}" == "config" ]]; then
      printf '   %s %2d) %s%s%s\n' "$mark" "$n" "${DIM}" "$(names_of "$id")" "${R}"
    else
      printf '   %s %2d) %s%s%s\n' "$mark" "$n" "${B}" "$(names_of "$id")" "${R}"
    fi
    n=$((n+1))
  done
  echo
  local ids mins pname
  ids=$(sel_ids); mins=$(reg_minutes $ids 2>/dev/null); pname="${PROV_NAMES[${PROVIDER_IDX:-0}]:-не выбран}"
  printf '   %sВыбрано:%s %s · %s~%s мин%s · %sПровайдер:%s %s\n' "$DIM" "$R" "$(echo $ids | wc -w)" "$DIM" "$mins" "$R" "$DIM" "$R" "$pname"
  echo
  printf '   %ss%s — установить    %sn%s — настройки    %sv%s — проверка    %sl%s — лог    %sq%s — выход\n' \
    "$OK" "$R" "$C1" "$R" "$C1" "$R" "$C1" "$R" "$DIM" "$R"
  printf '   %sСтрелки не работают — введите номер и Enter%s\n' "$DIM" "$R"
  printf '\n   %s> %s' "$C2" "$R"
}

choose_provider() {
  local i n=1 items=()
  echo; echo "   ${B}Провайдер AI${R}"
  for i in "${!PROV_NAMES[@]}"; do printf '   %2d) %s %s\n' "$n" "${PROV_NAMES[$i]}" "${DIM}${PROV_TAGS[$i]}${R}"; items+=("$i"); n=$((n+1)); done
  printf '\n   Номер или Enter — назад: '
  read -r a || return 0
  [[ "$a" =~ ^[0-9]+$ ]] && (( a>=1 && a<=${#items[@]} )) && PROVIDER_IDX="${items[$((a-1))]}" || return 0
  return 0
}

while :; do
  draw; read -r ans || exit 0
  case "$ans" in
    q|Q) clear; exit 0 ;;
    s|S) ids=$(sel_ids); [[ -n "$ids" ]] || { echo "   ${NO}Не выбрано ни одного сервиса${R}"; sleep 1; continue; }
         mkdir -p /tmp/appstack-engine; printf '%s\n' $ids > /tmp/appstack-engine/selected
         SELECTED="$ids" PROVIDER_NAME="${PROV_NAMES[${PROVIDER_IDX:-0}]:-}" profile_save >/dev/null 2>&1 || true
         bash "$HERE/engine.sh"; echo; echo "   ${OK}Готово. Enter — назад${R}"; read -r _ ;;
    n|N) choose_provider ;;
    v|V) mkdir -p /tmp/appstack-engine; printf 'verify\n' > /tmp/appstack-engine/selected; bash "$HERE/engine.sh"; echo; read -r _ ;;
    l|L) less /tmp/appstack-engine/engine.log 2>/dev/null || { echo "   лога нет"; sleep 1; } ;;
    *) if [[ "$ans" =~ ^[0-9]+$ ]] && (( ans>=1 && ans<=${#ORDER[@]} )); then
         id="${REG_IDS[${ORDER[$((ans-1))]}]}"
         [[ "${CHOSEN[$id]:-0}" == 1 ]] && CHOSEN[$id]=0 || CHOSEN[$id]=1
       fi ;;
  esac
done
