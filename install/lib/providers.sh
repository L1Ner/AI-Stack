#!/usr/bin/env bash
# Реестр провайдеров моделей и кэш каталога.
# Подключается из application-stack.sh:  . "$(dirname "$0")/lib/providers.sh"
# Зависимости: jq, curl. YAML не используется намеренно — только JSON.

PROVIDERS_CACHE_DIR="${PROVIDERS_CACHE_DIR:-/var/cache/appstack/models}"
PROVIDERS_GIT_URL="${PROVIDERS_GIT_URL:-https://github.com/L1Ner/AppStack.git}"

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

# providers_field <id> <jq-выражение>
providers_field() {
  local id="$1" expr="$2"
  providers_exists "$id" || return 1
  jq -r "$expr // empty" "$(providers_file "$id")" 2>/dev/null
}

providers_name()     { providers_field "$1" '.name'; }
providers_base_url() { providers_field "$1" '.baseUrl'; }
providers_key_name() { providers_field "$1" '.key.secretName'; }
providers_key_delivery() { providers_field "$1" '.key.delivery'; }
providers_role()     { providers_field "$1" ".roles.$2"; }

providers_recommended() {
  providers_exists "$1" || return 1
  jq -r '.recommended[]?' "$(providers_file "$1")" 2>/dev/null
}

providers_max_models() {
  local n
  n=$(providers_field "$1" '.limits.maxModelsInConfig')
  printf '%s' "${n:-20}"
}

providers_cache_file() { printf '%s/%s.json' "$PROVIDERS_CACHE_DIR" "$1"; }

providers_cache_age_hours() {
  local f; f=$(providers_cache_file "$1")
  [[ -f "$f" ]] || { printf '%s' "-1"; return 0; }
  local mtime now
  mtime=$(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f" 2>/dev/null || echo 0)
  now=$(date +%s)
  printf '%s' "$(( (now - mtime) / 3600 ))"
}

# providers_fetch_catalog <id> — скачать каталог и положить в кэш.
# Возвращает 0 при успехе. Ключ не используется: каталог Timeweb открыт.
providers_fetch_catalog() {
  local id="$1" base path url out code tmp
  base=$(providers_base_url "$id")
  path=$(providers_field "$id" '.catalog.path')
  [[ -n "$base" ]] || return 1
  [[ -n "$path" ]] || path="/models"
  url="${base%/}${path}"
  mkdir -p "$PROVIDERS_CACHE_DIR"
  tmp=$(mktemp)
  code=$(curl -sS -o "$tmp" -w '%{http_code}' --max-time 20 "$url" 2>/dev/null || echo 000)
  if [[ "$code" != "200" ]]; then rm -f "$tmp"; return 1; fi
  # нормализуем: массив id
  if ! jq -e '.data | type == "array"' "$tmp" >/dev/null 2>&1 \
     && ! jq -e 'type == "array"' "$tmp" >/dev/null 2>&1; then
    rm -f "$tmp"; return 1
  fi
  out=$(providers_cache_file "$id")
  jq -c '{fetchedAt: (now|todate), models: ((.data // .) | map(.id // .name) | map(select(type=="string")) | unique)}' \
    "$tmp" > "$out" 2>/dev/null || { rm -f "$tmp"; return 1; }
  rm -f "$tmp"
  return 0
}

# providers_catalog <id> [--refresh]
# Печатает по одному id на строку: свежий кэш → сеть → просроченный кэш → recommended.
providers_catalog() {
  local id="$1" refresh="${2:-}" ttl age cache
  ttl=$(providers_field "$id" '.catalog.ttlHours'); ttl="${ttl:-24}"
  cache=$(providers_cache_file "$id")
  age=$(providers_cache_age_hours "$id")
  if [[ "$refresh" != "--refresh" && "$age" -ge 0 && "$age" -lt "$ttl" && -s "$cache" ]]; then
    jq -r '.models[]?' "$cache"; return 0
  fi
  if providers_fetch_catalog "$id"; then
    jq -r '.models[]?' "$cache"; return 0
  fi
  if [[ -s "$cache" ]]; then
    jq -r '.models[]?' "$cache"; return 0
  fi
  # Снимок каталога из реестра: нужен, когда провайдер требует ключ для
  # /models, а мы не хотим спрашивать ключ до выбора модели.
  local snap
  snap=$(providers_field "$id" '.catalog.snapshot')
  if [[ -n "$snap" && -f "$(providers_root)/$snap" ]]; then
    jq -r '.models[].id // empty' "$(providers_root)/$snap" 2>/dev/null && return 0
  fi
  providers_recommended "$id"
}

# providers_update_from_git [url] — обновить реестр из репозитория.
providers_update_from_git() {
  local url="${1:-$PROVIDERS_GIT_URL}" tmp dst
  command -v git >/dev/null 2>&1 || { echo "git не установлен" >&2; return 1; }
  tmp=$(mktemp -d)
  if ! git clone --depth 1 --filter=blob:none --sparse "$url" "$tmp/repo" >/dev/null 2>&1; then
    rm -rf "$tmp"; echo "не удалось склонировать $url" >&2; return 1
  fi
  git -C "$tmp/repo" sparse-checkout set providers.d >/dev/null 2>&1
  dst=$(providers_root)
  if [[ -d "$tmp/repo/providers.d" ]]; then
    mkdir -p "$dst"
    cp -f "$tmp/repo/providers.d"/*.json "$dst"/ 2>/dev/null || true
    cp -f "$tmp/repo/providers.d/README.md" "$dst"/ 2>/dev/null || true
  fi
  rm -rf "$tmp"
  return 0
}
