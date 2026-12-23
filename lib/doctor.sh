#!/usr/bin/env bash
# doctor.sh — единая диагностика. Только чтение, кроме --fix.

[[ -n "${AISTACK_DOCTOR_LOADED:-}" ]] && return 0
AISTACK_DOCTOR_LOADED=1

GATEWAY_ENV="/etc/openclaw-gateway.env"
ADMIN_ENV="/etc/openclaw-admin.env"
BACKUP_ENV="/etc/openclaw-s3-backup.env"

# ============================================================
# HOST
# ============================================================
doctor_host() {
  group_header "HOST" || return 0

  # диск
  local avail_kb
  avail_kb=$( { df -Pk / 2>/dev/null || true; } | awk 'NR==2{print $4}')
  if [[ -n "$avail_kb" ]]; then
    local avail_gb=$(( avail_kb / 1024 / 1024 ))
    if (( avail_gb < 3 )); then
      rep err HOST "диск: ${avail_gb}G свободно" "мало места, нужно ≥ 3G"
    elif (( avail_gb < 10 )); then
      rep warn HOST "диск: ${avail_gb}G свободно" "рекомендуется ≥ 10G"
    else
      rep ok HOST "диск: ${avail_gb}G свободно"
    fi
  else
    rep skip HOST "диск: не удалось определить"
  fi

  # память
  local mem_avail mem_total
  mem_avail=$(awk '/MemAvailable/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo 0)
  mem_total=$(awk '/MemTotal/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo 0)
  if (( mem_total == 0 )); then
    rep skip HOST "RAM: /proc/meminfo недоступен"
  elif (( mem_total > 0 )); then
    # какие «тяжёлые» сервисы запущены и сколько едят
    local _svc_mem="" _sid _sst _smem
    for _sid in ghostdesk n8n searxng; do
      _sst=$(docker inspect "$_sid" --format '{{.State.Status}}' 2>/dev/null | tr -d '\n' || true)
      [[ "$_sst" == "running" ]] || continue
      _smem=$(docker stats --no-stream --format '{{.MemUsage}}' "$_sid" 2>/dev/null | cut -d/ -f1 | tr -d ' ')
      _svc_mem+="${_sid} ${_smem:-?} "
    done
    if (( mem_avail < 500 )); then
      if [[ -n "$_svc_mem" ]]; then
        rep err HOST "RAM: ${mem_avail}M свободно из ${mem_total}M" \
          "aistack services stop <id> (запущены: ${_svc_mem})"
      else
        rep err HOST "RAM: ${mem_avail}M свободно из ${mem_total}M" "мало, проверить утечки"
      fi
    elif (( mem_avail < 1000 )); then
      rep warn HOST "RAM: ${mem_avail}M свободно из ${mem_total}M${_svc_mem:+ · $_svc_mem}"
    else
      rep ok HOST "RAM: ${mem_avail}M свободно из ${mem_total}M${_svc_mem:+ · $_svc_mem}"
    fi
  fi

  # ufw
  if have ufw; then
    if ufw status 2>/dev/null | grep -qi 'Status: active'; then
      rep ok HOST "ufw активен"
    else
      rep err HOST "ufw выключен" "ufw enable"
    fi
  else
    rep skip HOST "ufw не установлен"
  fi

  # fail2ban
  if have fail2ban-client; then
    if systemctl is-active --quiet fail2ban 2>/dev/null; then
      local bans
      bans=$( { fail2ban-client status 2>/dev/null || true; } | sed -n 's/.*Jail list:[[:space:]]*//p' | tr ',' '\n' | wc -l | tr -d ' ')
      rep ok HOST "fail2ban активен (jails: ${bans:-0})"
    else
      rep err HOST "fail2ban не активен" "systemctl start fail2ban"
    fi
  else
    rep skip HOST "fail2ban не установлен"
  fi

  # синхронизация времени
  if have timedatectl; then
    local sync
    sync=$( { timedatectl show -p NTPSynchronized --value 2>/dev/null || true; } | head -1)
    if [[ "$sync" == "yes" ]]; then
      rep ok HOST "время синхронизировано"
    elif [[ "$sync" == "no" ]]; then
      rep warn HOST "время не синхронизировано" "aistack doctor --fix timesync"
    else
      rep skip HOST "время: статус NTP неизвестен"
    fi
  else
    rep skip HOST "time sync: timedatectl недоступен"
  fi

  # обязательные пакеты (rclone нужен только серверу — бэкапы)
  local missing=() p _pkgs
  _pkgs=(curl jq openssl sqlite3 rclone)
  oc_is_remote && _pkgs=(curl jq openssl sqlite3)
  for p in "${_pkgs[@]}"; do
    have "$p" || missing+=("$p")
  done
  if (( ${#missing[@]} == 0 )); then
    rep ok HOST "пакеты: curl jq openssl sqlite3 rclone"
  else
    rep warn HOST "нет пакетов: ${missing[*]}" "apt-get install -y ${missing[*]}"
  fi

  # упавшие юниты
  local failed
  failed=$( { systemctl list-units --state=failed --no-legend --no-pager 2>/dev/null || true; } | wc -l | tr -d ' ')
  if [[ "${failed:-0}" -gt 0 ]]; then
    local names
    names=$( { systemctl list-units --state=failed --no-legend --no-pager 2>/dev/null || true; } | awk '{print $1}' | head -5 | tr '\n' ' ')
    rep warn HOST "упавшие юниты: ${failed}" "$names"
  else
    rep ok HOST "упавших systemd-юнитов нет"
  fi
}

# ============================================================
# EDGE & COVER
# ============================================================
doctor_edge() {
  group_header "EDGE & COVER" || return 0

  # remote-клиент (Mac): edge и сертификаты живут на сервере
  if oc_is_remote; then
    rep skip EDGE "remote-клиент: edge и сертификаты — на сервере"
    return 0
  fi

  if systemctl is-active --quiet caddy 2>/dev/null; then
    rep ok EDGE "Caddy активен"
  elif have caddy; then
    rep err EDGE "Caddy установлен, но не активен" "systemctl start caddy"
  else
    rep skip EDGE "Caddy не установлен"
  fi

  # SSH: вход по паролю при наличии ключей — лишняя поверхность атаки.
  if [[ -f /etc/ssh/sshd_config ]]; then
    local pwa keys
    # sshd -T даёт действующий конфиг с учётом Include и порядком файлов
    # без exit в awk: иначе sshd получает SIGPIPE, а pipefail превращает это в rc=141
    # sshd -T может вернуть rc!=0 (macOS: «no hostkeys available»), а set -e
    # убивает весь doctor. Поэтому глушим код возврата и проверяем пустоту.
    pwa=$(sshd -T 2>/dev/null | awk 'tolower($1)=="passwordauthentication" && !f {print tolower($2); f=1}' || true)
    [[ -n "$pwa" ]] || pwa=""
    # без пайпа: awk читает все файлы и считает сам (pipefail+head/grep -c давали SIGPIPE)
    keys=$(awk '/^ssh-/{n++} END{print n+0}' \
             /root/.ssh/authorized_keys /home/*/.ssh/authorized_keys 2>/dev/null || echo 0)
    if [[ "$pwa" == "yes" && "${keys:-0}" -gt 0 ]]; then
      rep warn HOST "вход по паролю включён, хотя ключей ${keys} — можно отключить" \
        "PasswordAuthentication no в /etc/ssh/sshd_config.d/"
    elif [[ "$pwa" == "yes" && "${keys:-0}" -eq 0 ]]; then
      rep warn HOST "вход по паролю включён и SSH-ключей нет" \
        "сначала добавь ключ, потом отключай пароль"
    else
      rep ok HOST "SSH: только по ключам"
    fi
  fi

  # WPP 3.x (reserve_hysteria_port) требует, чтобы файл начинался с "{":
  # re.match(r"\s*\{") не пропускает комментарии.
  if [[ -f "$CADDYFILE" ]]; then
    local first_char
    # комментарии в начале допустимы — смотрим первый ЗНАЧИМЫЙ символ
    first_char=$( { grep -v '^[[:space:]]*#' "$CADDYFILE" 2>/dev/null || true; } | tr -d '[:space:]' | cut -c1)
    if [[ "$first_char" == "{" ]]; then
      rep ok EDGE "Caddyfile начинается с глобального блока"
    else
      rep warn EDGE "Caddyfile начинается не с «{» — установка WPP 3.x упадёт" \
        "перенести комментарии внутрь глобального блока"
    fi
  fi

  local domain
  # 1) явное значение из env, 2) из Caddyfile (site-блок с reverse_proxy на порт
  # gateway), 3) из манифеста сервиса, 4) только потом дефолт.
  domain=$(env_get "$GATEWAY_ENV" OPENCLAW_DOMAIN 2>/dev/null || true)
  if [[ -z "$domain" && -f "$CADDYFILE" ]]; then
    # awk уже делает exit после первого совпадения — head не нужен (SIGPIPE под pipefail)
    domain=$(awk -v port="${OPENCLAW_PORT:-18789}" '
      /^[A-Za-z0-9._-]+[ \t]*\{[ \t]*$/ { site=$1 }
      $0 ~ ("127\\.0\\.0\\.1:" port) && site != "" { print site; exit }
    ' "$CADDYFILE" 2>/dev/null || true)
  fi
  if [[ -z "$domain" && -f /etc/application-stack/services/openclaw.json ]]; then
    domain=$(jq -r '.domains.panel // .domains.mode? // empty' /etc/application-stack/services/openclaw.json 2>/dev/null || true)
  fi
  [[ -n "$domain" ]] || domain="openclaw.example.com"

  # DNS
  local ip_a server_ip
  ip_a=""
  if have getent; then
    ip_a=$( { getent ahostsv4 "$domain" 2>/dev/null || true; } | awk 'NR==1{print $1}')
  elif have dig; then
    ip_a=$( { dig +short A "$domain" 2>/dev/null || true; } | grep -E '^([0-9]{1,3}\.){3}[0-9]{1,3}$' | head -1 || true)
  fi
  printf '%s' "$ip_a" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}$' || ip_a=""
  server_ip=$(curl -s -m 5 https://api.ipify.org 2>/dev/null || true)
  if [[ -n "$ip_a" && -n "$server_ip" ]]; then
    if [[ "$ip_a" == "$server_ip" ]]; then
      rep ok EDGE "DNS ${domain} → ${ip_a}"
    else
      rep warn EDGE "DNS ${domain} → ${ip_a}, сервер: ${server_ip}" "проверить A-запись"
    fi
  else
    rep skip EDGE "DNS ${domain}: не удалось проверить"
  fi

  # сертификат
  if have openssl && [[ -n "$domain" ]]; then
    local end_date days
    end_date=$( { echo | timeout 8 openssl s_client -servername "$domain" -connect "${domain}:443" 2>/dev/null || true; } \
      | { openssl x509 -noout -enddate 2>/dev/null || true; } | cut -d= -f2)
    if [[ -n "$end_date" ]]; then
      local end_ts now_ts
      end_ts=$(date_to_epoch "$end_date" || true)
      now_ts=$(date +%s)
      if [[ -n "$end_ts" ]]; then
        days=$(( (end_ts - now_ts) / 86400 ))
        if (( days < 7 )); then
          rep err EDGE "сертификат ${domain}: ${days} дней" "скоро истечёт"
        elif (( days < 21 )); then
          rep warn EDGE "сертификат ${domain}: ${days} дней"
        else
          rep ok EDGE "сертификат ${domain}: ${days} дней"
        fi
      else
        rep skip EDGE "сертификат ${domain}: не удалось разобрать дату"
      fi
    else
      rep warn EDGE "сертификат ${domain}: не удалось прочитать"
    fi
  fi

  # домены сервисов из web.yaml (то, что реально опубликовано)
  local wy=/etc/aistack/web.yaml
  if [[ -r "$wy" ]]; then
    local svc host code checked=0
    while IFS=':' read -r svc host; do
      svc=$(echo "$svc" | tr -d ' '); host=$(echo "$host" | tr -d ' "')
      [[ -z "$svc" || "$svc" == "hosts" || "$svc" == "web" ]] && continue
      [[ -z "$host" ]] && continue
      checked=$((checked+1))
      # openclaw на / отдаёт 404 (API, не сайт) — проверяем /health
      if [[ "$svc" == "openclaw" ]]; then
        code=$(http_code "https://$host/health")
      else
        code=$(http_code "https://$host")
      fi
      if [[ "$code" == "200" || "$code" == "302" || "$code" == "401" || "$code" == "403" ]]; then
        rep ok EDGE "сервис ${svc}: https://${host} → HTTP ${code}"
      else
        rep warn EDGE "сервис ${svc}: https://${host} → HTTP ${code}" "проверить Caddy и сервис"
      fi
    done < "$wy"
    if (( checked == 0 )); then rep skip EDGE "в web.yaml нет опубликованных доменов"; fi
  else
    rep skip EDGE "web.yaml не найден — домены сервисов не настроены"
  fi
}

# ============================================================
# VPN
# ============================================================
doctor_vpn() {
  group_header "VPN" || return 0

  # WPP
  if systemctl is-active --quiet tproxy-panel 2>/dev/null; then
    rep ok VPN "WPP панель активна"
  elif [[ -f /etc/systemd/system/tproxy-panel.service ]]; then
    rep err VPN "WPP установлена, но не активна" "systemctl start tproxy-panel"
  else
    rep skip VPN "WPP не установлена"
  fi

  # порт 443
  if ss -lntp 2>/dev/null | awk '{print $4}' | grep -qE '(:443)$'; then
    rep ok VPN "порт 443/tcp слушает"
  else
    rep skip VPN "порт 443/tcp не слушает"
  fi

  # zapret только на RU
  if [[ -f /etc/systemd/system/zapret.service ]]; then
    if systemctl is-active --quiet zapret 2>/dev/null; then
      rep ok VPN "zapret активен"
    else
      rep warn VPN "zapret установлен, но не активен" "systemctl start zapret"
    fi
  fi

  # каскад: наличие внутреннего интерфейса/тоннеля
  if have ip; then
    if ip -br link 2>/dev/null | grep -qE '^(awg|wg|tun|tailscale)'; then
      rep ok VPN "внутренний тоннель поднят"
    else
      rep skip VPN "внутренний тоннель не обнаружен"
    fi
  fi

  # geoip:ru reject на exit — только если есть nftables-правило
  if have nft; then
    if nft list ruleset 2>/dev/null | grep -qi 'geoip.*ru\|@ru'; then
      rep ok VPN "правило для российских адресов присутствует"
    else
      rep skip VPN "правил geoip не найдено"
    fi
  fi
}

# ============================================================
# OPENCLAW › CORE
# ============================================================
doctor_openclaw_core() {
  group_header "OPENCLAW › CORE" || return 0

  local mode
  mode=$(service_mode)

  # remote-клиент (Mac): локального gateway нет и не нужен
  if oc_is_remote; then
    rep ok CORE "remote-клиент: локальный gateway не требуется"
    mode="remote"
  fi

  case "$mode" in
    remote) : ;;
    system)
      if systemctl is-active --quiet openclaw-gateway.service 2>/dev/null; then
        rep ok CORE "gateway активен (system)"
      else
        rep err CORE "gateway не активен (system)" "systemctl start openclaw-gateway"
      fi
      ;;
    user)
      if openclaw_user_systemctl is-active --quiet openclaw-gateway.service 2>/dev/null; then
        rep ok CORE "gateway активен (user)"
      else
        rep err CORE "gateway не активен (user)" "systemctl --user start openclaw-gateway"
      fi
      ;;
    *)
      rep err CORE "openclaw-gateway не найден" "bash /root/application-stack.sh --install"
      ;;
  esac

  # health: пробуем несколько путей и TCP-порт (только если юнит существует)
  if [[ "$mode" == "remote" ]]; then
    : # remote-клиент: локальный health не проверяем
  elif [[ "$mode" == "unknown" ]]; then
    rep skip CORE "health: gateway не установлен"
  else
  local port code="" path
  port=$(env_get "$GATEWAY_ENV" OPENCLAW_PORT 2>/dev/null || true)
  [[ -n "$port" ]] || port=18789
  for path in /health /healthz /api/health /; do
    code=$(http_code "http://127.0.0.1:${port}${path}" 3)
    if [[ "$code" != "000" ]]; then break; fi
  done
  if [[ "$code" != "000" ]]; then
    rep ok CORE "health: HTTP ${code} (${path})"
  elif tcp_open 127.0.0.1 "$port"; then
    rep ok CORE "порт ${port} открыт (HTTP health не отвечает)"
  else
    rep err CORE "gateway не отвечает на 127.0.0.1:${port}" "проверить: journalctl --user -u openclaw-gateway"
  fi
  fi

  # CLI доступен от имени openclaw (не от root)
  if oc_cli_ok; then
    rep ok CORE "CLI openclaw работает от пользователя $(oc_user)"

    # OpenClaw ругается SECURITY WARNING, если Node.js ниже патч-уровня
    local _secw
    _secw=$(oc_cli --version 2>&1 >/dev/null | grep -m1 "SECURITY WARNING" || true)
    if [[ -n "$_secw" ]]; then
      local _nv
      _nv=$(printf '%s' "$_secw" | grep -oE 'Node\.js [0-9]+\.[0-9]+\.[0-9]+' | head -1)
      rep warn CORE "Node.js устарел${_nv:+ ($_nv)} — нет декабрьских security-фиксов" \
        "обновить Node 24.24.0+ в /opt/openclaw/tools/node и перезапустить gateway"
    fi
    # ── три версии должны совпадать: CLI / процесс gateway / конфиг ──
    # OpenClaw пишет «config was written by version X, but this command is
    # running Y». На проде реально встретились 3 разные версии:
    #   CLI из /opt/openclaw = 2026.12.7
    #   процесс gateway из ~/.openclaw/git-install = 2026.12.10
    #   конфиг = 2026.12.9
    local _cfgver _cliver _procver _procpath
    local _ocjson; _ocjson=$(oc_json_path 2>/dev/null || printf '/home/openclaw/.openclaw/openclaw.json')
    _cfgver=$(python3 -c "
import json,sys
try:
    d=json.load(open('$_ocjson'))
except Exception:
    sys.exit(0)
m=d.get('meta',{})
for k in ('lastTouchedVersion','writtenBy','writtenByVersion','version','configVersion'):
    if k in m: print(m[k]); break
" 2>/dev/null)
    _cliver=$(oc_user_version 2>/dev/null)
    # версия процесса: ищем package.json рядом с запущенным gateway
    _procpath=$(ps -eo args 2>/dev/null | grep -oE '/[^ ]*openclaw/(dist/index\.js|package\.json)' | head -1 || true)
    [[ -z "$_procpath" ]] && _procpath=$(ps -eo args 2>/dev/null | grep -oE '/[^ ]*git-install[^ ]*' | head -1 || true)
    _procver=""
    if [[ -n "$_procpath" ]]; then
      local _pkgdir
      _pkgdir=$(dirname "$_procpath")
      local _i=0
      while (( _i < 6 )) && [[ -n "$_pkgdir" && "$_pkgdir" != "/" ]]; do
        if [[ -f "$_pkgdir/package.json" ]]; then
          _procver=$(python3 -c "
import json
try:
    d=json.load(open('$_pkgdir/package.json'))
    print(d.get('version','') if str(d.get('name','')).startswith('openclaw') else '')
except Exception: pass" 2>/dev/null)
          [[ -n "$_procver" ]] && break
        fi
        _pkgdir=$(dirname "$_pkgdir"); _i=$((_i+1))
      done
    fi
    # сравнение
    if [[ -n "$_cfgver" && -n "$_cliver" && -n "$_procver" ]]; then
      if [[ "$_cfgver" == "$_cliver" && "$_cliver" == "$_procver" ]]; then
        rep ok CORE "версии совпадают: CLI, gateway и конфиг — $_cliver"
      else
        rep warn CORE "версии расходятся: CLI $_cliver · gateway $_procver · конфиг $_cfgver" \
          "обновить CLI до версии gateway или перезапустить gateway на версии CLI"
      fi
    elif [[ -n "$_cliver" && -n "$_cfgver" && "$_cliver" != "$_cfgver" ]]; then
      rep warn CORE "версия CLI ($_cliver) ≠ конфиг ($_cfgver)" \
        "обновить OpenClaw или пересоздать конфиг"
    elif [[ -n "$_cliver" ]]; then
      rep ok CORE "версия OpenClaw: $_cliver"
    fi

    # ── несколько копий OpenClaw с разными версиями ────────────────
    # На маке реально было 5 копий: brew 2026.12.8, ~/.openclaw/npm 2026.12.3,
    # git-install 2026.12.4, node-runtime 2026.12.4 и 2026.12.5.
    # node-runtime 2026.12.5 поддерживает schema 41, а БД уже 42 →
    # node-host падал с gateway.maintenance_required.
    local _copies _nver _ndup
    _copies=$(oc_list_copies 2>/dev/null || true)
    if [[ -n "$_copies" ]]; then
      _nver=$(printf '%s\n' "$_copies" | awk -F'|' '{print $1}' | sort -u | wc -l | tr -d ' ')
      _ndup=$(printf '%s\n' "$_copies" | wc -l | tr -d ' ')
      if (( _nver > 1 )); then
        rep warn CORE "копий OpenClaw: $_ndup, версий: $_nver — рассинхрон" \
          "aistack versions — покажет все; лишние: openclaw node uninstall / npm rm -g openclaw"
      else
        local _ver1
        _ver1=$(printf '%s\n' "$_copies" | awk -F'|' '{print $1}' | sort -u | head -1)
        rep ok CORE "копий OpenClaw: $_ndup, версия одна ($_ver1)"
      fi

      # ── зависшие записи обновлений OpenClaw ──────────────────────
      # В state/openclaw.sqlite бывает строка update_runs со status=running
      # и phase=activating, которая остаётся навсегда (например, если
      # обновление прервали). Из-за неё `openclaw status` пишет
      # «OpenClaw update in progress: activating» и блокирует новые обновления.
      local _stuck
      _stuck=$(python3 - "$(oc_state_schema >/dev/null 2>&1; printf '%s' "$(oc_state_dir)/openclaw.sqlite")" <<'PY2' 2>/dev/null
import sqlite3, sys, datetime
try:
    con = sqlite3.connect(f'file:{sys.argv[1]}?mode=ro&immutable=1', uri=True)
    rows = con.execute("select run_id, phase, updated_at_ms from update_runs where status='running'").fetchall()
except Exception:
    rows = []
for rid, phase, ts in rows:
    when = ''
    if ts:
        try: when = datetime.datetime.fromtimestamp(int(ts)/1000).strftime('%Y-%m-%d')
        except Exception: pass
    print(f"{rid[:8]} · {phase or '?'} · с {when or '?'}")
PY2
)
      if [[ -n "$_stuck" ]]; then
        rep warn CORE "зависшая запись обновления OpenClaw: $_stuck" \
          "openclaw update repair --yes"
      fi
      # совместимость копий со схемой БД: старая копия не откроет новую БД
      # (на маке node-runtime 2026.12.5 умел schema 41, а БД была 42 → падение)
      local _dbs _incompat
      _dbs=$(oc_state_schema 2>/dev/null || true)
      if [[ -n "$_dbs" ]]; then
        _incompat=""
        while IFS='|' read -r _cv _cp; do
          [[ -n "$_cp" ]] || continue
          local _abs="$_cp"; [[ "$_cp" == "~/"* ]] && _abs="$(oc_user_home)/${_cp#\~/}"
          local _cs; _cs=$(oc_copy_schema "$_abs" 2>/dev/null || true)
          if [[ -n "$_cs" ]] && (( _cs < _dbs )); then
            _incompat="$_incompat ${_cv}(schema $_cs)"
          fi
        done <<< "$_copies"
        if [[ -n "$_incompat" ]]; then
          rep warn CORE "копии со старой схемой БД (нужна $_dbs):$_incompat" \
            "обновить или удалить эти копии — иначе сервис упадёт с gateway.maintenance_required"
        else
          rep ok CORE "все копии OpenClaw совместимы со схемой БД $_dbs"
        fi
      fi
    fi

    # ── reasoning: размышления не должны попадать в ответ ──────────
    local _rd _td
    _rd=$(python3 -c "
import json
try:
    d=json.load(open('/home/openclaw/.openclaw/openclaw.json'))
    print(d.get('agents',{}).get('defaults',{}).get('reasoningDefault','') or '')
except Exception: pass" 2>/dev/null)
    _td=$(python3 -c "
import json
try:
    d=json.load(open('/home/openclaw/.openclaw/openclaw.json'))
    print(d.get('agents',{}).get('defaults',{}).get('thinkingDefault','') or '')
except Exception: pass" 2>/dev/null)
    if [[ "$_rd" != "off" ]]; then
      rep warn CORE "reasoningDefault=${_rd:-не задан} — размышления видны" "aistack reasoning quiet"
    elif [[ "$_td" != "off" ]]; then
      rep warn CORE "thinkingDefault=${_td:-не задан} — модель генерирует размышления" "aistack reasoning quiet"
    else
      rep ok CORE "размышления выключены (reasoning+thinking = off)"
    fi

    # ── cron-задания: у каждого должен быть thinking=off ───────────
    # глобальный thinkingDefault НЕ наследуется заданиями — проверено
    if command -v sqlite3 >/dev/null 2>&1 && [[ -f "$(oc_state)/state/openclaw.sqlite" ]]; then
      local _cronbad
      _cronbad=$(sqlite3 "$(oc_state)/state/openclaw.sqlite" \
        "select count(*) from cron_jobs where payload_kind='agentTurn' and json_extract(job_json,'\$.payload.thinking') is not 'off';" 2>/dev/null || echo 0)
      if [[ "${_cronbad:-0}" -gt 0 ]]; then
        rep warn CORE "cron: $_cronbad заданий без thinking=off — размышления могут утекать" \
          "openclaw cron edit <id> --thinking off"
      else
        rep ok CORE "cron: все задания с thinking=off"
      fi
    fi

    # ── бюджет контекста: три разных лимита OpenClaw ───────────────
    # bootstrapMaxChars       20000 — на КАЖДЫЙ файл
    # bootstrapTotalMaxChars  60000 — на все файлы вместе
    # USER.md                  4000 — отдельно
    local _ws="${OPENCLAW_HOME:-/home/openclaw}/.openclaw/workspace"
    local _cfg=/home/openclaw/.openclaw/openclaw.json
    if [[ -d "$_ws" ]]; then
      local _fmax=20000 _tmax=60000
      local _ov
      _ov=$(python3 -c "
import json
try:
    d=json.load(open('$_cfg'))
    a=d.get('agents',{}).get('defaults',{})
    print(f\"{a.get('bootstrapMaxChars') or ''}|{a.get('bootstrapTotalMaxChars') or ''}\")
except Exception: print('|')" 2>/dev/null)
      [[ -n "${_ov%%|*}" ]] && _fmax="${_ov%%|*}"
      [[ -n "${_ov##*|}" ]] && _tmax="${_ov##*|}"
      local _r
      _r=$(python3 - "$_ws" "$_fmax" "$_tmax" <<'PY' 2>/dev/null
import os,sys
ws,fmax,tmax=sys.argv[1],int(sys.argv[2]),int(sys.argv[3])
files=['AGENTS.md','SOUL.md','USER.md','IDENTITY.md','MEMORY.md','HEARTBEAT.md']
total=0; user=0; over=[]; biggest=('',0)
for f in files:
    p=os.path.join(ws,f)
    if not os.path.exists(p): continue
    n=len(open(p,encoding='utf-8').read())
    total+=n
    if f=='USER.md': user=n
    if n>fmax: over.append(f'{f}:{n}')
    if n>biggest[1]: biggest=(f,n)
print(f'{total}|{user}|{",".join(over)}|{biggest[0]}:{biggest[1]}')
PY
)
      local _tot _usr _ovf _big
      _tot=$(printf '%s' "$_r" | cut -d'|' -f1)
      _usr=$(printf '%s' "$_r" | cut -d'|' -f2)
      _ovf=$(printf '%s' "$_r" | cut -d'|' -f3)
      _big=$(printf '%s' "$_r" | cut -d'|' -f4)
      if [[ -n "$_tot" ]]; then
        if [[ -n "$_ovf" ]]; then
          rep err CORE "контекст: файлы сверх ${_fmax} — ${_ovf}" "aistack context status"
        elif (( _tot > _tmax )); then
          rep err CORE "контекст: ${_tot} > ${_tmax} всего" "aistack context status"
        elif (( _usr > 4000 )); then
          rep err CORE "USER.md: ${_usr} > 4000 — обрезается"
        elif (( _tot > _tmax * 85 / 100 )); then
          rep warn CORE "контекст: ${_tot} из ${_tmax} — близко к лимиту"
        else
          rep ok CORE "контекст: ${_tot} из ${_tmax} (крупнейший ${_big})"
        fi
      fi
    fi
  fi
}

# ============================================================
# OPENCLAW › MODELS
# ============================================================
doctor_openclaw_models() {
  group_header "OPENCLAW › MODELS" || return 0

  local cfg
  cfg="$(oc_state)/openclaw.json"
  if [[ ! -f "$cfg" ]]; then
    rep skip MODELS "конфиг не найден"
    return 0
  fi

  # --- роли ---
  local chat util vision emb
  chat=$(jq -r '.agents.defaults.model        | if type=="object" then .primary else . end // empty' "$cfg" 2>/dev/null || true)
  util=$(jq -r '.agents.defaults.utilityModel | if type=="object" then .primary else . end // empty' "$cfg" 2>/dev/null || true)
  vision=$(jq -r '.agents.defaults.imageModel | if type=="object" then .primary else . end // empty' "$cfg" 2>/dev/null || true)
  emb=$(jq -r '.memory.search.model           | if type=="object" then .primary else . end // empty' "$cfg" 2>/dev/null || true)

  if oc_is_remote; then
    rep skip MODELS "remote-клиент: роли моделей задаются на сервере"
  else
    [[ -n "$chat"   ]] && rep ok MODELS "chat: ${chat}"     || rep warn MODELS "chat не задан"
    [[ -n "$util"   ]] && rep ok MODELS "utility: ${util}"  || rep warn MODELS "utility не задан"
    [[ -n "$vision" ]] && rep ok MODELS "vision: ${vision}" || rep warn MODELS "vision не задан"
    [[ -n "$emb"    ]] && rep ok MODELS "embedding: ${emb}" || rep skip MODELS "embedding не задан"
  fi

  # рабочие окружения агента и их совместимость с моделью (может быть несколько)
  if type dk_enabled_list >/dev/null 2>&1; then
    local _dk _vision=0
    _dk=$(dk_enabled_list 2>/dev/null)
    if type dk_vision_ok >/dev/null 2>&1 && dk_vision_ok 2>/dev/null; then _vision=1; fi
    if [[ -z "$_dk" ]]; then
      rep skip MODELS "рабочие окружения не включены" "aistack desktop on builtin|obscura|ghostdesk|hermes"
    elif [[ "$_dk" == *ghostdesk* || "$_dk" == *hermes* ]] && (( _vision == 0 )); then
      rep warn MODELS "рабочие окружения: $_dk — модель без vision, экран не виден" \
        "aistack models roles <vision-модель>"
    else
      rep ok MODELS "рабочие окружения: $_dk"
    fi
  fi

  # --- модель роли должна быть объявлена у провайдера ---
  # Ссылка на модель бывает двух видов:
  #   provider/model      — обычная роль (chat, utility, vision)
  #   model-с-префиксом   — embedding, где provider задаётся отдельно
  #                         (например timeweb/bge-m3 при provider=openai-compatible)
  # Поэтому сначала ищем как provider/model, затем — как точный id у любого провайдера.
  model_declared() {
    local ref="$1" prov model
    prov="${ref%%/*}"; model="${ref#*/}"
    if [[ -n "$prov" && -n "$model" && "$prov" != "$ref" ]]; then
      if jq -e --arg p "$prov" --arg m "$model" \
           '.models.providers[$p].models[]? | select(.id==$m)' "$cfg" >/dev/null 2>&1; then
        return 0
      fi
    fi
    jq -e --arg m "$ref" \
      '[.models.providers // {} | .[].models[]? | select(.id==$m)] | length > 0' \
      "$cfg" >/dev/null 2>&1
  }

  local ref bad=0
  # локальные провайдеры памяти не требуют объявления в models.providers
  local emb_provider
  emb_provider=$(jq -r '.memory.search.provider // empty' "$cfg" 2>/dev/null || true)
  case "$emb_provider" in ollama|local|lmstudio) emb="" ;; esac
  for ref in "$chat" "$util" "$vision" "$emb"; do
    [[ -n "$ref" ]] || continue
    if model_declared "$ref"; then
      :
    else
      rep warn MODELS "модель не объявлена у провайдера: ${ref}" \
        "добавить в models.providers.<provider>.models"
      bad=$((bad+1))
    fi
  done
  if (( bad == 0 )); then rep ok MODELS "все роли ссылаются на объявленные модели"; fi

  # --- алиасы RouterAI с ведущей ~ ---
  # OpenClaw срезает «~» перед запросом (normalizeOpenRouterModelFamilyId),
  # и провайдер отвечает 400 Model not found. В конфиге таких ID быть не должно.
  local tilde
  tilde=$(jq -r '.models.providers // {} | to_entries[] | .key as $p
                 | .value.models[]? | select((.id // "") | startswith("~"))
                 | "\($p)/\(.id)"' "$cfg" 2>/dev/null || true)
  if [[ -n "$tilde" ]]; then
    local _n _t
    _n=$(printf '%s\n' "$tilde" | wc -l | tr -d ' ')
    _t=$(printf '%s\n' "$tilde" | head -2 | tr '\n' ' ')
    rep warn MODELS "алиас(ы) с «~» в models.providers: ${_t% } (+$((_n-2)) ещё)" \
      "заменить на канонический ID: aistack models roles <канон.модель>"
  fi

  # --- закреплённые модели сессий (modelOverride) ---
  # После смены основной модели сессии с modelOverrideSource продолжают
  # ходить в старую модель, пока override не сброшен.
  if have python3; then
    local pinned
    pinned=$(python3 - "$(oc_state)" <<'PYPIN' 2>/dev/null
import json, sqlite3, sys, glob
state = sys.argv[1]
out = []
for db in glob.glob(state + '/agents/*/agent/openclaw-agent.sqlite'):
    try:
        con = sqlite3.connect(f'file:{db}?mode=ro', uri=True)
        for key, j in con.execute('select session_key, entry_json from session_nodes'):
            try:
                d = json.loads(j or '{}')
            except Exception:
                continue
            if d.get('modelOverrideSource') == 'user' and d.get('modelOverride'):
                out.append(key)
    except Exception:
        pass
print('\n'.join(sorted(set(out))))
PYPIN
)
    if [[ -n "$pinned" ]]; then
      local _pc _pl
      _pc=$(printf '%s\n' "$pinned" | wc -l | tr -d ' ')
      _pl=$(printf '%s\n' "$pinned" | head -2 | tr '\n' ' ')
      rep warn MODELS "закреплённые модели в сессиях (${_pc}): ${_pl% }" \
        "сбросить: aistack models roles <primary> [fallback]"
    fi
  fi

  # --- vision-модель обязана объявлять input: image ---
  # Именно на этом ловятся «молчаливые» fallback'и: OpenClaw пропускает
  # модель без image-модальности и берёт следующую по цепочке.
  if [[ -n "$vision" ]]; then
    local vp="${vision%%/*}" vm="${vision#*/}" modes
    modes=$(jq -r --arg p "$vp" --arg m "$vm" \
      '.models.providers[$p].models[]? | select(.id==$m) | (.input // []) | join(",")' \
      "$cfg" 2>/dev/null | head -1)
    if [[ "$modes" == *image* ]]; then
      rep ok MODELS "vision-модель объявляет image input"
    else
      rep warn MODELS "vision-модель ${vm} не объявляет input: image" \
        "OpenClaw молча уйдёт в fallback"
    fi
  fi

  # --- modelPolicy.allow ---
  local -a allow=()
  while IFS= read -r a; do
    [[ -n "$a" ]] && allow+=("$a")
  done < <(jq -r '.agents.defaults.modelPolicy.allow[]?' "$cfg" 2>/dev/null || true)

  if (( ${#allow[@]} == 0 )); then
    rep skip MODELS "modelPolicy.allow не задан (разрешено всё)"
  else
    local denied=0
    for ref in "$chat" "$util" "$vision"; do
      [[ -n "$ref" ]] || continue
      local prov="${ref%%/*}" okp=0 pat
      for pat in "${allow[@]}"; do
        case "$pat" in
          "*") okp=1; break ;;
          "${prov}/*") okp=1; break ;;
          "$ref") okp=1; break ;;
        esac
      done
      if (( okp == 0 )); then
        rep err MODELS "модель вне modelPolicy.allow: ${ref}" \
          "добавить \"${prov}/*\" в agents.defaults.modelPolicy.allow"
        denied=$((denied+1))
      fi
    done
    if (( denied == 0 )); then rep ok MODELS "все роли проходят modelPolicy (${allow[*]})"; fi
  fi

  # --- compat: учёт токенов у основной chat-модели ---
  # Без supportsUsageInStreaming провайдер не присылает usage,
  # и расход по диалогам остаётся невидимым.
  if [[ -n "$chat" ]]; then
    local cp="${chat%%/*}" cm="${chat#*/}" cusage
    cusage=$(jq -r --arg p "$cp" --arg m "$cm" \
      '.models.providers[$p].models[]? | select(.id==$m) | (.compat.supportsUsageInStreaming // false)' \
      "$cfg" 2>/dev/null | head -1)
    if [[ "$cusage" == "true" ]]; then
      rep ok MODELS "chat-модель отдаёт usage (supportsUsageInStreaming)"
    else
      rep skip MODELS "chat-модель без supportsUsageInStreaming — расход не виден"
    fi
  fi

  # --- Ollama ---
  if systemctl is-active --quiet ollama 2>/dev/null; then
    local models
    models=$( { curl -s -m 4 http://127.0.0.1:11434/api/tags 2>/dev/null || true; } \
      | jq -r '.models[]?.name' 2>/dev/null | tr '\n' ' ')
    rep ok MODELS "Ollama активен: ${models:-нет моделей}"
  elif have ollama; then
    rep warn MODELS "Ollama установлен, но не активен" "systemctl start ollama"
  else
    rep skip MODELS "Ollama не установлен"
  fi
}

# ============================================================
# OPENCLAW › MEMORY
# ============================================================
doctor_openclaw_memory() {
  group_header "OPENCLAW › MEMORY" || return 0

  local cfg="$(oc_state)/openclaw.json"
  if [[ ! -f "$cfg" ]]; then
    rep skip MEMORY "конфиг не найден"
    return 0
  fi

  # remote-клиент (Mac): память и эмбеддинги — на сервере
  if oc_is_remote; then
    rep skip MEMORY "remote-клиент: память и эмбеддинги — на сервере"
    return 0
  fi

  local provider dims
  provider=$(jq -r '.memory.search.provider // empty' "$cfg" 2>/dev/null || true)
  dims=$(jq -r '
    .memory.search.outputDimensionality //
    .memory.search.dimensions //
    .memory.search.embeddingDimensions //
    (.models.providers // {} | to_entries[]
      | select(.key | test("embed|bge|ollama"; "i"))
      | .value.outputDimensionality) //
    empty' "$cfg" 2>/dev/null | head -1)

  [[ -n "$provider" ]] && rep ok MEMORY "provider: ${provider}" || rep warn MEMORY "provider не задан"
  if [[ -n "$dims" ]]; then
    rep ok MEMORY "dims: ${dims}"
  else
    rep skip MEMORY "dims не заданы (провайдер определяет сам)"
  fi

  # модель индекса vs конфиг: при смене эмбеддингов нужен переиндекс,
  # иначе поиск молча не работает (индекс построен другой моделью/размерностью)
  local _memmodel _idxmodel
  _memmodel=$(jq -r '.memory.search.model // empty' "$cfg" 2>/dev/null || true)
  if [[ -n "$_memmodel" ]] && have sqlite3; then
    local _adb
    for _adb in "$(oc_state)"/agents/*/agent/openclaw-agent.sqlite; do
      [[ -r "$_adb" ]] || continue
      _idxmodel=$(sqlite3 "file:${_adb}?mode=ro" \
        "select distinct model from memory_index_chunks where model is not null limit 1;" 2>/dev/null || true)
      [[ -n "$_idxmodel" ]] && break
    done
    if [[ -n "$_idxmodel" && "$_idxmodel" != "$_memmodel" ]]; then
      rep warn MEMORY "индекс построен '$_idxmodel', а конфиг требует '$_memmodel'" \
        "aistack memory reindex — иначе поиск не работает"
    elif [[ -n "$_idxmodel" ]]; then
      rep ok MEMORY "индекс и конфиг совпадают: $_memmodel"
    fi
  fi

  # индекс
  local db="$(oc_state)/state/openclaw.sqlite"
  if [[ -f "$db" ]]; then
    if have sqlite3; then
      local res
      res=$( { sqlite3 "file:${db}?mode=ro&immutable=1" 'PRAGMA quick_check;' 2>/dev/null || true; } | head -1)
      if [[ "$res" == "ok" ]]; then
        rep ok MEMORY "state/openclaw.sqlite: ok"
      else
        rep err MEMORY "state/openclaw.sqlite: ${res:-ошибка}" "проверить бэкап"
      fi
    else
      rep skip MEMORY "sqlite3 не установлен"
    fi
  else
    rep skip MEMORY "state/openclaw.sqlite не найден"
  fi
}

# ============================================================
# OPENCLAW › MCP
# ============================================================
doctor_openclaw_mcp() {
  group_header "OPENCLAW › MCP" || return 0

  local cfg="$(oc_state)/openclaw.json"
  if [[ ! -f "$cfg" ]]; then
    rep skip MCP "конфиг не найден"
    return 0
  fi

  local servers
  servers=$(jq -r '.mcp.servers // {} | keys[]' "$cfg" 2>/dev/null || true)
  if [[ -z "$servers" ]]; then
    rep skip MCP "MCP-серверы не настроены"
    return 0
  fi

  local s
  while IFS= read -r s; do
    [[ -n "$s" ]] || continue
    local url
    url=$(jq -r --arg s "$s" '.mcp.servers[$s].url // .mcp.servers[$s].command // empty' "$cfg" 2>/dev/null || true)
    if [[ "$url" == http* ]]; then
      local code token="" hdr varname
      # OAuth-серверы (weeek) без интерактивного входа всегда отдают 401 —
      # это не ошибка, проверять их HTTP-пробой бессмысленно
      local authkind
      authkind=$(jq -r --arg s "$s" '.mcp.servers[$s].auth // empty' "$cfg" 2>/dev/null || true)
      if [[ "$authkind" == oauth* ]]; then
        rep skip MCP "${s}: OAuth — вход через Settings → MCP"
        continue
      fi
      # токен берём из заголовка конфига: "Authorization": "Bearer ${GHOSTDESK_MCP_TOKEN}"
      hdr=$(jq -r --arg s "$s" '.mcp.servers[$s].headers.Authorization // empty' "$cfg" 2>/dev/null || true)
      varname=$( { printf '%s' "$hdr" | grep -oE '\$\{[A-Z_][A-Z0-9_]*\}' || true; } | tr -d '${}' | head -1)
      if [[ -n "$varname" ]]; then
        # актуальный env сервиса — gateway.systemd.env; старый /etc/openclaw-gateway.env
        # может содержать устаревший токен (тогда ложный 401)
        token=$(env_get "$(oc_state)/gateway.systemd.env" "$varname" 2>/dev/null || true)
        [[ -n "$token" ]] || token=$(env_get "$GATEWAY_ENV" "$varname" || true)
      elif [[ -n "$hdr" ]]; then
        token="${hdr#Bearer }"
      fi
      code=$(http_probe "$url" "$token" 4)
      # 405/406/400 — нормальная реакция MCP на GET; 401 — живой, но нужен токен
      if [[ "$code" == "200" || "$code" == "405" || "$code" == "406" || "$code" == "400" ]]; then
        rep ok MCP "${s}: HTTP ${code}"
      elif [[ "$code" == "401" || "$code" == "403" ]]; then
        rep warn MCP "${s}: HTTP ${code} (нужен токен)" "bash /root/application-stack.sh --ghostdesk-token-status"
      else
        rep warn MCP "${s}: HTTP ${code}" "bash /root/application-stack.sh --ghostdesk-token-status"
      fi
    else
      rep skip MCP "${s}: локальный, проверка не поддерживается"
    fi
  done <<< "$servers"

  # GhostDesk: сверка токена
  if systemctl is-active --quiet docker 2>/dev/null && docker ps --format '{{.Names}}' 2>/dev/null | grep -qx ghostdesk; then
    rep ok MCP "ghostdesk: контейнер запущен"
  elif docker ps -a --format '{{.Names}}' 2>/dev/null | grep -qx ghostdesk; then
    rep warn MCP "ghostdesk: контейнер есть, но не запущен" "docker start ghostdesk"
  fi
}

# ============================================================
# SECRETS
# ============================================================
doctor_secrets() {
  group_header "SECRETS" || return 0

  # store читаем от имени openclaw: он владелец ~/.openclaw и SQLite store
  local out
  # oc_cli принимает полную команду, включая имя бинарника
  out=$(oc_cli secrets store list 2>/dev/null || true)
  if [[ -z "$out" ]]; then
    rep skip SECRETS "secrets store недоступен"
    return 0
  fi

  local total
  total=$(printf '%s\n' "$out" | wc -l | tr -d ' ')
  rep ok SECRETS "store: ${total} записей"

  local -a names=()
  local n
  while IFS= read -r n; do
    [[ -n "$n" ]] && names+=("$n")
  done < <(printf '%s\n' "$out" | awk '{print $1}' | sort -u)

  has_secret() {
    local want="$1" n
    for n in ${names[@]+"${names[@]}"}; do
      [[ "$n" == "$want" ]] && return 0
    done
    return 1
  }

  # --- проверяем только то, что реально нужно текущему конфигу ---
  # (раньше был жёсткий список — он давал ложные предупреждения)
  local -a missing=()
  local ref
  # 1) все SecretRef из конфига должны быть в store (это уже проверяется ниже),
  #    здесь — только те имена, что упомянуты в конфиге
  for ref in $(python3 -c "
import json,re,sys
try:
    d=json.load(open('/home/openclaw/.openclaw/openclaw.json'))
except Exception:
    sys.exit(0)
def walk(o):
    if isinstance(o,dict):
        if o.get('source')=='store' and o.get('id'): print(o['id'])
        for v in o.values(): walk(v)
    elif isinstance(o,list):
        for v in o: walk(v)
walk(d)
" 2>/dev/null | sort -u); do
    has_secret "$ref" || missing+=("$ref")
  done
  # 2) GHOSTDESK_MCP_TOKEN живёт в env-файле (store не поддерживает MCP-заголовки)
  if [[ -f /home/openclaw/.openclaw/gateway.systemd.env ]] && \
     grep -q '^GHOSTDESK_MCP_TOKEN=' /home/openclaw/.openclaw/gateway.systemd.env; then
    # bash 3.2 + set -u: пустой массив раскрывать только через ${arr[@]+...}
    if (( ${#missing[@]} > 0 )); then
      missing=("${missing[@]/GHOSTDESK_MCP_TOKEN/}")
    fi
  fi
  # чистим пустые
  local -a real=()
  if (( ${#missing[@]} > 0 )); then
    for m in "${missing[@]}"; do [[ -n "$m" ]] && real+=("$m"); done
  fi
  if (( ${#real[@]} == 0 )); then
    rep ok SECRETS "все секреты, на которые ссылается конфиг, на месте"
  else
    rep warn SECRETS "нет в store: ${real[*]}" "openclaw secrets store set <NAME> --kind secret --value-file -"
  fi

  # --- веб-поиск: провайдер и состояние ---
  local cfgw
  cfgw="$(oc_state)/openclaw.json"
  if [[ -f "$cfgw" ]]; then
    local wprov wenabled
    wenabled=$(jq -r '.tools.web.search.enabled // false' "$cfgw" 2>/dev/null || true)
    wprov=$(jq -r '.tools.web.search.provider // empty' "$cfgw" 2>/dev/null || true)

    if [[ "$wenabled" != "true" ]]; then
      rep skip SECRETS "веб-поиск выключен (tools.web.search.enabled=false)"
    elif [[ -n "$wprov" ]]; then
      rep ok SECRETS "веб-поиск: провайдер ${wprov}"
    else
      rep skip SECRETS "веб-поиск включён без provider — выбор по ключам"
    fi

    # Tavily: где именно взят ключ
    if has_secret TAVILY_API_KEY; then
      local tavily_plugin apikind envkey
      tavily_plugin=$(jq -r '[.plugins.entries // {} | keys[] | select(test("tavily"; "i"))][0] // empty' \
        "$cfgw" 2>/dev/null || true)

      apikind=$(jq -r '
        .plugins.entries.tavily.config.webSearch.apiKey
        | if type == "object" and .source == "store" then "store-ref"
          elif type == "string" and length > 0 then "plain"
          else "none" end' "$cfgw" 2>/dev/null || echo "none")
      envkey=$(env_get "$GATEWAY_ENV" TAVILY_API_KEY 2>/dev/null || true)

      if [[ -z "$tavily_plugin" ]]; then
        rep skip SECRETS "TAVILY_API_KEY в store; плагин tavily не установлен" \
          "openclaw plugins install @openclaw/tavily-plugin"
      elif [[ "$wprov" != "tavily" ]]; then
        rep warn SECRETS "плагин tavily установлен, но провайдер не выбран" \
          "openclaw config set tools.web.search.provider tavily"
      elif [[ "$apikind" == "store-ref" ]]; then
        # SecretRef внутри plugin config: CLI резолвит локально, а gateway
        # отвечает "unknown target id" и провайдер считается невалидным.
        # Ошибка AUTODETECT означает только одно: tools.web.search.provider
        # указывает на провайдера, плагин которого не активен. Это НЕ проблема
        # SecretRef. Для searxng нужен установленный плагин.
        local curprov logwarn
        curprov=$(python3 -c "
import json
try:
    d=json.load(open('$(oc_state)/openclaw.json'))
    print(d.get('tools',{}).get('web',{}).get('search',{}).get('provider','') or '')
except Exception: print('')" 2>/dev/null)
        logwarn=$( { tail -n 500 "$(oc_state)/logs/openclaw-$(date +%Y-%m-%d).log" 2>/dev/null || true; } \
          | grep 'WEB_SEARCH_PROVIDER_INVALID_AUTODETECT' 2>/dev/null \
          | grep -c "provider is \"${curprov}\"" 2>/dev/null || true)
        if [[ -n "$curprov" && "${logwarn:-0}" -gt 0 ]]; then
          rep warn SECRETS "веб-поиск: провайдер \"${curprov}\" не активен" \
            "aistack search tavily|searxng — проверить и переключить"
        elif [[ "$curprov" == "tavily" ]]; then
          rep ok SECRETS "веб-поиск: tavily (ключ через SecretRef)"
        elif [[ -n "$curprov" ]]; then
          rep ok SECRETS "веб-поиск: ${curprov}"
        else
          rep ok SECRETS "веб-поиск: провайдер не задан (автоопределение)"
        fi
      elif [[ "$apikind" == "plain" ]]; then
        rep warn SECRETS "tavily: ключ записан в конфиг открытым текстом" \
          "заменить на SecretRef или env"
      elif [[ -n "$envkey" ]]; then
        rep ok SECRETS "tavily: ключ из env (TAVILY_API_KEY)"
      else
        rep skip SECRETS "tavily: провайдер выбран, ключ не подключён" \
          "SecretRef в plugins.entries.tavily.config.webSearch.apiKey"
      fi
    fi
  fi

  # --- секреты, на которые ссылается конфиг, должны существовать ---
  local cfg2 refs ref bad=0
  cfg2="$(oc_state)/openclaw.json"
  if [[ -f "$cfg2" ]]; then
    while IFS= read -r ref; do
      [[ -n "$ref" ]] || continue
      if ! has_secret "$ref"; then
        rep err SECRETS "конфиг ссылается на отсутствующий секрет: ${ref}" \
          "openclaw secrets store set ${ref} --kind secret --value-file -"
        bad=$((bad+1))
      fi
    done < <(jq -r '
      [.. | objects | select(.source=="store" and .provider=="store") | .id]
      | unique[]?' "$cfg2" 2>/dev/null || true)
    if (( bad == 0 )); then rep ok SECRETS "все SecretRef из конфига разрешаются"; fi
  fi
}

# ============================================================
# DATA
# ============================================================
doctor_data() {
  group_header "DATA" || return 0

  if [[ ! -r "$BACKUP_ENV" ]]; then
    rep skip DATA "env бэкапа не найден"
    return 0
  fi

  local endpoint bucket prefix
  endpoint=$(env_get "$BACKUP_ENV" S3_ENDPOINT || true)
  bucket=$(env_get "$BACKUP_ENV" S3_BUCKET || true)
  prefix=$(env_get "$BACKUP_ENV" S3_PREFIX || echo "openclaw/backups")

  if [[ -z "$endpoint" || -z "$bucket" ]]; then
    rep warn DATA "S3 не настроен полностью"
    return 0
  fi

  # последний run через rclone
  # источник истины — история restic-бэкапов (restic, а не rclone)
  # S3-репозиторий доступен? (Timeweb отдавал UserSuspended при неоплате)
  if [[ -f /etc/aistack/secrets.yaml ]] && command -v restic >/dev/null 2>&1; then
    local _rr _s3err
    _rr=$(sed -n 's/^RESTIC_REPOSITORY: *//p' /etc/aistack/secrets.yaml 2>/dev/null | tr -d '"')
    if [[ -n "$_rr" ]]; then
      _s3err=$(RESTIC_REPOSITORY="$_rr" \
        RESTIC_PASSWORD_FILE=/etc/aistack/restic-password.txt \
        AWS_ACCESS_KEY_ID=$(sed -n 's/^S3_ACCESS_KEY: *//p' /etc/aistack/secrets.yaml 2>/dev/null | tr -d '"') \
        AWS_SECRET_ACCESS_KEY=$(sed -n 's/^S3_SECRET_KEY: *//p' /etc/aistack/secrets.yaml 2>/dev/null | tr -d '"') \
        timeout 25 restic snapshots --latest 1 --json 2>&1 >/dev/null | grep -oE "UserSuspended|unable to open config|403|404" | head -1 || true)
      if [[ -n "$_s3err" ]]; then
        rep err DATA "S3-репозиторий недоступен: $_s3err" \
          "проверить оплату Timeweb S3 / ключи"
      else
        rep ok DATA "S3-репозиторий доступен"
      fi
    fi
  fi

  local hist=/var/lib/aistack/backup-history.log
  if [[ ! -r "$hist" ]]; then
    rep skip DATA "история бэкапов не найдена (aistack backup ещё не запускался)"
    return 0
  fi
  local last ts now age_h rt sid
  last=$(grep -aE ' ok ' "$hist" 2>/dev/null | tail -1)
  if [[ -z "$last" ]]; then
    rep warn DATA "бэкапов ещё не было" "aistack backup"
    return 0
  fi
  ts=$(printf '%s' "$last" | awk '{print $1}')
  sid=$(printf '%s' "$last" | awk '{print $3}')
  now=$(date +%s)
  rt=$(date_to_epoch "$ts" 2>/dev/null || echo "$now")
  age_h=$(( (now - rt) / 3600 ))
  if (( age_h > 48 )); then
    rep err DATA "последний бэкап ${age_h}ч назад" "aistack backup"
  elif (( age_h > 26 )); then
    rep warn DATA "последний бэкап ${age_h}ч назад"
  else
    rep ok DATA "последний бэкап ${age_h}ч назад (${sid})"
  fi
}

# ============================================================
# FIX
# ============================================================
doctor_fix() {
  local what="${1:-}"
  case "$what" in
    timesync)
      export PATH="/usr/local/sbin:/usr/sbin:/sbin:$PATH"
      systemctl enable --now chrony 2>/dev/null || true
      if have timedatectl; then
        systemctl restart systemd-timesyncd 2>/dev/null \
          || systemctl restart chronyd 2>/dev/null \
          || systemctl restart chrony 2>/dev/null \
          || { echo "не удалось перезапустить службу времени" >&2; return 1; }
        echo "служба времени перезапущена"
      fi
      ;;
    "")
      echo "Укажи, что исправить: timesync" >&2
      return 1
      ;;
    *)
      echo "Неизвестное исправление: $what" >&2
      return 1
      ;;
  esac
}


# ============================================================
# R10: «что сломано и почему» — приоритизированная сводка
# ============================================================
# Печатает только проблемы (err/warn), сгруппированные по приоритету:
#   ✗ КРИТИЧНО  — err (ломает работу)
#   ⚠ ВАЖНО     — warn (влияет на удобство/надёжность)
#   ○ МЕЛОЧЬ    — прочее
doctor_problems_summary() {
  (( ${#DOCTOR_PROBLEMS[@]} == 0 )) && return 0
  local crit=() imp=() minor=() item prio grp msg hint
  for item in "${DOCTOR_PROBLEMS[@]}"; do
    IFS='|' read -r prio grp msg hint <<< "$item"
    case "$prio" in
      crit)  crit+=("$grp|$msg|$hint") ;;
      imp)   imp+=("$grp|$msg|$hint") ;;
      *)     minor+=("$grp|$msg|$hint") ;;
    esac
  done
  echo
  printf '%bЧто сломано и почему:%b\n' "$C_BOLD" "$C_RESET"
  local arr icon color label
  for spec in "crit:✗ КРИТИЧНО:$C_RED:${#crit[@]}" "imp:⚠ ВАЖНО:$C_YELLOW:${#imp[@]}" "minor:○ МЕЛОЧЬ:$C_DIM:${#minor[@]}"; do
    IFS=':' read -r key label color n <<< "$spec"
    (( n == 0 )) && continue
    printf '  %b%s%b (%d)\n' "$color" "$label" "$C_RESET" "$n"
    case "$key" in
      crit) arr=("${crit[@]}") ;;
      imp)   arr=("${imp[@]}") ;;
      *)     arr=("${minor[@]}") ;;
    esac
    for item in "${arr[@]}"; do
      IFS='|' read -r grp msg hint <<< "$item"
      if [[ -n "$hint" ]]; then
        printf '    %s  %b→ %s%b\n' "$msg" "$C_DIM" "$hint" "$C_RESET"
      else
        printf '    %s\n' "$msg"
      fi
    done
  done
}

# JSON-массив проблем, отсортированный по приоритету
doctor_problems_json() {
  (( ${#DOCTOR_PROBLEMS[@]} == 0 )) && { printf ''; return 0; }
  local item prio grp msg hint out="" sep=""
  # crit → imp → minor
  for want in crit imp minor; do
    for item in "${DOCTOR_PROBLEMS[@]}"; do
      IFS='|' read -r prio grp msg hint <<< "$item"
      [[ "$prio" == "$want" ]] || continue
      out+="${sep}{\"priority\":\"$prio\",\"group\":\"$(json_escape "$grp")\",\"message\":\"$(json_escape "$msg")\",\"hint\":\"$(json_escape "$hint")\"}"
      sep=","
    done
  done
  printf '%s' "$out"
}

# ============================================================
# ENTRY
# ============================================================
doctor_run() {
  local fix_target=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --json) JSON_MODE=1; shift ;;
      --group) GROUP_FILTER="${2:?--group требует имя}"; shift 2 ;;
      --notify) DOCTOR_NOTIFY=1; shift ;;
      --fix)
        fix_target="${2:-}"
        if [[ -n "$fix_target" && "$fix_target" != --* ]]; then shift; fi
        shift
        doctor_fix "$fix_target"
        return $?
        ;;
      *) echo "Неизвестный аргумент: $1" >&2; return 1 ;;
    esac
  done

  if [[ "$JSON_MODE" != "1" ]]; then
    local who
    who=$(id -un)
    if [[ "$who" == "root" ]]; then
      printf '%bзапуск: root%b %b(проверки сервиса идут от пользователя %s)%b\n' \
        "$C_DIM" "$C_RESET" "$C_DIM" "$(oc_user)" "$C_RESET"
    else
      printf '%bзапуск: %s%b %b(часть проверок недоступна без root)%b\n' \
        "$C_YELLOW" "$who" "$C_RESET" "$C_DIM" "$C_RESET"
    fi
  fi

  doctor_host
  doctor_edge
  doctor_vpn
  doctor_openclaw_core
  doctor_openclaw_models
  doctor_openclaw_memory
  doctor_openclaw_mcp
  doctor_secrets
  doctor_data

  if [[ "$JSON_MODE" == "1" ]]; then
    local IFS=,
    local probs_json=""
    probs_json=$(doctor_problems_json)
    printf '{"ok":%d,"warn":%d,"fail":%d,"skip":%d,"problems":[%s],"items":[%s]}\n' \
      "$DOCTOR_OK" "$DOCTOR_WARN" "$DOCTOR_FAIL" "$DOCTOR_SKIP" "$probs_json" "${JSON_ITEMS[*]}"
  else
    doctor_problems_summary
    echo
    printf '%b────────────────────────────────────────────────────%b\n' "$C_DIM" "$C_RESET"
    local total=$((DOCTOR_OK+DOCTOR_WARN+DOCTOR_FAIL+DOCTOR_SKIP))
    local word
    case $(( total % 10 )) in
      1) [[ $(( total % 100 )) -eq 11 ]] && word="проверок" || word="проверка" ;;
      2|3|4) [[ $(( total % 100 )) -ge 12 && $(( total % 100 )) -le 14 ]] && word="проверок" || word="проверки" ;;
      *) word="проверок" ;;
    esac
    printf '  %d %s · %b%d ошибок%b · %b%d предупреждений%b · %d пропущено\n' \
      "$total" "$word" \
      "$C_RED" "$DOCTOR_FAIL" "$C_RESET" \
      "$C_YELLOW" "$DOCTOR_WARN" "$C_RESET" \
      "$DOCTOR_SKIP"
    echo
  fi

  # --notify: отправить итог в Telegram через OpenClaw
  if (( ${DOCTOR_NOTIFY:-0} )); then
    doctor_notify
  fi

  if (( DOCTOR_FAIL > 0 )); then return 1; fi
  if (( DOCTOR_WARN > 0 )); then return 2; fi
  return 0
}

