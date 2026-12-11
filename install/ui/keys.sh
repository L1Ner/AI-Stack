#!/usr/bin/env bash
# Запись секретов интерфейса в /etc/appstack/secrets.yaml (идемпотентно, 0600).
SECRETS_FILE="${SECRETS_FILE:-/etc/appstack/secrets.yaml}"

keys_set() {
  local name="$1" value="$2" f="$SECRETS_FILE" tmp
  [[ -n "$name" ]] || return 1
  mkdir -p "$(dirname "$f")" 2>/dev/null || true
  touch "$f" 2>/dev/null || true
  tmp=$(mktemp "${f}.XXXXXX") || return 1
  if grep -q "^${name}:" "$f" 2>/dev/null; then
    awk -v n="$name" -v v="$value" '
      $0 ~ "^"n":" { print n": "v; next } { print }
    ' "$f" > "$tmp"
  else
    cat "$f" > "$tmp" 2>/dev/null || true
    printf '%s: %s\n' "$name" "$value" >> "$tmp"
  fi
  chmod 600 "$tmp" 2>/dev/null || true
  mv -f "$tmp" "$f" || { rm -f "$tmp"; return 1; }
  return 0
}

keys_get() {
  local name="$1" f="$SECRETS_FILE"
  [[ -r "$f" ]] || return 1
  sed -n "s/^${name}:[[:space:]]*//p" "$f" | head -1
}

keys_mask() {
  local v; v=$(keys_get "$1") || return 1
  [[ -z "$v" ]] && { echo "не задан"; return 0; }
  echo "••••${v: -4}"
}
