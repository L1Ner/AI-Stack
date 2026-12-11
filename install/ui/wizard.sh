#!/usr/bin/env bash
# Мастер на whiptail: весь интерфейс AppStack в виде диалогов.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
LANG_CODE="${APPSTACK_LANG:-ru}"
I18N="$ROOT/i18n/$LANG_CODE.yaml"

for lib in registry.sh providers.sh profile_save.sh keys.sh; do
  [[ -r "$HERE/$lib" ]] && . "$HERE/$lib"
done
registry_load 2>/dev/null || true

declare -A T
i18n_load() {
  [[ -r "$I18N" ]] || return 0
  while IFS= read -r line; do
    [[ "$line" =~ ^[a-zA-Z0-9_.]+\ :?\ * ]] || true
    if [[ "$line" =~ ^([a-zA-Z0-9_.]+):\ *(.*)$ ]]; then
      T["${BASH_REMATCH[1]}"]="${BASH_REMATCH[2]}"
    fi
  done < "$I18N"
}
i18n_load
t() { printf '%s' "${T[$1]:-$1}"; }

WT=(whiptail --title "$(t title)")
msg()  { "${WT[@]}" --msgbox "$1" "${2:-10}" "${3:-70}"; }
yes()  { "${WT[@]}" --yesno  "$1" "${2:-10}" "${3:-70}"; }
ask()  { "${WT[@]}" --inputbox "$1" "${2:-10}" "${3:-70}" "$4" 3>&1 1>&2 2>&3; }
askp() { "${WT[@]}" --passwordbox "$1" "${2:-10}" "${3:-70}" 3>&1 1>&2 2>&3; }

selected_list() {
  local i items=() out res
  for i in "${!REG_IDS[@]}"; do
    [[ "${REG_KIND[$i]}" == "service" || "${REG_KIND[$i]}" == "config" ]] || continue
    local st=OFF
    [[ "${REG_KIND[$i]}" == "service" && "${REG_IDS[$i]}" != "upgrade" ]] && st=ON
    items+=("${REG_IDS[$i]}" "${REG_NAME[$i]}" "$st")
  done
  out=$("${WT[@]}" --checklist "$(t services.title)" 20 78 12 "${items[@]}" 3>&1 1>&2 2>&3) || return 1
  eval "res=($out)"
  printf '%s\n' "${res[@]}"
}

choose_provider() {
  prov_load 2>/dev/null || true
  (( ${#PROV_NAMES[@]} )) || return 1
  local items=() i
  for i in "${!PROV_NAMES[@]}"; do items+=("$i" "${PROV_NAMES[$i]}"); done
  local idx
  idx=$("${WT[@]}" --menu "$(t provider.text)" 18 70 10 "${items[@]}" 3>&1 1>&2 2>&3) || return 1
  PROVIDER_IDX="$idx"; PROVIDER_NAME="${PROV_NAMES[$idx]}"; PROVIDER_HINT="${PROV_HINT[$idx]:-}"
}

run_install() {
  local sel="$1" minutes="$2"
  mkdir -p /tmp/appstack-engine
  printf '%s\n' $sel > /tmp/appstack-engine/selected
  rm -f /tmp/appstack-engine/status /tmp/appstack-engine/progress
  SELECTED="$sel" PROVIDER_NAME="${PROVIDER_NAME:-}" profile_save >/dev/null 2>&1 || true
  setsid bash "$HERE/engine.sh" >/tmp/appstack-engine/engine.log 2>&1 </dev/null &
  local pid=$!
  ( while kill -0 "$pid" 2>/dev/null; do
      local p st pct
      p=$(cat /tmp/appstack-engine/progress 2>/dev/null || echo "0/1")
      st=$(tail -n1 /tmp/appstack-engine/status 2>/dev/null || true)
      pct=$(( ${p%%/*} * 100 / ${p##*/} ))
      (( pct > 100 )) && pct=100
      echo "XXX"; echo "$pct"; echo "${st:-$(t started)}"
      sleep 1
    done; echo "XXX"; echo 100; echo "$(t done)" ) \
    | "${WT[@]}" --gauge "$(t started)" 10 78 0
  wait "$pid" 2>/dev/null
  local final; final=$(tail -n1 /tmp/appstack-engine/status 2>/dev/null)
  msg "${final:-$(t done)}" 12 78
}

settings_menu() {
  while :; do
    local c
    c=$("${WT[@]}" --menu "$(t main.title)" 16 70 8 \
        provider "$(t provider.title)" \
        key "$(t key.title)" \
        domain "$(t domain.title)" \
        email "$(t email.title)" \
        back "$(t back)" 3>&1 1>&2 2>&3) || return 0
    case "$c" in
      provider) choose_provider ;;
      key) local k; k=$(askp "$(t key.text)") || continue
           [[ -n "$k" ]] && keys_set TIMEWEB_AI_KEY "$k" && msg "$(t saved)" ;;
      domain) local d; d=$(ask "$(t domain.text)" 10 70 "${DOMAIN:-}") || continue; DOMAIN="$d" ;;
      email)  local e; e=$(ask "$(t email.text)" 10 70 "${ACME_EMAIL:-}") || continue; ACME_EMAIL="$e" ;;
      back) return 0 ;;
    esac
  done
}

main() {
  while :; do
    local c
    c=$("${WT[@]}" --menu "$(t main.title)" 16 70 8 \
        install  "$(t main.install)" \
        settings "$(t main.settings)" \
        verify   "$(t main.verify)" \
        log      "$(t main.log)" \
        exit     "$(t main.exit)" 3>&1 1>&2 2>&3) || exit 0
    case "$c" in
      install)
        local sel; sel=$(selected_list) || continue
        [[ -n "$sel" ]] || { msg "$(t no.services)"; continue; }
        local mins; mins=$(reg_minutes $sel)
        local names; names=$(reg_names $sel)
        yes "$(printf "$(t confirm.text)" "$names" "$mins")" 14 78 || continue
        run_install "$sel" "$mins" ;;
      settings) settings_menu ;;
      verify)
        mkdir -p /tmp/appstack-engine
        printf 'verify\n' > /tmp/appstack-engine/selected
        bash "$HERE/engine.sh" >/dev/null 2>&1
        "${WT[@]}" --textbox /tmp/appstack-engine/engine.log 22 78 ;;
      log) "${WT[@]}" --textbox /tmp/appstack-engine/engine.log 22 78 2>/dev/null || msg "лога нет" ;;
      exit) exit 0 ;;
    esac
  done
}

main "$@"
