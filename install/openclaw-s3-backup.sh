#!/usr/bin/env bash
# =============================================================================
#  openclaw-s3-backup.sh
#  Полный S3 backup OpenClaw:
#    - обычная остановка Gateway, при невозможности SIGSTOP;
#    - полный tar .openclaw с исключением regenerable-каталогов;
#    - отдельный SQLite snapshot с integrity_check;
#    - отдельный config snapshot;
#    - inventory агентов/плагинов/скиллов;
#    - попытка чтения секретов;
#    - потоковая загрузка chunks по 500 MB;
#    - resume по RUN_ID;
#    - manifest и лог в S3.
#
#  Запуск от пользователя openclaw.
# =============================================================================
set -Eeuo pipefail

# Логгеры объявляем сразу: их используют функции, вызываемые до основного блока
# (например s3_preflight, preflight-проверки, list/delete).
log()  { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }
die()  { printf '[FATAL] %s\n' "$*" >&2; exit 1; }

# ===== S3 / TWC =====
# Ключи не хранятся в скрипте. Создай env-файл:
#   install -m 0640 -o root -g openclaw /dev/null /etc/openclaw-s3-backup.env
#   S3_ENDPOINT=https://s3.twcstorage.ru
#   S3_BUCKET=...
#   S3_REGION=...
#   S3_ACCESS_KEY=...
#   S3_SECRET_KEY=...
#   S3_PREFIX=openclaw/backups
#   EXPORT_PASSPHRASE=...
S3_ENV_FILE="${S3_ENV_FILE:-/etc/openclaw-s3-backup.env}"
if [[ -r "$S3_ENV_FILE" ]]; then
  # shellcheck disable=SC1090
  set -a
  source "$S3_ENV_FILE"
  set +a
fi
S3_ENDPOINT="${S3_ENDPOINT:-}"
S3_BUCKET="${S3_BUCKET:-}"
S3_REGION="${S3_REGION:-ru-1}"
S3_ACCESS_KEY="${S3_ACCESS_KEY:-}"
S3_SECRET_KEY="${S3_SECRET_KEY:-}"
S3_PREFIX="${S3_PREFIX:-openclaw/backups}"

# ===== OpenClaw / rclone =====
OPENCLAW_HOME="${HOME}/.openclaw"
OPENCLAW_CMD="${OPENCLAW_CMD:-$(command -v openclaw || true)}"
RCLONE_BIN="${RCLONE_BIN:-/home/openclaw/bin/rclone}"
[[ -x "$RCLONE_BIN" ]] || RCLONE_BIN="$(command -v rclone || true)"
RUN_ID="${RUN_ID:-$(hostname -s)-$(date +%Y%m%d-%H%M%S)}"
CHUNK_SIZE="${CHUNK_SIZE:-500M}"
EXPORT_PASSPHRASE="${EXPORT_PASSPHRASE:-}"
# ~/.secrets лежит ВНЕ .openclaw, но без него не поднимется VkusVill MCP
# (client-id/client-secret) и не заработает amoCRM (long-lived token).
# Поэтому кладём его отдельным зашифрованным архивом.
EXTRA_SECRETS_DIR="${EXTRA_SECRETS_DIR:-${HOME}/.secrets}"
STOP_OPENCLAW=1
ACTION="backup"
DELETE_RUN_ID=""
ASSUME_YES=0
KEEP_LAST="${KEEP_LAST:-1}"
DRY_RUN=0

usage() {
  cat <<EOF
  --no-encryption   НЕ шифровать архивы (не рекомендуется: в бэкапе секреты)
Usage:
  $0 [--run-id ID] [--chunk-size 500M] [--no-stop] [--no-encryption]
  $0 --list-runs
  $0 --delete-run RUN_ID [--yes]
  $0 --prune [--keep N] [--dry-run] [--yes]
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --run-id) RUN_ID="${2:?}"; shift 2 ;;
    --chunk-size) CHUNK_SIZE="${2:?}"; shift 2 ;;
    --no-stop) STOP_OPENCLAW=0; shift ;;
    --list-runs) ACTION="list"; shift ;;
    --delete-run) ACTION="delete"; DELETE_RUN_ID="${2:?}"; shift 2 ;;
    --yes) ASSUME_YES=1; shift ;;
    --prune) ACTION="prune"; shift ;;
    --keep) KEEP_LAST="${2:?--keep требует число}"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --no-encryption) BACKUP_ENCRYPTION="none"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Неизвестный аргумент: $1" >&2; usage >&2; exit 1 ;;
  esac
done

valid_run_id() {
  [[ "$1" =~ ^[A-Za-z0-9._-]+$ ]]
}

[[ -d "$OPENCLAW_HOME" ]] || { echo "Нет каталога: $OPENCLAW_HOME" >&2; exit 1; }
[[ -n "$(command -v tar)" ]] || { echo "Нет tar" >&2; exit 1; }
[[ -n "$(command -v gzip)" ]] || { echo "Нет gzip" >&2; exit 1; }
[[ -n "$(command -v openssl)" ]] || { echo "Нет openssl" >&2; exit 1; }
[[ -n "$(command -v python3)" ]] || { echo "Нет python3" >&2; exit 1; }
[[ -x "$RCLONE_BIN" ]] || { echo "Нет rclone" >&2; exit 1; }
[[ -n "$S3_ENDPOINT" ]] || { echo "S3_ENDPOINT не задан в ${S3_ENV_FILE}" >&2; exit 1; }
[[ -n "$S3_BUCKET" ]] || { echo "S3_BUCKET не задан в ${S3_ENV_FILE}" >&2; exit 1; }
[[ -n "$S3_ACCESS_KEY" ]] || { echo "S3_ACCESS_KEY не задан в ${S3_ENV_FILE}" >&2; exit 1; }
[[ -n "$S3_SECRET_KEY" ]] || { echo "S3_SECRET_KEY не задан в ${S3_ENV_FILE}" >&2; exit 1; }

# ===== Регион для rclone =====
# Timeweb S3 (Ceph RGW) отвергает LocationConstraint "ru-1" на части запросов:
#   InvalidLocationConstraint: The ru-1 location constraint is not valid.
# S3_REGION остаётся для документации/консоли, а для rclone можно задать
# отдельное значение:
#   S3_RCLONE_REGION="us-east-1"  — типовой обход для Ceph RGW
#   S3_RCLONE_REGION=""           — не передавать регион вовсе
#   S3_RCLONE_REGION="auto"       — то же, что пусто
S3_RCLONE_REGION="${S3_RCLONE_REGION:-$S3_REGION}"
[[ "$S3_RCLONE_REGION" == "auto" ]] && S3_RCLONE_REGION=""

