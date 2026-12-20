#!/usr/bin/env bash
# Единая точка запуска OpenClaw.
# ВАЖНО: OpenClaw должен запускаться ОТ ПОЛЬЗОВАТЕЛЯ openclaw и той версией,
# которая реально работает (git-install), а не root-овской из /opt/openclaw.
# На проде встретились: /opt/openclaw/bin = 2026.12.7, git-install = 2026.12.10.

oc_user_home() {
  if [[ -n "${OPENCLAW_HOME:-}" ]]; then printf '%s' "$OPENCLAW_HOME"; return 0; fi
  # macOS / не-root: OpenClaw живёт в ~/.openclaw текущего пользователя
  if [[ -d /home/openclaw/.openclaw ]]; then printf '%s' /home/openclaw; else printf '%s' "${HOME:-$PWD}"; fi
}

# каталог установки OpenClaw пользователя (git-install/releases/<uuid>/openclaw)
oc_user_prefix() {
  local h; h=$(oc_user_home)
  # 1) git-install (прод-вариант: releases/<uuid>/openclaw)
  if [[ -L "$h/.openclaw/git-install/openclaw" ]]; then
    readlink -f "$h/.openclaw/git-install/openclaw"
    return 0
  fi
  local d
  d=$(ls -dt "$h"/.openclaw/git-install/releases/*/openclaw 2>/dev/null | head -1)
  [[ -n "$d" ]] && { printf '%s' "$d"; return 0; }
  # 2) системная установка (чистый сервер: npm -g → /usr/lib/node_modules/openclaw)
  for d in /usr/lib/node_modules/openclaw /usr/local/lib/node_modules/openclaw \
           /opt/openclaw/tools/node-v*/lib/node_modules/openclaw; do
    [[ -f "$d/openclaw.mjs" ]] && { printf '%s' "$d"; return 0; }
  done
  return 1
}

# node, которым пользуется openclaw
oc_node() {
  local n
  for n in /opt/openclaw/tools/node*/bin/node "$(command -v node 2>/dev/null)"; do
    [[ -x "$n" ]] && { printf '%s' "$n"; return 0; }
  done
  return 1
}

# запуск CLI от пользователя openclaw, версией пользователя
oc_cli() {
  local h u prefix node tok
  h=$(oc_user_home)
  # ── macOS / локальный запуск: нет пользователя openclaw и runuser.
  #    Запускаем openclaw от текущего пользователя (его ~/.openclaw).
  if ! id -u openclaw >/dev/null 2>&1; then
    if command -v openclaw >/dev/null 2>&1; then
      OPENCLAW_HOME="$h" openclaw "$@"
      return $?
    fi
    echo "openclaw не найден в PATH" >&2; return 1
  fi
  u=$(id -u openclaw 2>/dev/null) || { echo "нет пользователя openclaw" >&2; return 1; }
  prefix=$(oc_user_prefix) || { echo "не найден OpenClaw пользователя" >&2; return 1; }
  node=$(oc_node) || { echo "не найден node" >&2; return 1; }
  # токен: env-файл → конфиг gateway.auth.token (на проде он только в конфиге)
  tok=$(sed -n 's/^OPENCLAW_GATEWAY_TOKEN=//p' "$h/.openclaw/gateway.systemd.env" 2>/dev/null | head -1)
  if [[ -z "$tok" ]]; then
    # token может быть SecretRef {source,provider,id} — тогда берём из store
    # через secrets store get невозможно (write-only), поэтому пробуем env-файл,
    # а если токен — строка в конфиге, используем её.
    tok=$(python3 -c "
import json
try:
    d=json.load(open('$h/.openclaw/openclaw.json'))
    t=d.get('gateway',{}).get('auth',{}).get('token')
    print(t if isinstance(t,str) else '')
except Exception: pass" 2>/dev/null)
  fi
  runuser -u openclaw -- env HOME="$h" USER=openclaw \
    XDG_RUNTIME_DIR=/run/user/$u DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$u/bus \
    ${tok:+OPENCLAW_GATEWAY_TOKEN=$tok} \
    PATH="$h/.local/bin:/usr/local/bin:/usr/bin:/bin" \
    "$node" "$prefix/openclaw.mjs" "$@"
}

# версия CLI пользователя
oc_user_version() {
  local out
  out=$(oc_cli --version 2>/dev/null || true)
  printf '%s' "${out#OpenClaw }" | awk '{print $1}' | head -1
}

# версия gateway-процесса
oc_gateway_version() {
  local p pkgdir i=0
  p=$(ps -eo args 2>/dev/null | grep -oE '/[^ ]*openclaw/(dist/index\.js|package\.json)' | head -1)
  [[ -z "$p" ]] && return 1
  pkgdir=$(dirname "$p")
  while (( i < 6 )) && [[ -n "$pkgdir" && "$pkgdir" != "/" ]]; do
    if [[ -f "$pkgdir/package.json" ]]; then
      python3 -c "
import json
try:
    d=json.load(open('$pkgdir/package.json'))
    print(d.get('version','') if str(d.get('name','')).startswith('openclaw') else '')
except Exception: pass" 2>/dev/null && return 0
    fi
    pkgdir=$(dirname "$pkgdir"); i=$((i+1))
  done
  return 1
}

# версия, записавшая конфиг
oc_config_version() {
  python3 -c "
import json
try:
    d=json.load(open('$(oc_user_home)/.openclaw/openclaw.json'))
    print(d.get('meta',{}).get('lastTouchedVersion',''))
except Exception: pass" 2>/dev/null
}

# сводка трёх версий: 0 — совпадают, 1 — расходятся
oc_versions_check() {
  local cli gw cfg
  cli=$(oc_user_version); gw=$(oc_gateway_version); cfg=$(oc_config_version)
  printf 'CLI:      %s\n' "${cli:-нет}"
  printf 'gateway:  %s\n' "${gw:-нет}"
  printf 'конфиг:   %s\n' "${cfg:-нет}"
  if [[ -n "$cli" && "$cli" == "$gw" && "$cli" == "$cfg" ]]; then
    echo "→ версии совпадают"
    return 0
  fi
  echo "→ ВЕРСИИ РАСХОДЯТСЯ"
  [[ -n "$cli" && "$cli" != "$gw" ]] && echo "   CLI ≠ gateway"
  [[ -n "$cfg" && "$cfg" != "$gw" ]] && echo "   конфиг ≠ gateway"
  return 1
}
