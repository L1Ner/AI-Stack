#!/usr/bin/env bash
# Каналы бэкапа (R4): реестр таргетов /etc/aistack/backup.d/<name>.yaml.
#
#   aistack backup target list
#   aistack backup target add <name> <kind> [--path P] [--url U] [--bucket B] [--endpoint E]
#   aistack backup target enable|disable <name>
#   aistack backup target remove <name>
#   aistack backup target test <name>
#
# kind: s3 | webdav | drive | local
# Каталог: ${AISTACK_ETC:-/etc/aistack}

BT_DIR="${AISTACK_ETC:-/etc/aistack}/backup.d"
BT_SECRETS="${AISTACK_ETC:-/etc/aistack}/secrets.yaml"

bt_valid_kind() {
  case "${1:-}" in s3|webdav|drive|local) return 0 ;; *) return 1 ;; esac
}

bt_file() { printf '%s/%s.yaml' "$BT_DIR" "$1"; }

bt_name_ok() {
  [[ "${1:-}" =~ ^[a-z0-9][a-z0-9_-]*$ ]]
}

# bt_yaml_get <file> <key> — значение простого ключа из yaml
bt_yaml_get() {
  local f="$1" k="$2"
  [[ -r "$f" ]] || return 1
  sed -n "s/^${k}:[[:space:]]*//p" "$f" | head -1 | tr -d '"'
}

# bt_list — строки: name|kind|enabled|path-or-url
bt_list() {
  local f n k e p
  [[ -d "$BT_DIR" ]] || return 0
  for f in "$BT_DIR"/*.yaml; do
    [[ -r "$f" ]] || continue
    n=$(basename "$f" .yaml)
    k=$(bt_yaml_get "$f" kind)
    e=$(bt_yaml_get "$f" enabled)
    p=$(bt_yaml_get "$f" path); [[ -n "$p" ]] || p=$(bt_yaml_get "$f" url)
    printf '%s|%s|%s|%s\n' "$n" "${k:-?}" "${e:-false}" "$p"
  done
}

# bt_count_enabled — сколько включённых таргетов
bt_count_enabled() {
  bt_list | awk -F'|' '$3=="true"{n++} END{print n+0}'
}

# bt_add <name> <kind> [--path P] [--url U] [--bucket B] [--endpoint E] [--user U] [--prefix PR]
bt_add() {
  local name="${1:?имя}" kind="${2:?тип}"; shift 2
  bt_valid_kind "$kind" || { printf '✗ неизвестный тип: %s (s3|webdav|drive|local)\n' "$kind" >&2; return 1; }
  bt_name_ok "$name" || { printf '✗ недопустимое имя: %s (a-z, 0-9, -, _)\n' "$name" >&2; return 1; }

  local path="" url="" bucket="" endpoint="" user="" prefix=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --path) path="${2:-}"; shift 2 ;;
      --url) url="${2:-}"; shift 2 ;;
      --bucket) bucket="${2:-}"; shift 2 ;;
      --endpoint) endpoint="${2:-}"; shift 2 ;;
      --user) user="${2:-}"; shift 2 ;;
      --prefix) prefix="${2:-}"; shift 2 ;;
      *) printf 'неизвестный аргумент: %s\n' "$1" >&2; return 1 ;;
    esac
  done

  # обязательные поля по типу
  case "$kind" in
    local)  [[ -n "$path" ]] || { printf '✗ для local нужен --path\n' >&2; return 1; } ;;
    s3)     [[ -n "$bucket" && -n "$endpoint" ]] || { printf '✗ для s3 нужны --bucket и --endpoint\n' >&2; return 1; } ;;
    webdav) [[ -n "$url" ]] || { printf '✗ для webdav нужен --url\n' >&2; return 1; } ;;
    drive)  : ;;
  esac

  mkdir -p "$BT_DIR"
  local f; f=$(bt_file "$name")
  {
    echo "name: $name"
    echo "kind: $kind"
    echo "enabled: false"
    [[ -n "$endpoint" ]] && echo "endpoint: $endpoint"
    [[ -n "$bucket" ]]   && echo "bucket: $bucket"
    [[ -n "$prefix" ]]   && echo "prefix: $prefix"
    [[ -n "$url" ]]      && echo "url: $url"
    [[ -n "$path" ]]     && echo "path: $path"
    [[ -n "$user" ]]     && echo "user: $user"
  } > "$f"
  chmod 600 "$f"
  printf '✓ таргет добавлен: %s (%s) → %s\n' "$name" "$kind" "$f"
  printf '  включить: aistack backup target enable %s\n' "$name"
}

# bt_set_enabled <name> true|false
bt_set_enabled() {
  local name="${1:?имя}" val="${2:?true|false}"
  local f; f=$(bt_file "$name")
  [[ -r "$f" ]] || { printf '✗ нет таргета: %s\n' "$name" >&2; return 1; }
  if [[ "$val" == "true" ]] && (( $(bt_count_enabled) >= 2 )); then
    printf '✗ уже 2 активных таргета — максимум 2 (docs/backup.md)\n' >&2
    return 1
  fi
  python3 - "$f" "$val" <<'PY'
import sys, re
f, val = sys.argv[1], sys.argv[2]
lines = open(f).read().splitlines()
out, done = [], False
for l in lines:
    if re.match(r'^enabled:\s*', l):
        out.append('enabled: ' + val); done = True
    else:
        out.append(l)
if not done:
    out.append('enabled: ' + val)
open(f, 'w').write('\n'.join(out) + '\n')
PY
  printf '✓ %s: enabled=%s\n' "$name" "$val"
}

bt_remove() {
  local name="${1:?имя}"
  local f; f=$(bt_file "$name")
  [[ -r "$f" ]] || { printf '✗ нет таргета: %s\n' "$name" >&2; return 1; }
  rm -f "$f"
  printf '✓ таргет удалён: %s\n' "$name"
}

# bt_secret <key> — из secrets.yaml
bt_secret() {
  local k="${1:?ключ}"
  [[ -r "$BT_SECRETS" ]] || return 1
  sed -n "s/^${k}:[[:space:]]*//p" "$BT_SECRETS" | head -1 | tr -d '"'
}

