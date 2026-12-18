#!/usr/bin/env bash
# Экспорт и импорт конфигурации AI-Stack (R2, R3).
#
#   aistack export cloud-init [-o FILE]       YAML cloud-init (все ответы + runcmd)
#   aistack export answers [-o FILE]          только KEY=VALUE (answers.env)
#   aistack import <file> [--yes]             применить answers-файл
#   aistack import cloud-init <file> [--yes]  вытащить answers из cloud-init
#   aistack import backup [--yes]             восстановить данные из restic
#
# Экспорт — только чтение, root не нужен.
# Импорт — пишет в каталог конфигурации, поэтому root нужен.
# Каталог конфигурации: ${AISTACK_ETC:-/etc/aistack} (override — для тестов).

EX_ETC="${AISTACK_ETC:-/etc/aistack}"

# ── предупреждение о секретах ──────────────────────────────────────
ex_secrets_warn() {
  printf '⚠ В выводе есть секреты открытым текстом (ключи API, токены, пароли).\n' >&2
  printf '  Не публикуйте файл и не коммитьте его в git.\n' >&2
}

# ── есть ли вообще данные AI-Stack ─────────────────────────────────
ex_has_data() {
  [[ -r "$EX_ETC/profile.yaml" || -r "$EX_ETC/secrets.yaml" || -r "$EX_ETC/selected.list" ]]
}

# ── export cloud-init ──────────────────────────────────────────────
ex_export_cloud_init() {
  local out=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -o|--output) out="${2:?--output требует путь}"; shift 2 ;;
      *) printf 'неизвестный аргумент: %s\n' "$1" >&2; return 1 ;;
    esac
  done

  if ! ex_has_data; then
    printf '✗ нет данных AI-Stack на этом сервере (%s пуст)\n' "$EX_ETC" >&2
    printf '  сначала настройте сервер: aistack menu → 2) Настройки\n' >&2
    return 1
  fi

  ex_secrets_warn
  if [[ -n "$out" ]]; then
    st_write_cloud_init "$out" >/dev/null || return 1
    printf '✓ сохранено: %s (0600)\n' "$out" >&2
  else
    local tmp; tmp=$(mktemp "${TMPDIR:-/tmp}/aistack-ci.XXXXXX") || return 1
    st_write_cloud_init "$tmp" >/dev/null || { rm -f "$tmp"; return 1; }
    cat "$tmp"; rm -f "$tmp"
  fi
}

# ── export answers ─────────────────────────────────────────────────
ex_export_answers() {
  local out=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -o|--output) out="${2:?--output требует путь}"; shift 2 ;;
      *) printf 'неизвестный аргумент: %s\n' "$1" >&2; return 1 ;;
    esac
  done

  if ! ex_has_data; then
    printf '✗ нет данных AI-Stack на этом сервере (%s пуст)\n' "$EX_ETC" >&2
    return 1
  fi

  ex_secrets_warn
  local answers; answers=$(st_collect_answers | grep -E '^[A-Za-z_][A-Za-z0-9_]*=' || true)
  if [[ -z "$answers" ]]; then
    printf '⚠ нечего экспортировать: нет ни одного параметра\n' >&2
    return 1
  fi
  if [[ -n "$out" ]]; then
    ( umask 077; printf '%s\n' "$answers" > "$out" ) || return 1
    printf '✓ сохранено: %s (0600)\n' "$out" >&2
  else
    printf '%s\n' "$answers"
  fi
}

