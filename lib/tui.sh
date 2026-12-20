#!/usr/bin/env bash
# Общий TUI-набор AI-Stack: цвета, рамка, выравнивание по символам, ввод.
# Используется и menu.sh, и CLI-командами (`aistack tuning menu`, `aistack tts menu`).
# Раньше эти функции жили только в install/ui/menu.sh, поэтому прямой вызов
# `aistack tuning menu` падал с «ctrunc: command not found».

B=$'\e[1m'; D=$'\e[2m'; R=$'\e[0m'
C1=$'\e[38;5;45m'; C2=$'\e[38;5;141m'; OK=$'\e[38;5;78m'
NO=$'\e[38;5;203m'; WARN=$'\e[38;5;214m'; DIM=$'\e[38;5;244m'
W="${W:-74}"

# clear без ошибок при отсутствии TERM (важно для тестов и cron)
_clr() { command -v clear >/dev/null 2>&1 && [[ -n "${TERM:-}" ]] && clear 2>/dev/null || printf '\033[H\033[2J\033[3J'; }

# ── выравнивание по ВИДИМЫМ символам ──────────────────────────────
# bash ${#t} считает байты (кириллица) и ANSI-коды цвета — колонки «съезжают».
# _vstrip убирает ANSI, _vlen считает видимые символы (UTF-8).
_vstrip() { printf '%s' "$1" | sed $'s/\x1b\\[[0-9;?]*[a-zA-Z]//g'; }
_vlen()   { local t; t=$(_vstrip "$1"); printf '%s' "${#t}"; }

# ctrunc <строка> <ширина> — обрезка по видимым символам (ANSI теряется, если режем)
ctrunc() {
  local t="$1" w="${2:-30}" plain
  plain=$(_vstrip "$t")
  if (( ${#plain} > w )); then printf '%s' "${plain:0:$((w-1))}…"; else printf '%s' "$t"; fi
}

# cpad <строка> <ширина> — дополнить пробелами до видимой ширины
cpad() {
  local t="$1" w="${2:-20}" n
  n=$(( w - $(_vlen "$t") ))
  (( n < 0 )) && n=0
  printf '%s%*s' "$t" "$n" ''
}

# строки рамки: ширина W видимых символов
trunc() { local t="$1" p; p=$(_vstrip "$t"); (( ${#p} > W )) && t="${p:0:$((W-1))}…"; printf '%s' "$t"; }
pad()   { local t="$1" n=$(( W - $(_vlen "$t") )); (( n<0 )) && n=0; printf '%s%*s' "$t" "$n" ''; }
row()   { local t col="${2:-}"; t=$(trunc "$1"); local body; body=$(pad "$t")
          [[ -n "$col" ]] && body="${col}${body}${R}"
          printf '%s║%s %s %s║%s\n' "$C1" "$R" "$body" "$C1" "$R"; }
hr()    { printf '%s╠%s╣%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"; }

# индикатор установки и прогресс-бар (используются в menu.sh)
job_running() { pgrep -f "engine.sh" >/dev/null 2>&1; }
bar() { local p=${1:-0} n=$(( ${1:-0} / 5 )) i o=""; for ((i=0;i<20;i++)); do (( i<n )) && o+="█" || o+="░"; done; printf '%s' "$o"; }

box() {                      # box "заголовок" "строка" "" "строка" ...
  local title="$1"; shift
  printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  row "$title" "$B"; hr
  local l
  for l in "$@"; do
    if [[ -z "$l" ]]; then row ""; else row "$l"; fi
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