# bt_repo <name> — RESTIC_REPOSITORY для таргета
bt_repo() {
  local name="${1:?имя}"
  local f; f=$(bt_file "$name")
  [[ -r "$f" ]] || return 1
  local kind; kind=$(bt_yaml_get "$f" kind)
  case "$kind" in
    local)
      bt_yaml_get "$f" path ;;
    s3)
      local ep b pr
      ep=$(bt_yaml_get "$f" endpoint); b=$(bt_yaml_get "$f" bucket); pr=$(bt_yaml_get "$f" prefix)
      ep="${ep#https://}"; ep="${ep#http://}"; ep="${ep%/}"
      printf 's3:https://%s/%s/%s' "$ep" "$b" "${pr:-aistack}"
      ;;
    webdav)
      local p; p=$(bt_yaml_get "$f" path)
      printf 'rclone:webdav-%s:%s' "$name" "${p:-/aistack-backups}"
      ;;
    drive)
      local p; p=$(bt_yaml_get "$f" path)
      printf 'rclone:drive-%s:%s' "$name" "${p:-/aistack-backups}"
      ;;
    *) return 1 ;;
  esac
}

# ── rclone: конфиг из секретов, только на время операции ───────────
# bt_secret_for <name> <SUFFIX> — секрет таргета (BACKUP_<NAME>_<SUFFIX>)
bt_secret_for() {
  local name="$1" suffix="$2" key
  key="BACKUP_$(printf '%s' "$name" | tr 'a-z-' 'A-Z_')_${suffix}"
  bt_secret "$key"
}