# Отправка итога диагностики в Telegram.
# Через openclaw CLI (канал уже настроен): openclaw message send --text ...
doctor_notify() {
  local total=$((DOCTOR_OK+DOCTOR_WARN+DOCTOR_FAIL+DOCTOR_SKIP))
  local host; host=$(hostname 2>/dev/null || echo "?")
  local icon="✓"; local verdict="всё в порядке"
  if (( DOCTOR_FAIL > 0 )); then icon="✗"; verdict="есть ошибки"
  elif (( DOCTOR_WARN > 0 )); then icon="⚠"; verdict="есть предупреждения"; fi

  local msg
  msg=$(printf 'AI-Stack · %s\n%s %s\n%d проверок · %d ошибок · %d предупреждений · %d пропущено' \
    "$host" "$icon" "$verdict" "$total" "$DOCTOR_FAIL" "$DOCTOR_WARN" "$DOCTOR_SKIP")

  # проблемы (до 5 строк)
  local probs=""
  probs=$(printf '%s\n' "${JSON_ITEMS[@]:-}" 2>/dev/null | python3 -c "
import json,sys
out=[]
for line in sys.stdin:
    line=line.strip().rstrip(',')
    if not line: continue
    try: d=json.loads(line)
    except Exception: continue
    if d.get('status') in ('err','warn'): out.append(f"{d['status']}: {d['message']}")
print('\n'.join(out[:5]))" 2>/dev/null || true)
  [[ -n "$probs" ]] && msg+=$'\n\n'"$probs"

  if ! command -v openclaw >/dev/null 2>&1; then
    echo "  ⚠ notify: openclaw не найден — отчёт не отправлен" >&2
    return 0
  fi
  local u; u=$(id -u openclaw 2>/dev/null || echo 1000)
  local to
  # получатель: allowlist чата или последний известный из сессий
  to=$(python3 -c "
import json,sys
try:
    d=json.load(open('$(oc_state)/openclaw.json'))
except Exception: raise SystemExit
tg=(d.get('channels',{}) or {}).get('telegram') or {}
for k in ('allowedChats','allowFrom','chats','adminChatId','chatId'):
    v=tg.get(k)
    if isinstance(v,list) and v: print(f'telegram:{v[0]}'); break
    if isinstance(v,(str,int)) and v: print(f'telegram:{v}'); break
" 2>/dev/null | head -1)
  if [[ -z "$to" ]]; then
    # из последней сессии агента main (там канал telegram)
    to=$(python3 -c "
import json,sqlite3,glob
for db in glob.glob('$(oc_state)/agents/*/agent/openclaw-agent.sqlite'):
    try:
        c=sqlite3.connect('file:'+db+'?mode=ro',uri=True)
        for (j,) in c.execute('select entry_json from session_nodes order by last_activity_at desc limit 20'):
            d=json.loads(j)
            ctx=((d.get('pendingDeliveryNotice') or {}).get('context') or {})
            if ctx.get('channel')=='telegram' and ctx.get('to'):
                print(ctx['to']); raise SystemExit
    except SystemExit: raise
    except Exception: pass
" 2>/dev/null | head -1)
  fi
  if [[ -z "$to" ]]; then
    echo "  ⚠ notify: не найден Telegram-получатель" >&2
    return 0
  fi
  if runuser -u openclaw -- env HOME=/home/openclaw XDG_RUNTIME_DIR=/run/user/$u \
       PATH=/usr/local/bin:/usr/bin:/bin timeout 60 \
       openclaw message send --target "$to" -m "$msg" >/dev/null 2>&1; then
    echo "  ✓ отчёт отправлен в $to"
  else
    echo "  ⚠ notify: не удалось отправить (проверьте канал Telegram)" >&2
  fi
}
