#!/usr/bin/env bash
# Fallback-интерфейс на gum: стабильный, для SSH и отладки.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
for lib in registry.sh providers.sh profile_save.sh keys.sh; do
  [[ -r "$HERE/$lib" ]] && . "$HERE/$lib"
done
registry_load 2>/dev/null || true

have_gum() { command -v gum >/dev/null 2>&1; }
need_gum() {
  have_gum && return 0
  echo "Нужен gum. Установить? (apt-get install -y gum)"
  if command -v apt-get >/dev/null 2>&1; then
    apt-get install -y -qq gum >/dev/null 2>&1 || true
  fi
  have_gum || { echo "✗ gum не установлен — выйдите и поставьте вручную"; exit 1; }
}

main() {
  need_gum
  gum style --border double --padding "1 2" --margin "1" \
    "AppStack" "Личный AI-сервер: установка и настройка"

  # 1. сервисы
  local items=() i
  for i in "${!REG_IDS[@]}"; do
    [[ "${REG_KIND[$i]}" == "service" || "${REG_KIND[$i]}" == "config" ]] || continue
    items+=("${REG_IDS[$i]}|${REG_NAME[$i]}|${REG_KIND[$i]}")
  done
  local chosen
  chosen=$(printf '%s\n' "${items[@]}" | gum choose --no-limit --height 15 \
             --header "Сервисы (пробел — отметить, Enter — дальше)" \
             --cursor "> " --selected-prefix "[x] " --unselected-prefix "[ ] ") || exit 0
  local selected=""
  while IFS='|' read -r id name kind; do
    [[ -n "$id" ]] && selected+="$id "
  done <<< "$chosen"

  # 2. провайдер
  prov_load 2>/dev/null || true
  local prov=""
  if (( ${#PROV_NAMES[@]} )); then
    prov=$(printf '%s\n' "${PROV_NAMES[@]}" | gum choose --filter \
             --header "Провайдер AI (печатайте для поиска)" --height 10) || prov=""
  fi

  # 3. ключ
  if [[ -n "$prov" && "$prov" != "Настроить позже" && "$prov" != "Свой" ]]; then
    local key
    key=$(gum input --password --placeholder "API-ключ для $prov" --width 50) || key=""
    if [[ -n "$key" ]]; then
      keys_set TIMEWEB_AI_KEY "$key" && gum style --foreground 2 "✓ ключ сохранён"
    fi
  fi

  # 4. подтверждение
  local mins; mins=$(reg_minutes $selected)
  local names; names=$(reg_names $selected)
  gum confirm "Установить: ${names:-ничего} (~${mins} мин)?" || exit 0

  # 5. профиль и запуск
  SELECTED="$selected" PROVIDER_NAME="$prov" profile_save >/dev/null 2>&1 || true
  mkdir -p /tmp/appstack-engine
  printf '%s\n' $selected > /tmp/appstack-engine/selected
  rm -f /tmp/appstack-engine/status
  echo "Запуск установки, прогресс: tail -f /tmp/appstack-engine/engine.log"
  setsid bash "$HERE/engine.sh" >/tmp/appstack-engine/engine.log 2>&1 < /dev/null &
  local pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    local st; st=$(tail -n1 /tmp/appstack-engine/status 2>/dev/null || true)
    printf '\r\033[K%s' "${st:-…}"
    sleep 1
  done
  echo
  gum style --border rounded --padding "0 2" "Готово" "$(tail -n1 /tmp/appstack-engine/status 2>/dev/null)"
  echo "Полный лог: /tmp/appstack-engine/engine.log"
}

main "$@"
