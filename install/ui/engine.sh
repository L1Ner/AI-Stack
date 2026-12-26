#!/usr/bin/env bash
# Движок задач: выбор из дерева, зависимости, параллельность, ошибки.
set -Eeuo pipefail
mkdir -p /tmp/aistack-engine 2>/dev/null || true

# значение из простого YAML: всё после первого ": " (не режет URL по "://")
yaml_val() {  # yaml_val <файл> <ключ>
  local f="$1" k="$2"
  [[ -r "$f" ]] || return 1
  sed -n "s/^[[:space:]]*${k}:[[:space:]]*//p" "$f" 2>/dev/null | head -1 | sed 's/^"//; s/"$//'
}
oc_env_put() {
  local f=/home/openclaw/.openclaw/gateway.systemd.env
  mkdir -p "$(dirname "$f")"
  touch "$f"
  grep -q "^$1=" "$f" 2>/dev/null && sed_i "s|^$1=.*|$1=$2|" "$f" || printf '%s=%s\n' "$1" "$2" >> "$f"
  chown openclaw:openclaw "$f" 2>/dev/null || true
  chmod 600 "$f" 2>/dev/null || true
}

oc() {
  cd /home/openclaw 2>/dev/null || true
  local u; u=$(id -u openclaw 2>/dev/null || echo 1000)
  runuser -u openclaw -- env \
    HOME=/home/openclaw USER=openclaw LOGNAME=openclaw \
    XDG_RUNTIME_DIR=/run/user/$u \
    DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$u/bus \
    PATH=/opt/openclaw/bin:/opt/openclaw/tools/node/bin:/usr/local/bin:/usr/bin:/bin \
    openclaw "$@"
}

