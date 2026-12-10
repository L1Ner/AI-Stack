#!/usr/bin/env bash
# Панель выбора AI-провайдера: поиск активен сразу, список на месте дерева.
PROV_NAMES=(); PROV_TAGS=(); PROV_HINT=()
PROV_DIR="${PROV_DIR:-}"

prov_locate() {
  local d; d=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  for c in "$d/providers.d" "$d/../../providers.d" /etc/appstack/providers.d /root/ui/providers.d; do
    [[ -d "$c" ]] && { PROV_DIR="$c"; return 0; }
  done
  PROV_DIR="$d/providers.d"; return 1
}

prov_load() {
  PROV_NAMES=(); PROV_TAGS=(); PROV_HINT=()
  [[ -n "$PROV_DIR" ]] || prov_locate
  local f
  for f in "$PROV_DIR"/*.json; do
    [[ -r "$f" ]] || continue
    local line
    line=$(python3 - "$f" <<'PY' 2>/dev/null
import json,sys
try:
    d=json.load(open(sys.argv[1]))
    print("%s\t%s\t%s" % (d.get("name") or sys.argv[1], ",".join(d.get("tags") or []), (d.get("howToGet") or "")[:40]))
except Exception:
    pass
PY
)
    [[ -n "$line" ]] || continue
    PROV_NAMES+=("$(cut -f1 <<<"$line")")
    PROV_TAGS+=("$(cut -f2 <<<"$line")")
    PROV_HINT+=("$(cut -f3 <<<"$line")")
  done
  PROV_NAMES+=("Свой"); PROV_TAGS+=("custom"); PROV_HINT+=("")
  PROV_NAMES+=("Настроить позже"); PROV_TAGS+=("later"); PROV_HINT+=("")
}

# индексы, подходящие под запрос (по имени и тегам)
prov_match() {
  local q="${1,,}" i
  [[ -z "$q" ]] && { for i in "${!PROV_NAMES[@]}"; do echo "$i"; done; return; }
  for i in "${!PROV_NAMES[@]}"; do
    [[ "${PROV_NAMES[$i],,}" == *"$q"* || "${PROV_TAGS[$i],,}" == *"$q"* ]] && echo "$i"
  done
}

# Интерактивный выбор. Печатает имя выбранного провайдера в stdout.
# $1...$4 — top, left, height, width области.
prov_pick() {
  local top="$1" left="$2" h="$3" w="$4"
  local q="" sel=0 first=0
  local -a idx
  prov_load
  local esc; esc=$(printf '\033')
  while :; do
    idx=($(prov_match "$q"))
    (( sel >= ${#idx[@]} )) && sel=$(( ${#idx[@]} - 1 )); (( sel < 0 )) && sel=0

    local r
    for ((r=0; r<h; r++)); do
      tput cup $((top+r)) $((left-1)); tput el
    done
    tput cup "$top" "$left"
    printf 'Поиск: %s█' "$q"
    local shown=0 r=0
    for ((shown=first; shown<${#idx[@]} && r<h-2; shown++,r++)); do
      local i="${idx[$shown]}" mark="  "
      [[ "$shown" == "$sel" ]] && mark="▸ "
      tput cup $((top+1+r)) $((left-1)); tput el
      printf '%s%-24.24s %s' "$mark" "${PROV_NAMES[$i]}" "${PROV_TAGS[$i]}"
    done
    tput cup $((top+h-1)) $((left-1)); tput el
    printf 'Enter — выбрать · Esc — назад · ↑/↓ — листать'

    local k; IFS= read -rsn1 k || k=""
    case "$k" in
      "$esc")
        IFS= read -rsn1 -t 0.05 k2 || true
        if [[ -z "${k2:-}" ]]; then return 1; fi
        ;;
      "")  if [[ ${#idx[@]} -gt 0 ]]; then echo "${PROV_NAMES[${idx[$sel]}]}"; return 0; fi ;;
      $'\x7f'|$'\b') q="${q%?}" ;;
      *) q+="$k" ;;
    esac
    case "$k" in
      $'\x1b[A') (( sel > 0 )) && sel=$((sel-1)) ;;
      $'\x1b[B') (( sel < ${#idx[@]}-1 )) && sel=$((sel+1)) ;;
    esac
    (( sel < first )) && first=$sel
    (( sel >= first+h-2 )) && first=$((sel-h+3))
  done
}