# rclone remote "openclaw:"
export RCLONE_CONFIG_OPENCLAW_TYPE=s3
export RCLONE_CONFIG_OPENCLAW_PROVIDER=Other
export RCLONE_CONFIG_OPENCLAW_ENDPOINT="$S3_ENDPOINT"
[[ -n "$S3_RCLONE_REGION" ]] && export RCLONE_CONFIG_OPENCLAW_REGION="$S3_RCLONE_REGION"
export RCLONE_CONFIG_OPENCLAW_ACCESS_KEY_ID="$S3_ACCESS_KEY"
export RCLONE_CONFIG_OPENCLAW_SECRET_ACCESS_KEY="$S3_SECRET_KEY"
export RCLONE_CONFIG_OPENCLAW_FORCE_PATH_STYLE=true

# --s3-no-check-bucket: не пытаться создавать бакет и не проверять его
# существование перед каждой записью. Именно эта проверка на Ceph RGW
# приводила к InvalidLocationConstraint.
RCLONE_S3_FLAGS=(--s3-no-check-bucket)

DEST_ROOT="openclaw:${S3_BUCKET}/${S3_PREFIX}"
REMOTE_DIR="${DEST_ROOT}/${RUN_ID}"

# ===== Preflight: проверка записи в бакет =====
# Ловит неверный регион/ключи ДО того, как скрипт остановит Gateway
# и начнёт многогигабайтную загрузку.
s3_preflight() {
  local probe="${DEST_ROOT}/.preflight-$(date +%s)-$$"
  local err
  if ! err=$("$RCLONE_BIN" rcat "$probe" \
        --retries 3 --low-level-retries 5 --timeout 60s \
        "${RCLONE_S3_FLAGS[@]}" 2>&1 <<<"preflight"); then
    warn "Preflight записи в S3 не прошёл:"
    printf '%s\n' "$err" | sed 's/^/    /'
    if printf '%s' "$err" | grep -q 'InvalidLocationConstraint'; then
      warn "Регион ${S3_RCLONE_REGION:-<пусто>} не принимается бакетом."
      warn "Попробуй в /etc/openclaw-s3-backup.env:"
      warn "    S3_RCLONE_REGION=\"us-east-1\""
      warn "или"
      warn "    S3_RCLONE_REGION=\"\""
    fi
    return 1
  fi
  "$RCLONE_BIN" deletefile "$probe" "${RCLONE_S3_FLAGS[@]}" >/dev/null 2>&1 || true
  log "Preflight S3: запись в бакет работает (регион: ${S3_RCLONE_REGION:-<не задан>})."
  return 0
}

if [[ "$ACTION" == "list" ]]; then
  "$RCLONE_BIN" lsf "$DEST_ROOT" --dirs-only \
    --retries 20 --low-level-retries 50 "${RCLONE_S3_FLAGS[@]}"
  exit 0
fi

if [[ "$ACTION" == "delete" ]]; then
  valid_run_id "$DELETE_RUN_ID" || { echo "Некорректный RUN_ID: $DELETE_RUN_ID" >&2; exit 1; }
  DELETE_DIR="${DEST_ROOT}/${DELETE_RUN_ID}"
  echo "Будет удалено: ${DELETE_DIR}"
  if (( ! ASSUME_YES )); then
    read -r -p "Удалить backup ${DELETE_RUN_ID}? [y/N] " ans
    [[ "$ans" == "y" || "$ans" == "Y" ]] || { echo "Отменено."; exit 0; }
  fi
  "$RCLONE_BIN" purge "$DELETE_DIR" --retries 20 --low-level-retries 50 "${RCLONE_S3_FLAGS[@]}"
  echo "Удалено: ${DELETE_DIR}"
  exit 0
fi

if [[ "$ACTION" == "prune" ]]; then
  [[ "$KEEP_LAST" =~ ^[0-9]+$ ]] || { echo "KEEP_LAST должен быть числом" >&2; exit 1; }
  if (( KEEP_LAST < 1 )); then
    echo "KEEP_LAST должен быть >= 1 (нельзя удалить все бэкапы)" >&2
    exit 1
  fi

  # Сортируем по ВСТРОЕННОМУ timestamp, а не по всему имени.
  # Иначе run_id с разными префиксами (openclaw-..., srv-...) идут в
  # лексикографическом порядке: "openclaw-2027..." окажется "старее"
  # чем "srv-2026...", и prune удалит не тот бэкап.
  mapfile -t ALL_RUNS < <(
    "$RCLONE_BIN" lsf "$DEST_ROOT" --dirs-only --max-depth 1 \
      --retries 20 --low-level-retries 50 "${RCLONE_S3_FLAGS[@]}" 2>/dev/null \
    | sed 's#/$##' | grep -E '^[A-Za-z0-9._-]+$' \
    | awk '{
        ts = "";
        if (match($0, /[0-9]{8}-[0-9]{6}/)) ts = substr($0, RSTART, RLENGTH);
        printf "%s\t%s\n", (ts == "" ? "00000000-000000" : ts), $0
      }' \
    | sort -k1,1 | cut -f2-
  )

  # Предупреждаем, если у run_id нет timestamp — их порядок непредсказуем.
  # (этот блок на верхнем уровне скрипта, поэтому без `local`)
  no_ts=$(printf '%s\n' "${ALL_RUNS[@]}" | grep -cvE '[0-9]{8}-[0-9]{6}' || true)
  if [[ "${no_ts:-0}" -gt 0 ]]; then
    warn "У ${no_ts} run_id нет timestamp в имени — их порядок может быть неверным."
  fi

  TOTAL=${#ALL_RUNS[@]}
  echo "Найдено бэкапов: ${TOTAL}; оставить последних: ${KEEP_LAST}"
  if (( TOTAL <= KEEP_LAST )); then
    echo "Удалять нечего."
    exit 0
  fi

  DELETE_COUNT=$(( TOTAL - KEEP_LAST ))
  mapfile -t TO_DELETE < <(printf '%s\n' "${ALL_RUNS[@]}" | head -n "$DELETE_COUNT")
  mapfile -t TO_KEEP   < <(printf '%s\n' "${ALL_RUNS[@]}" | tail -n "$KEEP_LAST")

  echo
  echo "Будут удалены:"
  printf '  - %s\n' "${TO_DELETE[@]}"
  echo
  echo "Останутся:"
  printf '  + %s\n' "${TO_KEEP[@]}"
  echo

  if (( DRY_RUN )); then
    echo "DRY-RUN: ничего не удалено."
    exit 0
  fi
  if (( ! ASSUME_YES )); then
    read -r -p "Удалить ${#TO_DELETE[@]} бэкап(ов)? [y/N] " ans
    [[ "$ans" == "y" || "$ans" == "Y" ]] || { echo "Отменено."; exit 0; }
  fi

  for run in "${TO_DELETE[@]}"; do
    echo "Удаляю: ${DEST_ROOT}/${run}"
    "$RCLONE_BIN" purge "${DEST_ROOT}/${run}" \
      --retries 20 --low-level-retries 50 "${RCLONE_S3_FLAGS[@]}" >/dev/null \
      || echo "ОШИБКА при удалении ${run}" >&2
  done
  echo "Готово."
  exit 0
fi

# ===== Режим шифрования =====
# aes  — архивы шифруются (по умолчанию, рекомендуется);
# none — без шифрования: объекты лежат в S3 как .tar.gz.
# ВНИМАНИЕ: бэкап содержит openclaw.json (inline-токены), state SQLite
# с secrets store, ~/.secrets (VkusVill client secret, amoCRM token),
# историю сессий. Без шифрования всё это читается любым, кто получит
# доступ к бакету или ключам S3.
ENCRYPTION_MODE="${BACKUP_ENCRYPTION:-aes}"
case "$ENCRYPTION_MODE" in
  aes|none) ;;
  *) echo "BACKUP_ENCRYPTION должен быть aes или none (сейчас: ${ENCRYPTION_MODE})" >&2; exit 1 ;;