load_secrets() {
  if [[ ! -r /etc/aistack/secrets.yaml ]]; then
    echo "$(date -Is) ⚠ нет /etc/aistack/secrets.yaml — секреты не загружены" >> /tmp/aistack-engine/engine.log 2>/dev/null || true
    # на чистом сервере секретов ещё нет — это нормально, не трогаем status
    return 0
  fi
  local f=/etc/aistack/secrets.yaml
  [[ -r "$f" ]] || return 0
  local k v
  while IFS=':' read -r k v; do
    k=$(echo "$k" | tr -d ' "'); v=$(echo "$v" | tr -d ' "')
    [[ -z "$k" || "$k" == \#* ]] && continue
    [[ -z "${!k:-}" ]] && export "$k=$v"
  done < "$f"
}
# если интерфейс оставил список в профиле — берём его
if [[ ! -s /tmp/aistack-engine/selected && -r /etc/aistack/profile.yaml ]]; then
  awk '/^services:/{f=1;next} /^[a-zA-Z]/{f=0} f && /^[[:space:]]*- /{gsub(/^[[:space:]]*- /,"");print}' \
    /etc/aistack/profile.yaml | tr '\n' ' ' > /tmp/aistack-engine/selected 2>/dev/null || true
fi


if [[ ! -s /tmp/aistack-engine/selected ]]; then
  echo "$(date -Is) ⚠ список задач пуст — нечего устанавливать" >> /tmp/aistack-engine/engine.log 2>/dev/null || true
  printf '⚠ Нечего устанавливать: выберите сервисы в интерфейсе\n' > /tmp/aistack-engine/status 2>/dev/null || true
  exit 0
fi
load_secrets
DRY=0; [[ "${1:-}" == "--dry-run" ]] && DRY=1
STATE="${STATE:-/tmp/aistack-engine}"; mkdir -p "$STATE"
# один движок на сервер
exec 9>/run/aistack-engine.lock
if ! flock -n 9; then
  echo "Установка уже идёт (держится другим процессом)." >&2
  exit 0
fi
LOG="$STATE/engine.log"; STATUS="$STATE/status"; DONE="$STATE/done"
PROG="$STATE/progress"; APTLOG="$STATE/apt.log"; : > "$APTLOG"; ERRS="$STATE/errors"; SKIP="$STATE/skipped"; STOP="$STATE/stopped"
SEL="$STATE/selected"; QUEUE="$STATE/queue"; RUNNING="$STATE/running"; : > "$QUEUE"; : > "$RUNNING"
: > "$LOG"; : > "$DONE"; : > "$STATUS"; : > "$ERRS"; : > "$SKIP"; : > "$STOP"

log() { echo "[$(date +%H:%M:%S)] $*" >> "$LOG"; }
status() { echo "$1" >> "$STATUS"; }
is_done() { grep -qx "$1" "$DONE" 2>/dev/null; }
is_bad() { grep -qx "$1" "$ERRS" "$SKIP" 2>/dev/null; }
# базовые задачи выполняются всегда; остальные — если выбраны или нужны как зависимость
# нужна ли задача: выбрана сама, либо является транзитивной зависимостью выбранной
want() {
  local target="$1"
  case "$target" in packages|harden|edge) return 0 ;; esac
  [[ ! -s "$SEL" ]] && return 0
  grep -qx "$target" "$SEL" && return 0

  # обход в ширину по графу зависимостей от выбранных задач
  local -a queue=() seen=() deps_of
  local cur n d x
  while IFS= read -r n; do queue+=("$n"); done < "$SEL"
  while (( ${#queue[@]} > 0 )); do
    cur="${queue[0]}"; queue=("${queue[@]:1}")
    [[ " ${seen[*]} " == *" $cur "* ]] && continue
    seen+=("$cur")
    deps_of=""
    for n in "${TASKS[@]}"; do
      case "$n" in
        "$cur|"*) deps_of="${n#*|}"; deps_of="${deps_of%%|*}"; break ;;
      esac
    done
    IFS=',' read -ra deps_arr <<<"$deps_of"
    for x in "${deps_arr[@]}"; do
      [[ -z "$x" ]] && continue
      [[ "$x" == "$target" ]] && return 0
      queue+=("$x")
    done
  done
  return 1
}

# имя | зависимости | критично | описание
TASKS=(
 "packages||1|Базовые пакеты"
 "upgrade|packages|0|Полное обновление системы"
 "harden|packages|1|SSH и firewall"
 "edge|packages|1|Edge"
 "openclaw|packages|1|OpenClaw"
 "wpp|edge|1|Web Panel Proxy"
 "docker|harden,edge|0|Docker"
 "hermes|docker|0|Hermes Agent (второй агент)"
 "agent-browser|openclaw|0|Рабочее окружение агента"
 "models|openclaw|0|Провайдеры и модели"
 "memory|models|0|Память"
 "channels|openclaw|0|Каналы Telegram"
 "ollama|packages|0|Ollama (локальные модели)"
 "ghostdesk|docker|0|GhostDesk (рабочий стол)"
 "redroid|docker|0|Redroid (Android 15 + GApps + NDK)"
 "mcp-android|redroid|0|MCP Android в OpenClaw"
 "ws-scrcpy|redroid|0|Веб-просмотр Android (ws-scrcpy)"
 "mcp-ghostdesk|ghostdesk|0|MCP GhostDesk в OpenClaw"
 "searxng|docker|0|SearXNG (веб-поиск)"
 "tts|openclaw|0|Синтез речи (TTS)"
 "stt|openclaw|0|Распознавание речи"
 "web-search|openclaw|0|Веб-поиск агента"
 "n8n|docker|0|N8N"
 "backup|harden|0|Резервное копирование"
 "restore|backup|0|Восстановление из бэкапа"
 "verify|packages|0|Проверка"
)
echo "0/${#TASKS[@]}" > "$PROG"

task_cmd() {
  if (( DRY )); then log "[dry-run] $1: команды не выполняются"; sleep 0.3; return 0; fi
  case "$1" in
    packages)
      export DEBIAN_FRONTEND=noninteractive
      # ── проверка свободного места ───────────────────────────────────
      local free_gb
      free_gb=$(df -BG --output=avail / 2>/dev/null | tail -1 | tr -dc '0-9')
      free_gb=${free_gb:-0}
      if (( free_gb < 8 )); then
        log "✗ мало места: ${free_gb} ГБ свободно, нужно минимум 8 ГБ"
        log "  освободите место и повторите установку"
        return 1
      elif (( free_gb < 15 )); then
        log "⚠ свободно ${free_gb} ГБ — может не хватить для Docker-образов"
      else
        log "место: ${free_gb} ГБ свободно"
      fi
      # если прошлая установка была прервана — dpkg блокирует всё
      if dpkg --audit 2>/dev/null | grep -q .; then
        log "⚠ dpkg в незавершённом состоянии — восстанавливаю"
        DEBIAN_FRONTEND=noninteractive dpkg --configure -a >>"$APTLOG" 2>&1 || true
      fi
      apt-get update -qq >>"$APTLOG" 2>&1
      # gum первым — чтобы поля ввода заработали как можно раньше
      if ! command -v gum >/dev/null 2>&1; then
        curl -sSL https://github.com/charmbracelet/gum/releases/latest/download/gum_2.0.2_Linux_x86_64.tar.gz -o /tmp/gum.tgz >>"$LOG" 2>&1 \
          && (cd /tmp && rm -rf gx && mkdir gx && tar xzf gum.tgz -C gx && find gx -type f -name gum -exec install -m0755 {} /usr/local/bin/gum \;) >>"$LOG" 2>&1 \
          && log "gum установлен: $(gum --version 2>/dev/null)"
      fi
      apt-get install -y -qq curl wget git jq ufw fail2ban ca-certificates gnupg lsb-release unzip chrony >>"$APTLOG" 2>&1
      log "пакеты установлены: $(dpkg -l curl jq ufw fail2ban 2>/dev/null | awk '/^ii/{print $2}' | tr '\n' ' ')"

      # ── синхронизация времени (chrony) ───────────────────────────────
      if command -v chronyd >/dev/null 2>&1 || command -v chrony >/dev/null 2>&1; then
        systemctl enable --now chrony >>"$LOG" 2>&1 || true
        sleep 2
        if timedatectl show -p NTPSynchronized --value 2>/dev/null | grep -q yes; then
          log "✓ время синхронизировано (chrony)"
        else
          log "⚠ время пока не синхронизировано — chrony запущен, нужно несколько минут"
        fi
      fi

      # ── apt pinning: вендорские репозитории важнее дистрибутива ─────
      local _pref=""
      for _pref in "$(dirname "${BASH_SOURCE[0]}")/../system/apt-preferences-aistack" \
                   /opt/aistack/install/system/apt-preferences-aistack \
                   /root/ui/system/apt-preferences-aistack; do
        [[ -r "$_pref" ]] && break; _pref=""
      done
      if [[ -n "$_pref" ]]; then
        install -m0644 "$_pref" /etc/apt/preferences.d/aistack \
          && log "✓ apt pinning применён (caddy, docker-ce, nodejs)" \
          || log "⚠ apt pinning не применён"
      else
        log "⚠ файл apt pinning не найден — пропускаю"
      fi
      # ── отключение пароля SSH (после проверки ключа) ───────────────
      # ВАЖНО: sshd берёт ПЕРВОЕ встреченное значение, поэтому файл должен
      # идти раньше cloud-init (50-cloud-init.conf) — используем префикс 00-
      local keys_ok=0
      for f in /root/.ssh/authorized_keys /home/*/.ssh/authorized_keys; do
        [[ -s "$f" ]] && (( $(grep -c . "$f" 2>/dev/null || echo 0) > 0 )) && keys_ok=1
      done
      if (( keys_ok == 1 )); then
        local sshd_dir=/etc/ssh/sshd_config.d
        mkdir -p "$sshd_dir"
        printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\n' > "$sshd_dir/00-aistack.conf"
        rm -f "$sshd_dir/99-aistack.conf"
        if sshd -t 2>/dev/null; then
          systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null || true
          if sshd -T 2>/dev/null | grep -qi '^passwordauthentication no'; then
            log "✓ вход по паролю отключён (проверено sshd -T)"
          else
            log "⚠ пароль всё ещё включён — конфликт с cloud-init, нужен ручной разбор"
          fi
        else
          rm -f "$sshd_dir/00-aistack.conf"
          log "⚠ конфиг sshd не прошёл проверку — пароль оставлен"
        fi
      else
        log "⚠ нет authorized_keys — пароль SSH не отключаю (риск потерять доступ)"
      fi

      # ── swap ────────────────────────────────────────────────────────
      if ! swapon --show 2>/dev/null | grep -q .; then
        local mem_mb sz_mb
        mem_mb=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)
        if   (( mem_mb <= 2048 )); then sz_mb=2048
        elif (( mem_mb <= 4096 )); then sz_mb=4096
        else                            sz_mb=4096
        fi
        log "→ swap нет, создаю ${sz_mb} МБ…"
        if fallocate -l "${sz_mb}M" /swapfile >>"$LOG" 2>&1 \
           && chmod 600 /swapfile \
           && mkswap /swapfile >>"$LOG" 2>&1 \
           && swapon /swapfile >>"$LOG" 2>&1; then
          grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
          echo 'vm.swappiness=10' > /etc/sysctl.d/99-aistack.conf
          sysctl -q vm.swappiness=10 2>/dev/null || true
          log "✓ swap ${sz_mb} МБ создан (swappiness=10)"
        else
          log "⚠ swap создать не удалось — причина в логе"
        fi
      else
        log "swap уже есть: $(swapon --show=SIZE --noheadings 2>/dev/null | head -1 | tr -d ' ')"
      fi ;;

    upgrade)
      export DEBIAN_FRONTEND=noninteractive
      log "→ обновляю систему…"
      set +e
      apt-get upgrade -y -qq >>"$APTLOG" 2>&1
      local rc=$?
      set -e
      if (( rc == 0 )); then log "✓ система обновлена"
      else log "⚠ обновление не удалось (код $rc) — причина в apt.log"; fi
      [[ -f /var/run/reboot-required ]] && log "⚠ требуется перезагрузка"
      # после пакетов доступен curl — дописываем страну и сеть в диагностику
      local c n
      c=$(curl -sS --max-time 5 https://ipinfo.io/country 2>/dev/null || echo "?")
      n=$(curl -sS -o /dev/null --max-time 5 https://github.com 2>/dev/null && echo "ok" || echo "нет")
      log "диагностика: страна $c · сеть $n" ;;
    harden)
      oc security audit --fix >>"$LOG" 2>&1 && log "security audit --fix: применён" || log "⚠ security audit --fix не прошёл"
      ufw --force reset >>"$LOG" 2>&1
      ufw default deny incoming >>"$LOG" 2>&1
      ufw default allow outgoing >>"$LOG" 2>&1
      ufw allow 22/tcp >>"$LOG" 2>&1
      ufw allow 80/tcp >>"$LOG" 2>&1
      ufw allow 443/tcp >>"$LOG" 2>&1
      ufw --force enable >>"$LOG" 2>&1
      systemctl enable --now fail2ban >>"$LOG" 2>&1
      log "ufw: $(ufw status | head -1), fail2ban: $(systemctl is-active fail2ban)" ;;
    edge)
      if ! command -v caddy >/dev/null 2>&1; then
        apt-get install -y -qq caddy >>"$APTLOG" 2>&1
      fi
      systemctl enable --now caddy >>"$LOG" 2>&1
      # admin API только на unix-сокете (недоступен другим пользователям)
      mkdir -p /etc/systemd/system/caddy.service.d
      if [[ ! -f /etc/systemd/system/caddy.service.d/10-admin-socket.conf ]]; then
        cat > /etc/systemd/system/caddy.service.d/10-admin-socket.conf <<'CADDYADMIN'
[Service]
RuntimeDirectory=caddy
RuntimeDirectoryMode=0700
ExecReload=/usr/bin/caddy reload --config /etc/caddy/Caddyfile --force --address unix//run/caddy/admin.sock
CADDYADMIN
        systemctl daemon-reload >>"$LOG" 2>&1 || true
      fi
      if ! command -v caddy >/dev/null 2>&1; then
        log "✗ caddy не установлен — причина в apt.log"; return 1
      fi
      log "caddy: $(caddy version 2>/dev/null | head -1), служба: $(systemctl is-active caddy)"
      # синхронизируем Caddyfile с web.yaml (если он есть)
      if [[ -r /etc/aistack/web.yaml ]]; then
        local wy=/etc/aistack/web.yaml cf=/etc/caddy/Caddyfile tmp svc host port n=0 _em _ba=basic_auth _cv
        # Caddy < 2.8: директива basicauth; >= 2.8: basic_auth
        _cv=$(caddy version 2>/dev/null | head -1 || true)
        if [[ "$_cv" =~ ^v2\.([0-9]+)\. ]]; then
          (( BASH_REMATCH[1] < 8 )) && _ba=basicauth
        fi
        # временный файл должен иметь расширение .caddyfile, иначе Caddy парсит его как JSON
        tmp=$(mktemp --suffix=.caddyfile)
        _em=$(awk -F': *' '/acme_email/{print $2;exit}' /etc/aistack/profile.yaml 2>/dev/null | tr -d '\"')
        { echo "{"; echo "admin unix//run/caddy/admin.sock"; [[ -n "$_em" ]] && echo "email $_em"; echo "}"; echo
          while IFS=':' read -r svc host; do
            svc=$(echo "$svc" | tr -d ' '); host=$(echo "$host" | tr -d ' "')
            [[ -z "$svc" || "$svc" == hosts || "$svc" == web || -z "$host" ]] && continue
            case "$svc" in
              openclaw) port=18789 ;;
              n8n) port=5678 ;;
              wpp) port=8080 ;;
              searxng) port=8888 ;;
              hermes) port=9119 ;;
              ghostdesk) port=6080 ;;
              android|ws-scrcpy) port=8000 ;;
              *) continue ;;
            esac
            echo "$host {"
            echo "encode zstd gzip"
            # GhostDesk отдаёт noVNC по HTTPS с самоподписанным сертификатом
            if [[ "$svc" == "ghostdesk" ]]; then
              local _gp; _gp=$(yaml_val /etc/aistack/secrets.yaml GHOSTDESK_VNC_PASSWORD)
              if [[ -n "$_gp" ]]; then
                echo "$_ba {"
                echo "desk $(caddy hash-password --plaintext "$_gp" 2>/dev/null)"
                echo "}"
              fi
              # внутри контейнера noVNC по http — Caddy даёт HTTPS снаружи.
              # header_up допустим только внутри блока reverse_proxy.
              echo "reverse_proxy 127.0.0.1:6080 {"
              echo "header_up X-Forwarded-For {remote_host}"
              echo "header_up X-Real-IP {remote_host}"
              echo "}"
            elif [[ "$svc" == "android" || "$svc" == "ws-scrcpy" ]]; then
              # ws-scrcpy (веб-просмотр Redroid) — за basic_auth
              local _ap; _ap=$(yaml_val /etc/aistack/secrets.yaml ANDROID_WEB_PASSWORD)
              if [[ -n "$_ap" ]]; then
                echo "$_ba {"
                echo "android $(caddy hash-password --plaintext "$_ap" 2>/dev/null)"
                echo "}"
              fi
              echo "reverse_proxy 127.0.0.1:8000"
            else
              echo "reverse_proxy 127.0.0.1:$port"
            fi
            echo "}"; echo; n=$((n+1))
          done < "$wy"; } > "$tmp"
        if caddy validate --adapter caddyfile --config "$tmp" >>"$LOG" 2>&1; then
          [[ -f "$cf" ]] && cp "$cf" "$cf.bak.$(date +%s)" 2>/dev/null || true
          mv "$tmp" "$cf"
          # Caddy читает файл от пользователя caddy — права должны это позволять
          chown root:caddy "$cf" 2>/dev/null || true
          chmod 640 "$cf"
          systemctl reload caddy >>"$LOG" 2>&1 || true
          log "✓ Caddyfile синхронизирован: $n домен(ов)"
        else
          rm -f "$tmp"; log "⚠ Caddyfile из web.yaml не прошёл валидацию"
        fi
      fi ;;
    openclaw)
      id -u openclaw >/dev/null 2>&1 || useradd -m -s /bin/bash openclaw >>"$LOG" 2>&1
      if ! command -v openclaw >/dev/null 2>&1 && [[ ! -x /opt/openclaw/bin/openclaw ]]; then
        curl -fsSL https://openclaw.ai/install.sh -o /tmp/oc-install.sh >>"$LOG" 2>&1
        bash /tmp/oc-install.sh >>"$LOG" 2>&1 || log "установщик вернул ошибку"
      fi
      local ocb=""
      command -v openclaw >/dev/null 2>&1 && ocb="openclaw"
      [[ -z "$ocb" && -x /opt/openclaw/bin/openclaw ]] && ocb="/opt/openclaw/bin/openclaw"
      if [[ -z "$ocb" ]]; then log "✗ OpenClaw не установлен"; return 1; fi
      log "openclaw: $($ocb --version 2>&1 | head -1)"
      # onboarding: создаёт gateway-юнит и базовый конфиг
      if ! systemctl --user -M openclaw@ list-unit-files openclaw-gateway.service >/dev/null 2>&1; then
        log "onboarding OpenClaw…"
        su - openclaw -c "script -qec 'openclaw setup --baseline' /dev/null" >>"$LOG" 2>&1 || log "⚠ onboard вернул ошибку"
        loginctl enable-linger openclaw >>"$LOG" 2>&1 || true
      fi
      # установить и запустить службу gateway (создаёт systemd-юнит)
      GATEWAY_TOKEN="${GATEWAY_TOKEN:-$(openssl rand -hex 32)}"
      oc_env_put OPENCLAW_GATEWAY_TOKEN "$GATEWAY_TOKEN" 2>/dev/null || true
      oc gateway install --token "$GATEWAY_TOKEN" >>"$LOG" 2>&1 \
        || log "⚠ gateway install вернул ошибку"
      oc_env_put TELEGRAM_BOT_TOKEN "${TELEGRAM_BOT_TOKEN:-}" 2>/dev/null || true
      oc_env_put TIMEWEB_AI_KEY "${TIMEWEB_AI_KEY:-}" 2>/dev/null || true
      sleep 5
      if systemctl --user -M openclaw@ is-active openclaw-gateway >/dev/null 2>&1; then
        log "gateway: active"
      else
        log "⚠ gateway не активен после onboard"
      fi

      # ── критично для секретов и провайдеров ───────────────────────
      # 1) gateway.auth.mode=token — иначе CLI не может писать в secret store
      # 2) secrets.providers.store — иначе SecretRef провайдеров не резолвится
      local _u _cfg=/home/openclaw/.openclaw/openclaw.json
      _u=$(id -u openclaw)
      _oc_init() {
        runuser -u openclaw -- env HOME=/home/openclaw XDG_RUNTIME_DIR=/run/user/$_u \
          PATH=/opt/openclaw/bin:/opt/openclaw/tools/node/bin:/usr/local/bin:/usr/bin:/bin \
          openclaw "$@"
      }
      if ! python3 -c "import json,sys;d=json.load(open('$_cfg'));sys.exit(0 if d.get('gateway',{}).get('auth',{}).get('mode')=='token' else 1)" 2>/dev/null; then
        local _gtok; _gtok=$(openssl rand -hex 24)
        runuser -u openclaw -- env XDG_RUNTIME_DIR=/run/user/$_u systemctl --user stop openclaw-gateway >>"$LOG" 2>&1 || true
        sleep 2
        printf '{"gateway":{"auth":{"mode":"token","token":"%s"}}}' "$_gtok" > /tmp/gw-init.json
        _oc_init config patch --file /tmp/gw-init.json >>"$LOG" 2>&1 || true
        grep -q OPENCLAW_GATEWAY_TOKEN /home/openclaw/.openclaw/gateway.systemd.env 2>/dev/null \
          || printf 'OPENCLAW_GATEWAY_TOKEN=%s\n' "$_gtok" >> /home/openclaw/.openclaw/gateway.systemd.env
        chmod 600 /home/openclaw/.openclaw/gateway.systemd.env
        runuser -u openclaw -- env XDG_RUNTIME_DIR=/run/user/$_u systemctl --user start openclaw-gateway >>"$LOG" 2>&1 || true
        sleep 6
        log "✓ gateway auth: token"
      fi
      if ! python3 -c "import json,sys;d=json.load(open('$_cfg'));sys.exit(0 if d.get('secrets',{}).get('providers',{}).get('store') else 1)" 2>/dev/null; then
        runuser -u openclaw -- env XDG_RUNTIME_DIR=/run/user/$_u systemctl --user stop openclaw-gateway >>"$LOG" 2>&1 || true
        sleep 2
        printf '{"secrets":{"providers":{"store":{"source":"store"}}}}' > /tmp/sp-init.json
        _oc_init config patch --file /tmp/sp-init.json >>"$LOG" 2>&1 || true
        runuser -u openclaw -- env XDG_RUNTIME_DIR=/run/user/$_u systemctl --user start openclaw-gateway >>"$LOG" 2>&1 || true
        sleep 5
        log "✓ secrets.providers.store зарегистрирован"
      fi ;;
    wpp)
      export DEBIAN_FRONTEND=noninteractive
      apt-get install -y -qq nftables curl tar unzip git ca-certificates util-linux >>"$LOG" 2>&1 || true
      pkill -f 'web-panel-proxy' 2>/dev/null || true
      rm -f /run/lock/web-panel-proxy.lock
      rm -rf /var/tmp/web-panel-proxy-install.* 2>/dev/null || true
      rm -rf /etc/web-proxy-panel 2>/dev/null || true
      curl -fsSL https://raw.githubusercontent.com/POLESNIESOVETI12/web-panel-proxy/main/install.sh -o /tmp/wpp.sh >>"$LOG" 2>&1
      if [[ ! -s /tmp/wpp.sh ]]; then log "✗ не удалось скачать installer"; return 1; fi
      # домен берём из профиля (вопрос vpn_domain), иначе из WPP_DOMAIN
      local _vd _ae
      _vd="${WPP_DOMAIN:-$(awk -F': *' '/vpn_domain/{print $2;exit}' /etc/aistack/profile.yaml 2>/dev/null | tr -d '\"')}"
      _ae="${ACME_EMAIL:-$(awk -F': *' '/acme_email/{print $2;exit}' /etc/aistack/profile.yaml 2>/dev/null | tr -d '\"')}"
      _vd="${_vd:-panel.example.com}"
      _ae="${_ae:-admin@example.com}"
      log "WPP: домен=$_vd, email=$_ae"
      export WEB_PANEL_PROXY_DOMAIN="$_vd"
      export WEB_PANEL_PROXY_ACME_EMAIL="$_ae"
      # запуск, отвязанный от сессии: установка длится дольше, чем живёт SSH
      nohup setsid bash -c "printf '%s\\n%s\\n' '$WEB_PANEL_PROXY_DOMAIN' '$WEB_PANEL_PROXY_ACME_EMAIL' | script -qec 'bash /tmp/wpp.sh' /dev/null" \
        >>"$LOG" 2>&1 < /dev/null &
      local wpid=$!
      local waited=0
      while kill -0 "$wpid" 2>/dev/null; do
        sleep 5; waited=$((waited+5))
        if (( waited % 30 == 0 )); then log "… установка WPP идёт (${waited}s)"; fi
        if (( waited > 1200 )); then log "⚠ таймаут установки WPP"; break; fi
      done
      wait "$wpid" 2>/dev/null || log "⚠ installer завершился с ошибкой"
      pkill -f 'web-panel-proxy' 2>/dev/null || true
      # установщик не всегда запускает все службы — поднимаем явно
      local u
      for u in caddy mtproxy tproxy-server tproxy-panel web-proxy-panel-firewall; do
        if ! systemctl is-active --quiet "$u" && systemctl cat "$u" >/dev/null 2>&1; then
          systemctl enable --now "$u" >>"$LOG" 2>&1 || systemctl start "$u" >>"$LOG" 2>&1 || true
        fi
      done
      sleep 3
      local bad=""
      for u in caddy mtproxy tproxy-server tproxy-panel web-proxy-panel-firewall; do
        systemctl is-active --quiet "$u" || bad+="$u "
      done
      [[ -n "$bad" ]] && log "не поднялись службы: $bad"
      if [[ ! -x /opt/web-panel-proxy/xray/xray ]]; then
        log "✗ WPP не установлен (нет /opt/web-panel-proxy/xray/xray)"; return 1
      fi
      log "WPP установлен, службы: $(systemctl is-active caddy mtproxy tproxy-server tproxy-panel web-proxy-panel-firewall 2>/dev/null | tr '\n' ' ')"
      log "порты: $(ss -ltn 2>/dev/null | awk '{print $4}' | grep -oE ':(8080|8443|2087|2096)$' | sort -u | tr '\n' ' ')" ;;
    openclaw.onboard|onboard)
      su - openclaw -c "script -qec 'openclaw setup --baseline' /dev/null" >>"$LOG" 2>&1 || log "onboard вернул ошибку"
      log "onboard выполнен" ;;
    docker)
      export DEBIAN_FRONTEND=noninteractive
      if ! command -v docker >/dev/null 2>&1; then
        install -m0755 -d /etc/apt/keyrings
        curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc >>"$LOG" 2>&1
        chmod a+r /etc/apt/keyrings/docker.asc
        . /etc/os-release
        echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian $VERSION_CODENAME stable" > /etc/apt/sources.list.d/docker.list
        apt-get update -qq >>"$APTLOG" 2>&1
        apt-get install -y -qq docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin >>"$APTLOG" 2>&1 || true
      fi
      systemctl enable --now docker >>"$LOG" 2>&1
      if command -v docker >/dev/null 2>&1; then
        log "✓ Docker $(docker --version 2>/dev/null | awk '{print $3}' | tr -d ,), compose: $(docker compose version 2>/dev/null | head -1 | awk '{print $4}')"
      else
        log "✗ Docker не установился — причина в apt.log"
      fi ;;
    agent-browser)
      # Выбор рабочего окружения делается в меню (browser_setup).
      # В движке только проверяем, что выбранное — работает.
      local _allow _gh _ob
      _allow=$(python3 -c "
import json
try:
    d=json.load(open('$(oc_state)/openclaw.json'))
    a=(d.get('plugins',{}) or {}).get('allow') or []
    print('1' if 'browser' in a else '0')
except Exception: print('0')" 2>/dev/null)
      _gh=$(docker inspect ghostdesk --format '{{.State.Status}}' 2>/dev/null || echo нет)
      _ob=$(pgrep -f 'obscura mcp' >/dev/null 2>&1 && echo работает || echo нет)
      log "рабочее окружение: встроенный=$([[ "$_allow" == "1" ]] && echo вкл || echo выкл) · ghostdesk=$_gh · obscura=$_ob" ;;
    hermes)
      # Второй агент. Есть официальный образ — не собираем из исходников.
      local _hdata=/root/.hermes
      mkdir -p "$_hdata"
      local _hkey
      _hkey=$(mp__key LLM_ROUTERAI_KEY 2>/dev/null)
      if [[ -n "$_hkey" ]] && ! grep -q '^OPENROUTER_API_KEY=' "$_hdata/.env" 2>/dev/null; then
        printf '\nOPENROUTER_API_KEY=%s\nOPENROUTER_BASE_URL=https://routerai.ru/api/v1\n' "$_hkey" >> "$_hdata/.env"
        chmod 600 "$_hdata/.env"
        log "провайдер RouterAI прописан в .env Hermes"
      fi
      # образ: обычный или с рабочим столом (выбор в меню)
      local _hed=stable _hdisp=""
      _hed=$(grep -m1 '^HERMES_EDITION=' /etc/aistack/hermes.env 2>/dev/null | cut -d= -f2)
      _hed=${_hed:-stable}
      [[ "$_hed" == "stable-desktop" ]] && _hdisp="-e DISPLAY=:1"
      log "загрузка образа nousresearch/hermes-agent:$_hed…"
      docker pull "nousresearch/hermes-agent:$_hed" >>"$LOG" 2>&1 \
        || { log "✗ не удалось скачать образ"; return 1; }
      docker rm -f hermes >>"$LOG" 2>&1 || true
      if docker run -d --name hermes --restart unless-stopped \
           -v "$_hdata:/opt/data" -e HERMES_UID=0 -e HERMES_GID=0 $_hdisp \
           --network host "nousresearch/hermes-agent:$_hed" gateway run >>"$LOG" 2>&1; then
        local i=0
        while (( i < 30 )); do
          [[ "$(docker inspect hermes --format '{{.State.Status}}' 2>/dev/null)" == "running" ]] && break
          sleep 2; i=$((i+1))
        done
        if [[ "$(docker inspect hermes --format '{{.State.Status}}' 2>/dev/null)" == "running" ]]; then
          docker exec hermes hermes config set model.provider openrouter >>"$LOG" 2>&1 || true
          docker exec hermes hermes config set model.base_url https://routerai.ru/api/v1 >>"$LOG" 2>&1 || true
          docker exec hermes hermes config set model.default deepseek/deepseek-v4.1-flash-1214 >>"$LOG" 2>&1 || true
          # Web Dashboard устарел → gateway обслуживает Webapp (webapp.enabled)
          docker exec hermes hermes config set webapp.enabled true >>"$LOG" 2>&1 || true
          docker exec hermes hermes config set webapp.host 127.0.0.1 >>"$LOG" 2>&1 || true
          docker exec hermes hermes config set webapp.port 9119 >>"$LOG" 2>&1 || true
          docker exec hermes hermes config set webapp.public_url "${HERMES_PUBLIC_URL:-https://hermes.example.com}" >>"$LOG" 2>&1 || true
          # пароль веб-интерфейса (для публичного домена обязателен)
          local _hpw
          _hpw=$(yaml_val /etc/aistack/secrets.yaml HERMES_WEB_PASSWORD 2>/dev/null)
          if [[ -z "$_hpw" ]]; then
            _hpw=$(openssl rand -base64 18 | tr -d '/+=' | cut -c1-20)
            printf 'HERMES_WEB_PASSWORD: %s\n' "$_hpw" >> /etc/aistack/secrets.yaml
            chmod 600 /etc/aistack/secrets.yaml
            log "сгенерирован пароль Hermes dashboard"
          fi
          printf '%s\n' "$_hpw" | docker exec -i hermes hermes webapp password --username admin --password-stdin >>"$LOG" 2>&1 || true
          log "✓ Hermes Agent запущен (образ $_hed, данные: $_hdata)"
          # desktop: поднять Xvnc для computer-use
          if [[ "$_hed" == "stable-desktop" ]]; then
            docker exec -d hermes sh -c 'Xvnc :1 -geometry 1920x1080 -depth 24 -SecurityTypes None -rfbport 5901 > /tmp/xvnc.log 2>&1' >>"$LOG" 2>&1 || true
            sleep 3
            docker exec -e DISPLAY=:1 hermes hermes computer-use install >>"$LOG" 2>&1 || true
            log "✓ Hermes desktop: Xvnc :1 + cua-driver"
          fi
          # webapp обслуживает сам gateway — отдельный процесс не нужен
          docker restart hermes >>"$LOG" 2>&1 || true
          sleep 14
          if curl -s -o /dev/null --max-time 6 http://127.0.0.1:9119/api/health 2>/dev/null; then
            log "✓ Hermes Webapp на 127.0.0.1:9119 (gateway)"
          else
            log "⚠ webapp не ответил — docker logs hermes"
          fi
        else
          log "⚠ Hermes не запустился — docker logs hermes"
        fi
      else
        log "⚠ не удалось создать контейнер hermes"
      fi ;;
    models)
      # unattended: провайдер указывается явно (AISTACK_PROVIDER + AI_KEY)
      if [[ -n "${AISTACK_PROVIDER:-}" ]]; then
        local _bin
        _bin="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/aistack"
        if [[ -x "$_bin" ]]; then
          AISTACK_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)" \
            "$_bin" models unattended-apply >>"$LOG" 2>&1 \
            && log "провайдер ${AISTACK_PROVIDER} применён (unattended)" \
            || log "⚠ не удалось применить провайдера ${AISTACK_PROVIDER}"
        else
          log "⚠ не найден aistack для unattended-apply"
        fi
        return 0
      fi
      local sch; sch=$(schema_snapshot) || return 1
      local key="${TIMEWEB_AI_KEY:-}"
      if [[ -z "$key" ]]; then log "⚠ TIMEWEB_AI_KEY не задан — модели пропущены"; return 0; fi
      # провайдер секретов должен существовать до любого SecretRef
      oc config set secrets.providers.store --provider-source store >>"$LOG" 2>&1 \
        || log "⚠ не удалось объявить secrets.providers.store"
      printf '%s\n' "$key" | oc secrets store set TIMEWEB_AI_KEY --kind secret >>"$LOG" 2>&1 || log "⚠ ключ не сохранён"
      # объявление провайдера и моделей — через config set с предварительной проверкой
      cat > /tmp/oc-models.batch.json <<'JSON'
[{"path":"models.providers.timeweb","value":{"name":"Timeweb","baseUrl":"https://api.timeweb.ai/v1","apiKey":{"source":"store","provider":"store","id":"TIMEWEB_AI_KEY"},"models":[{"id":"deepseek/deepseek-flash","name":"DeepSeek Flash","api":"openai-completions","input":["text"]},{"id":"dashscope/qwen3.5-flash","name":"Qwen 3.5 Flash","api":"openai-completions","input":["text"]},{"id":"anthropic/claude-haiku-5-5","name":"Claude Haiku 5.5","api":"openai-completions","input":["text","image"]},{"id":"bge-m3","name":"BGE M3","api":"openai-completions","input":["text"]}]}}]
JSON
      if oc config set --batch-file /tmp/oc-models.batch.json --dry-run >>"$LOG" 2>&1; then
        oc config set --batch-file /tmp/oc-models.batch.json >>"$LOG" 2>&1 \
          && log "провайдер Timeweb объявлен" || { log "⚠ не удалось применить провайдера"; return 0; }
      else
        log "⚠ dry-run не прошёл — провайдер не объявлен"; return 0
      fi
      # основная модель и резервные — официальными командами
      oc models set timeweb/deepseek/deepseek-flash >>"$LOG" 2>&1 && log "основная модель задана" || log "⚠ models set не удался"
      oc models fallbacks add timeweb/dashscope/qwen3.5-flash >>"$LOG" 2>&1 && log "резервная модель добавлена" || log "⚠ fallbacks не удались"
      oc models status >>"$LOG" 2>&1 && log "models status: ok" || log "⚠ status не отвечает" ;;
    memory)
      oc memory status >>"$LOG" 2>&1 && log "memory status: ok" || log "⚠ memory status"
      oc memory index >>"$LOG" 2>&1 && log "memory переиндексирована" || log "⚠ memory index"
      local sch; sch=$(schema_snapshot) || return 1
      schema_has "memory.search" "$sch" || { log "⚠ схема memory.search изменилась — пропускаю"; return 0; }
      cat > /tmp/p-mem.json <<'JSON'
{"memory":{"search":{"enabled":true,"provider":"timeweb","model":"bge-m3","outputDimensionality":1024,"fallback":{"enabled":true}}}}
JSON
      oc_config_mutate /tmp/p-mem.json || { log "⚠ патч memory не применился"; return 0; }
      log "memory: патч применён" ;;
    channels)
      local sch; sch=$(schema_snapshot) || return 1
      schema_has "channels.telegram" "$sch" || { log "⚠ схема channels.telegram изменилась"; return 0; }
      if [[ -z "${TELEGRAM_BOT_TOKEN:-}" ]]; then
        log "⚠ TELEGRAM_BOT_TOKEN не задан — канал пропущен"; return 0
      fi
      printf '%s\n' "$TELEGRAM_BOT_TOKEN" | oc secrets store set TELEGRAM_BOT_TOKEN --kind secret >>"$LOG" 2>&1 || log "⚠ не удалось сохранить токен"
      cat > /tmp/p-tg.json <<'JSON'
{"channels":{"telegram":{"enabled":true,"botToken":{"source":"store","provider":"store","id":"TELEGRAM_BOT_TOKEN"}}}}
JSON
      if oc channels add --channel telegram --token '$TELEGRAM_BOT_TOKEN' --name Telegram >>"$LOG" 2>&1; then
        log "channels: Telegram добавлен официальной командой"
      else
        log "⚠ channels add не сработал — пробую конфигом"
        oc_config_mutate /tmp/p-tg.json || { log "⚠ патч channels не применился"; return 0; }
      fi
      oc channels list >>"$LOG" 2>&1 && log "channels list: ok" || true
      log "channels: Telegram настроен" ;;
    backup)
      command -v restic >/dev/null || apt-get install -y -qq restic >>"$APTLOG" 2>&1
      command -v sqlite3 >/dev/null || apt-get install -y -qq sqlite3 >>"$APTLOG" 2>&1
      # креды берём из secrets.yaml, если не заданы в окружении
      _secret() { yaml_val /etc/aistack/secrets.yaml "$1"; }
      local rp="${RESTIC_REPOSITORY:-$(_secret RESTIC_REPOSITORY)}"
      # если заданы только bucket+endpoint — собираем адрес сами
      if [[ -z "$rp" ]]; then
        local _b _e
        _b=$(_secret S3_BUCKET); _e=$(_secret S3_ENDPOINT)
        if [[ -n "$_b" && -n "$_e" ]]; then
          _e="${_e#https://}"; _e="${_e#http://}"; _e="${_e%/}"
          rp="s3:https://${_e}/${_b}/aistack/restic-${HOSTNAME}"
        fi
      fi
      # R4: если S3 не настроен — берём первый включённый таргет из backup.d/
      if [[ -z "$rp" && -r "${AISTACK_ROOT}/lib/backup-targets.sh" ]]; then
        source "${AISTACK_ROOT}/lib/backup-targets.sh" 2>/dev/null || true
        local _tn _tp
        while IFS='|' read -r _tn _tk _te _tp; do
          [[ "$_te" == "true" ]] || continue
          rp=$(bt_repo "$_tn" 2>/dev/null) || rp=""
          [[ -n "$rp" ]] && { log "таргет бэкапа: $_tn ($_tk) → $rp"; break; }
        done < <(bt_list 2>/dev/null)
      fi
      if [[ -z "$rp" ]]; then log "⚠ RESTIC_REPOSITORY не задан — только установка restic"; return 0; fi
      export RESTIC_REPOSITORY="$rp"
      export AWS_ACCESS_KEY_ID="${S3_ACCESS_KEY:-$(_secret S3_ACCESS_KEY)}"
      export AWS_SECRET_ACCESS_KEY="${S3_SECRET_KEY:-$(_secret S3_SECRET_KEY)}"
      export RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:-/etc/aistack/restic-password.txt}"
      if [[ ! -s "$RESTIC_PASSWORD_FILE" ]]; then log "✗ нет файла пароля restic"; return 1; fi
      # S3-ключи нужны только для s3-репозитория (local/rclone — без них)
      case "$rp" in
        s3:*)
          if [[ -z "$AWS_ACCESS_KEY_ID" || -z "$AWS_SECRET_ACCESS_KEY" ]]; then
            log "✗ нет S3-ключей (S3_ACCESS_KEY / S3_SECRET_KEY)"; return 1
          fi ;;
      esac

      # ── Docker-тома: дамп с краткой остановкой (консистентно) ────────
      local voldir=/var/backups/aistack
      mkdir -p "$voldir"
      _dump_volume() {   # $1=volume $2=container(опц.)
        local vol="$1" cont="$2" stopped=0
        command -v docker >/dev/null 2>&1 || return 0
        docker volume inspect "$vol" >/dev/null 2>&1 || return 0
        if [[ -n "$cont" ]] && docker ps --format '{{.Names}}' | grep -qx "$cont"; then
          docker stop "$cont" >>"$LOG" 2>&1 && stopped=1
        fi
        if docker run --rm -v "$vol":/data:ro -v "$voldir":/out alpine \
             tar czf "/out/${vol}.tar.gz" -C /data . >>"$LOG" 2>&1; then
          log "  том $vol → $(du -h "$voldir/${vol}.tar.gz" 2>/dev/null | cut -f1)"
        else
          log "  ⚠ том $vol не удалось сохранить"
        fi
        (( stopped )) && docker start "$cont" >>"$LOG" 2>&1
      }
      export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"
      # тома и пути данных — из реестра services.d (поля volumes:/data:)
      local _regd; _regd=$(svc_dir)
      local _regpairs=() _rf _vpair _vpath
      if [[ -n "$_regd" ]]; then
        for _rf in "$_regd"/*.yaml; do
          [[ -r "$_rf" ]] || continue
          local _vols; _vols=$(sed -n 's/^volumes:[[:space:]]*//p' "$_rf" | head -1 | sed 's/#.*//')
          for _vpair in $_vols; do _regpairs+=("$_vpair"); done
        done
      fi
      log "Docker-тома (из реестра: ${#_regpairs[@]}):"
      if (( ${#_regpairs[@]} == 0 )); then
        # реестр без volumes: — старый список как страховка
        _regpairs=(n8n_data:n8n ghostdesk_data:ghostdesk searxng_data:searxng)
      fi
      for _vpair in "${_regpairs[@]}"; do
        _dump_volume "${_vpair%%:*}" "${_vpair#*:}"
      done

      # манифест томов — что и откуда восстанавливать
      {
        echo "# Docker-тома (создано $(date -Is))"
        for f in "$voldir"/*.tar.gz; do
          [[ -f "$f" ]] || continue
          echo "$(basename "$f" .tar.gz)  $(du -h "$f" | cut -f1)"
        done
      } > "$voldir/volumes.txt" 2>/dev/null

      # 1. консистентный снимок SQLite (не копирование файла!)
      local db="/home/openclaw/.openclaw/agents/main/agent/openclaw-agent.sqlite"
      # имя БЕЗ PID: restic группирует снимки по путям, и меняющийся путь
      # ломает retention (каждый запуск = новая группа)
      local snap="/tmp/aistack-main.sqlite"
      if [[ -f "$db" ]]; then
        sqlite3 "$db" ".backup '$snap'" >>"$LOG" 2>&1 \
          && log "снимок БД готов: $(du -h "$snap" | cut -f1)" || log "⚠ снимок БД не удался"
      fi

      # 2. инициализация репозитория при необходимости
      if ! restic snapshots >/dev/null 2>&1; then
        restic init >>"$LOG" 2>&1 || { log "✗ restic init не удался"; rm -f "$snap"; return 1; }
        log "репозиторий restic инициализирован"
      fi

      # 2b. инвентарь пакетов — чтобы кэши можно было не бэкапить
      mkdir -p /etc/aistack/manifests
      {
        echo "# создано $(date -Is)"
        echo "## uv tools"; runuser -u openclaw -- env HOME=/home/openclaw PATH=/home/openclaw/.local/bin:/usr/local/bin:/usr/bin:/bin uv tool list 2>/dev/null || true
        echo "## pip";      runuser -u openclaw -- env HOME=/home/openclaw python3 -m pip freeze 2>/dev/null || true
        echo "## npm global"; runuser -u openclaw -- env HOME=/home/openclaw PATH=/opt/openclaw/tools/node/bin:/usr/local/bin:/usr/bin:/bin npm ls -g --depth=0 2>/dev/null || true
        echo "## dpkg";     dpkg --get-selections 2>/dev/null | awk '{print $1}' || true
        echo
        echo "## исключено из бэкапа (восстанавливается из сети)"
        echo "# ~/.cache              (uv/pip кэши)   -> uv sync / pip install -r"
        echo "# ~/.openclaw/npm       (npm-пакеты)    -> npm install -g из списка выше"
        echo "# ~/.openclaw/backups   (бэкапы OpenClaw)"
        echo "# ~/.openclaw/state/*.pre-*  остатки обновлений"
        echo "# *.sqlite-wal, *.sqlite-shm  журналы SQLite"
      } > /etc/aistack/manifests/packages.txt 2>/dev/null
      log "инвентарь пакетов: /etc/aistack/manifests/packages.txt"

      # 3. снимок
      cat > /etc/aistack/backup-exclude.txt <<'EXC'
/etc/aistack/restic-password.txt
/var/cache
/var/lib/docker/overlay2
/home/openclaw/.openclaw/backups
/home/openclaw/.openclaw/cache
/home/openclaw/.openclaw/npm
/home/openclaw/.cache
/home/openclaw/.openclaw/restore-staging
/home/openclaw/.openclaw/state/*.pre-*
*.sqlite-wal
*.sqlite-shm
/var/lib/aistack/restore
# Hermes: кэш и скачанные инструменты восстанавливаются заново
/root/.hermes/cache
/root/.hermes/logs
/root/.hermes/audio_cache
/root/.hermes/tools
# GhostDesk: кэш браузера (профиль и конфиги сохраняем)
/opt/ghostdesk/home/.cache
/opt/ghostdesk/home/.config/mozilla/*/storage
/opt/ghostdesk/ghostdesk.env.bak
/opt/ghostdesk/ghostdesk.env.pre-rotate
EXC
      local targets=(/etc/aistack /opt/aistack /home/openclaw/.openclaw /var/backups/aistack)
      # данные сервисов — по реестру services.d (поле data:)
      if [[ -n "$_regd" ]]; then
        for _rf in "$_regd"/*.yaml; do
          [[ -r "$_rf" ]] || continue
          local _datas; _datas=$(sed -n 's/^data:[[:space:]]*//p' "$_rf" | head -1 | sed 's/#.*//')
          for _vpath in $_datas; do
            [[ -e "$_vpath" ]] || continue
            local _dup=0 _t
            for _t in "${targets[@]}"; do [[ "$_t" == "$_vpath" ]] && { _dup=1; break; }; done
            (( _dup )) || targets+=("$_vpath")
          done
        done
      fi
      # страховка: если реестр не дал данных — старые пути
      if [[ -d /root/.hermes ]];  then [[ " ${targets[*]} " == *" /root/.hermes "*  ]] || targets+=(/root/.hermes);  fi
      if [[ -d /opt/ghostdesk ]]; then [[ " ${targets[*]} " == *" /opt/ghostdesk "* ]] || targets+=(/opt/ghostdesk); fi
      if [[ -f "$snap" ]]; then targets+=("$snap"); fi
      # ID снимка берём ИЗ ВЫВОДА backup, а не из snapshots --latest
      # (--latest возвращал не тот снимок → история врала)
      local bout; bout=$(mktemp)
      if ! restic backup "${targets[@]}" --exclude-file=/etc/aistack/backup-exclude.txt --tag aistack 2>&1 | tee "$bout" >>"$LOG"; then
        log "✗ снимок не создан"; rm -f "$snap" "$bout"; return 1
      fi
      local sid
      sid=$(grep -oE 'snapshot [0-9a-f]{8} saved' "$bout" 2>/dev/null | awk '{print $2}' | tail -1)
      rm -f "$bout"
      if [[ -z "$sid" ]]; then
        log "✗ restic не сообщил ID снимка — бэкап не подтверждён"
        rm -f "$snap"; return 1
      fi

      # проверяем, что снимок реально в репозитории и свежий
      local _age _ok=0
      _age=$(restic snapshots --json 2>/dev/null | python3 -c "
import json,sys
from datetime import datetime,timezone
try:
    ss=json.load(sys.stdin)
except Exception: print(''); raise SystemExit
now=datetime.now(timezone.utc)
for x in ss:
    if x.get('short_id')=='$sid':
        t=x.get('time') or ''
        try:
            dt=datetime.fromisoformat(t.replace('Z','+00:00'))
            if dt.tzinfo is None: dt=dt.replace(tzinfo=timezone.utc)
            print(int((now-dt).total_seconds()))
        except Exception:
            print(0)   # не смогли разобрать время — считаем свежим
        break
else: print('')" 2>/dev/null)
      if [[ -n "$_age" ]] && (( _age < 600 )); then _ok=1; fi
      if (( _ok == 0 )); then
        log "✗ снимок $sid не найден в репозитории (или старше 10 мин) — бэкап НЕ подтверждён"
        rm -f "$snap"; return 1
      fi

      # 4. проверка целостности (если репозиторий заперт stale-lock от
      #    прерванного запуска — снимаем lock и повторяем)
      local _chkout
      if _chkout=$(restic check --read-data-subset=5% 2>&1); then
        echo "$_chkout" >>"$LOG"; log "проверка целостности: ok"
      else
        echo "$_chkout" >>"$LOG"
        if grep -qiE "already locked|stale lock" <<<"$_chkout"; then
          log "найден stale-lock — снимаю (restic unlock) и повторяю"
          restic unlock >>"$LOG" 2>&1 || true
          if restic check --read-data-subset=5% >>"$LOG" 2>&1; then
            log "проверка целостности: ok (после unlock)"
          else
            log "⚠ restic check вернул предупреждения"
          fi
        else
          log "⚠ restic check вернул предупреждения"
        fi
      fi

      # 5. запись результата
      mkdir -p /var/lib/aistack
      echo "$(date -Is) ok $sid" >> /var/lib/aistack/backup-history.log
      log "бэкап завершён: $sid"

      # 6. политика и уборка
      # ВАЖНО: без --group-by restic группирует по ПУТЯМ. Путь снимка БД
      # содержит PID (/tmp/aistack-snap-<pid>.db) → каждый снимок попадает
      # в свою группу и retention удаляет почти всё. Группируем по host,tags.
      local _fgout
      if _fgout=$(restic forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 \
           --group-by host,tags --prune 2>&1); then
        echo "$_fgout" >>"$LOG"
        log "retention: 7дн / 4нед / 6мес (группировка host,tags)"
      else
        echo "$_fgout" >>"$LOG"
        if grep -qiE "already locked|stale lock" <<<"$_fgout"; then
          restic unlock >>"$LOG" 2>&1 || true
          if restic forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 \
               --group-by host,tags --prune >>"$LOG" 2>&1; then
            log "retention: 7дн / 4нед / 6мес (после unlock)"
          else
            log "⚠ retention не применён"
          fi
        else
          log "⚠ retention не применён"
        fi
      fi
      rm -f "$snap" ;;
    restore)
      command -v restic >/dev/null || { log "✗ restic не установлен"; return 1; }
      _secret() { yaml_val /etc/aistack/secrets.yaml "$1"; }
      local rp="${RESTIC_REPOSITORY:-$(_secret RESTIC_REPOSITORY)}"
      if [[ -z "$rp" ]]; then
        local _b _e; _b=$(_secret S3_BUCKET); _e=$(_secret S3_ENDPOINT)
        if [[ -n "$_b" && -n "$_e" ]]; then
          _e="${_e#https://}"; _e="${_e#http://}"; _e="${_e%/}"
          rp="s3:https://${_e}/${_b}/aistack/restic-${HOSTNAME}"
        fi
      fi
      # R4: таргет из backup.d/ (если S3-переменные не заданы)
      if [[ -z "$rp" && -r "${AISTACK_ROOT}/lib/backup-targets.sh" ]]; then
        source "${AISTACK_ROOT}/lib/backup-targets.sh" 2>/dev/null || true
        local _tn _tk _te _tp
        while IFS='|' read -r _tn _tk _te _tp; do
          [[ "$_te" == "true" ]] || continue
          rp=$(bt_repo "$_tn" 2>/dev/null) || rp=""
          [[ -n "$rp" ]] && { log "таргет восстановления: $_tn ($_tk) → $rp"; break; }
        done < <(bt_list 2>/dev/null)
      fi
      [[ -n "$rp" ]] || { log "✗ RESTIC_REPOSITORY не задан"; return 1; }
      export RESTIC_REPOSITORY="$rp"
      export AWS_ACCESS_KEY_ID="${S3_ACCESS_KEY:-$(_secret S3_ACCESS_KEY)}"
      export AWS_SECRET_ACCESS_KEY="${S3_SECRET_KEY:-$(_secret S3_SECRET_KEY)}"
      case "$rp" in
        s3:*)
          [[ -n "$AWS_ACCESS_KEY_ID" && -n "$AWS_SECRET_ACCESS_KEY" ]] || { log "✗ нет S3-ключей"; return 1; } ;;
      esac
      export RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:-/etc/aistack/restic-password.txt}"
      local dst="${RESTORE_TARGET:-/var/restore/$(date +%Y%m%d-%H%M%S)}"
      mkdir -p "$dst"
      restic restore latest --target "$dst" >>"$LOG" 2>&1 \
        && log "восстановлено в staging: $dst" || { log "✗ restic restore не удался"; return 1; }
      local db; db=$(find "$dst" -name "openclaw-agent.sqlite" | head -1)
      if [[ -n "$db" ]]; then
        local res; res=$(sqlite3 "$db" "PRAGMA integrity_check;" 2>&1 | head -1)
        [[ "$res" == "ok" ]] && log "целостность БД: ok" || log "⚠ целостность БД: $res"
      else
        log "⚠ БД в снимке не найдена"
      fi
      # что именно восстановлено
      local nf nd
      nf=$(find "$dst" -type f 2>/dev/null | wc -l)
      nd=$(du -sh "$dst" 2>/dev/null | cut -f1)
      log "восстановлено: $nf файлов, $nd"
      # найденные docker-тома
      local v
      for v in "$dst"/var/backups/aistack/*.tar.gz; do
        [[ -f "$v" ]] && log "  том: $(basename "$v" .tar.gz) ($(du -h "$v" | cut -f1))"
      done
      # ⚠ конфиг OpenClaw содержит lastTouchedVersion. Если он новее
      # установленного бинарника — gateway откажется стартовать (rc=78).
      local _cfgv _binv
      _cfgv=$(python3 -c "
import json
try:
    d=json.load(open('$dst/home/openclaw/.openclaw/openclaw.json'))
    print(d.get('meta',{}).get('lastTouchedVersion',''))
except Exception: print('')" 2>/dev/null)
      _binv=$(oc_user_version 2>/dev/null || true)
      if [[ -n "$_cfgv" && -n "$_binv" && "$_cfgv" != "$_binv" ]]; then
        log "⚠ ВНИМАНИЕ: конфиг в снимке от OpenClaw $_cfgv, а установлен $_binv"
        log "   gateway НЕ запустится на старом бинарнике (rc=78 CONFIG)"
        log "   перед применением: обновите OpenClaw до $_cfgv, либо примените только данные"
      fi
      # пустой сервер (нет данных AI-Stack) → применяем сразу,
      # рабочий → только staging + явное подтверждение
      if [[ ! -f /etc/aistack/secrets.yaml ]] || [[ ! -d /home/openclaw/.openclaw ]]; then
        log "сервер пустой — применяю восстановление автоматически"
        local _bin; _bin="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/aistack"
        if [[ -x "$_bin" ]]; then
          AISTACK_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)" \
            "$_bin" restore apply "$dst" >>"$LOG" 2>&1 \
            && log "✓ восстановление применено" || log "⚠ применение не удалось — см. лог"
        fi
      else
        log "staging: $dst — проверьте и только потом применяйте"
        log "  применить: aistack restore apply $dst"
      fi ;;
    ollama)
      if ! command -v ollama >/dev/null 2>&1; then
        curl -fsSL https://ollama.com/install.sh | sh >>"$LOG" 2>&1
      fi
      # установщик создаёт службу от пользователя ollama, но не всегда создаёт его дом
      id ollama >/dev/null 2>&1 || useradd -r -s /bin/false -d /usr/share/ollama ollama >>"$LOG" 2>&1
      install -d -o ollama -g ollama -m 0755 /usr/share/ollama >>"$LOG" 2>&1 || true
      install -d -o ollama -g ollama -m 0755 /usr/share/ollama/.ollama >>"$LOG" 2>&1 || true
      systemctl daemon-reload >>"$LOG" 2>&1 || true
      systemctl enable --now ollama >>"$LOG" 2>&1 || systemctl restart ollama >>"$LOG" 2>&1
      local i=0
      while (( i < 20 )); do
        curl -sf --max-time 2 http://127.0.0.1:11434/api/tags >/dev/null 2>&1 && break
        sleep 2; i=$((i+1))
      done
      if ! systemctl is-active --quiet ollama; then
        log "✗ Ollama не запустилась: $(journalctl -u ollama -n 2 --no-pager 2>/dev/null | tail -1)"
        return 1
      fi
      local om
      om=$(yaml_val /etc/aistack/profile.yaml embed_local)
      om=${om:-nomic-embed-text}
      ollama pull "$om" >>"$LOG" 2>&1 && log "✓ Ollama + модель $om" ;;
    mcp-ghostdesk)
      local mt
      # токен живёт в env-файле контейнера (GHOSTDESK_AUTH__TOKEN),
      # в secrets.yaml его может не быть — читаем оттуда, где он есть
      mt=$(sed -n 's/^GHOSTDESK_AUTH__TOKEN=//p' /opt/ghostdesk/ghostdesk.env 2>/dev/null | head -1)
      [[ -z "$mt" ]] && mt=$(yaml_val /etc/aistack/secrets.yaml GHOSTDESK_TOKEN)
      if [[ -z "$mt" ]]; then
        log "⚠ нет токена GhostDesk — сначала установите GhostDesk"
      else
        if oc mcp show ghostdesk >/dev/null 2>&1; then
          log "MCP ghostdesk уже зарегистрирован — пропускаю добавление"
          oc mcp reload >>"$LOG" 2>&1 || true
          continue
        fi
        # store не поддерживает SecretRef в mcp.headers → подстановка ${VAR}
        # токен кладём в env-файл gateway (0600)
        local _envf=/home/openclaw/.openclaw/gateway.systemd.env
        if ! grep -q '^GHOSTDESK_MCP_TOKEN=' "$_envf" 2>/dev/null; then
          printf 'GHOSTDESK_MCP_TOKEN=%s\n' "$mt" >> "$_envf"
          chown openclaw:openclaw "$_envf" 2>/dev/null || true
          chmod 600 "$_envf"
          log "GHOSTDESK_MCP_TOKEN добавлен в env-файл gateway"
        fi
        # --no-probe: работает при запущенном gateway (probe требует offline)
        # MCP всегда по http: loopback, шифрование не нужно (HTTPS даёт Caddy)
        if oc mcp add ghostdesk --url "http://127.0.0.1:3000/mcp" --transport streamable-http \
             --header 'Authorization=Bearer ${GHOSTDESK_MCP_TOKEN}' --timeout 60 --no-probe >>"$LOG" 2>&1; then
          oc mcp reload >>"$LOG" 2>&1 || true
          log "✓ MCP ghostdesk зарегистрирован (streamable-http, токен через env)"
          log "  статус: $(oc mcp status 2>/dev/null | grep -i ghostdesk | head -1)"
        else
          log "⚠ MCP ghostdesk не зарегистрирован — см. лог"
        fi
      fi ;;
    redroid)
      # Android 15 (Redroid) в Docker — рабочий стол Android для агента.
      # Образ: NDK-трансляция ARM (нужна для arm64-приложений) + LiteGapps
      # (Play Store/GMS, нужен приложениям с Play Integrity/PairIP).
      # Ядро: binder_linux, loop, dm_mod, ext4.
      # /system/apex — на реальном диске: на overlayfs st_dev=0:N, которого нет
      # в /sys/dev/block → apexd падает на BlockdevName (см. apexd_loop.cpp).
      local rimg="${REDROID_IMAGE:-erstt/redroid:15.0.0_ndk_litegapps_AVD}"
      local rdata=/opt/redroid/data
      local rapex=/opt/redroid/apex
      local rlib=/opt/redroid/libnb.so
      install -d -m 755 /opt/redroid "$rdata" "$rapex" >>"$LOG" 2>&1 || true
      cat > /etc/modules-load.d/aistack-redroid.conf <<'MOD' || true
binder_linux
loop
dm_mod
ext4
MOD
      # binderfs (новые ядра, напр. 7.x): Android сам монтирует binderfs —
      # устройства /dev/binder не нужны; старые ядра (6.x): binder_linux создаёт их
      local _bfs=0
      grep -qw binder /proc/filesystems 2>/dev/null && _bfs=1
      if (( _bfs == 0 )); then
        cat > /etc/modprobe.d/aistack-redroid.conf <<'MOD' || true
options binder_linux devices="binder,hwbinder,vndbinder"
MOD
        cat > /etc/udev/rules.d/99-aistack-binder.rules <<'RULE' || true
KERNEL=="binder", MODE="0666"
KERNEL=="hwbinder", MODE="0666"
KERNEL=="vndbinder", MODE="0666"
RULE
        modprobe binder_linux devices="binder,hwbinder,vndbinder" >>"$LOG" 2>&1 || true
        chmod 666 /dev/binder /dev/hwbinder /dev/vndbinder 2>/dev/null || true
      else
        modprobe binder_linux >>"$LOG" 2>&1 || true
        log "binderfs: ядро поддерживает binderfs — устройства не монтируем"
      fi
      modprobe loop >>"$LOG" 2>&1 || true
      modprobe dm_mod >>"$LOG" 2>&1 || true
      modprobe ext4 >>"$LOG" 2>&1 || true
      command -v adb >/dev/null 2>&1 || apt-get install -y -qq adb >>"$APTLOG" 2>&1 || true
      command -v dmsetup >/dev/null 2>&1 || apt-get install -y -qq dmsetup >>"$APTLOG" 2>&1 || true
      log "загрузка образа $rimg…"
      docker pull "$rimg" >>"$LOG" 2>&1 || { log "✗ не удалось скачать $rimg"; return 1; }
      docker rm -f redroid >>"$LOG" 2>&1 || true
      dmsetup remove_all >>"$LOG" 2>&1 || true
      local _cid _n=0
      if _cid=$(docker create "$rimg" 2>>"$LOG"); then
        rm -rf "${rapex:?}"/* >>"$LOG" 2>&1 || true
        (docker export "$_cid" 2>>"$LOG" | tar -x -C "$rapex" --strip-components=2 system/apex >>"$LOG" 2>&1) || true
        # native bridge ждёт libnb.so; в образе erstt есть только libndk_translation.so
        docker export "$_cid" 2>>"$LOG" | tar -xOf - system/lib64/libndk_translation.so > "$rlib" 2>>"$LOG" || true
        docker rm "$_cid" >>"$LOG" 2>&1 || true
      fi
      _n=$(ls "$rapex" 2>/dev/null | wc -l | tr -d ' ')
      log "apex на диске: $_n файлов · libnb: $([[ -s "$rlib" ]] && echo да || echo нет)"
      local -a _rbinds=(
        -v /dev/mapper/control:/dev/device-mapper
        -v "$rlib:/system/lib64/libnb.so"
        -v "$rapex:/system/apex"
        -v "$rdata:/data"
      )
      if (( _bfs == 0 )); then
        _rbinds+=(-v /dev/binder:/dev/binder -v /dev/hwbinder:/dev/hwbinder -v /dev/vndbinder:/dev/vndbinder)
      fi
      if docker run -d --privileged --restart unless-stopped \
           "${_rbinds[@]}" \
           -p 127.0.0.1:5555:5555 \
           --name redroid \
           "$rimg" \
           androidboot.redroid_width=720 androidboot.redroid_height=1280 \
           androidboot.redroid_dpi=320 androidboot.use_memfd=true \
           androidboot.redroid_gpu_mode=guest >>"$LOG" 2>&1; then
        adb connect 127.0.0.1:5555 >>"$LOG" 2>&1 || true
        local _i=0 _boot=""
        while (( _i < 60 )); do
          _boot=$(timeout 8 adb -s 127.0.0.1:5555 shell getprop sys.boot_completed </dev/null 2>/dev/null | tr -d '\r' || true)
          [[ "$_boot" == "1" ]] && break
          sleep 2; _i=$((_i+1))
        done
        if [[ "$_boot" == "1" ]]; then
          log "✓ Redroid: Android $(timeout 8 adb -s 127.0.0.1:5555 shell getprop ro.build.version.release </dev/null 2>/dev/null | tr -d '\r' || true), adb 127.0.0.1:5555"
          # доступ openclaw (агенту) к статусу/перезапуску Redroid через sudo-враппер
          local _and_lib="${AISTACK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}/lib/android.sh"
          if [[ -r "$_and_lib" ]]; then
            # shellcheck source=/dev/null
            source "$_and_lib" 2>/dev/null || true
            type android_agent_access >/dev/null 2>&1 && android_agent_access on >>"$LOG" 2>&1 || true
            type android_lmkd_fix >/dev/null 2>&1 && android_lmkd_fix >>"$LOG" 2>&1 || true
          fi
        else
          log "⚠ Redroid запущен, но boot_completed не дождались"
        fi
      else
        log "⚠ Redroid не запустился — причина в логе"
      fi ;;
    mcp-android)
      # MCP-сервер для Android (mobile-mcp) → инструменты Redroid агенту.
      if oc mcp show android >/dev/null 2>&1; then
        log "MCP android уже зарегистрирован — пропускаю"
        oc mcp reload >>"$LOG" 2>&1 || true
      elif oc mcp add android --command npx --arg -y --arg @mobilenext/mobile-mcp@latest \
             --no-probe >>"$LOG" 2>&1; then
        oc mcp reload >>"$LOG" 2>&1 || true
        log "✓ MCP android зарегистрирован (npx @mobilenext/mobile-mcp)"
      else
        log "⚠ не удалось добавить MCP android — см. лог"
      fi ;;
    ws-scrcpy)
      # Веб-просмотр Android (ws-scrcpy) — веб-клиент scrcpy на 127.0.0.1:8000.
      # Доступ: SSH-туннель (ssh -N -L 8000:127.0.0.1:8000 root@сервер) или Caddy:
      # web.yaml `android: <домен>` + ANDROID_WEB_PASSWORD в secrets.yaml.
      local wdir=/opt/ws-scrcpy
      command -v node >/dev/null 2>&1 || apt-get install -y -qq nodejs npm build-essential >>"$APTLOG" 2>&1 || true
      command -v npm >/dev/null 2>&1 || apt-get install -y -qq npm >>"$APTLOG" 2>&1 || true
      if [[ ! -f "$wdir/dist/index.js" ]]; then
        log "сборка ws-scrcpy…"
        if [[ ! -d "$wdir/.git" ]]; then
          rm -rf "$wdir"
          git clone -q https://github.com/NetrisTV/ws-scrcpy "$wdir" >>"$LOG" 2>&1 || log "⚠ не удалось клонировать ws-scrcpy"
        fi
        # патч: на HTTPS-странице выбирать «proxy over adb» по умолчанию
        python3 - "$wdir/src/app/googDevice/client/DeviceTracker.ts" >>"$LOG" 2>&1 <<'PYW' || true
import sys
p=sys.argv[1]; s=open(p).read()
old="if (lastSelected === proxyInterfaceName || !selectedInterfaceName) {"
new="if (lastSelected === proxyInterfaceName || !selectedInterfaceName || location.protocol === 'https:') {"
if old in s: open(p,'w').write(s.replace(old,new,1))
PYW
        (cd "$wdir" && npm install && npm run dist) >>"$LOG" 2>&1 || log "⚠ сборка ws-scrcpy не удалась — см. лог"
      fi
      if [[ -f "$wdir/dist/index.js" ]]; then
        cat > "$wdir/config.yaml" <<'YML' || true
runGoogTracker: true
runApplTracker: false
server:
  - secure: false
    port: 8000
YML
        cat > /etc/systemd/system/ws-scrcpy.service <<'UNIT' || true
[Unit]
Description=ws-scrcpy — веб-просмотр Android (Redroid)
After=network.target docker.service
Requires=docker.service

[Service]
Type=simple
WorkingDirectory=/opt/ws-scrcpy
Environment=CONFIG_PATH=/opt/ws-scrcpy/config.yaml
ExecStartPre=/bin/sh -c 'adb start-server >/dev/null 2>&1; adb connect 127.0.0.1:5555 >/dev/null 2>&1 || true'
ExecStart=/usr/bin/node /opt/ws-scrcpy/dist/index.js
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
        systemctl daemon-reload >>"$LOG" 2>&1 || true
        systemctl enable --now ws-scrcpy >>"$LOG" 2>&1 || true
        systemctl restart ws-scrcpy >>"$LOG" 2>&1 || true
        adb connect 127.0.0.1:5555 >>"$LOG" 2>&1 || true
        sleep 2
        if systemctl is-active --quiet ws-scrcpy && ss -ltn 2>/dev/null | grep -q ':8000 '; then
          log "✓ ws-scrcpy: http://127.0.0.1:8000 (туннель: ssh -N -L 8000:127.0.0.1:8000 root@<сервер>)"
          if grep -q '^android:' /etc/aistack/web.yaml 2>/dev/null; then
            log "  домен android есть в web.yaml — Caddy подхватит при aistack edge"
          else
            log "  домен: добавьте 'android: <домен>' в /etc/aistack/web.yaml и ANDROID_WEB_PASSWORD в secrets.yaml, затем aistack edge"
          fi
        else
          log "⚠ ws-scrcpy не запустился — см. лог"
        fi
      else
        log "⚠ ws-scrcpy не установлен — см. лог"
      fi ;;
    ghostdesk)
      # Конфигурация перенесена с прода: env-файл, TLS, том /home/agent, VNC 6080.
      local gd=/opt/ghostdesk
      local genv="$gd/ghostdesk.env"
      install -d -m 755 "$gd" >>"$LOG" 2>&1
      install -d -m 755 "$gd/home" >>"$LOG" 2>&1
      # entrypoint пишет конфиги в ~/.config/{sway,wayvnc,mako,swaybar} —
      # каталоги должны существовать, иначе контейнер уходит в рестарт-луп
      local _xdg
      for _xdg in .config .config/sway .config/wayvnc .config/mako .config/swaybar \
                  .local .local/share .local/state .cache; do
        mkdir -p "$gd/home/$_xdg" >>"$LOG" 2>&1 || true
      done
      chown -R openclaw:openclaw "$gd/home" 2>/dev/null || true
      install -d -m 755 "$gd/tls" >>"$LOG" 2>&1
      chown -R openclaw:openclaw "$gd/home" 2>/dev/null || true

      # env-файл: сохраняем существующий (там токен и VNC-пароль), иначе создаём
      if [[ ! -f "$genv" ]]; then
        local gtok gvnc
        gtok=$(openssl rand -hex 24)
        gvnc=$(openssl rand -hex 16)
        {
          echo "GHOSTDESK_AUTH__TOKEN=$gtok"
          echo "GHOSTDESK_VNC_PASSWORD=$gvnc"
          echo "GHOSTDESK_IDLE__TIMEOUT_SECS=0"
          echo "GHOSTDESK_MCP__ALLOWED_HOSTS=localhost,127.0.0.1,::1"
          echo "TZ=Europe/Moscow"
          echo "LANG=en_US.UTF-8"
        } > "$genv"
        chmod 600 "$genv"
        log "создан env-файл GhostDesk (токен + VNC-пароль)"
      else
        log "env-файл GhostDesk уже есть — сохраняю"
      fi
      # VNC-пароль нужен caddy_sync для basic_auth → дублируем в secrets.yaml
      local _gv; _gv=$(sed -n 's/^GHOSTDESK_VNC_PASSWORD=//p' "$genv" | head -1)
      if [[ -n "$_gv" ]] && ! yaml_val /etc/aistack/secrets.yaml GHOSTDESK_VNC_PASSWORD >/dev/null 2>&1; then
        if ! grep -q '^GHOSTDESK_VNC_PASSWORD:' /etc/aistack/secrets.yaml 2>/dev/null; then
          printf 'GHOSTDESK_VNC_PASSWORD: %s\n' "$_gv" >> /etc/aistack/secrets.yaml
          chmod 600 /etc/aistack/secrets.yaml
          log "GHOSTDESK_VNC_PASSWORD добавлен в secrets.yaml (для basic_auth)"
        fi
      fi

      # TLS внутри контейнера НЕ включаем: MCP ходит по loopback (127.0.0.1),
      # шифрование там не нужно. Снаружи HTTPS даёт Caddy.
      # Файлы /opt/ghostdesk/tls больше не нужны — оставлены на всякий случай.
      local scheme=http
      log "TLS внутри контейнера выключен — MCP по http (loopback), HTTPS даёт Caddy"

      docker rm -f ghostdesk >>"$LOG" 2>&1 || true
      if docker run -d --name ghostdesk --restart unless-stopped \
           --env-file "$genv" \
           -p 127.0.0.1:3000:3000 \
           -p 127.0.0.1:6080:6080 \
           -v "$gd/home:/home/agent" \
           ghcr.io/yv17labs/ghostdesk:latest >>"$LOG" 2>&1; then
        local i=0
        while (( i < 30 )); do
          curl -sfk --max-time 3 "$scheme://127.0.0.1:3000/health/ready" >/dev/null 2>&1 && break
          sleep 2; i=$((i+1))
        done
        if curl -sfk --max-time 3 "$scheme://127.0.0.1:3000/health/ready" >/dev/null 2>&1; then
          local gtok2 _envf=/home/openclaw/.openclaw/gateway.systemd.env
          gtok2=$(sed -n 's/^GHOSTDESK_AUTH__TOKEN=//p' "$genv" | head -1)
          # store не поддерживает SecretRef в mcp.headers → токен в env gateway
          if [[ -n "$gtok2" ]]; then
            # всегда синхронизируем токен (контейнер мог быть пересоздан с новым)
            if ! grep -qx "GHOSTDESK_MCP_TOKEN=$gtok2" "$_envf" 2>/dev/null; then
              python3 - "$_envf" "$gtok2" <<'PYENV'
import sys
p, tok = sys.argv[1], sys.argv[2]
lines = [l for l in open(p).read().splitlines() if not l.startswith('GHOSTDESK_MCP_TOKEN=')]
lines.append(f'GHOSTDESK_MCP_TOKEN={tok}')
open(p, 'w').write('\n'.join(lines) + '\n')
PYENV
              chown openclaw:openclaw "$_envf" 2>/dev/null || true
              chmod 600 "$_envf"
              log "GHOSTDESK_MCP_TOKEN синхронизирован в env gateway"
            fi
          fi
          log "✓ GhostDesk готов: 127.0.0.1:3000/mcp ($scheme) · VNC 127.0.0.1:6080"
        else
          log "⚠ GhostDesk запущен, но /health/ready не ответил"
        fi
      else
        log "⚠ GhostDesk не запустился — причина в логе"
      fi ;;
    n8n)
      docker volume create n8n_data >>"$LOG" 2>&1
      docker rm -f n8n >>"$LOG" 2>&1 || true
      if docker run -d --name n8n --restart unless-stopped -p 127.0.0.1:5678:5678 -v n8n_data:/home/node/.n8n docker.n8n.io/n8nio/n8n >>"$LOG" 2>&1; then
        log "✓ N8N запущен на 127.0.0.1:5678"
      else
        log "⚠ N8N не запустился — причина в логе"
      fi ;;
    searxng)
      docker rm -f searxng >>"$LOG" 2>&1 || true
      mkdir -p /etc/aistack/searxng
      if [[ ! -f /etc/aistack/searxng/settings.yml ]]; then
        cat > /etc/aistack/searxng/settings.yml <<'YML'
use_default_settings: true
server:
  secret_key: "aistack-local"
  limiter: false
  image_proxy: false
search:
  formats:
    - html
    - json
YML
      fi
      if docker run -d --name searxng --restart unless-stopped \
           -p 127.0.0.1:8888:8080 \
           -v /etc/aistack/searxng:/etc/searxng \
           docker.io/searxng/searxng:latest >>"$LOG" 2>&1; then
        local i=0
        while (( i < 20 )); do
          curl -sf --max-time 2 "http://127.0.0.1:8888/search?q=test&format=json" >/dev/null 2>&1 && break
          sleep 2; i=$((i+1))
        done
        local i2=0
        while (( i2 < 20 )); do
          curl -sf --max-time 2 "http://127.0.0.1:8888/search?q=test&format=json" >/dev/null 2>&1 && break
          sleep 2; i2=$((i2+1))
        done
        log "✓ SearXNG: 127.0.0.1:8888 (JSON включён, только localhost)"
      else
        log "⚠ SearXNG не запустился — причина в логе"
      fi ;;
    stt)
      # tools.media.audio: Groq whisper основной, RouterAI резерв.
      # ВАЖНО: params модели до API не доходят — отключение размышлений
      # делается через --thinking off (cron) или /think off (сессия).
      local _stt_json=/tmp/aistack-stt.json
      cat > "$_stt_json" <<'JSON'
{"tools":{"media":{
  "audio":{"enabled":true,"timeoutSeconds":180,"language":"ru"},
  "models":[
    {"provider":"groq","model":"whisper-large-v3-turbo","capabilities":["audio"],"type":"provider","timeoutSeconds":120},
    {"provider":"routerai","model":"openai/whisper-large-v3-turbo","capabilities":["audio"],"type":"provider","baseUrl":"https://routerai.ru/api/v1","timeoutSeconds":180}
  ]}}}
JSON
      if oc config patch --file "$_stt_json" --dry-run >>"$LOG" 2>&1 \
         && oc config patch --file "$_stt_json" >>"$LOG" 2>&1; then
        log "✓ распознавание речи: groq (основной) → routerai (резерв)"
      else
        log "⚠ не удалось настроить распознавание речи"
      fi
      rm -f "$_stt_json" ;;
    tts)
      local tp tv tm tk tmod
      tp=$(yaml_val /etc/aistack/profile.yaml tts_provider)
      tv=$(yaml_val /etc/aistack/profile.yaml tts_voice)
      tm=$(yaml_val /etc/aistack/profile.yaml tts_mode)
      tmod=$(yaml_val /etc/aistack/profile.yaml tts_model)
      tk=$(yaml_val /etc/aistack/secrets.yaml TTS_API_KEY)
      case "$tp" in
        "локальный CLI"|espeak|tts-local-cli)
          command -v espeak-ng >/dev/null 2>&1 || apt-get install -y -qq espeak-ng >>"$APTLOG" 2>&1 || true
          cat > /tmp/tts.patch.json <<'JSON'
{"tts":{"auto":"always","provider":"tts-local-cli",
 "providers":{"tts-local-cli":{"command":"espeak-ng","args":["-v","ru","-w","{output}","{text}"]}}}}
JSON
          ;;
        "Timeweb (gpt-4o-mini-tts)")
          cat > /tmp/tts.patch.json <<JSON
{"tts":{"auto":"${tm:-always}","provider":"openai",
 "providers":{"openai":{"voice":"${tv:-alloy}","model":"${tmod:-openai/gpt-4o-mini-tts}",
  "baseUrl":"https://api.timeweb.ai/v1",
  "apiKey":{"source":"store","provider":"store","id":"TIMEWEB_AI_KEY"}}}}}
JSON
          ;;
        "RouterAI (fish-audio/s2-pro)")
          cat > /tmp/tts.patch.json <<JSON
{"tts":{"auto":"${tm:-always}","provider":"openai",
 "providers":{"openai":{"voice":"${tv:-alloy}","model":"${tmod:-fish-audio/s2-pro}",
  "baseUrl":"https://routerai.ru/api/v1",
  "apiKey":{"source":"store","provider":"store","id":"LLM_ROUTERAI_KEY"}}}}}
JSON
          ;;
        "")
          log "⏸ TTS — не настроен (провайдер не выбран)"; return 0 ;;
        *)
          local vj=""
          [[ -n "$tv" ]] && vj="\"voice\":\"$tv\""
          [[ -n "$tmod" ]] && vj="${vj:+$vj,}\"model\":\"$tmod\""
          [[ -n "$tk" ]] && vj="${vj:+$vj,}\"apiKey\":{\"source\":\"store\",\"provider\":\"store\",\"id\":\"TTS_API_KEY\"}"
          printf '{"tts":{"auto":"%s","provider":"%s","providers":{"%s":{%s}}}}' \
            "${tm:-always}" "$tp" "$tp" "$vj" > /tmp/tts.patch.json
          ;;
      esac
      if python3 -c "import json;json.load(open('/tmp/tts.patch.json'))" 2>/dev/null \
         && oc config patch --file /tmp/tts.patch.json --dry-run >>"$LOG" 2>&1 \
         && oc config patch --file /tmp/tts.patch.json >>"$LOG" 2>&1; then
        log "✓ TTS: $tp${tv:+, голос $tv}${tmod:+, модель $tmod}"
      else
        log "⚠ TTS не применён — см. лог"
      fi ;;
    web-search)
      local sp sk
      sp=$(yaml_val /etc/aistack/profile.yaml search_provider)
      sk=$(yaml_val /etc/aistack/secrets.yaml SEARCH_API_KEY)
      if [[ -z "$sp" ]]; then
        log "⏸ Веб-поиск — не настроен (провайдер не выбран)"
      elif [[ "$sp" == "searxng" ]]; then
        # нужен официальный плагин + конфиг plugins.entries.searxng
        if ! oc plugins list 2>/dev/null | grep -q searxng; then
          oc plugins install @openclaw/searxng-plugin >>"$LOG" 2>&1
        fi
        cat > /tmp/ws.patch.json <<'JSON'
{"tools":{"web":{"search":{"enabled":true,"provider":"searxng"}}},
 "plugins":{"entries":{"searxng":{"enabled":true,"config":{"webSearch":{"baseUrl":"http://127.0.0.1:8888","categories":"general","language":"ru"}}}}}}
JSON
        oc config patch --file /tmp/ws.patch.json --dry-run >>"$LOG" 2>&1 \
          && oc config patch --file /tmp/ws.patch.json >>"$LOG" 2>&1 \
          && log "✓ Веб-поиск: SearXNG (127.0.0.1:8888, плагин searxng)" || log "⚠ Веб-поиск не применён — см. лог"
      elif [[ -n "$sk" ]]; then
        cat > /tmp/ws.patch.json <<JSON
{"tools":{"web":{"search":{"enabled":true,"provider":"$sp"}}},
 "plugins":{"entries":{"$sp":{"enabled":true,"config":{"webSearch":{"apiKey":{"source":"store","provider":"store","id":"SEARCH_API_KEY"}}}}}}}
JSON
        oc config patch --file /tmp/ws.patch.json --dry-run >>"$LOG" 2>&1 \
          && oc config patch --file /tmp/ws.patch.json >>"$LOG" 2>&1 \
          && log "✓ Веб-поиск: $sp" || log "⚠ Веб-поиск не применён — см. лог"
      else
        log "⏸ Веб-поиск: для $sp нужен API-ключ"
      fi ;;
    verify)
      # согласованность версий и состояния
      local cli gw act
      cli=$(oc --version 2>/dev/null | awk "{print \$2}" | head -1)
      gw=$(oc update status 2>/dev/null | awk -F"│" "/Gateway  /{gsub(/ /,\"\",\$3);print \$3}" | head -c 20)
      act=$(oc update status 2>/dev/null | awk -F"│" "/Active release/{print \$3}" | grep -oE "[0-9]{4}\.[0-9]+\.[0-9]+" | head -1)
      log "CLI=${cli:-?} active=${act:-?} gateway=${gw:-?}"
      if [[ -n "$cli" && -n "$act" && "$cli" != "$act" ]]; then
        log "✗ CLI и Active release расходятся — база могла быть обновлена другой версией"
      else
        log "версии согласованы"
      fi
      # официальные проверки OpenClaw
      oc doctor >>"$LOG" 2>&1 && log "doctor: ok" || log "⚠ doctor нашёл проблемы"
      oc gateway health >>"$LOG" 2>&1 && log "gateway health: ok" || log "✗ gateway недоступен"
      oc secrets audit >>"$LOG" 2>&1 && log "secrets audit: ok" || log "⚠ secrets audit: не все секреты резолвятся"
      oc security audit --deep >>"$LOG" 2>&1 && log "security audit: ok" || log "⚠ security audit: есть замечания"
      oc memory status >>"$LOG" 2>&1 && log "memory status: ok" || log "⚠ memory status"
      oc sandbox explain >>"$LOG" 2>&1 && log "sandbox explain: ok" || log "⚠ sandbox explain"
      if oc update status 2>/dev/null | grep -q "Warning: Custom systemd Service"; then
        log "⚠ юнит кастомный — встроенное обновление не сработает"
      else
        log "юнит: штатный"
      fi
      local ok=0 bad=0 line=""
      chk() { if eval "$2" >/dev/null 2>&1; then log "✓ $1"; ok=$((ok+1)); else log "⚠ $1"; bad=$((bad+1)); fi; }
      # службы
      local u
      for u in caddy docker; do chk "служба $u" "systemctl is-active --quiet $u"; done
      for u in tproxy-panel tproxy-server mtproxy web-proxy-panel-firewall; do
        systemctl list-unit-files "$u.service" >/dev/null 2>&1 && chk "служба $u" "systemctl is-active --quiet $u"
      done
      # порты
      local p
      for p in 80 443; do chk "порт $p" "ss -ltn | awk '{print \$4}' | grep -q ':$p\$'"; done
      chk "порт 5678 (n8n)" "ss -ltn | awk '{print \$4}' | grep -q ':5678\$'"
      # HTTP локально
      chk "HTTP 127.0.0.1:5678" "curl -fsS -o /dev/null --max-time 5 http://127.0.0.1:5678"
      # OpenClaw
      chk "openclaw CLI" "command -v openclaw"
      chk "gateway status" "timeout 15 oc gateway status"
      # Telegram
      if [[ -n "${TELEGRAM_BOT_TOKEN:-}" ]]; then
        chk "telegram getMe" "curl -fsS --max-time 8 'https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/getMe' | grep -q '\"ok\":true'"
      fi
      # Docker-контейнеры
      chk "контейнеры running" "[[ -n \"\$(docker ps -q 2>/dev/null)\" ]]"
      # TLS домена панели
      local d="${PANEL_DOMAIN:-}"
      if [[ -n "$d" ]]; then
        chk "HTTPS $d" "curl -fsS -o /dev/null --max-time 10 https://$d"
        local days
        days=$(echo | timeout 10 openssl s_client -servername "$d" -connect "$d:443" 2>/dev/null | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2)
        if [[ -n "$days" ]]; then
          local left=$(( ( $(date_to_epoch "$days" 2>/dev/null || date +%s) - $(date +%s) ) / 86400 ))
          (( left > 7 )) && log "✓ TLS $d — $left дней" || log "⚠ TLS $d — $left дней"
        fi
      fi
      log "итог: $ok прошло, $bad предупреждений"
      (( bad == 0 )) || return 0 ;;
  esac
}

# --- схема OpenClaw: читаем по факту, а не по памяти ------------------------
SCHEMA_DIR="/etc/aistack/schema"
schema_snapshot() {
  mkdir -p "$SCHEMA_DIR"
  local ver out
  ver=$(openclaw --version 2>/dev/null | awk '{print $2}')
  out="$SCHEMA_DIR/openclaw-${ver:-unknown}.json"
  if [[ ! -s "$out" ]]; then
    oc config schema > "$out" 2>/dev/null || { log "✗ не удалось получить схему"; return 1; }
    log "схема сохранена: $out"
  fi
  printf '%s' "$out"
}
schema_has() {
  python3 -c '
import json,sys
d=json.load(open(sys.argv[1])); n=d
for k in sys.argv[2].split("."):
    n=n.get("properties",{}).get(k,{})
sys.exit(0 if n else 1)
' "$2" "$1" 2>/dev/null
}

# --- применение патча конфига с offline-фолбэком ----------------------------
OC_OFFLINE_FLAG=""
oc_detect_offline_flag() {
  if openclaw config patch --help 2>/dev/null | grep -q -- '--offline'; then
    OC_OFFLINE_FLAG="--offline"
    log "config patch: поддержка --offline есть"
  else
    log "config patch: --offline нет, будет stop/patch/start"
  fi
}
oc_config_mutate() {
  local file="$1"
  if [[ -n "$OC_OFFLINE_FLAG" ]]; then
    oc config patch --file '$file' $OC_OFFLINE_FLAG >>"$LOG" 2>&1 && return 0
  fi
  if timeout 10 oc gateway status >/dev/null 2>&1; then
    oc config patch --file '$file' >>"$LOG" 2>&1 && return 0
    log "живой патч не прошёл — перехожу в offline"
  fi
  systemctl --user -M openclaw@ stop openclaw-gateway >>"$LOG" 2>&1 || true
  sleep 3
  local rc=0
  oc config patch --file '$file' >>"$LOG" 2>&1 || rc=$?
  systemctl --user -M openclaw@ start openclaw-gateway >>"$LOG" 2>&1 || true
  local i=0
  while (( i < 40 )); do
    if timeout 5 oc gateway status >/dev/null 2>&1; then break; fi
    sleep 3; i=$((i+1))
  done
  return $rc
}

# была ли последняя ошибка из-за памяти
oom_detected() {
  dmesg 2>/dev/null | tail -40 | grep -qiE "out of memory|oom-kill|killed process" \
    || journalctl -k -n 40 --no-pager 2>/dev/null | grep -qiE "out of memory|oom-kill"
}

run_task() {
  local name="$1" desc="$2" crit="$3" attempt=0 ok=0
  log "▶ $desc — начало"; status "● $desc"; echo "$name" >> "$RUNNING"
  while (( attempt < 2 )); do
    attempt=$((attempt+1))
    if task_cmd "$name"; then ok=1; break; fi
    (( ok == 1 )) && break
    if (( attempt == 1 )) && oom_detected; then
      log "⚠ $desc — похоже на нехватку памяти, повторяю попытку"
      sleep 5
      continue
    fi
    break
  done
  if (( ok == 0 )); then
    echo "$name" >> "$ERRS"; log "✗ $desc — ОШИБКА"
    if [[ "$crit" == "1" ]]; then
      echo "$name" >> "$STOP"; status "✗ Критическая ошибка: $desc — установка остановлена"
    else
      status "⚠ $desc — ошибка, продолжаю"
    fi
    sed_i "/^$name\$/d" "$RUNNING" 2>/dev/null || true
    return 1
  fi
  echo "$name" >> "$DONE"
  local qn; qn=$(head -n1 "$QUEUE" 2>/dev/null || true)
  if [[ -n "$qn" ]]; then sed_i '1d' "$QUEUE"; echo "$qn" >> "$SEL"; fi
  sed_i "/^$name\$/d" "$RUNNING" 2>/dev/null || true
  echo "$(wc -l < "$DONE")/${#TASKS[@]}" > "$PROG"
  log "✓ $desc — готово"
}


svc_dir() {
  local d base
  base=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  for d in "$base/services.d" "$base/../services.d" "$base/../../services.d" \
           /opt/aistack/services.d /root/ui/services.d /etc/aistack/services.d; do
    [[ -d "$d" ]] && { printf '%s' "$d"; return 0; }
  done
}

# проверка обязательных настроек сервиса (requires: profile.path)
req_ok() {
  local id="$1" dir req key val
  dir=$(svc_dir); [[ -r "$dir/$id.yaml" ]] || return 0
  req=$(sed -n 's/^requires:[[:space:]]*//p' "$dir/$id.yaml" | head -1 | sed 's/#.*//' | tr -d '" ')
  [[ -z "$req" ]] && return 0
  key="${req##*.}"
  val=$(yaml_val /etc/aistack/profile.yaml "$key")
  [[ -n "$val" ]]
}

port_check() {
  local id="$1" dir ports p
  dir=$(svc_dir); [[ -r "$dir/$id.yaml" ]] || return 0
  ports=$(sed -n 's/^ports:[[:space:]]*//p' "$dir/$id.yaml" | head -1 | tr -d '[]"')
  [[ -z "$ports" ]] && return 0
  for p in ${ports//,/ }; do
    if ss -ltn 2>/dev/null | awk '{print $4}' | grep -qE "[:.]$p$"; then
      log "⚠ порт $p уже занят — $id может не запуститься"
    fi
  done
}

wait_deps() {
  local deps="$1" d
  local -a arr=()
  if [[ -n "$deps" ]]; then IFS=',' read -ra arr <<<"$deps"; fi
  for d in ${arr[@]+"${arr[@]}"}; do
    if [[ -z "$d" ]]; then continue; fi
    while ! is_done "$d" && ! is_bad "$d"; do
      if [[ -s "$STOP" ]]; then return 1; fi
      sleep 0.2
    done
    if is_bad "$d"; then return 1; fi
  done
}

queue_len() { grep -c . "$QUEUE" 2>/dev/null || echo 0; }
main() {
  oc_detect_offline_flag
  local entry name deps crit desc
  for entry in "${TASKS[@]}"; do
    IFS='|' read -r name deps crit desc <<<"$entry"
    if ! want "$name"; then
      echo "$name" >> "$SKIP"; log "– $desc — не выбрано"; continue
    fi
    port_check "$name"
    if ! req_ok "$name"; then
      echo "$name" >> "$SKIP"; log "⏸ $desc — ждёт настройки (обязательный параметр не задан)"; continue
    fi
    ( if ! wait_deps "$deps"; then
        echo "$name" >> "$SKIP"; log "– $desc — пропущено (зависимость не выполнена)"; exit 0
      fi
      run_task "$name" "$desc" "$crit" || exit 1 ) &
  done
  wait || true
  if [[ -s "$STOP" ]]; then log "остановлено критической ошибкой"
  elif [[ -s "$ERRS" ]]; then status "⚠ Завершено с предупреждениями: $(tr '\n' ' ' < "$ERRS")"
  elif [[ -s "$SKIP" ]]; then status "✓ Завершено, пропущено: $(tr '\n' ' ' < "$SKIP")"
  else status "✓ Установка завершена"; fi
  log "движок завершён"
  # R9: зафиксировать итог установки (для `aistack report`)
  local _root; _root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
  if [[ -r "$_root/lib/report.sh" ]]; then
    # shellcheck disable=SC1091
    . "$_root/lib/core.sh" 2>/dev/null || true
    . "$_root/lib/report.sh" 2>/dev/null || true
    type rpt_save >/dev/null 2>&1 && rpt_save 2>/dev/null || true
  fi
}
main "$@"
