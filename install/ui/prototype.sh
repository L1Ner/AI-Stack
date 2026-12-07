#!/usr/bin/env bash
# Прототип интерфейса установщика: A — подготовка, B — мастер, C — установка.
# Реальная установка не выполняется (кроме безопасных проверок).
set -Eeuo pipefail

PROFILE="${PROFILE:-/tmp/appstack-prototype.yaml}"
STATE="/tmp/appstack-ui-state"
LOG="$STATE/install.log"; PROGRESS="$STATE/progress"
mkdir -p "$STATE"

# --- gum: только при настоящем TTY -------------------------------------------
GUM_WHY=""
have_gum() {
  if ! command -v gum >/dev/null 2>&1; then GUM_WHY="gum не установлен"; return 1; fi
  if ! { [[ -t 0 && -t 1 ]]; }; then GUM_WHY="нет интерактивного терминала (запуск через пайп?)"; return 1; fi
  return 0
}
ui_note() { [[ -n "$GUM_WHY" ]] && printf '\n[интерфейс: текстовый режим — %s]\n' "$GUM_WHY" >&2; }

plain_choose() { local t="$1"; shift; local -a it=("$@"); local i a
  printf '\n%s\n' "$t" >&2; for i in "${!it[@]}"; do printf '  %d) %s\n' "$((i+1))" "${it[$i]}" >&2; done
  read -r -p 'Выбор: ' a || true; [[ "$a" =~ ^[0-9]+$ ]] && printf '%s' "${it[$((a-1))]}"; }

# --- ЭТАП A: подготовка -------------------------------------------------------
stage_prep() {
  local -a results=()
  local step=0 total=7
  draw() {
    step=$((step+1))
    if have_gum; then
      clear
      gum style --border rounded --padding "0 2" --foreground 212 --margin "0 1" \
        "Подготовка  ·  шаг $step из $total"
      gum style --foreground 240 "$(printf '%.0s━' $(seq 1 50))"
      printf '%s\n' "${results[@]}" | gum style --foreground 250
      gum spin --spinner dot --title "$1" -- sleep 0.6
    else
      printf '  [%d/%d] %s\n' "$step" "$total" "$1"
    fi
  }
  local ok='✓' warn='⚠'

  draw "Проверяю права root"
  if [[ ${EUID:-$(id -u)} -eq 0 ]]; then results+=("  $ok root"); else results+=("  $warn не root"); fi

  draw "Проверяю архитектуру"
  results+=("  $ok $(uname -m)")

  draw "Проверяю память и диск"
  local mem free
  mem=$(awk '/MemTotal/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo 0)
  free=$(df -Pm / 2>/dev/null | awk 'NR==2{print $4}')
  if (( ${mem:-0} < 2048 )); then results+=("  $warn RAM ${mem} МБ — установка будет медленной")
  else results+=("  $ok RAM ${mem} МБ"); fi
  results+=("  $ok диск ${free:-?} МБ свободно")

  draw "Проверяю порты 80/443"
  local busy=""
  for p in 80 443; do ss -ltn 2>/dev/null | awk '{print $4}' | grep -q ":$p\$" && busy="$busy $p"; done
  if [[ -n "$busy" ]]; then results+=("  $warn заняты порты:$busy"); else results+=("  $ok порты свободны"); fi

  draw "Проверяю сеть до GitHub"
  if curl -sS -o /dev/null --max-time 5 https://github.com 2>/dev/null; then results+=("  $ok github.com"); else results+=("  $warn github недоступен"); fi

  draw "Проверяю наличие gum"
  if command -v gum >/dev/null 2>&1; then results+=("  $ok gum $(gum --version 2>/dev/null | awk '{print $3}')"); else results+=("  $warn gum нет — будет текстовый режим"); fi

  draw "Готовлю каталоги"
  mkdir -p "$STATE"; results+=("  $ok $STATE")

  if have_gum; then
    clear
    gum style --border rounded --padding "1 2" --foreground 82 \
      "Подготовка завершена" "" "$(printf '%s\n' "${results[@]}")"
    gum confirm "Перейти к настройке?" || exit 0
  else
    printf '\nПодготовка завершена:\n%s\n' "$(printf '%s\n' "${results[@]}")"
  fi
}

# --- ЭТАП B: мастер -----------------------------------------------------------
valid_domain() {
  local d="$1"
  [[ "$d" =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?)+$ ]]
}
valid_email() { [[ "$1" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[a-zA-Z]{2,}$ ]]; }

ask_domain() {
  local title="$1" def="$2" v=""
  while :; do
    if have_gum; then v=$(gum input --header "$title" --placeholder "$def" --value "$v") || return 1
    else read -r -p "$title [$def]: " v || true; fi
    [[ -z "$v" ]] && v="$def"
    if valid_domain "$v"; then printf '%s' "$v"; return 0; fi
    if have_gum; then gum style --foreground 196 "  ✗ «$v» — не похоже на домен"; fi
    if have_gum; then gum confirm "Исправить?" || { printf '%s' "$v"; return 0; }; fi
  done
}

ask_email() {
  local v=""
  while :; do
    if have_gum; then v=$(gum input --header "ACME email" --placeholder "admin@example.com") || return 1
    else read -r -p "ACME email: " v || true; fi
    valid_email "$v" && { printf '%s' "$v"; return 0; }
    if have_gum; then gum style --foreground 196 "  ✗ «$v» — не похоже на email"; fi
    if have_gum; then gum confirm "Исправить?" || { printf '%s' "$v"; return 0; }; fi
  done
}

