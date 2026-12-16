#!/usr/bin/env bash
# Реестр сервисов: чтение services.d/*.yaml без зависимостей.
# BASH_SOURCE, а не $0: при source $0 — это «bash», и путь определяется неверно
_d=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
for _c in "$_d/services.d" "$_d/../../services.d" /etc/appstack/services.d /root/services.d; do
  [[ -d "$_c" ]] && REG_DIR="$_c" && break
done
REG_DIR="${REG_DIR:-$_d/services.d}"
REG_IDS=(); REG_NAME=(); REG_KIND=(); REG_PARENT=(); REG_GROUP=()
REG_ORDER=(); REG_MIN=(); REG_DEPS=(); REG_CHECK=()

reg_get() { local f="$1" k="$2"; sed -n "s/^$k:[[:space:]]*//p" "$f" | head -1 | tr -d '"'; }

registry_load() {
  REG_IDS=(); REG_NAME=(); REG_KIND=(); REG_PARENT=(); REG_GROUP=()
  REG_ORDER=(); REG_MIN=(); REG_DEPS=(); REG_CHECK=()
  local f id
  while IFS= read -r f; do
    id=$(reg_get "$f" id); [[ -n "$id" ]] || continue
    REG_IDS+=("$id")
    REG_NAME+=("$(reg_get "$f" name)")
    REG_KIND+=("$(reg_get "$f" kind)")
    REG_PARENT+=("$(reg_get "$f" parent)")
    REG_GROUP+=("$(reg_get "$f" group)")
    REG_ORDER+=("$(reg_get "$f" order)")
    REG_MIN+=("$(reg_get "$f" minutes)")
    REG_DEPS+=("$(reg_get "$f" deps)")
    REG_CHECK+=("$(reg_get "$f" check)")
  done < <(ls "$REG_DIR"/*.yaml 2>/dev/null | sort)
}

# сумма минут выбранных id (аргументы)
reg_minutes() {
  local total=0 id i
  for id in "$@"; do
    for i in "${!REG_IDS[@]}"; do
      if [[ "${REG_IDS[$i]}" == "$id" ]]; then total=$(( total + ${REG_MIN[$i]:-0} )); fi
    done
  done
  echo "$total"
}

# имена выбранных id через запятую
reg_names() {
  local out="" id i
  for id in "$@"; do
    for i in "${!REG_IDS[@]}"; do
      if [[ "${REG_IDS[$i]}" == "$id" ]]; then out+="${REG_NAME[$i]}, "; fi
    done
  done
  echo "${out%, }"
}

# config-потомки для родителя
reg_children() {
  local parent="$1" i out=""
  for i in "${!REG_IDS[@]}"; do
    if [[ "${REG_PARENT[$i]}" == "$parent" ]]; then out+="${REG_IDS[$i]} "; fi
  done
  echo "$out"
}

# Генерирует дерево интерфейса: TYPE|LABEL|LEVEL|id
build_tree() {
  local i j lvl
  # сервисы по порядку
  for i in $(for k in "${!REG_IDS[@]}"; do [[ "${REG_KIND[$k]}" == "service" ]] && echo "${REG_ORDER[$k]} $k"; done | sort -n | awk '{print $2}'); do
    echo "I|${REG_NAME[$i]}|0|${REG_IDS[$i]}"
    for j in "${!REG_IDS[@]}"; do
      if [[ "${REG_KIND[$j]}" == "config" && "${REG_PARENT[$j]}" == "${REG_IDS[$i]}" ]]; then
        echo "I|${REG_NAME[$j]}|1|${REG_IDS[$j]}"
      fi
    done
  done
  # действия — в конце
  for i in $(for k in "${!REG_IDS[@]}"; do [[ "${REG_KIND[$k]}" == "action" ]] && echo "${REG_ORDER[$k]} $k"; done | sort -n | awk '{print $2}'); do
    echo "I|${REG_NAME[$i]}|0|${REG_IDS[$i]}"
  done
}
