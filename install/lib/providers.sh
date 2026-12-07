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

# Проверка, что модель существует у провайдера.
# 0 — есть, 1 — нет/каталог недоступен.
providers_verify_model() {
  local id="$1" model="$2" key="${3:-}" have
  have=$(providers_catalog_live "$id" "$key" 2>/dev/null) || return 1
  printf '%s\n' "$have" | grep -qxF "$model"
}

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
