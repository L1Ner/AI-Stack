#!/usr/bin/env bash
# Управление Redroid (Android в Docker) и приложениями через adb.
#   aistack android                     статус
#   aistack android install <файл|url>  установить APK или XAPK (url — скачает)
#   aistack android apps [фильтр]       список пакетов
#   aistack android launch <пакет>      запустить приложение
#   aistack android screenshot [файл]   скриншот
#   aistack android adb <аргументы>     произвольная команда adb

ANDROID_SERIAL="${ANDROID_SERIAL:-127.0.0.1:5555}"

and__adb() { adb -s "$ANDROID_SERIAL" "$@"; }

and_ready() {
  command -v adb >/dev/null 2>&1 || { echo "adb не установлен (apt-get install -y adb)" >&2; return 1; }
  docker inspect redroid --format '{{.State.Running}}' 2>/dev/null | grep -q true \
    || { echo "контейнер redroid не запущен (aistack services start redroid)" >&2; return 1; }
  adb connect "$ANDROID_SERIAL" >/dev/null 2>&1 || true
  local st
  st=$(and__adb get-state </dev/null 2>/dev/null | tr -d '\r' || true)
  [[ "$st" == "device" ]] || { echo "Android не готов (state: ${st:-нет})" >&2; return 1; }
}

android_status() {
  echo "Redroid (Android)"
  echo "──────────────────────────────────────────────────────"
  local st
  st=$(docker inspect redroid --format '{{.State.Status}}' 2>/dev/null || echo нет)
  echo "  контейнер: $st · автозапуск: $(docker inspect redroid --format '{{.HostConfig.RestartPolicy.Name}}' 2>/dev/null || echo —)"
  if [[ "$st" != "running" ]]; then
    echo "  запустить: aistack services start redroid"
    return 0
  fi
  command -v adb >/dev/null 2>&1 || { echo "  adb не установлен"; return 0; }
  adb connect "$ANDROID_SERIAL" >/dev/null 2>&1 || true
  local state; state=$(and__adb get-state 2>/dev/null | tr -d '\r' || true)
  if [[ "$state" != "device" ]]; then
    echo "  adb: ${state:-нет соединения} ($ANDROID_SERIAL)"
    return 0
  fi
  local rel boot pkgs
  rel=$(and__adb shell getprop ro.build.version.release </dev/null 2>/dev/null | tr -d '\r' || true)
  boot=$(and__adb shell getprop sys.boot_completed </dev/null 2>/dev/null | tr -d '\r' || true)
  pkgs=$(and__adb shell pm list packages </dev/null 2>/dev/null | wc -l | tr -d ' ')
  echo "  adb: $ANDROID_SERIAL · Android $rel (boot=$boot) · пакетов: $pkgs"
  echo "  память: $(docker stats --no-stream --format '{{.MemUsage}}' redroid 2>/dev/null | head -1)"
  echo "  команды: aistack android install <apk|url> · apps · launch <пакет> · screenshot · adb …"
}

