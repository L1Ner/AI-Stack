#!/usr/bin/env bash
# Реестр провайдеров моделей.
# Решение: каталог у Timeweb закрыт ключом (401 без авторизации), поэтому
# кэш и снимок не нужны — работаем по списку recommended из реестра.
# Живой каталог запрашивается только после ввода ключа.
# Зависимости: jq, curl.

providers_root() {
  if [[ -n "${APPSTACK_ROOT:-}" && -d "${APPSTACK_ROOT}/providers.d" ]]; then
    printf '%s' "${APPSTACK_ROOT}/providers.d"
  elif [[ -d "$(dirname "${BASH_SOURCE[0]}")/../../providers.d" ]]; then
    printf '%s' "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../providers.d" && pwd)"
  else
    printf '%s' "/opt/appstack/providers.d"
  fi
}

providers_file() { printf '%s/%s.json' "$(providers_root)" "$1"; }
providers_exists() { [[ -f "$(providers_file "$1")" ]]; }

providers_list() {
  local f
  for f in "$(providers_root)"/*.json; do
    [[ -f "$f" ]] || continue
    jq -r '.id // empty' "$f" 2>/dev/null
  done
}

providers_field() {
  providers_exists "$1" || return 1
  jq -r "${2:-empty} // empty" "$(providers_file "$1")" 2>/dev/null
}

providers_name()      { providers_field "$1" '.name'; }
providers_base_url()  { providers_field "$1" '.baseUrl'; }
providers_api()       { providers_field "$1" '.api'; }
providers_key_name()  { providers_field "$1" '.key.secretName'; }
providers_role()      { providers_field "$1" ".roles.$2"; }
providers_requires_key() { providers_field "$1" '.catalog.requiresKey'; }

providers_recommended() {
  providers_exists "$1" || return 1
  jq -r '.recommended[]? | if type=="object" then .id else . end' "$(providers_file "$1")" 2>/dev/null
}

# providers_recommended_by_kind <id> <kind>
# kind: chat | vision | embedding | rerank | audio | image
# Модель может относиться к нескольким типам (vision-модель обычно умеет и chat).
providers_recommended_by_kind() {
  providers_exists "$1" || return 1
  jq -r --arg k "$2" '
    .recommended[]?
    | if type=="object" then (select((.kind // []) | index($k)) | .id) else empty end
  ' "$(providers_file "$1")" 2>/dev/null
}

providers_roles_json() {
  providers_exists "$1" || return 1
  jq -c '.roles // {}' "$(providers_file "$1")" 2>/dev/null
}

providers_max_models() {
  local n; n=$(providers_field "$1" '.limits.maxModelsInConfig')
  printf '%s' "${n:-20}"
}

# Живой каталог с ключом. Печатает id по одному на строку.
providers_catalog_live() {
  local id="$1" key="${2:-}" base path url tmp code
  base=$(providers_base_url "$id"); path=$(providers_field "$id" '.catalog.path')
  [[ -n "$base" ]] || return 1
  [[ -n "$path" ]] || path="/models"
  url="${base%/}${path}"
  tmp=$(mktemp)
  if [[ -n "$key" ]]; then
    code=$(curl -sS -o "$tmp" -w '%{http_code}' --max-time 20 \
      -H "Authorization: Bearer ${key}" "$url" 2>/dev/null || echo 000)
  else
    code=$(curl -sS -o "$tmp" -w '%{http_code}' --max-time 20 "$url" 2>/dev/null || echo 000)
  fi
  if [[ "$code" != "200" ]]; then rm -f "$tmp"; return 1; fi
  jq -r '(.data // .) | map(.id // .name) | map(select(type=="string")) | unique[]' "$tmp" 2>/dev/null
  local rc=$?; rm -f "$tmp"; return $rc
}

# Проверка «по существу», с учётом роли модели.
# GET /v1/models содержит только чат-модели: эмбеддинги и реранкеры в нём
# отсутствуют, поэтому их проверяем реальным запросом.
# providers_probe_model <id> <model> <key> <role>
providers_probe_model() {
  local id="$1" model="$2" key="${3:-}" role="${4:-chat}" base url code tmp
  base=$(providers_base_url "$id")
  [[ -n "$base" ]] || return 1
  base="${base%/}"

  # Timeweb принимает эмбеддинги/реранк только с префиксом провайдера
  # (timeweb/bge-m3), хотя в /models они без префикса. Пробуем оба варианта.
  local try_model="$model"
  _probe_once() {
    case "$role" in
    embedding)
      tmp=$(mktemp)
      code=$(curl -sS -o "$tmp" -w '%{http_code}' --max-time 30 \
        -H "Authorization: Bearer ${key}" -H 'Content-Type: application/json' \
        -d "$(jq -n --arg m "$try_model" '{model:$m, input:"ping"}')" \
        "${base}/embeddings" 2>/dev/null || echo 000)
      local n=0
      [[ "$code" == "200" ]] && n=$(jq -r '(.data[0].embedding // []) | length' "$tmp" 2>/dev/null || echo 0)
      rm -f "$tmp"
      (( n > 0 ))
      ;;
    rerank)
      tmp=$(mktemp)
      code=$(curl -sS -o "$tmp" -w '%{http_code}' --max-time 30 \
        -H "Authorization: Bearer ${key}" -H 'Content-Type: application/json' \
        -d "$(jq -n --arg m "$try_model" '{model:$m, query:"ping", documents:["a","b"]}')" \
        "${base}/rerank" 2>/dev/null || echo 000)
      rm -f "$tmp"
      [[ "$code" == "200" ]]
      ;;
    *)
      local have
      have=$(providers_catalog_live "$id" "$key" 2>/dev/null) || return 1
      printf '%s\n' "$have" | grep -qxF "$model"
      ;;
    esac
  }
  _probe_once && return 0
  case "$role" in
    embedding|rerank)
      try_model="${id}/${model}"
      [[ "$model" == "${id}/"* ]] || _probe_once
      ;;
  esac
}

# Совместимость: проверка без роли — как chat.
providers_verify_model() { providers_probe_model "$1" "$2" "${3:-}" chat; }

# Проверка выбранных ролей: каждая модель должна быть в каталоге.
providers_verify_roles() {
  local id="$1" key="${2:-}" role model bad=0
  local -a roles=(chat utility vision embedding rerank)
  for role in "${roles[@]}"; do
    model=$(providers_role "$id" "$role")
    [[ -n "$model" ]] || continue
    if ! providers_verify_model "$id" "$model" "$key"; then
      printf 'нет в каталоге: %s → %s\n' "$role" "$model" >&2
      bad=$((bad+1))
    fi
  done
  (( bad == 0 ))
}

# providers_choose_role <id> <role> [key]
# Печатает выбранную модель. С фильтром по типу роли.
# Если передан ключ — добавляет пункт «показать весь живой каталог».
providers_choose_role() {
  local id="$1" role="$2" key="${3:-}" kind model i n
  case "$role" in
    chat|utility) kind="chat" ;;
    vision)       kind="vision" ;;
    embedding)    kind="embedding" ;;
    rerank)       kind="rerank" ;;
    *)            kind="chat" ;;
  esac
  local -a items=()
  while IFS= read -r m; do [[ -n "$m" ]] && items+=("$m"); done < <(providers_recommended_by_kind "$id" "$kind")
  (( ${#items[@]} > 0 )) || while IFS= read -r m; do [[ -n "$m" ]] && items+=("$m"); done < <(providers_recommended "$id")

  printf '\nРоль %s — рекомендованные (%s):\n' "$role" "$kind" >&2
  n=${#items[@]}
  for ((i=0; i<n; i++)); do printf '  %2d) %s\n' "$((i+1))" "${items[$i]}" >&2; done
  if [[ -n "$key" ]]; then
    printf '  %2d) показать весь живой каталог\n' "$((n+1))" >&2
  fi
  local default; default=$(providers_role "$id" "$role")
  [[ -n "$default" ]] && printf 'Enter — оставить %s\n' "$default" >&2

  local ans
  read -r -p "Выбор: " ans || true
  if [[ -z "$ans" ]]; then printf '%s' "$default"; return 0; fi
  if [[ -n "$key" && "$ans" == "$((n+1))" ]]; then
    printf '\nЖивой каталог:\n' >&2
    local -a live=()
    while IFS= read -r m; do [[ -n "$m" ]] && live+=("$m"); done < <(providers_catalog_live "$id" "$key")
    n=${#live[@]}
    for ((i=0; i<n; i++)); do printf '  %3d) %s\n' "$((i+1))" "${live[$i]}" >&2; done
    read -r -p "Номер модели: " ans || true
    [[ "$ans" =~ ^[0-9]+$ ]] && (( ans >= 1 && ans <= n )) && printf '%s' "${live[$((ans-1))]}"
    return 0
  fi
  if [[ "$ans" =~ ^[0-9]+$ ]] && (( ans >= 1 && ans <= n )); then
    printf '%s' "${items[$((ans-1))]}"; return 0
  fi
  printf '%s' "$ans"
}

# Фрагмент compat для объявления модели: учёт токенов в стриме.
providers_compat_json() {
  printf '%s' '{"supportsUsageInStreaming":true}'
}

# build_models_from_registry <id> <key>
# Интерактивно выбирает роли из реестра (с фильтром по типу), проверяет их
# живым каталогом и печатает JSON-массив объявлений моделей с compat.
# Возвращает 1, если проверка не прошла.
build_models_from_registry() {
  local id="$1" key="$2" role model
  local -a roles=(chat utility vision embedding rerank)
  local -a chosen=()
  for role in "${roles[@]}"; do
    model=$(providers_choose_role "$id" "$role" "$key")
    [[ -n "$model" ]] && chosen+=("$model")
  done
  (( ${#chosen[@]} > 0 )) || { echo "[]"; return 1; }

  # уникализировать, сохранив порядок
  local -a uniq=()
  local m u dup
  for m in "${chosen[@]}"; do
    dup=0
    for u in "${uniq[@]:-}"; do [[ "$u" == "$m" ]] && dup=1; done
    (( dup )) || uniq+=("$m")
  done

  printf 'Проверяю модели живым каталогом…\n' >&2
  # роль модели нужна для выбора способа проверки
  _role_of_model() {
    local pid="$1" mm="$2" r
    for r in chat utility vision embedding rerank; do
      [[ "$(providers_role "$pid" "$r")" == "$mm" ]] && { printf '%s' "$r"; return 0; }
    done
    printf 'chat'
  }
  local bad=0
  for m in "${uniq[@]}"; do
    if providers_probe_model "$id" "$m" "$key" "$(_role_of_model "$id" "$m")"; then
      printf '  ✓ %s\n' "$m" >&2
    else
      printf '  ✗ %s — нет в каталоге провайдера\n' "$m" >&2
      bad=$((bad+1))
    fi
  done
  (( bad == 0 )) || return 1

  # выбранные + рекомендованные, не больше maxModelsInConfig
  local max; max=$(providers_max_models "$id")
  local -a all=()
  for m in "${uniq[@]}"; do all+=("$m"); done
  while IFS= read -r m; do
    [[ -n "$m" ]] || continue
    (( ${#all[@]} >= max )) && break
    dup=0; for u in "${all[@]:-}"; do [[ "$u" == "$m" ]] && dup=1; done
    (( dup )) || all+=("$m")
  done < <(providers_recommended "$id")

  local compat; compat=$(providers_compat_json)
  local json="[]"
  for m in "${all[@]}"; do
    json=$(jq --arg id "$m" --argjson c "$compat" \
      '. + [{id:$id, name:$id, compat:$c}]' <<<"$json")
  done
  printf '%s' "$json"
}
