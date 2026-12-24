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

# Синхронизировать meta.lastTouchedVersion с версией CLI (после обновления OpenClaw).
# OpenClaw обновляет это поле только при записи конфига новым CLI; если после
# обновления конфиг не перезаписывался — doctor видит «версии расходятся».
oc_stamp_config_version() {
  local v cur
  v=$(oc_user_version 2>/dev/null || true)
  [[ -n "$v" ]] || return 0
  cur=$(oc_config_version 2>/dev/null || true)
  [[ "$cur" == "$v" ]] && return 0
  if oc_cli config set meta.lastTouchedVersion "\"$v\"" --strict-json >/dev/null 2>&1; then
    echo "  ✓ meta.lastTouchedVersion → $v"
    return 0
  fi
  return 1
}

# сводка трёх версий: 0 — совпадают, 1 — расходятся
oc_versions_check() {
  local cli gw cfg
  # || true: на macOS-клиенте gateway-процесса нет, и без этого set -e
  # обрывал команду молча (aistack versions печатал пустоту и rc=1)
  cli=$(oc_user_version || true); gw=$(oc_gateway_version || true); cfg=$(oc_config_version || true)
  local remote=""; oc_is_remote && remote=" (remote-клиент)"
  printf 'CLI:      %s\n' "${cli:-нет}"
  printf 'gateway:  %s\n' "${gw:-нет$remote}"
  printf 'конфиг:   %s\n' "${cfg:-нет}"

  # все локальные копии OpenClaw (на маке их может быть несколько)
  local copies dbschema h; copies=$(oc_list_copies); dbschema=$(oc_state_schema || true); h=$(oc_user_home)
  if [[ -n "$copies" ]]; then
    [[ -n "$dbschema" ]] && echo "Схема БД OpenClaw: $dbschema"
    echo "Копии OpenClaw на этой машине:"
    printf '%s\n' "$copies" | while IFS='|' read -r v path; do
      local cs=""
      # ~ обратно в абсолютный путь: раскрываем от oc_user_home (не от $HOME —
      # на Linux-сервере AI-Stack запущен от root, а OpenClaw живёт в /home/openclaw)
      local abs="$path"; [[ "$path" == "~/"* ]] && abs="$h/${path#\~/}"
      cs=$(oc_copy_schema "$abs" 2>/dev/null || true)
      printf '  %-10s %-10s%s\n' "$v" "${cs:+schema $cs}" "$path"
    done
  fi

  # remote-клиент: сверять нечего — gateway на другом хосте
  if oc_is_remote; then
    echo "→ режим remote: локального gateway нет, версии сверять не с чем"
    [[ -n "$cli" ]] && echo "   CLI $cli · конфиг ${cfg:-—}"
    return 0
  fi

  if [[ -n "$cli" && "$cli" == "$gw" && "$cli" == "$cfg" ]]; then
    echo "→ версии совпадают"
    return 0
  fi
  echo "→ ВЕРСИИ РАСХОДЯТСЯ"
  [[ -n "$cli" && -n "$gw" && "$cli" != "$gw" ]] && echo "   CLI ≠ gateway"
  [[ -n "$cfg" && -n "$gw" && "$cfg" != "$gw" ]] && echo "   конфиг ≠ gateway"
  return 1
}

# remote-режим (Mac-клиент): gateway на другом хосте
oc_is_remote() {
  python3 -c "
import json
try:
    d=json.load(open('$(oc_json_path)'))
    print('1' if (d.get('gateway') or {}).get('mode')=='remote' else '')
except Exception: print('')" 2>/dev/null | grep -q 1
}

# state-схема БД OpenClaw (0 если БД нет)
oc_state_schema() {
  local db; db="$(oc_state_dir)/openclaw.sqlite"
  [[ -r "$db" ]] || return 1
  python3 - "$db" <<'PY' 2>/dev/null
import sqlite3, sys
try:
    con = sqlite3.connect(f'file:{sys.argv[1]}?mode=ro&immutable=1', uri=True)
    print(con.execute('pragma user_version').fetchone()[0])
except Exception:
    try:
        con = sqlite3.connect(f'file:{sys.argv[1]}?mode=ro', uri=True)
        print(con.execute('pragma user_version').fetchone()[0])
    except Exception:
        pass
PY
}

# state-схема, которую поддерживает конкретная копия OpenClaw
oc_copy_schema() {  # oc_copy_schema <каталог openclaw>
  local d="$1" f
  [[ -d "$d/dist" ]] || return 1
  f=$(ls "$d"/dist/openclaw-schema-versions*.mjs 2>/dev/null | head -1)
  [[ -n "$f" ]] || return 1
  grep -oE 'OPENCLAW_STATE_SCHEMA_VERSION=[0-9]+' "$f" 2>/dev/null | head -1 | cut -d= -f2
}

# все ДЕЙСТВУЮЩИЕ копии OpenClaw: «версия|путь»
# Старые релизы в git-install/releases и node-runtime/releases — история для
# отката, их не считаем; берём только активные (openclaw, current).
oc_list_copies() {
  local h; h=$(oc_user_home)
  local -a cand=() seen=()
  local p real v
  local brew_prefix=""
  command -v brew >/dev/null 2>&1 && brew_prefix=$(brew --prefix 2>/dev/null || true)
  for p in \
    /opt/homebrew/lib/node_modules/openclaw \
    /opt/homebrew/opt/openclaw-cli/libexec/lib/node_modules/openclaw \
    /Applications/OpenClaw.app/Contents/Resources/runtime/lib/node_modules/openclaw \
    /usr/local/lib/node_modules/openclaw \
    /usr/local/opt/openclaw-cli/libexec/lib/node_modules/openclaw \
    /usr/lib/node_modules/openclaw \
    "$h/.openclaw/npm/lib/node_modules/openclaw" \
    "$h/.openclaw/git-install/openclaw" \
    "$h/.openclaw/node-runtime/current/lib/node_modules/openclaw" \
    "$h/.openclaw/lib/node_modules/openclaw" \
    "$h"/.openclaw/tools/node-*/lib/node_modules/openclaw \
    /opt/openclaw/tools/node-*/lib/node_modules/openclaw; do
    [[ -r "$p/package.json" ]] || continue
    real=$(cd "$p" 2>/dev/null && pwd -P)
    # дедуп по реальному пути, показываем короткий (логический)
    local dup=0 x
    # bash 3.2: пустой массив под set -u → ${seen[@]+"${seen[@]}"}
    for x in ${seen[@]+"${seen[@]}"}; do [[ "$x" == "$real" ]] && dup=1; done
    (( dup )) && continue
    seen+=("$real")
    cand+=("$p")
  done
  for p in ${cand[@]+"${cand[@]}"}; do
    v=$(python3 -c "import json;print(json.load(open('$p/package.json')).get('version','?'))" 2>/dev/null)
    # ~ в замене ${p/$h/~} bash 5 раскрывает в $HOME → показываем через префикс
    local disp="$p"
    [[ "$p" == "$h/"* ]] && disp="~/${p#"$h/"}"
    printf '%s|%s\n' "${v:-?}" "$disp"
  done | sort -u
}
