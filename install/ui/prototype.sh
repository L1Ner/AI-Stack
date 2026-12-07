#!/usr/bin/env bash
# Прототип интерфейса установщика на gum.
# Только UI: реальная установка не выполняется, вместо неё — имитация
# с прогрессом в фоне (tmux) и живым логом.
set -Eeuo pipefail

PROFILE="${PROFILE:-/tmp/appstack-prototype.yaml}"
STATE="/tmp/appstack-ui-state"
LOG="$STATE/install.log"
PROGRESS="$STATE/progress"

# ---------- зависимости ----------
# gum требует настоящий TTY: без него bubbletea падает с "could not open TTY".
# Поэтому проверяем и наличие бинарника, и интерактивный терминал.
have_gum() {
  command -v gum >/dev/null 2>&1 || return 1
  [[ -t 0 && -t 1 ]] || return 1
  return 0
}

ensure_gum() {
  have_gum && return 0
  gum_style() { :; }
  return 1
}

# ---------- простое текстовое меню (fallback) ----------
plain_choose() {
  local title="$1"; shift
  local -a items=("$@")
  local i ans
  printf '\n%s\n' "$title" >&2
  for i in "${!items[@]}"; do printf '  %d) %s\n' "$((i+1))" "${items[$i]}" >&2; done
  read -r -p 'Выбор: ' ans || true
  [[ "$ans" =~ ^[0-9]+$ ]] && printf '%s' "${items[$((ans-1))]}"
}

# ---------- экраны ----------
screen_welcome() {
  if have_gum; then
    gum style --border rounded --padding "1 3" --margin "1" \
      --foreground 212 --border-foreground 212 \
      "Application Stack" "" "Установка и настройка личного сервера" "" \
      "Мастер проведёт по шагам и сохранит профиль."
  else
    printf '\n=== Application Stack ===\n\n'
  fi
}

screen_services() {
  local -a opts=("Web Panel Proxy (VPN-панель)" "GhostDesk (рабочий стол)" "OpenClaw (AI-агент)" "Резервное копирование" "Мониторинг")
  if have_gum; then
    gum choose --no-limit --height 10 --cursor "> " \
      --selected-prefix "[x] " --unselected-prefix "[ ] " \
      --header "Что устанавливаем? (пробел — выбрать)" "${opts[@]}"
  else
    plain_choose "Что устанавливаем?" "${opts[@]}"
  fi
}

screen_domains() {
  local d p e
  if have_gum; then
    d=$(gum input --header "Домен OpenClaw" --placeholder "de.example.com" --value "de.example.com")
    p=$(gum input --header "Домен панели" --placeholder "test.example.com" --value "test.example.com")
    e=$(gum input --header "ACME email" --placeholder "admin@example.com")
  else
    read -r -p "Домен OpenClaw: " d; read -r -p "Домен панели: " p; read -r -p "ACME email: " e
  fi
  printf '%s|%s|%s' "$d" "$p" "$e"
}

screen_models() {
  local -a models=("deepseek/deepseek-flash" "dashscope/qwen3.5-flash" "anthropic/claude-haiku-5-5" "xiaomi/mimo-v2.6-flash" "bge-m3")
  if have_gum; then
    gum choose --height 10 --header "Основная модель (chat)" "${models[@]}"
  else
    plain_choose "Основная модель" "${models[@]}"
  fi
}

screen_summary() {
  local services="$1" domains="$2" model="$3"
  local body
  body=$(cat <<EOF
Устанавливаем:  ${services:-—}
OpenClaw:       $(cut -d'|' -f1 <<<"$domains")
Панель:         $(cut -d'|' -f2 <<<"$domains")
ACME email:     $(cut -d'|' -f3 <<<"$domains")
Модель:         ${model:-—}

Профиль:        $PROFILE
EOF
)
  if have_gum; then
    gum style --border rounded --padding "1 2" --margin "1" "$body"
    gum confirm "Начать установку?" || return 1
  else
    printf '\n%s\n' "$body"; read -r -p "Начать установку? [y/N] " a; [[ "${a:-n}" == "y" ]]
  fi
}

# ---------- фоновая «установка» ----------
fake_install() {
  local -a steps=("База ОС" "Web Panel Proxy" "OpenClaw" "Модели" "Память" "Бэкап" "Проверка")
  local i=0 s
  : > "$LOG"
  for s in "${steps[@]}"; do
    i=$((i+1))
    echo "$((i*100/${#steps[@]}))|$s|$i|${#steps[@]}" > "$PROGRESS"
    echo "[$(date +%H:%M:%S)] $s — начало" >> "$LOG"
    sleep 2
    echo "[$(date +%H:%M:%S)] $s — готово" >> "$LOG"
  done
  echo "100|Готово|${#steps[@]}|${#steps[@]}" > "$PROGRESS"
}

screen_install() {
  mkdir -p "$STATE"; : > "$PROGRESS"; : > "$LOG"
  if command -v tmux >/dev/null 2>&1; then
    tmux new-session -d -s appstack-ui "bash -c '$(declare -f fake_install); fake_install'" 2>/dev/null || fake_install &
  else
    fake_install &
  fi

  local pct name cur total logtail
  while :; do
    IFS='|' read -r pct name cur total < "$PROGRESS" 2>/dev/null || true
    [[ -n "${pct:-}" ]] || pct=0
    logtail=$(tail -n 6 "$LOG" 2>/dev/null || true)
    if have_gum; then
      clear
      gum style --border rounded --padding "0 2" --foreground 212 \
        "Установка: ${name:-подготовка}" "Шаг ${cur:-0} из ${total:-0}"
      gum style --foreground 212 "$(printf '%.0s█' $(seq 1 $((pct/4))))$(printf '%.0s░' $(seq 1 $((25 - pct/4))))  ${pct}%"
      gum style --border normal --padding "0 2" "$logtail"
    else
      printf '\r%s %s%%  %s        ' "$name" "$pct" "$(printf '%.0s#' $(seq 1 $((pct/5))))"
    fi
    [[ "$pct" -ge 100 ]] && break
    sleep 1
  done
  tmux kill-session -t appstack-ui 2>/dev/null || true
  if have_gum; then
    gum style --border rounded --padding "1 3" --foreground 82 \
      "Готово" "" "Профиль сохранён: $PROFILE"
  else
    printf '\nГотово. Профиль: %s\n' "$PROFILE"
  fi
}

write_profile() {
  local services="$1" domains="$2" model="$3"
  cat > "$PROFILE" <<EOF
schema: 1
server:
  domain: $(cut -d'|' -f1 <<<"$domains")
  panel_domain: $(cut -d'|' -f2 <<<"$domains")
  acme_email: $(cut -d'|' -f3 <<<"$domains")
services:
  selected: ${services:-}
models:
  provider: timeweb
  chat: ${model:-}
EOF
}

main() {
  screen_welcome
  local services domains model
  services=$(screen_services | paste -sd', ' -)
  domains=$(screen_domains)
  model=$(screen_models)
  screen_summary "$services" "$domains" "$model" || { echo "Отменено."; exit 0; }
  write_profile "$services" "$domains" "$model"
  screen_install
}

main "$@"