# ── разбор answers-файла ───────────────────────────────────────────
# KEY=VALUE; # и пустые пропускаются; кавычки снимаются; export — снимается.
ex_parse_answers() {
  local f="${1:?укажи файл}"
  [[ -r "$f" ]] || { printf '✗ файл не читается: %s\n' "$f" >&2; return 1; }
  local line k v
  while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"
    [[ -z "$line" || "$line" == \#* ]] && continue
    [[ "$line" == export\ * ]] && line="${line#export }"
    [[ "$line" == *=* ]] || continue
    k="${line%%=*}"; v="${line#*=}"
    k="${k%"${k##*[![:space:]]}"}"
    [[ "$k" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
    v="${v%\"}"; v="${v#\"}"; v="${v%\'}"; v="${v#\'}"
    printf '%s=%s\n' "$k" "$v"
  done < "$f"
}

# ── import: разложить answers в каталог конфигурации ───────────────
ex_import_answers() {
  local f="${1:?укажи файл}"
  local parsed; parsed=$(ex_parse_answers "$f") || return 1
  [[ -n "$parsed" ]] || { printf '✗ в файле нет ни одного KEY=VALUE: %s\n' "$f" >&2; return 1; }

  local domain="" email="" provider="" model="" vpn=""
  local services="" desktop="" hermes=""
  local sec_lines="" k v
  while IFS='=' read -r k v; do
    case "$k" in
      AISTACK_DOMAIN)        domain="$v" ;;
      AISTACK_EMAIL)         email="$v" ;;
      AISTACK_PROVIDER)      provider="$v" ;;
      AISTACK_MODEL)         model="$v" ;;
      AISTACK_SERVICES)      services="$v" ;;
      AISTACK_DESKTOP)       desktop="$v" ;;
      AISTACK_HERMES_EDITION) hermes="$v" ;;
      AISTACK_VPN_DOMAIN)    vpn="$v" ;;
      AI_KEY|TELEGRAM_BOT_TOKEN|S3_ACCESS_KEY|S3_SECRET_KEY|RESTIC_PASSWORD|S3_BUCKET|S3_ENDPOINT|RESTIC_REPOSITORY|GHOSTDESK_MCP_TOKEN)
                             sec_lines+="$k=$v"$'\n' ;;
      *) ;;
    esac
  done <<< "$parsed"

  mkdir -p "$EX_ETC"

  # 1. profile.yaml — acme_email (движок читает именно его)
  {
    echo "server:"
    echo "  domain: ${domain}"
    echo "  acme_email: ${email}"
    [[ -n "$vpn" ]] && echo "  vpn_domain: ${vpn}"
  } > "$EX_ETC/profile.yaml"
  chmod 600 "$EX_ETC/profile.yaml"
  printf '  ✓ %s/profile.yaml\n' "$EX_ETC"

  # 2. secrets.yaml
  if [[ -n "$sec_lines" ]]; then
    : > "$EX_ETC/secrets.yaml"
    local nsec=0
    while IFS='=' read -r k v; do
      [[ -n "$k" ]] || continue
      printf '%s: %s\n' "$k" "$v" >> "$EX_ETC/secrets.yaml"
      nsec=$((nsec+1))
    done <<< "$sec_lines"
    chmod 600 "$EX_ETC/secrets.yaml"
    printf '  ✓ %s/secrets.yaml (%s переменных)\n' "$EX_ETC" "$nsec"
  fi

  # 3. selected.list
  if [[ -n "$services" ]]; then
    printf '%s\n' $services > "$EX_ETC/selected.list"
    printf '  ✓ %s/selected.list (%s сервисов)\n' "$EX_ETC" "$(wc -w <<< "$services" | tr -d ' ')"
  fi

  # 4. модели/провайдер → settings.actions
  local acted=0
  [[ -n "$provider" ]] && { st_actions_set "models:providers" "$provider"; acted=1; }
  [[ -n "$model" ]]    && { st_actions_set "models:models_slots" "$model"; acted=1; }
  (( acted )) && printf '  ✓ %s/settings.actions\n' "$EX_ETC"

  # 5. desktop / hermes
  if [[ -n "$desktop" ]]; then
    printf 'DESKTOP_MODE=%s\n' "$desktop" > "$EX_ETC/browser.env"
    chmod 600 "$EX_ETC/browser.env"
    printf '  ✓ %s/browser.env\n' "$EX_ETC"
  fi
  if [[ -n "$hermes" ]]; then
    printf 'HERMES_EDITION=%s\n' "$hermes" > "$EX_ETC/hermes.env"
    chmod 600 "$EX_ETC/hermes.env"
    printf '  ✓ %s/hermes.env\n' "$EX_ETC"
  fi

  printf '→ импорт завершён. Установка не запускалась.\n'
  printf '  запустить: aistack unattended   (или aistack menu)\n'
  return 0
}

# ── извлечь answers.env из cloud-init YAML (без pyyaml) ────────────
ex_extract_cloud_init() {
  local f="${1:?укажи файл cloud-init}"
  [[ -r "$f" ]] || { printf '✗ файл не читается: %s\n' "$f" >&2; return 1; }
  python3 - "$f" <<'PY'
import sys, re
path = sys.argv[1]
lines = open(path, encoding='utf-8', errors='replace').read().splitlines()

start = None
for i, l in enumerate(lines):
    if 'answers.env' in l and 'path:' in l:
        start = i
        break
if start is None:
    for l in lines:
        if re.match(r'^\s*(AISTACK_|AI_KEY|TELEGRAM_BOT_TOKEN|S3_|RESTIC_)', l):
            print(l.strip())
    sys.exit(0)

ci = None
for j in range(start, min(start + 6, len(lines))):
    if re.search(r'content:\s*\|', lines[j]):
        ci = j
        break
if ci is None:
    print('✗ в cloud-init не найден блок content: |', file=sys.stderr)
    sys.exit(1)

indent = None
out = []
for l in lines[ci + 1:]:
    if not l.strip():
        continue
    cur = len(l) - len(l.lstrip())
    if indent is None:
        indent = cur
    if cur < indent:
        break
    out.append(l.strip())
print('\n'.join(out))
PY
}

ex_import_cloud_init() {
  local f="${1:?укажи файл cloud-init}"
  local tmp; tmp=$(mktemp "${TMPDIR:-/tmp}/aistack-ans.XXXXXX") || return 1
  ex_extract_cloud_init "$f" > "$tmp" || { rm -f "$tmp"; return 1; }
  if [[ ! -s "$tmp" ]]; then
    printf '✗ в cloud-init не найдено answers (блок content: |)\n' >&2
    rm -f "$tmp"; return 1
  fi
  local rc=0
  ex_import_answers "$tmp" || rc=$?
  rm -f "$tmp"
  return $rc
}

# ── import backup: восстановление из restic ────────────────────────
ex_import_backup() {
  command -v restic >/dev/null 2>&1 || { printf '✗ restic не установлен\n' >&2; return 1; }
  if restore_is_empty; then
    printf '→ сервер пустой — восстановление применится автоматически\n'
  else
    printf '→ сервер рабочий — данные будут только в staging\n'
  fi
  restore_smart
}

# ── подтверждение ──────────────────────────────────────────────────
ex_confirm() {
  local q="${1:?вопрос}" yes="${2:-0}"
  (( yes )) && return 0
  printf '%s [y/N] ' "$q"
  local a; IFS= read -r a || a=""
  [[ "$a" == "y" || "$a" == "Y" ]]
}

# ── на сервере уже есть рабочие данные? ────────────────────────────
ex_is_working() {
  [[ -s "$EX_ETC/secrets.yaml" ]]
}