# bt_rclone_conf <name> — собрать rclone.conf во временный файл 0600.
# Печатает путь к файлу. Вызывающий обязан удалить его после использования.
bt_rclone_conf() {
  local name="${1:?имя}"
  local f; f=$(bt_file "$name")
  [[ -r "$f" ]] || { printf '✗ нет таргета: %s\n' "$name" >&2; return 1; }
  local kind; kind=$(bt_yaml_get "$f" kind)

  local dir="/run/aistack"
  mkdir -p "$dir" 2>/dev/null || dir="${TMPDIR:-/tmp}"
  local conf; conf=$(mktemp "${dir}/rclone.XXXXXX") || return 1
  chmod 600 "$conf"

  case "$kind" in
    s3)
      local ep b ak sk
      ep=$(bt_yaml_get "$f" endpoint); b=$(bt_yaml_get "$f" bucket)
      ak=$(bt_secret_for "$name" KEY); sk=$(bt_secret_for "$name" SECRET)
      {
        echo "[s3-$name]"
        echo "type = s3"
        echo "provider = Other"
        echo "endpoint = $ep"
        [[ -n "$ak" ]] && echo "access_key_id = $ak"
        [[ -n "$sk" ]] && echo "secret_access_key = $sk"
      } > "$conf" ;;
    webdav)
      local url user pass
      url=$(bt_yaml_get "$f" url); user=$(bt_yaml_get "$f" user)
      pass=$(bt_secret_for "$name" PASS)
      [[ -n "$user" ]] || user=$(bt_secret_for "$name" USER)
      {
        echo "[webdav-$name]"
        echo "type = webdav"
        echo "url = $url"
        echo "vendor = other"
        [[ -n "$user" ]] && echo "user = $user"
        [[ -n "$pass" ]] && echo "pass = $pass"
      } > "$conf" ;;
    drive)
      local tok; tok=$(bt_secret_for "$name" TOKEN)
      {
        echo "[drive-$name]"
        echo "type = drive"
        echo "scope = drive"
        [[ -n "$tok" ]] && echo "token = $tok"
      } > "$conf" ;;
    *)
      rm -f "$conf"
      printf '✗ rclone нужен только для s3/webdav/drive (у %s: %s)\n' "$name" "$kind" >&2
      return 1 ;;
  esac

  printf '%s' "$conf"
}

# bt_remote_spec <name> — "remote:path" для rclone
bt_remote_spec() {
  local name="$1" f; f=$(bt_file "$name")
  local kind; kind=$(bt_yaml_get "$f" kind)
  local p; p=$(bt_yaml_get "$f" path)
  case "$kind" in
    s3)     printf 's3-%s:%s' "$name" "${p:-aistack}" ;;
    webdav) printf 'webdav-%s:%s' "$name" "${p:-/aistack-backups}" ;;
    drive)  printf 'drive-%s:%s' "$name" "${p:-/aistack-backups}" ;;
    *) return 1 ;;
  esac
}

# bt_test_rclone <name> — доступность + запись + чтение + удаление через rclone
bt_test_rclone() {
  local name="${1:?имя}"
  command -v rclone >/dev/null 2>&1 || { printf '✗ rclone не установлен (apt-get install -y rclone)\n' >&2; return 1; }
  local conf; conf=$(bt_rclone_conf "$name") || return 1
  # shellcheck disable=SC2064
  trap "rm -f '$conf'" RETURN

  local remote probe tmpin tmpout
  remote=$(bt_remote_spec "$name")
  probe=".aistack-probe-$(date +%s)-$$"
  tmpin=$(mktemp); tmpout=$(mktemp)
  printf 'probe %s\n' "$probe" > "$tmpin"

  # 1. доступность
  if ! rclone --config "$conf" lsd "$remote" >/dev/null 2>&1; then
    printf '✗ нет доступа к %s (проверьте секреты BACKUP_%s_*)\n' "$remote" "$(printf '%s' "$name" | tr 'a-z-' 'A-Z_')" >&2
    rm -f "$tmpin" "$tmpout"; return 1
  fi
  printf '  ✓ доступность\n'

  # 2. запись
  if ! rclone --config "$conf" copyto "$tmpin" "$remote/$probe" >/dev/null 2>&1; then
    printf '✗ запись не удалась\n' >&2; rm -f "$tmpin" "$tmpout"; return 1
  fi
  printf '  ✓ запись\n'

  # 3. чтение
  if ! rclone --config "$conf" copyto "$remote/$probe" "$tmpout" >/dev/null 2>&1 \
     || ! grep -q "$probe" "$tmpout" 2>/dev/null; then
    printf '✗ чтение не удалось\n' >&2; rclone --config "$conf" deletefile "$remote/$probe" >/dev/null 2>&1 || true
    rm -f "$tmpin" "$tmpout"; return 1
  fi
  printf '  ✓ чтение\n'

  # 4. удаление
  rclone --config "$conf" deletefile "$remote/$probe" >/dev/null 2>&1 \
    && printf '  ✓ удаление\n' || printf '  ⚠ удаление не подтверждено\n'

  rm -f "$tmpin" "$tmpout" "$conf"
  printf '✓ таргет %s доступен: %s\n' "$name" "$remote"
  return 0
}

