#!/usr/bin/env bash
# self.sh — сборка standalone, проверка целостности, обновление, откат.

[[ -n "${APPSTACK_SELF_LOADED:-}" ]] && return 0
APPSTACK_SELF_LOADED=1

APPSTACK_PREFIX="${APPSTACK_PREFIX:-/opt/appstack}"
APPSTACK_TRUST_DIR="${APPSTACK_TRUST_DIR:-/etc/appstack/trust}"
APPSTACK_UPDATE_URL="${APPSTACK_UPDATE_URL:-}"

# Определяем префикс по фактическому расположению кода:
#   /opt/appstack/releases/1.0.0  → /opt/appstack
#   /opt/appstack-test/releases/1.0.0 → /opt/appstack-test
#   исходный чекаут              → APPSTACK_PREFIX
self_prefix() {
  local root="${APPSTACK_ROOT}"
  if [[ "$root" == */releases/* ]]; then
    printf '%s' "${root%/releases/*}"
  else
    printf '%s' "$APPSTACK_PREFIX"
  fi
}

self_releases()  { printf '%s/releases' "$(self_prefix)"; }
self_current()   { printf '%s/current'  "$(self_prefix)"; }

# ---------- bundle ----------
# Собирает один исполняемый файл из appstack + lib/*.sh.
self_bundle() {
  local out="${1:-}"
  local root="${APPSTACK_ROOT}"

  local -a libs=()
  local f
  for f in "${root}"/lib/*.sh; do
    [[ -f "$f" ]] && libs+=("$f")
  done
  if (( ${#libs[@]} == 0 )); then
    echo "не найдены lib/*.sh в ${root}" >&2
    return 1
  fi

  local header
  header=$(cat <<'HDR'
#!/usr/bin/env bash
# appstack standalone bundle — собрано автоматически, не редактировать.
# Исходники: https://github.com/OWNER/appstack
set -Eeuo pipefail
APPSTACK_VERSION="__VERSION__"
APPSTACK_ROOT="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HDR
)
  header="${header/__VERSION__/${APPSTACK_VERSION}}"

  {
    printf '%s\n\n' "$header"
    for f in "${libs[@]}"; do
      printf '# ===== %s =====\n' "$(basename "$f")"
      cat "$f"
      printf '\n'
    done
    printf '# ===== main =====\n'
    # тело appstack без shebang, source-строк и определения appstack_resolve_self
    # (awk вместо sed: BSD sed не понимает адреса вида 1{/re/d})
    awk '
      NR == 1 && /^#!/ { next }
      /^# appstack — точка входа/ { next }
      /^set -Eeuo pipefail/ { next }
      /^APPSTACK_VERSION=/ { next }
      /^APPSTACK_ROOT=/ { next }
      /^# shellcheck source=/ { next }
      /^source .*lib\// { next }
      /^appstack_resolve_self\(\)/ { skip = 1; next }
      skip && /^}/ { skip = 0; next }
      skip { next }
      { print }
    ' "${root}/appstack"
  } > "$out"

  chmod 0755 "$out"
  printf '%s\n' "$out"
}

# ---------- verify ----------
# Проверяет целостность установленного дерева по MANIFEST.sha256.
self_verify() {
  local dir="${1:-$(self_current)}"
  local manifest="${dir}/MANIFEST.sha256"
  local rc=0

  if [[ ! -d "$dir" ]]; then
    echo "каталог не найден: $dir" >&2
    return 1
  fi

  if [[ ! -f "$manifest" ]]; then
    echo "манифест не найден: $manifest" >&2
    echo "пересобрать: appstack self-manifest" >&2
    return 1
  fi

  echo "проверка: ${dir}"
  # отсутствующие файлы (например .github) не должны валить проверку установки
  local missing=0
  while IFS= read -r line; do
    f="${line#* }"; f="${f# }"
    [[ -f "$dir/$f" ]] || missing=$((missing+1))
  done < "$manifest" 2>/dev/null
  # проверяем только существующие файлы — отсутствие (например .github) не ошибка
  local tmpm; tmpm=$(mktemp)
  while IFS= read -r line; do
    f="${line#* }"; f="${f# }"
    [[ -f "$dir/$f" ]] && printf '%s\n' "$line" >> "$tmpm"
  done < "$manifest" 2>/dev/null
  if ( cd "$dir" && sha256sum -c --quiet "$tmpm" >/dev/null 2>&1 ); then
    rm -f "$tmpm"
    echo "  ✓ контрольные суммы совпадают"
  else
    echo "  ✗ контрольные суммы НЕ совпадают" >&2
    ( cd "$dir" && sha256sum -c "$tmpm" 2>/dev/null | grep -v ': OK$' ) >&2 || true
    rm -f "$tmpm"
    rc=1
  fi

  local pub="${APPSTACK_TRUST_DIR}/minisign.pub"
  if [[ -f "$pub" ]]; then
    local sig="${dir}/MANIFEST.sha256.minisig"
    if [[ -f "$sig" ]]; then
      if command -v minisign >/dev/null 2>&1; then
        if minisign -Vm "$manifest" -p "$pub" >/dev/null 2>&1; then
          echo "  ✓ подпись minisign верна"
        else
          echo "  ✗ подпись minisign НЕВЕРНА" >&2
          rc=1
        fi
      else
        echo "  ○ minisign не установлен — подпись не проверена"
        rc=$(( rc == 0 ? 3 : rc ))
      fi
    else
      echo "  ○ подпись отсутствует"
      rc=$(( rc == 0 ? 3 : rc ))
    fi
  else
    echo "  ○ публичный ключ не установлен (${pub})"
    rc=$(( rc == 0 ? 3 : rc ))
  fi

  return $rc
}

# ---------- manifest ----------
self_manifest() {
  local dir="${1:-${APPSTACK_ROOT}}"
  [[ -d "$dir" ]] || mkdir -p "$dir" || { echo "не удалось создать $dir" >&2; return 1; }
  local out="${dir}/MANIFEST.sha256"
  (
    cd "$dir" || exit 1
    find . -type f \
      ! -path './.git/*' \
      ! -name 'MANIFEST.sha256' \
      ! -name 'MANIFEST.sha256.minisig' \
      ! -name '*.minisig' \
      | sed 's#^\./##' | sort | while IFS= read -r f; do
          sha256sum "$f"
        done
  ) > "$out"
  echo "манифест: ${out} ($(wc -l < "$out") файлов)"
}

# ---------- update ----------
self_update() {
  local url="${APPSTACK_UPDATE_URL:-}"
  local allow_unsigned="${APPSTACK_ALLOW_UNSIGNED:-0}"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --url) url="${2:?--url требует адрес}"; shift 2 ;;
      --allow-unsigned) allow_unsigned=1; shift ;;
      *) echo "неизвестный аргумент: $1" >&2; return 1 ;;
    esac
  done

  if [[ -z "$url" ]]; then
    echo "не задан источник обновлений." >&2
    echo "  appstack self-update --url <URL>" >&2
    echo "  или экспортируй APPSTACK_UPDATE_URL" >&2
    return 1
  fi

  command -v curl >/dev/null 2>&1 || { echo "нужен curl" >&2; return 1; }

  local tmp
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/appstack-update.XXXXXX")
  # shellcheck disable=SC2064
  trap "rm -rf '$tmp'" RETURN

  local base="${url%/}"
  echo "источник: ${base}"

  local f
  for f in SHA256SUMS appstack.tar.gz; do
    echo "  загрузка ${f}..."
    if ! curl -fsSL --max-time 120 -o "${tmp}/${f}" "${base}/${f}"; then
      echo "  ✗ не удалось скачать ${f}" >&2
      return 1
    fi
  done
  # подпись опциональна — её отсутствие ловится ниже
  echo "  загрузка SHA256SUMS.minisig..."
  curl -fsSL --max-time 60 -o "${tmp}/SHA256SUMS.minisig" "${base}/SHA256SUMS.minisig" 2>/dev/null \
    || rm -f "${tmp}/SHA256SUMS.minisig"

  # подпись
  local pub="${APPSTACK_TRUST_DIR}/minisign.pub"
  if [[ -f "$pub" ]] && command -v minisign >/dev/null 2>&1 && [[ -f "${tmp}/SHA256SUMS.minisig" ]]; then
    if minisign -Vm "${tmp}/SHA256SUMS" -p "$pub" >/dev/null 2>&1; then
      echo "  ✓ подпись верна"
    else
      echo "  ✗ подпись НЕВЕРНА — обновление отменено" >&2
      return 1
    fi
  else
    if [[ "$allow_unsigned" != "1" ]]; then
      echo "  ✗ нет публичного ключа или minisign — обновление отменено" >&2
      echo "    осознанно: --allow-unsigned" >&2
      return 1
    fi
    echo "  ⚠ подпись не проверена (--allow-unsigned)"
  fi

  # контрольная сумма
  if ! ( cd "$tmp" && grep ' appstack.tar.gz$' SHA256SUMS | sha256sum -c --quiet - ); then
    echo "  ✗ контрольная сумма tarball не совпадает" >&2
    return 1
  fi
  echo "  ✓ контрольная сумма совпадает"

  # распаковка
  local ver stage
  ver=$(tar -xOzf "${tmp}/appstack.tar.gz" appstack/VERSION 2>/dev/null | head -1 || true)
  [[ -n "$ver" ]] || ver=$(date +%Y%m%d-%H%M%S)
  stage="$(self_releases)/${ver}"

  if [[ -e "$stage" ]]; then
    echo "  ✗ версия ${ver} уже установлена" >&2
    return 1
  fi

  mkdir -p "$stage"
  tar -xzf "${tmp}/appstack.tar.gz" -C "$stage" --strip-components=1
  chown -R root:root "$stage" 2>/dev/null || true
  chmod +x "${stage}/appstack" 2>/dev/null || true

  # проверка целостности распакованного
  if [[ -f "${stage}/MANIFEST.sha256" ]]; then
    if ! ( cd "$stage" && sha256sum -c --quiet MANIFEST.sha256 2>/dev/null ); then
      echo "  ✗ распакованное дерево не прошло проверку" >&2
      rm -rf "$stage"
      return 1
    fi
    echo "  ✓ дерево релиза цело"
  fi

  # переключение симлинка
  local prev=""
  [[ -L "$(self_current)" ]] && prev=$(readlink "$(self_current)")
  ln -sfn "$stage" "$(self_current)"
  [[ -n "$prev" ]] && printf '%s\n' "$prev" > "$(self_prefix)/.previous"

  echo "  ✓ установлено: ${ver}"
  echo "  переключено: $(self_current) → ${stage}"
  return 0
}

# ---------- rollback ----------
self_rollback() {
  local prev_file="$(self_prefix)/.previous"
  if [[ ! -f "$prev_file" ]]; then
    echo "нет сохранённой предыдущей версии" >&2
    return 1
  fi
  local prev
  prev=$(head -n1 "$prev_file")
  if [[ -z "$prev" || ! -d "$prev" ]]; then
    echo "предыдущий релиз не найден: ${prev}" >&2
    return 1
  fi

  local current=""
  [[ -L "$(self_current)" ]] && current=$(readlink "$(self_current)")

  ln -sfn "$prev" "$(self_current)"
  if [[ -n "$current" ]]; then
    printf '%s\n' "$current" > "$prev_file"
  else
    rm -f "$prev_file"
  fi

  echo "откат выполнен: $(self_current) → ${prev}"
  return 0
}

# ---------- list ----------
self_list() {
  if [[ ! -d "$(self_releases)" ]]; then
    echo "релизов нет: $(self_releases)"
    return 0
  fi
  local cur=""
  [[ -L "$(self_current)" ]] && cur=$(readlink "$(self_current)")
  local d
  for d in "$(self_releases)"/*; do
    [[ -d "$d" ]] || continue
    if [[ "$d" == "$cur" ]]; then
      printf '  * %s\n' "$(basename "$d")"
    else
      printf '    %s\n' "$(basename "$d")"
    fi
  done
}

self_dispatch() {
  local sub="${1:-}"; shift || true
  case "$sub" in
    bundle)      self_bundle "${1:-appstack-standalone.sh}" ;;
    verify)      self_verify "${1:-}" ;;
    manifest)    self_manifest "${1:-}" ;;
    update)      self_update "$@" ;;
    rollback)    self_rollback ;;
    list)        self_list ;;
    *)
      cat >&2 <<'USAGE'
appstack self <подкоманда>

  bundle [FILE]     собрать standalone-скрипт
  verify [DIR]      проверить контрольные суммы и подпись
  manifest [DIR]    пересобрать MANIFEST.sha256
  update [--url U]  скачать, проверить, установить
  rollback          вернуться на предыдущий релиз
  list              список установленных релизов
USAGE
      return 1
      ;;
  esac
}