esac

if [[ "$ENCRYPTION_MODE" == "aes" ]]; then
  if [[ -z "$EXPORT_PASSPHRASE" ]]; then
    [[ -t 0 ]] || { echo "EXPORT_PASSPHRASE не задан (BACKUP_ENCRYPTION=aes)" >&2; exit 1; }
    read -r -s -p 'Пароль архива: ' EXPORT_PASSPHRASE; echo
  fi
  export EXPORT_PASSPHRASE
  ENC_SUFFIX=".enc"
  # Единая точка шифрования: любое изменение алгоритма — только здесь.
  enc_stream() { openssl enc -aes-256-cbc -pbkdf2 -salt -pass env:EXPORT_PASSPHRASE; }
else
  EXPORT_PASSPHRASE=""
  ENC_SUFFIX=""
  enc_stream() { cat; }
fi

# Отпечаток пароля: PBKDF2-HMAC-SHA256 с большим числом итераций.
# Нужен, чтобы restore сразу сказал "пароль другой", а не падал на bad decrypt
# после скачивания гигабайтов. Итераций больше, чем у openssl по умолчанию,
# поэтому отпечаток не слабее самого архива.
if [[ "$ENCRYPTION_MODE" == "aes" ]]; then
  PASSPHRASE_FINGERPRINT="$(
    python3 - "$EXPORT_PASSPHRASE" <<'PYFP'
import hashlib, sys
p = sys.argv[1].encode()
print(hashlib.pbkdf2_hmac('sha256', p, b'openclaw-s3-backup-verifier-v1', 200000, 16).hex())
PYFP
  )"
else
  PASSPHRASE_FINGERPRINT=""
fi
export PASSPHRASE_FINGERPRINT
valid_run_id "$RUN_ID" || { echo "Некорректный RUN_ID: $RUN_ID" >&2; exit 1; }
if [[ -d /dev/shm && -w /dev/shm ]]; then
  LOCK_DIR="/dev/shm/openclaw-backup.lock"
else
  LOCK_DIR="/tmp/openclaw-backup.lock"
fi
META_DIR=$(mktemp -d /dev/shm/openclaw-backup.XXXXXX 2>/dev/null || mktemp -d /tmp/openclaw-backup.XXXXXX)
chmod 700 "$META_DIR"
LOG_FILE="${META_DIR}/backup.log"

# stdout и лог одновременно
exec > >(tee -a "$LOG_FILE") 2>&1


cleanup_stale_tmp() {
  local lock pid
  for lock in /dev/shm/openclaw-backup.lock /tmp/openclaw-backup.lock; do
    [[ -d "$lock" ]] || continue
    pid=$(cat "$lock/pid" 2>/dev/null || true)
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      die "Активный backup уже выполняется (PID $pid): $lock"
    fi
    log "Удаляю устаревший lock: $lock"
    rm -rf "$lock"
  done
  find /dev/shm /tmp -maxdepth 1 -type d -name 'openclaw-backup.*' -mmin +30 \
    -exec rm -rf {} + 2>/dev/null || true
  find /home/openclaw -maxdepth 1 -type f -name 'backup-openclaw-*.log' -mtime +7 \
    -delete 2>/dev/null || true
}

cleanup_stale_tmp
mkdir "$LOCK_DIR" 2>/dev/null || die "Не удалось создать lock: $LOCK_DIR"
echo $$ > "$LOCK_DIR/pid"

FROZEN_PGIDS=""
FROZEN_PIDS=""
WATCHDOG_PGIDS=""
WATCHDOG_PIDS=""
STOPPED_BY_US=0
QUIESCED=0
SQLITE_OK=0
SECRETS_MODE="manual"

gateway_pids() {
  ps -eo pid=,user=,args= 2>/dev/null \
    | awk -v u="$(id -un)" '$2==u && $0 ~ /openclaw-gateway/ {print $1}'
}

openclaw_process_tree() {
  ps -eo pid=,ppid=,pgid=,user=,stat=,args= 2>/dev/null \
    | awk -v u="$(id -un)" '
      $4==u {
        pid=$1; ppid=$2; pgid=$3; line=$0;
        parent[pid]=ppid; pg[pid]=pgid; args[pid]=line;
        if (line ~ /openclaw-gateway/ || line ~ /spawn-broker\/worker\.js/) {
          selected[pid]=1
        }
      }
      END {
        changed=1;
        while (changed) {
          changed=0;
          for (p in parent) {
            if (p in selected) continue;
            if (parent[p] in selected) { selected[p]=1; changed=1 }
          }
        }
        for (p in selected) print p, pg[p], args[p]
      }'
}

add_unique_word() {
  local var="$1" word="$2"
  case " ${!var:-} " in
    *" $word "*) ;;
    *) printf -v "$var" '%s %s' "${!var:-}" "$word" ;;
  esac
}

watchdog_process_info() {
  ps -eo pid=,pgid=,user=,args= 2>/dev/null \
    | awk -v u="$(id -un)" '$3==u && $0 ~ /gateway-watchdog\.sh/ {print $1, $2}'
}

freeze_gateway_watchdog() {
  local pid pgid mypgid
  mypgid=$(ps -o pgid= -p $$ | tr -d ' ')
  while read -r pid pgid; do
    [[ -n "$pid" ]] || continue
    log "Замораживаю gateway-watchdog PID=$pid PGID=$pgid"
    if [[ -n "$pgid" && "$pgid" != "$mypgid" ]]; then
      if kill -STOP -- "-$pgid" 2>/dev/null; then
        add_unique_word WATCHDOG_PGIDS "$pgid"
      else
        kill -STOP "$pid" 2>/dev/null || true
        add_unique_word WATCHDOG_PIDS "$pid"
      fi
    else
      kill -STOP "$pid" 2>/dev/null || true
      add_unique_word WATCHDOG_PIDS "$pid"
    fi
  done < <(watchdog_process_info)
}