# bt_test <name> — проверка таргета: доступность + запись + чтение + удаление
bt_test() {
  local name="${1:?имя}"
  local f; f=$(bt_file "$name")
  [[ -r "$f" ]] || { printf '✗ нет таргета: %s\n' "$name" >&2; return 1; }
  local kind; kind=$(bt_yaml_get "$f" kind)
  local probe="aistack-probe-$(date +%s)-$$"

  case "$kind" in
    local)
      local p; p=$(bt_yaml_get "$f" path)
      [[ -n "$p" ]] || { printf '✗ у таргета нет path\n' >&2; return 1; }
      if [[ ! -d "$p" ]]; then
        mkdir -p "$p" 2>/dev/null || { printf '✗ каталог недоступен: %s\n' "$p" >&2; return 1; }
      fi
      # запись
      if ! printf 'probe %s\n' "$probe" > "$p/.$probe" 2>/dev/null; then
        printf '✗ запись не удалась: %s\n' "$p" >&2; return 1
      fi
      printf '  ✓ запись\n'
      # чтение
      if ! grep -q "$probe" "$p/.$probe" 2>/dev/null; then
        printf '✗ чтение не удалось\n' >&2; rm -f "$p/.$probe"; return 1
      fi
      printf '  ✓ чтение\n'
      # удаление
      rm -f "$p/.$probe" || { printf '✗ удаление не удалось\n' >&2; return 1; }
      printf '  ✓ удаление\n'
      printf '✓ таргет %s (local) доступен: %s\n' "$name" "$p"
      return 0 ;;
    s3|webdav|drive)
      bt_test_rclone "$name" ;;
    *)
      printf '✗ неизвестный тип: %s\n' "$kind" >&2; return 1 ;;
  esac
}

# bt_dispatch <args...> — точка входа для `aistack backup target ...`
bt_dispatch() {
  local sub="${1:-list}"; shift || true
  case "$sub" in
    list|"")
      local n=0
      while IFS='|' read -r name kind enabled path; do
        [[ -n "$name" ]] || continue
        n=$((n+1))
        local mark="○"; [[ "$enabled" == "true" ]] && mark="✓"
        printf '  %s %-12s %-7s %s\n' "$mark" "$name" "$kind" "${path:-—}"
      done < <(bt_list)
      (( n == 0 )) && printf '  таргетов нет. Добавить: aistack backup target add <name> local --path /mnt/backup/aistack\n'
      ;;
    add)     bt_add "$@" ;;
    enable)  bt_set_enabled "${1:?имя}" true ;;
    disable) bt_set_enabled "${1:?имя}" false ;;
    remove)  bt_remove "${1:?имя}" ;;
    test)    bt_test "${1:?имя}" ;;
    *) printf 'использование: aistack backup target list|add|enable|disable|remove|test\n' >&2; return 1 ;;
  esac
}