stage_wizard() {
  local -a svc_opts=("Web Panel Proxy (VPN-панель)" "GhostDesk (рабочий стол)" "OpenClaw (AI-агент)" "Резервное копирование" "Мониторинг")
  local services domains model d1 d2 em
  if have_gum; then
    services=$(gum choose --no-limit --height 10 --cursor "> " \
      --selected-prefix "[x] " --unselected-prefix "[ ] " \
      --header "Что устанавливаем? (пробел — выбрать)" "${svc_opts[@]}" | paste -sd', ' -)
  else
    plain_choose "Что устанавливаем?" "${svc_opts[@]}" >/dev/null; services="выбор в текстовом режиме"
  fi
  d1=$(ask_domain "Домен OpenClaw" "de.example.com") || exit 0
  d2=$(ask_domain "Домен панели" "test.example.com") || exit 0
  em=$(ask_email) || exit 0
  domains="$d1|$d2|$em"
  if have_gum; then
    model=$(gum choose --height 8 --header "Основная модель (chat)" \
      "deepseek/deepseek-flash" "dashscope/qwen3.5-flash" "anthropic/claude-haiku-5-5" "xiaomi/mimo-v2.6-flash")
  else
    model=$(plain_choose "Основная модель" "deepseek/deepseek-flash" "dashscope/qwen3.5-flash" "anthropic/claude-haiku-5-5")
  fi
  local body
  body=$(printf 'Сервисы:   %s\nOpenClaw:  %s\nПанель:    %s\nACME:      %s\nМодель:    %s\nПрофиль:   %s' \
    "${services:-—}" "$d1" "$d2" "$em" "${model:-—}" "$PROFILE")
  if have_gum; then
    gum style --border rounded --padding "1 2" "$body"
    gum confirm "Установить?" || exit 0
  else
    printf '\n%s\n' "$body"; read -r -p "Установить? [y/N] " a; [[ "${a:-n}" == "y" ]] || exit 0
  fi
  cat > "$PROFILE" <<EOF
schema: 1
server:
  domain: $d1
  panel_domain: $d2
  acme_email: $em
services:
  selected: ${services:-}
models:
  provider: timeweb
  chat: ${model:-}
EOF
}

# --- ЭТАП C: установка (alt-screen, фон) --------------------------------------
fake_install() {
  local -a s=("База ОС" "Web Panel Proxy" "OpenClaw" "Модели" "Память" "Бэкап" "Проверка")
  local i=0 x
  : > "$LOG"
  for x in "${s[@]}"; do i=$((i+1))
    echo "$((i*100/${#s[@]}))|$x|$i|${#s[@]}" > "$PROGRESS"
    echo "[$(date +%H:%M:%S)] $x — начало" >> "$LOG"; sleep 2
    echo "[$(date +%H:%M:%S)] $x — готово" >> "$LOG"
  done
  echo "100|Готово|${#s[@]}|${#s[@]}" > "$PROGRESS"
}

stage_install() {
  : > "$PROGRESS"; : > "$LOG"
  tmux new-session -d -s appstack-ui "bash -c '$(declare -f fake_install); fake_install'" 2>/dev/null || fake_install &
  tput smcup 2>/dev/null || true
  trap 'tput rmcup 2>/dev/null || true' EXIT
  local pct name cur total
  while :; do
    IFS='|' read -r pct name cur total < "$PROGRESS" 2>/dev/null || true
    [[ -n "${pct:-}" ]] || pct=0
    if have_gum; then
      tput cup 0 0 2>/dev/null || clear
      gum style --border rounded --padding "0 2" --foreground 212 --margin "0 1" \
        "Установка: ${name:-подготовка}" "Шаг ${cur:-0} из ${total:-0}"
      gum style --foreground 212 "$(printf '█%.0s' $(seq 1 $((pct/4))) 2>/dev/null)$(printf '░%.0s' $(seq 1 $((25 - pct/4))) 2>/dev/null)  ${pct}%"
      gum style --border normal --padding "0 2" --foreground 245 "$(tail -n 5 "$LOG" 2>/dev/null)"
    else
      printf '\r%s %s%%   %s        ' "$name" "$pct" "$(printf '#%.0s' $(seq 1 $((pct/5))) 2>/dev/null)"
    fi
    [[ "$pct" -ge 100 ]] && break
    sleep 1
  done
  tmux kill-session -t appstack-ui 2>/dev/null || true
  tput rmcup 2>/dev/null || true; trap - EXIT
  if have_gum; then
    gum style --border rounded --padding "1 3" --foreground 82 "Готово" "" "Профиль: $PROFILE"
  else
    printf '\nГотово. Профиль: %s\n' "$PROFILE"
  fi
}

main() {
  if have_gum; then
    clear
    gum style --border rounded --padding "1 3" --margin "1" --foreground 212 --border-foreground 212 \
      "Application Stack — прототип" "" \
      "Этап A: подготовка · B: настройка · C: установка" "" \
      "Файл: $0" "" "Реальная установка не выполняется."
  else
    ui_note
  fi
  stage_prep
  stage_wizard
  stage_install
}
main "$@"
