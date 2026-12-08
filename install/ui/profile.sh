#!/usr/bin/env bash
# Профиль appstack: чтение и запись /etc/appstack/profile.yaml
PROFILE="${PROFILE:-/etc/appstack/profile.yaml}"

profile_write() {
  local services="$1" panel="$2" vpn="$3" email="$4" desktop="$5" provider="$6" embed="$7" edge="$8"
  mkdir -p "$(dirname "$PROFILE")"
  cat > "$PROFILE" <<EOF
schema: 1

server:
  panel_domain: ${panel}
  vpn_domain: ${vpn}
  acme_email: ${email}

security:
  ssh_level: 3
  port_knocking: false
  network_level: A

services:
  vpn:
    enabled: $([[ "$services" == *wpp* ]] && echo true || echo false)
    impl: wpp
  openclaw:
    enabled: $([[ "$services" == *openclaw* ]] && echo true || echo false)
    desktop: ${desktop}
    provider: ${provider}
    embeddings: ${embed}
  other:
    edge: ${edge}
    n8n: $([[ "$services" == *n8n* ]] && echo true || echo false)
    tgproxy: $([[ "$services" == *tgproxy* ]] && echo true || echo false)
  backup:
    enabled: $([[ "$services" == *s3* ]] && echo true || echo false)
    target: s3
    schedule: "daily 03:00"
    keep: { daily: 7, weekly: 4, monthly: 6 }
EOF
  chmod 600 "$PROFILE"
}

profile_get() {
  local key="$1"
  [[ -r "$PROFILE" ]] || return 1
  awk -v k="$key" '
    $0 ~ "^[[:space:]]*"k":" { sub(/^[^:]*:[[:space:]]*/, ""); gsub(/"/, ""); print; exit }
  ' "$PROFILE"
}