active_writer_pids() {
  local pid stat fd target
  for pid in $(ps -eo pid=,user= 2>/dev/null | awk -v u="$(id -un)" '$2==u {print $1}'); do
    [[ "$pid" == "$$" ]] && continue
    stat=$(ps -o stat= -p "$pid" 2>/dev/null || true)
    [[ "$stat" == T* ]] && continue
    for fd in /proc/$pid/fd/*; do
      target=$(readlink "$fd" 2>/dev/null || true)
      case "$target" in
        "$OPENCLAW_HOME"/*) echo "$pid $stat $target" ;;
      esac
    done
  done
}

freeze_pid_or_group() {
  local pid="$1" pgid="$2" mypgid="$3"
  if [[ -n "$pgid" && "$pgid" != "$mypgid" ]]; then
    if kill -STOP -- "-$pgid" 2>/dev/null; then
      add_unique_word FROZEN_PGIDS "$pgid"
    else
      kill -STOP "$pid" 2>/dev/null || true
      add_unique_word FROZEN_PIDS "$pid"
    fi
  else
    kill -STOP "$pid" 2>/dev/null || true
    add_unique_word FROZEN_PIDS "$pid"
  fi
}

freeze_openclaw_tree() {
  local line pid pgid rest mypgid stat ok=1
  local -a tree=() pids=()
  mapfile -t tree < <(openclaw_process_tree)
  (( ${#tree[@]} > 0 )) || return 1

  mypgid=$(ps -o pgid= -p $$ | tr -d ' ')
  : > "$META_DIR/openclaw-processes.txt"
  for line in "${tree[@]}"; do
    read -r pid pgid rest <<< "$line"
    [[ -n "$pid" ]] || continue
    pids+=("$pid")
    printf '%s\n' "$line" >> "$META_DIR/openclaw-processes.txt"
    freeze_pid_or_group "$pid" "$pgid" "$mypgid"
  done

  for pid in "${pids[@]}"; do
    stat=$(ps -o stat= -p "$pid" 2>/dev/null || true)
    if [[ "$stat" != T* ]]; then
      warn "PID $pid не заморожен (stat=${stat:-gone})"
      ok=0
    fi
  done
  (( ok ))
}

freeze_extra_writers() {
  local pid stat target pgid mypgid
  mypgid=$(ps -o pgid= -p $$ | tr -d ' ')
  while read -r pid stat target; do
    [[ -n "$pid" ]] || continue
    pgid=$(ps -o pgid= -p "$pid" 2>/dev/null | tr -d ' ' || true)
    warn "Дополнительный писатель: PID=$pid STAT=$stat FILE=$target"
    freeze_pid_or_group "$pid" "$pgid" "$mypgid"
  done < <(active_writer_pids)
}

stop_or_freeze_openclaw() {
  (( STOP_OPENCLAW )) || { warn "Остановка OpenClaw отключена (--no-stop)."; return 0; }

  freeze_gateway_watchdog

  if [[ -z "$OPENCLAW_CMD" ]]; then
    warn "Команда openclaw не найдена — backup будет hot."
    return 0
  fi

  log "Пробую остановить OpenClaw..."

  # systemd --user — штатный способ: Gateway завершается gracefully и
  # освобождает SQLite. Без XDG_RUNTIME_DIR systemctl --user не работает,
  # поэтому передаём его явно (скрипт запущен от openclaw).
  local uid
  uid=$(id -u)
  if command -v systemctl >/dev/null 2>&1 \
     && XDG_RUNTIME_DIR="/run/user/${uid}" \
        DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/${uid}/bus" \
        systemctl --user stop openclaw-gateway.service >/dev/null 2>&1; then
    :
  elif command -v timeout >/dev/null 2>&1; then
    timeout 30 "$OPENCLAW_CMD" gateway stop --force >/dev/null 2>&1 || true
  else
    "$OPENCLAW_CMD" gateway stop --force >/dev/null 2>&1 || true
  fi
  local i
  for i in $(seq 1 30); do
    if [[ -z "$(openclaw_process_tree)" ]]; then
      STOPPED_BY_US=1
      log "OpenClaw остановлен штатно (ожидание ${i}x2s)."
      return 0
    fi
    sleep 2
  done

  warn "OpenClaw не остановился штатно — замораживаю Gateway и spawn-broker."
  FROZEN_PGIDS=""
  FROZEN_PIDS=""
  if freeze_openclaw_tree; then
    log "OpenClaw заморожен (PGID: ${FROZEN_PGIDS:-none}; PIDS: ${FROZEN_PIDS:-none})."
  else
    warn "Не удалось полностью заморозить дерево OpenClaw — backup будет hot."
  fi
}

cleanup() {
  local rc=$?
  trap - EXIT

  for pg in $FROZEN_PGIDS; do
    kill -CONT -- "-$pg" 2>/dev/null || true
  done
  for pid in $FROZEN_PIDS; do
    kill -CONT "$pid" 2>/dev/null || true
  done
  if (( STOPPED_BY_US )); then
    local uid
    uid=$(id -u)
    if XDG_RUNTIME_DIR="/run/user/${uid}" \
       DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/${uid}/bus" \
       systemctl --user start openclaw-gateway.service >/dev/null 2>&1; then
      log "OpenClaw запущен обратно (systemd --user)."
    elif [[ -n "$OPENCLAW_CMD" ]]; then
      "$OPENCLAW_CMD" gateway start >/dev/null 2>&1 \
        || warn "Не удалось запустить OpenClaw обратно."
    fi
  fi
  for wd in $WATCHDOG_PGIDS; do
    kill -CONT -- "-$wd" 2>/dev/null || true
  done
  for wd in $WATCHDOG_PIDS; do
    kill -CONT "$wd" 2>/dev/null || true
  done

  if [[ -s "$LOG_FILE" ]]; then
    "$RCLONE_BIN" rcat "${REMOTE_DIR}/logs/backup.log" \
      --retries 20 --low-level-retries 50 "${RCLONE_S3_FLAGS[@]}" < "$LOG_FILE" >/dev/null 2>&1 || true
  fi

  rm -rf "$META_DIR"
  rm -rf "$LOCK_DIR" 2>/dev/null || true
  find /dev/shm /tmp -maxdepth 1 -type d -name 'openclaw-backup.*' -mmin +30 \
    -exec rm -rf {} + 2>/dev/null || true
  exit "$rc"
}
trap cleanup EXIT

# --- S3 preflight: до остановки Gateway и многогигабайтной загрузки ---
if [[ "$ACTION" == "backup" ]]; then
  s3_preflight || die "S3 недоступен для записи — backup отменён до остановки Gateway."
fi

[[ -n "$(command -v timeout)" ]] || true

# --- preflight ---
log "RUN_ID: ${RUN_ID}"
log "Источник: ${OPENCLAW_HOME}"
log "Назначение: ${REMOTE_DIR}"
log "Размер: $(du -sh "$OPENCLAW_HOME" 2>/dev/null | awk '{print $1}')"
log "Свободно в /dev/shm: $(df -h /dev/shm | awk 'NR==2{print $4}')"

if ! "$RCLONE_BIN" lsf "${REMOTE_DIR}" --files-only --retries 5 --low-level-retries 10 \
     "${RCLONE_S3_FLAGS[@]}" >/dev/null 2>&1; then
  log "Remote-каталог пока отсутствует или пуст — это нормально для нового RUN_ID."
fi

# --- metadata/inventory/config/secrets ---
log "Собираю inventory, config и доступные секреты..."
python3 - "$OPENCLAW_HOME" "$META_DIR" "$RUN_ID" <<'PYMETA'
import json, os, sys
from pathlib import Path

home = Path(sys.argv[1])
meta = Path(sys.argv[2])
run_id = sys.argv[3]
(meta / "inventory").mkdir(parents=True, exist_ok=True)
(meta / "config").mkdir(parents=True, exist_ok=True)
(meta / "secrets").mkdir(parents=True, exist_ok=True)

# inventory
agents = []
for p in sorted((home / "agents").glob("*")):
    if p.is_dir():
        agents.append({"id": p.name, "path": str(p), "workspace": None})
plugins = [{"name": p.name, "path": str(p)} for p in sorted((home / "extensions").glob("*")) if p.is_dir()]
plugins += [{"name": p.name, "path": str(p)} for p in sorted((home / "plugins").glob("*")) if p.is_dir()]
skills = [{"name": p.name, "path": str(p)} for p in sorted((home / "skills").glob("*")) if p.is_dir()]

(meta / "inventory" / "agents.json").write_text(json.dumps(agents, indent=2) + "\n")
(meta / "inventory" / "plugins.json").write_text(json.dumps(plugins, indent=2) + "\n")
(meta / "inventory" / "skills.json").write_text(json.dumps(skills, indent=2) + "\n")

# config + best-effort includes
cfg = home / "openclaw.json"
cfg_dir = meta / "config"
copied = []
missing = []

def copy_file(src, rel=None):
    src = Path(src)
    if not src.is_file():
        missing.append(str(src)); return
    rel = Path(rel) if rel else Path(src.name)
    dst = cfg_dir / rel
    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_bytes(src.read_bytes())
    copied.append({"source": str(src), "archived": str(rel)})

def walk(x):
    if isinstance(x, dict):
        for k, v in x.items():
            if k in ("$include", "include", "includes"):
                vals = v if isinstance(v, list) else [v]
                for s in vals:
                    if isinstance(s, str):
                        p = Path(os.path.expanduser(s))
                        if not p.is_absolute():
                            p = (cfg.parent / p).resolve()
                        copy_file(p)
            walk(v)
    elif isinstance(x, list):
        for v in x:
            walk(v)

if cfg.is_file():
    copy_file(cfg, "openclaw.json")
    try:
        walk(json.loads(cfg.read_text()))
    except Exception as e:
        (meta / "config" / "CONFIG_WARNING.txt").write_text(f"Не удалось разобрать openclaw.json: {e}\n")
else:
    missing.append(str(cfg))

(meta / "config" / "manifest.json").write_text(json.dumps({"files": copied, "missing": missing}, indent=2) + "\n")

# --- source infrastructure profile (no secrets) ---
from urllib.parse import urlparse

def host_of(value):
    if not isinstance(value, str) or not value.strip():
        return None
    try:
        parsed = urlparse(value if "://" in value else "http://" + value)
        return parsed.hostname
    except Exception:
        return None

def split_hosts(value):
    return {h.strip() for h in (value or "").split(",") if h.strip()}

stale_hosts = split_hosts(os.environ.get("SOURCE_PLATFORM_HOSTS", "198.51.100.10"))
stale_proxy_hosts = split_hosts(os.environ.get("SOURCE_PLATFORM_PROXY_HOSTS", "198.51.100.20"))
openclaw_version = None
try:
    import subprocess
    cmd = os.environ.get("OPENCLAW_CMD", "openclaw")
    if cmd:
        proc = subprocess.run([cmd, "--version"], capture_output=True, text=True, timeout=15)
        if proc.returncode == 0:
            openclaw_version = (proc.stdout or proc.stderr).strip().splitlines()[0]
except Exception:
    openclaw_version = None

source_profile = {
    "schema": 1,
    "source_host": os.uname().nodename,
    "openclaw_version": openclaw_version,
    "openclaw_home": str(home),
    "gateway": {},
    "model_providers": [],
    "plugin_endpoints": [],
    "proxy_hosts": [],
    "mcp_servers": [],
    "policy": {
        "stale_platform_hosts": sorted(stale_hosts),
        "stale_proxy_hosts": sorted(stale_proxy_hosts),
    },
}

if cfg.is_file():
    try:
        cfg_doc = json.loads(cfg.read_text())
    except Exception:
        cfg_doc = {}

    gw = cfg_doc.get("gateway") or {}
    if isinstance(gw, dict):
        source_profile["gateway"] = {
            "mode": gw.get("mode"),
            "bind": gw.get("bind"),
            "port": gw.get("port"),
            "publicOrigin": gw.get("publicOrigin"),
            "allowedOrigins": ((gw.get("controlUi") or {}).get("allowedOrigins") or []),
            "trustedProxies": gw.get("trustedProxies") or [],
            "controlUiBasePath": (gw.get("controlUi") or {}).get("basePath"),
        }

    providers = ((cfg_doc.get("models") or {}).get("providers") or {})
    for pid, provider in sorted(providers.items()):
        if not isinstance(provider, dict):
            continue
        base_url = provider.get("baseUrl")
        host = host_of(base_url)
        if host in stale_hosts:
            classification = "platform_managed"
        elif host:
            classification = "external"
        else:
            classification = "independent"
        source_profile["model_providers"].append({
            "id": pid,
            "base_url": base_url,
            "base_url_host": host,
            "classification": classification,
        })

    plugin_entries = ((cfg_doc.get("plugins") or {}).get("entries") or {})
    for name, entry in sorted(plugin_entries.items()):
        if not isinstance(entry, dict):
            continue
        candidates = []
        def walk_urls(x, path=""):
            if isinstance(x, dict):
                for k, v in x.items():
                    if k == "baseUrl" and isinstance(v, str):
                        candidates.append((path + "/" + k, v))
                    walk_urls(v, path + "/" + k)
            elif isinstance(x, list):
                for i, v in enumerate(x):
                    walk_urls(v, path + f"/{i}")
        walk_urls(entry)
        for key_path, url in candidates:
            host = host_of(url)
            source_profile["plugin_endpoints"].append({
                "plugin": name,
                "path": key_path.lstrip("/"),
                "base_url": url,
                "base_url_host": host,
                "classification": "platform_managed" if host in stale_hosts else "external",
            })

    # Collect proxy hosts only from known proxy-bearing environment keys and channel config.
    proxy_candidates = []
    for key in ("WA_PROXY_URL", "HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY"):
        if os.environ.get(key):
            proxy_candidates.append((f"env:{key}", os.environ[key]))
    channels = cfg_doc.get("channels") or {}
    def walk_proxy(x, path=""):
        if isinstance(x, dict):
            for k, v in x.items():
                if k.lower() in ("proxy", "proxyurl", "proxy_url") and isinstance(v, str):
                    proxy_candidates.append((path + "/" + k, v))
                walk_proxy(v, path + "/" + k)
        elif isinstance(x, list):
            for i, v in enumerate(x):
                walk_proxy(v, path + f"/{i}")
    walk_proxy(channels)
    for path, value in proxy_candidates:
        host = host_of(value)
        source_profile["proxy_hosts"].append({
            "path": path,
            "host": host,
            "classification": "platform_proxy" if host in stale_proxy_hosts else "external_or_user",
        })

    mcp_servers = ((cfg_doc.get("mcp") or {}).get("servers") or {})
    for name, server in sorted(mcp_servers.items()):
        if not isinstance(server, dict):
            continue
        url = server.get("url")
        source_profile["mcp_servers"].append({
            "name": name,
            "transport": server.get("transport") or ("stdio" if server.get("command") else None),
            "url": url,
            "url_host": host_of(url),
            "command": server.get("command"),
            "classification": "ghostdesk" if name.lower() == "ghostdesk" else "user",
        })

(meta / "source-profile.json").write_text(json.dumps(source_profile, indent=2) + "\n")

# attempt to read known env files and gateway process env
secret_keys = (
    "OPENCLAW_", "CUSTOM_", "TELEGRAM_", "GROQ_", "OPENAI_", "ANTHROPIC_",
    "GOOGLE_", "SELECTEL_", "TODOIST_", "VOICENOTES_", "WEEEK_", "YOUTUBE_",
    "WA_PROXY_URL", "NODE_OPTIONS",
)
found = {}

for k, v in os.environ.items():
    if k.startswith(secret_keys):
        found[k] = v

env_files = ["/etc/openclaw-gateway.env", "/etc/openclaw-update.env"]
for ef in env_files:
    try:
        for line in Path(ef).read_text().splitlines():
            if "=" in line and not line.lstrip().startswith("#"):
                k, v = line.split("=", 1)
                if k.startswith(secret_keys):
                    found[k] = v
    except Exception:
        pass

# Gateway process environment
proc_root = Path("/proc")
for pid in (proc_root.iterdir() if proc_root.is_dir() else []):
    if not pid.name.isdigit():
        continue
    try:
        cmd = (pid / "cmdline").read_bytes().replace(b"\0", b" ").decode(errors="ignore")
        if "openclaw" not in cmd.lower() or "gateway" not in cmd.lower():
            continue
        env = (pid / "environ").read_bytes()
        for item in env.split(b"\0"):
            if b"=" not in item:
                continue
            k, v = item.split(b"=", 1)
            ks = k.decode(errors="ignore")
            if ks.startswith(secret_keys):
                found[ks] = v.decode(errors="ignore")
    except Exception:
        pass

if found:
    sec = meta / "secrets" / "openclaw-secrets.env"
    sec.write_text("".join(f"{k}={v}\n" for k, v in sorted(found.items())))
    sec.chmod(0o600)
    print("SECRET_KEYS=" + ",".join(sorted(found)))
    print("SECRETS=included")
else:
    print("SECRETS=manual")

print("INVENTORY_OK")
PYMETA

if [[ -s "$META_DIR/secrets/openclaw-secrets.env" ]]; then
  SECRETS_MODE="included"
fi

# --- stop / freeze ---
stop_or_freeze_openclaw

# --- SQLite snapshot ---
log "Создаю SQLite snapshot потоком, по одной базе..."
SQLITE_STATUS="not-attempted"
cat > "$META_DIR/sqlite_snapshot.py" <<'PYSQLITE'
import json, os, shutil, sqlite3, sys, tarfile, tempfile
from pathlib import Path
from urllib.parse import quote

src_root = Path(sys.argv[1])
manifest_path = Path(sys.argv[2])
tmp_base = Path(sys.argv[3])

def octet_length(v):
    if v is None:
        return None
    if isinstance(v, str):
        return len(v.encode("utf-8"))
    return len(v)

exclude_dirs = {"tmp", "cache", "logs", "plugin-skills", "plugin-runtime-deps"}
exclude_suffixes = (
    ".generation-lock.sqlite",
    ".generation-writer.sqlite",
    ".reindex-lock.sqlite",
)

def is_wanted(p):
    rel = p.relative_to(src_root)
    if any(part in exclude_dirs for part in rel.parts):
        return False
    if p.name.endswith(exclude_suffixes):
        return False
    return p.is_file()

dbs = sorted(p for p in src_root.rglob("*.sqlite") if is_wanted(p))
if not dbs:
    manifest_path.write_text(json.dumps({"databases": [], "status": "no-sqlite"}, indent=2) + "\n")
    print("NO_SQLITE", file=sys.stderr)
    raise SystemExit(0)

max_size = max(p.stat().st_size for p in dbs)
free = shutil.disk_usage(tmp_base).free
required = max_size * 2 + 64 * 1024 * 1024
if free < required:
    print(f"NOT_ENOUGH_TMP_SPACE free={free} required={required}", file=sys.stderr)
    raise SystemExit(3)

tmpdir = Path(tempfile.mkdtemp(prefix="openclaw-sqlite-", dir=str(tmp_base)))
rows = []
try:
    with tarfile.open(fileobj=sys.stdout.buffer, mode="w|") as tar:
        for src_path in dbs:
            rel = src_path.relative_to(src_root)
            print(f"OPENING {rel}", file=sys.stderr, flush=True)
            dst_path = tmpdir / rel
            dst_path.parent.mkdir(parents=True, exist_ok=True)
            uri = "file:" + quote(str(src_path)) + "?mode=ro"
            src = sqlite3.connect(uri, uri=True, timeout=30)
            dst = sqlite3.connect(str(dst_path))
            src.create_function("octet_length", 1, octet_length, deterministic=True)
            dst.create_function("octet_length", 1, octet_length, deterministic=True)
            try:
                src.backup(dst, pages=256, sleep=0.05)
            finally:
                dst.close()
                src.close()
            chk = sqlite3.connect(str(dst_path))
            chk.create_function("octet_length", 1, octet_length, deterministic=True)
            try:
                res = chk.execute("PRAGMA integrity_check").fetchone()[0]
            finally:
                chk.close()
            if res != "ok":
                raise RuntimeError(f"integrity_check failed: {rel}: {res}")
            tar.add(str(dst_path), arcname=str(rel))
            rows.append({"path": str(rel), "bytes": dst_path.stat().st_size, "integrity": res})
            print(f"{rel}: {res} ({dst_path.stat().st_size} bytes)", file=sys.stderr, flush=True)
            dst_path.unlink()
finally:
    shutil.rmtree(tmpdir, ignore_errors=True)

manifest_path.write_text(json.dumps({"status": "ok", "databases": rows}, indent=2) + "\n")
print("SQLITE_OK", file=sys.stderr)
PYSQLITE

if python3 "$META_DIR/sqlite_snapshot.py" "$OPENCLAW_HOME" "$META_DIR/sqlite-manifest.json" "${SQLITE_TMP_BASE:-/tmp}" \
   | gzip -c \
   | enc_stream \
   | "$RCLONE_BIN" rcat "${REMOTE_DIR}/sqlite/openclaw-sqlite.tar.gz${ENC_SUFFIX}" \
       --retries 20 --low-level-retries 50 "${RCLONE_S3_FLAGS[@]}" >/dev/null; then
  SQLITE_STATUS="ok"
  if [[ -s "$META_DIR/sqlite-manifest.json" ]]; then
    "$RCLONE_BIN" rcat "${REMOTE_DIR}/sqlite/sqlite-manifest.json" \
      --retries 20 --low-level-retries 50 "${RCLONE_S3_FLAGS[@]}" \
      < "$META_DIR/sqlite-manifest.json" >/dev/null || true
  fi
  log "SQLite snapshot загружен."
else
  rc=$?
  SQLITE_STATUS="snapshot-failed"
  "$RCLONE_BIN" deletefile "${REMOTE_DIR}/sqlite/openclaw-sqlite.tar.gz${ENC_SUFFIX}" \
    --retries 20 --low-level-retries 50 "${RCLONE_S3_FLAGS[@]}" >/dev/null 2>&1 || true
  warn "SQLite snapshot не создан (rc=${rc}, status=${SQLITE_STATUS})."
fi

# --- второй барьер: остальные писатели ---
freeze_extra_writers
QUIESCED=0
quiet=0
for i in $(seq 1 10); do
  if [[ -n "$(active_writer_pids)" ]]; then
    freeze_extra_writers
    quiet=0
  else
    quiet=$((quiet + 1))
  fi
  (( quiet >= 10 )) && break
  sleep 1
done
if (( quiet >= 10 )); then
  QUIESCED=1
  log "Проверка писателей: 10 секунд подряд активных процессов в .openclaw нет."
else
  warn "После заморозки остались активные писатели в .openclaw — backup будет hot."
  active_writer_pids | head -50 >&2
fi

# --- config snapshot ---
if [[ -d "$META_DIR/config" ]] && [[ -n "$(find "$META_DIR/config" -type f 2>/dev/null | head -1)" ]]; then
  if tar -C "$META_DIR/config" -cf - . | gzip -c \
     | enc_stream \
     | "$RCLONE_BIN" rcat "${REMOTE_DIR}/config/openclaw-config.tar.gz${ENC_SUFFIX}" \
         --retries 20 --low-level-retries 50 "${RCLONE_S3_FLAGS[@]}" >/dev/null; then
    log "Config snapshot загружен."
  else
    warn "Config snapshot не загружен."
  fi
fi

# --- secrets snapshot ---
if [[ -s "$META_DIR/secrets/openclaw-secrets.env" ]]; then
  if tar -C "$META_DIR/secrets" -cf - . | gzip -c \
     | enc_stream \
     | "$RCLONE_BIN" rcat "${REMOTE_DIR}/secrets/openclaw-secrets.tar.gz${ENC_SUFFIX}" \
         --retries 20 --low-level-retries 50 "${RCLONE_S3_FLAGS[@]}" >/dev/null; then
    log "Secrets snapshot загружен."
  else
    SECRETS_MODE="upload-failed"
    warn "Secrets snapshot не загружен."
  fi
fi

# --- home secrets (~/.secrets) ---
EXTRA_SECRETS_MODE="absent"
if [[ -d "$EXTRA_SECRETS_DIR" ]] && [[ -n "$(find "$EXTRA_SECRETS_DIR" -maxdepth 1 -type f 2>/dev/null | head -1)" ]]; then
  # Только имена файлов, без содержимого — для manifest.
  ( cd "$EXTRA_SECRETS_DIR" && find . -maxdepth 1 -type f -printf '%f\n' | sort ) \
    > "$META_DIR/secrets/home-secrets.list" 2>/dev/null || true

  if tar -C "$EXTRA_SECRETS_DIR" -cf - . | gzip -c \
     | enc_stream \
     | "$RCLONE_BIN" rcat "${REMOTE_DIR}/secrets/home-secrets.tar.gz${ENC_SUFFIX}" \
         --retries 20 --low-level-retries 50 "${RCLONE_S3_FLAGS[@]}" >/dev/null; then
    EXTRA_SECRETS_MODE="uploaded"
    log "Home secrets snapshot загружен ($(wc -l < "$META_DIR/secrets/home-secrets.list" 2>/dev/null || echo 0) файлов)."
  else
    EXTRA_SECRETS_MODE="upload-failed"
    warn "Home secrets snapshot не загружен."
  fi
else
  log "Home secrets: ${EXTRA_SECRETS_DIR} отсутствует или пуст — пропуск."
fi

# --- inventory upload ---
tar -C "$META_DIR/inventory" -cf - . \
| "$RCLONE_BIN" rcat "${REMOTE_DIR}/inventory/inventory.tar" \
    --retries 20 --low-level-retries 50 "${RCLONE_S3_FLAGS[@]}" >/dev/null || warn "Inventory не загружен."

# --- main chunks ---
cat > "$META_DIR/chunker.py" <<'PYCHUNK'
import hashlib, json, subprocess, sys
from datetime import datetime, timezone
from pathlib import Path

remote, chunk_bytes, run_id, rclone, manifest_path = sys.argv[1:6]
chunk_bytes = int(chunk_bytes)
rc_flags = sys.argv[6:]
p = subprocess.run([rclone, "lsf", remote, "--files-only",
                    "--retries", "20", "--low-level-retries", "50"] + rc_flags,
                   stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
existing = {x.strip() for x in p.stdout.splitlines() if x.strip()} if p.returncode == 0 else set()
parts, idx, total = [], 0, 0
stdin = sys.stdin.buffer

while True:
    name = f"part-{idx:03d}.bin"
    upload = name not in existing
    proc = None
    h = hashlib.sha256()
    written = 0
    remaining = chunk_bytes
    first = stdin.read(min(1024 * 1024, remaining))
    if not first:
        break
    if upload:
        proc = subprocess.Popen([rclone, "rcat", f"{remote}/{name}"] + rc_flags,
                                stdin=subprocess.PIPE,
                                stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL)
        proc.stdin.write(first)
    h.update(first); written += len(first); remaining -= len(first)
    while remaining > 0:
        block = stdin.read(min(1024 * 1024, remaining))
        if not block:
            break
        h.update(block); written += len(block); remaining -= len(block)
        if proc:
            proc.stdin.write(block)
    if proc:
        proc.stdin.close()
        rc = proc.wait()
        if rc != 0:
            print(f"ERROR: {name} rc={rc}", file=sys.stderr)
            sys.exit(1)
        print(f"UPLOADED {name} bytes={written}")
    else:
        print(f"SKIPPED  {name} bytes={written}")
    parts.append({"object": name, "bytes": written, "sha256": h.hexdigest(), "resumed": not upload})
    total += written
    idx += 1

Path(manifest_path).write_text(json.dumps({
    "run_id": run_id, "chunk_size": chunk_bytes, "total_encrypted_bytes": total, "chunks": parts
}, indent=2) + "\n")
rc = subprocess.run([rclone, "rcat", f"{remote}/chunks.json",
                     "--retries", "20", "--low-level-retries", "50"] + rc_flags,
                    input=Path(manifest_path).read_bytes(),
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL).returncode
if rc != 0:
    print("ERROR: chunks manifest upload failed", file=sys.stderr)
    sys.exit(1)
print(f"COMPLETE parts={len(parts)} encrypted_bytes={total}")
PYCHUNK

log "Потоковый backup .openclaw по частям ${CHUNK_SIZE}..."
RC_FLAGS=(
  --retries 30 --low-level-retries 100 --timeout 300s --contimeout 60s
  --s3-upload-cutoff 0 --s3-chunk-size 5M --s3-upload-concurrency 1
  --stats 30s --stats-one-line
  "${RCLONE_S3_FLAGS[@]}"
)

TAR_WARNING=0
set +e
tar -C "$OPENCLAW_HOME" -cf - \
  --exclude='./plugin-skills' \
  --exclude='./plugin-runtime-deps' \
  --exclude='./cache' \
  --exclude='./logs' \
  --exclude='./tmp' \
  --exclude='*/node_modules' \
  --exclude='./browser/*/Cache' \
  --exclude='./browser/*/Code Cache' \
  --exclude='./browser/*/GPUCache' \
  --exclude='*.sock' \
  --exclude='SingletonSocket' \
  --exclude='*.seal' \
  --exclude='./workspace/.openclaw/tmp' \
  . \
| gzip -c \
| enc_stream \
| python3 "$META_DIR/chunker.py" "${REMOTE_DIR}/chunks" "$(( ${CHUNK_SIZE%[Mm]} * 1024 * 1024 ))" "$RUN_ID" "$RCLONE_BIN" "$META_DIR/chunks.json" "${RC_FLAGS[@]}"
PIPE_RC=("${PIPESTATUS[@]}")
set -e
TAR_RC=${PIPE_RC[0]}
CHUNK_RC=${PIPE_RC[3]}
if (( CHUNK_RC != 0 )); then
  die "Chunker завершился с ошибкой (rc=${CHUNK_RC})"
fi
if (( TAR_RC > 1 )); then
  die "tar завершился с фатальной ошибкой (rc=${TAR_RC})"
fi
if (( TAR_RC == 1 )); then
  TAR_WARNING=1
  warn "tar сообщил об изменённых файлах; backup будет помечен как hot"
fi
if (( QUIESCED )) && (( ! TAR_WARNING )); then
  CONSISTENCY="cold"
else
  CONSISTENCY="hot"
fi

python3 - "$META_DIR/manifest.json" "$RUN_ID" "$S3_ENDPOINT" "$S3_BUCKET" "$S3_PREFIX" "$CHUNK_SIZE" "$CONSISTENCY" "$SQLITE_STATUS" "$SECRETS_MODE" "$META_DIR/chunks.json" "$META_DIR/config/manifest.json" "$TAR_WARNING" "$META_DIR/source-profile.json" "$EXTRA_SECRETS_MODE" "$PASSPHRASE_FINGERPRINT" "$ENCRYPTION_MODE" <<'PYMAN'
import json, sys
from datetime import datetime, timezone
from pathlib import Path

out, run_id, endpoint, bucket, prefix, chunk_size, consistency, sqlite, secrets_mode, chunks_file, config_manifest, tar_warning, source_profile_file, home_secrets_mode, passphrase_fp, enc_mode = sys.argv[1:]
doc = {
  "schema": 1,
  "run_id": run_id,
  "created_at": datetime.now(timezone.utc).isoformat(),
  "source": "/home/openclaw/.openclaw",
  "target": {"type": "s3", "endpoint": endpoint, "bucket": bucket, "prefix": prefix},
  "chunk_size": chunk_size,
  "consistency": consistency,
  "tar_warning": bool(int(tar_warning)),
  "sqlite_status": sqlite,
  "secrets": secrets_mode,
  "home_secrets": home_secrets_mode,
  "encryption": (
      {
          "mode": "aes",
          "cipher": "aes-256-cbc",
          "pbkdf2": True,
          "passphrase_fingerprint": passphrase_fp,
          "fingerprint_kdf": "pbkdf2-hmac-sha256/200000/16",
      }
      if enc_mode == "aes"
      else {"mode": "none", "warning": "архивы не зашифрованы"}
  ),
  "config_manifest": json.loads(Path(config_manifest).read_text()) if Path(config_manifest).is_file() else None,
  "source_profile": json.loads(Path(source_profile_file).read_text()) if Path(source_profile_file).is_file() else None,
  "chunks": json.loads(Path(chunks_file).read_text()),
  "excluded": ["./plugin-skills","./plugin-runtime-deps","./cache","./logs","./tmp","*/node_modules","./browser/*/Cache","./browser/*/Code Cache","./browser/*/GPUCache","./workspace/.openclaw/tmp","*.seal"],
}
Path(out).write_text(json.dumps(doc, indent=2) + "\n")
PYMAN

"$RCLONE_BIN" rcat "${REMOTE_DIR}/manifest.json" \
  --retries 20 --low-level-retries 50 "${RCLONE_S3_FLAGS[@]}" < "$META_DIR/manifest.json" >/dev/null

# --- required remote objects ---
REQUIRED_REMOTE_OBJECTS=(
  "manifest.json"
  "chunks/chunks.json"
  "sqlite/openclaw-sqlite.tar.gz${ENC_SUFFIX}"
  "config/openclaw-config.tar.gz${ENC_SUFFIX}"
)
missing_remote=()
for obj in "${REQUIRED_REMOTE_OBJECTS[@]}"; do
  if ! "$RCLONE_BIN" lsf "${REMOTE_DIR}/${obj}" --files-only \
       --retries 20 --low-level-retries 50 "${RCLONE_S3_FLAGS[@]}" 2>/dev/null | grep -q .; then
    missing_remote+=("$obj")
  fi
done
if (( ${#missing_remote[@]} > 0 )); then
  die "Backup неполный. Отсутствуют объекты: ${missing_remote[*]}"
fi

[[ "$ENCRYPTION_MODE" == "aes" ]] || warn "Бэкап НЕ зашифрован (BACKUP_ENCRYPTION=none)."

log "Backup завершён."
log "RUN_ID: ${RUN_ID}"
log "REMOTE: ${REMOTE_DIR}"
log "Consistency: ${CONSISTENCY}"
log "SQLite: ${SQLITE_STATUS}"
log "Secrets: ${SECRETS_MODE}"
log "Проверка: ${RCLONE_BIN} ls ${REMOTE_DIR}"
