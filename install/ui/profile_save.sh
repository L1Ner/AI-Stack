#!/usr/bin/env bash
# Сохранение настроек интерфейса в /etc/appstack/profile.yaml (атомарно).
PROFILE_FILE="${PROFILE_FILE:-/etc/appstack/profile.yaml}"

profile_save() {
  local f="$PROFILE_FILE" tmp
  mkdir -p "$(dirname "$f")" 2>/dev/null || true
  tmp=$(mktemp "${f}.XXXXXX") || return 1
  {
    echo "schema: 1"
    echo "updated: $(date -Is)"
    echo "server:"
    echo "  domain: ${DOMAIN:-}"
    echo "  acme_email: ${ACME_EMAIL:-}"
    echo "  admin_ip: ${ADMIN_IP:-}"
    echo "services:"
    local id
    for id in ${SELECTED:-}; do echo "  - $id"; done
    echo "ai:"
    echo "  provider: ${PROVIDER_NAME:-}"
    echo "  provider_id: ${PROVIDER_ID:-}"
    echo "  models: ${MODELS_PRESET:-}"
    echo "  desktop: ${DESKTOP:-browser}"
    echo "  memory: ${MEMORY_MODE:-remote}"
    echo "  channels: ${CHANNELS:-telegram}"
  } > "$tmp" || { rm -f "$tmp"; return 1; }
  chmod 600 "$tmp" 2>/dev/null || true
  mv -f "$tmp" "$f" || { rm -f "$tmp"; return 1; }
  echo "$f"
}

# Прочитать значение: profile_get <ключ в точечной нотации>
profile_get() {
  local key="$1" f="${PROFILE_FILE:-/etc/appstack/profile.yaml}"
  [[ -r "$f" ]] || return 1
  python3 - "$f" "$key" <<'PY' 2>/dev/null
import sys, re
path, key = sys.argv[1], sys.argv[2]
txt = open(path).read()
# простой разбор плоского YAML по отступам
stack=[]; vals={}
for line in txt.splitlines():
    if not line.strip() or line.strip().startswith('#'): continue
    m = re.match(r'^(\s*)(-\s*)?([A-Za-z0-9_]+):\s*(.*)$', line)
    if not m: continue
    ind = len(m.group(1)); k = m.group(3); v = m.group(4).strip()
    while stack and stack[-1][0] >= ind: stack.pop()
    cur = ".".join([s[1] for s in stack] + [k])
    if v: vals[cur] = v.strip('"')
    stack.append((ind, k))
print(vals.get(key, ""))
PY
}
