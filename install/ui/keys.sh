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
  local name="$1" f="$SECRETS_FILE" v
  # 1) сначала secrets.yaml
  if [[ -r "$f" ]]; then
    v=$(sed -n "s/^${name}:[[:space:]]*//p" "$f" | head -1)
    [[ -n "$v" ]] && { printf '%s' "$v"; return 0; }
  fi
  # 2) затем secret store OpenClaw — только для kind=env (secret write-only)
  local ocb=""
  for ocb in /opt/openclaw/bin/openclaw "$(command -v openclaw 2>/dev/null)"; do
    [[ -x "$ocb" ]] && break; ocb=""
  done
  if [[ -n "$ocb" ]]; then
    v=$(runuser -u openclaw -- env HOME=/home/openclaw PATH="/opt/openclaw/bin:/opt/openclaw/tools/node/bin:/usr/local/bin:/usr/bin:/bin"         "$ocb" secrets store get "$name" 2>/dev/null | head -1)
    [[ -n "$v" ]] && { printf '%s' "$v"; return 0; }
  fi
  return 1
}

keys_set_both() {
  # дублирует секрет: secrets.yaml (для совместимости) + store (для OpenClaw)
  local name="$1" value="$2"
  keys_set "$name" "$value" || return 1
  local ocb=""
  for ocb in /opt/openclaw/bin/openclaw "$(command -v openclaw 2>/dev/null)"; do
    [[ -x "$ocb" ]] && break; ocb=""
  done
  if [[ -n "$ocb" ]]; then
    printf '%s' "$value" | runuser -u openclaw -- env HOME=/home/openclaw \
      PATH="/opt/openclaw/bin:/opt/openclaw/tools/node/bin:/usr/local/bin:/usr/bin:/bin" \
      "$ocb" secrets store set "$name" --kind secret >/dev/null 2>&1 || true
  fi
  return 0
}

keys_mask() {
  local v; v=$(keys_get "$1") || return 1
  [[ -z "$v" ]] && { echo "не задан"; return 0; }
  echo "••••${v: -4}"
}