android_install() {
  local src="${1:-}"
  [[ -n "$src" ]] || { echo "использование: aistack android install <файл.apk|url>" >&2; return 1; }
  and_ready || return 1
  local f="$src" tmp=""
  if [[ "$src" =~ ^https?:// ]]; then
    tmp=$(mktemp -d)
    f="$tmp/$(basename "${src%%\?*}")"
    echo "→ скачиваю: $src"
    curl -fsSL -A "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36" -o "$f" "$src" \
      || { echo "✗ не удалось скачать" >&2; rm -rf "$tmp"; return 1; }
  fi
  [[ -f "$f" ]] || { echo "файл не найден: $f" >&2; return 1; }
  local rc=0
  if unzip -l "$f" 2>/dev/null | grep -qE '\.apk$'; then
    local d; d=$(mktemp -d)
    unzip -q "$f" -d "$d" || { echo "✗ не удалось распаковать XAPK" >&2; rm -rf "$d" "$tmp"; return 1; }
    local -a apks=()
    local a
    while IFS= read -r a; do apks+=("$a"); done < <(find "$d" -maxdepth 1 -name '*.apk' | sort)
    echo "→ установка XAPK: ${#apks[@]} apk (base + splits)"
    and__adb install-multiple -r "${apks[@]}" </dev/null 2>&1 | tail -3
    rc=${PIPESTATUS[0]}
    rm -rf "$d"
  else
    echo "→ установка APK: $(basename "$f")"
    and__adb install -r "$f" </dev/null 2>&1 | tail -3
    rc=${PIPESTATUS[0]}
  fi
  [[ -n "$tmp" ]] && rm -rf "$tmp"
  return $rc
}

android_apps() {
  and_ready || return 1
  local filter="${1:-}"
  and__adb shell pm list packages </dev/null 2>/dev/null | tr -d '\r' | sed 's/^package://' \
    | grep -i -- "$filter" | sort | head -100
}

android_launch() {
  local pkg="${1:-}"
  [[ -n "$pkg" ]] || { echo "использование: aistack android launch <пакет>" >&2; return 1; }
  and_ready || return 1
  local act
  act=$(and__adb shell cmd package resolve-activity --brief "$pkg" </dev/null 2>/dev/null | tr -d '\r' | tail -1)
  if [[ "$act" != */* ]]; then
    echo "не найдена launcher-активность у $pkg" >&2; return 1
  fi
  and__adb shell am start -n "$act" </dev/null 2>&1 | tail -2
}

android_screenshot() {
  local out="${1:-android-$(date +%Y%m%d-%H%M%S).png}"
  and_ready || return 1
  and__adb exec-out screencap -p </dev/null > "$out" 2>/dev/null || { echo "✗ не удалось снять скриншот" >&2; return 1; }
  [[ -s "$out" ]] || { echo "✗ пустой скриншот" >&2; return 1; }
  echo "✓ скриншот: $out ($(du -h "$out" | cut -f1))"
}



# Обход бага lmkd на ядре 7.0 (Android 15): lmkd зацикливается на
# `epoll_wait failed (errno=22)` (PSI-монитор) и грузит CPU, из-за чего
# system_server виснет на LmkdConnection.waitForConnection → Watchdog kill.
# Отключаем PSI через persist-свойство (применяется после перезапуска Android).
android_lmkd_fix() {
  command -v adb >/dev/null 2>&1 || return 0
  local v
  v=$(timeout 8 adb -s "$ANDROID_SERIAL" shell getprop persist.device_config.lmkd_native.use_psi </dev/null 2>/dev/null | tr -d '\r' || true)
  [[ "$v" == "false" ]] && return 0
  if timeout 8 adb -s "$ANDROID_SERIAL" shell setprop persist.device_config.lmkd_native.use_psi false </dev/null >/dev/null 2>&1; then
    echo "  ✓ lmkd: use_psi=false (применится после перезапуска Android)"
    return 0
  fi
  return 1
}

# Перезапуск контейнера Redroid и ожидание загрузки Android.
android_restart() {
  command -v docker >/dev/null 2>&1 || { echo "docker не установлен" >&2; return 1; }
  docker inspect redroid >/dev/null 2>&1 || { echo "контейнер redroid не найден" >&2; return 1; }
  # фикс lmkd (use_psi=false) до перезапуска, чтобы применился сразу после загрузки
  adb connect 127.0.0.1:5555 >/dev/null 2>&1 || true
  android_lmkd_fix >/dev/null 2>&1 || true
  echo "→ перезапускаю redroid…"
  docker restart redroid >/dev/null 2>&1 || { echo "✗ не удалось перезапустить" >&2; return 1; }
  adb start-server >/dev/null 2>&1 || true
  local i b=""
  for i in $(seq 1 60); do
    adb connect 127.0.0.1:5555 >/dev/null 2>&1 || true
    b=$(timeout 8 adb -s 127.0.0.1:5555 shell getprop sys.boot_completed </dev/null 2>/dev/null | tr -d '\r' || true)
    [[ "$b" == "1" ]] && break
    sleep 2
  done
  if [[ "$b" == "1" ]]; then
    android_lmkd_fix || true
    echo "✓ redroid перезапущен, Android загружен (boot_completed=1)"
    return 0
  fi
  echo "⚠ redroid перезапущен, но boot_completed не дождались (120 с)" >&2
  return 1
}

# Доступ агента (пользователь openclaw) к статусу/перезапуску Redroid через sudo.
#   aistack android agent-access on|off|status
ANDROID_AGENT_WRAPPER=/usr/local/sbin/aistack-redroid
ANDROID_AGENT_SUDOERS=/etc/sudoers.d/aistack-openclaw-android

android_agent_access() {
  local act="${1:-status}"
  case "$act" in
    on)
      install -d -m 755 /usr/local/sbin
      cat > "$ANDROID_AGENT_WRAPPER" <<'WRAP'
#!/usr/bin/env bash
# AI-Stack: узкий враппер для openclaw (только status/restart Redroid).
set -euo pipefail
case "${1:-status}" in
  status)  exec /usr/local/bin/aistack android ;;
  restart) exec /usr/local/bin/aistack android restart ;;
  *) echo "использование: aistack-redroid status|restart" >&2; exit 2 ;;
esac
WRAP
      chmod 755 "$ANDROID_AGENT_WRAPPER"
      cat > "$ANDROID_AGENT_SUDOERS" <<'SUDO'
# AI-Stack: пользователь openclaw может смотреть статус и перезапускать Redroid
openclaw ALL=(root) NOPASSWD: /usr/local/sbin/aistack-redroid status, /usr/local/sbin/aistack-redroid restart
SUDO
      chmod 440 "$ANDROID_AGENT_SUDOERS"
      if command -v visudo >/dev/null 2>&1; then
        visudo -cf "$ANDROID_AGENT_SUDOERS" >/dev/null 2>&1 || { echo "✗ ошибка в sudoers" >&2; rm -f "$ANDROID_AGENT_SUDOERS"; return 1; }
      fi
      echo "✓ openclaw может: sudo -n aistack-redroid status | restart"
      ;;
    off)
      rm -f "$ANDROID_AGENT_SUDOERS" "$ANDROID_AGENT_WRAPPER"
      echo "✓ доступ openclaw к Redroid отключён"
      ;;
    status|"")
      if [[ -f "$ANDROID_AGENT_SUDOERS" && -x "$ANDROID_AGENT_WRAPPER" ]]; then
        echo "✓ доступ openclaw включён: $ANDROID_AGENT_WRAPPER"
        if id -u openclaw >/dev/null 2>&1; then
          if runuser -u openclaw -- sudo -n /usr/local/sbin/aistack-redroid status >/dev/null 2>&1; then
            echo "  проверка: sudo -n aistack-redroid status — работает"
          else
            echo "  проверка: sudo -n aistack-redroid status — НЕ работает"
          fi
        fi
      else
        echo "доступ openclaw к Redroid не настроен (включить: aistack android agent-access on)"
        return 1
      fi
      ;;
    *) echo "использование: aistack android agent-access on|off|status" >&2; return 1 ;;
  esac
}

android_cmd() {
  local sub="${1:-status}"; shift || true
  case "$sub" in
    status|"")       android_status ;;
    install)         android_install "$@" ;;
    apps)            android_apps "$@" ;;
    launch|start)    android_launch "$@" ;;
    restart)         android_restart ;;
    agent-access)    android_agent_access "$@" ;;
    screenshot|shot) android_screenshot "$@" ;;
    adb)             and__adb "$@" ;;
    *)               android_status ;;
  esac
}
