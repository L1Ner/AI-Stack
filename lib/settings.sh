#!/usr/bin/env bash
# Настройки AI-Stack: разделы параметров + «Сохранить» → cloud-init.yaml.
#
# Разделы собираются из реестра services.d/*.yaml (вопросы) и текущего
# состояния (/etc/aistack/*, openclaw.json, state/openclaw.sqlite).
#
# Сохранение создаёт ОДИН файл /etc/aistack/cloud-init.yaml (0600):
#   write_files → /etc/aistack/answers.env (все ответы)
#   runcmd      → curl install.sh с GitHub + AISTACK_ANSWERS=...

SET_DIR="${AISTACK_ETC:-/etc/aistack}"
SET_PROFILE=$SET_DIR/profile.yaml
SET_SECRETS=$SET_DIR/secrets.yaml
SET_CLOUD="$SET_DIR/cloud-init.yaml"
SET_SELECTED="$SET_DIR/selected.list"

# ── чтение сохранённых значений ────────────────────────────────────
st_profile() {  # st_profile <ключ после server.>
  local k="$1"
  [[ -r "$SET_PROFILE" ]] || return 1
  sed -n "s/^[[:space:]]*${k}:[[:space:]]*//p" "$SET_PROFILE" | head -1 | tr -d '"'
}
st_secret() {
  local k="$1"
  # restic-пароль хранится отдельным файлом (0600), не в secrets.yaml
  if [[ "$k" == "RESTIC_PASSWORD" && -r "$SET_DIR/restic-password.txt" ]]; then
    head -1 "$SET_DIR/restic-password.txt"
    return 0
  fi
  [[ -r "$SET_SECRETS" ]] || return 1
  sed -n "s/^${k}:[[:space:]]*//p" "$SET_SECRETS" | head -1 | tr -d '"'
}
# ключ провайдера из secret store OpenClaw (state/openclaw.sqlite)
st_llm_key() {
  local pid="${1:?provider}"
  local db=/home/openclaw/.openclaw/state/openclaw.sqlite
  [[ -r "$db" ]] || return 1
  sqlite3 "$db" "select value from secret_store_entries where name='LLM_$(up "$pid")_KEY' and deleted_at_ms is null;" 2>/dev/null | head -1
}
st_provider() {
  local cfg=/home/openclaw/.openclaw/openclaw.json
  [[ -r "$cfg" ]] || return 1
  python3 -c "
import json,sys
try:
    d=json.load(open('$cfg'))
    p=d.get('models',{}).get('providers') or {}
    for pid in p:
        if pid in ('ollama-fallback','rerank'): continue
        print(pid); break
except Exception: pass" 2>/dev/null
}
st_model() {
  python3 -c "
import json
try:
    d=json.load(open('/home/openclaw/.openclaw/openclaw.json'))
    print((d.get('agents',{}).get('defaults',{}).get('model') or {}).get('primary',''))
except Exception: print('')" 2>/dev/null
}
st_desktop() { sed -n 's/^DESKTOP_MODE=//p' "$SET_DIR/browser.env" 2>/dev/null | head -1; }
st_hermes()  { sed -n 's/^HERMES_EDITION=//p' "$SET_DIR/hermes.env" 2>/dev/null | head -1; }
st_selected() {
  [[ -r "$SET_SELECTED" ]] && tr '\n' ' ' < "$SET_SELECTED" || true
}

# ── разделы настроек ───────────────────────────────────────────────
# Каждый раздел: id|название|сервисы-реестра (через запятую)
st_sections() {
  cat <<'S'
server|Сервер и домены|edge,wpp
models|Провайдер и модели|models
memory|Память|memory
search|Веб-поиск|web-search,searxng
voice|Голос (STT и TTS)|stt,tts
channels|Каналы (Telegram)|channels
desktop|Рабочее окружение|agent-browser,hermes,ghostdesk
backup|Бэкап|backup
S
}

# сколько параметров в разделе и сколько заполнено
st_section_stat() {  # $1=список сервисов -> "заполнено всего"
  local svcs="$1" total=0 filled=0 id line key type store
  local -a ids; IFS=',' read -r -a ids <<< "$svcs"
  for id in "${ids[@]}"; do
    while IFS= read -r line; do
      [[ -n "$line" ]] || continue
      total=$((total+1))
      IFS='|' read -r key type store _ <<< "$line"
      case "$store" in
        secrets.*) [[ -n "$(st_secret "${store#secrets.}")" ]] && filled=$((filled+1)) ;;
        profile.*) [[ -n "$(st_profile "${store#profile.}")" ]] && filled=$((filled+1)) ;;
        none|"")   if [[ "$type" == "action" ]]; then
                     st_action_filled "$id" "$key" && filled=$((filled+1))
                   else
                     [[ -n "$(st_actions_get "$id:$key")" ]] && filled=$((filled+1))
                   fi ;;
        *) filled=$((filled+1)) ;;
      esac
    done < <(st_questions_for "$id")
  done
  printf '%s %s' "$filled" "$total"
}

# вопросы сервиса (копия questions_for, чтобы не зависеть от menu.sh)
st_questions_for() {
  local id="$1"
  local f="${AISTACK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/services.d/$id.yaml"
  [[ -r "$f" ]] || return 0
  awk '
    /^questions:/ { inq=1; next }
    inq && /^[a-zA-Z_]+:/ { inq=0 }
    inq && /^  - key:/ {
      if (k != "") print k "|" t "|" st "|" p "|" w
      k = $3; t = "string"; st = ""; p = ""; w = ""; next
    }
    inq && /^    type:/ { t = $2 }
    inq && /^    store:/ { st = $2 }
    inq && /^    prompt:/ { sub(/^    prompt: */, ""); gsub(/^"|"$/, ""); p = $0 }
    inq && /^    why:/ { sub(/^    why: */, ""); gsub(/^"|"$/, ""); w = $0 }
    END { if (k != "") print k "|" t "|" st "|" p "|" w }
  ' "$f"
}

# «действия» (выбор варианта) — храним в отдельном простом файле
SET_ACTIONS="$SET_DIR/settings.actions"
st_actions_get() {
  local k="${1:-}"
  [[ -n "$k" && -r "$SET_ACTIONS" ]] || return 1
  sed -n "s/^${k}=//p" "$SET_ACTIONS" | head -1
}
st_actions_set() {
  local k="$1" v="$2" f="$SET_ACTIONS" tmp
  mkdir -p "$(dirname "$f")"
  touch "$f"
  tmp=$(mktemp "${f}.XXXXXX") || return 1
  if grep -q "^${k}=" "$f" 2>/dev/null; then
    awk -v k="$k" -v v="$v" '$0 ~ "^"k"=" {print k"="v; next} {print}' "$f" > "$tmp"
  else
    cat "$f" > "$tmp"; printf '%s=%s\n' "$k" "$v" >> "$tmp"
  fi
  chmod 600 "$tmp"
  mv -f "$tmp" "$f"
}

# ── сбор всех ответов ──────────────────────────────────────────────
# Возвращает строки KEY=VALUE (без экранирования — пишутся в answers.env).
st_collect_answers() {
  local svc domain email vpn
  svc=$(st_selected)
  domain=$(st_profile domain)
  email=$(st_profile acme_email)
  vpn=$(st_profile vpn_domain)

  # сервисы: если не выбраны — по установленным
  [[ -n "${svc// /}" ]] || svc=$(st_selected_from_services)

  echo "AISTACK_SERVICES=\"${svc% }\""
  [[ -n "$domain" ]] && echo "AISTACK_DOMAIN=$domain"
  [[ -n "$email"  ]] && echo "AISTACK_EMAIL=$email"
  [[ -n "$vpn"    ]] && echo "AISTACK_VPN_DOMAIN=$vpn"

  local pid; pid=$(st_provider)
  if [[ -n "$pid" ]]; then
    echo "AISTACK_PROVIDER=$pid"
    local key; key=$(st_llm_key "$pid")
    [[ -n "$key" ]] && echo "AI_KEY=$key"
  fi
  # модели: unattended сам добавляет "<pid>/", поэтому префикс убираем
  local m f u vi
  _strip_pid() { local v="$1" p="${2:-}"; [[ -n "$p" && "$v" == "$p/"* ]] && v="${v#"$p/"}"; printf '%s' "$v"; }
  m=$(st_model);   [[ -n "$m"  ]] && echo "AISTACK_MODEL=$(_strip_pid "$m" "$pid")"
  f=$(st_action_model fallbacks); [[ -n "$f"  ]] && echo "AISTACK_FALLBACK=$(_strip_pid "$f" "$pid")"
  u=$(st_action_model utility);   [[ -n "$u"  ]] && echo "AISTACK_UTILITY=$(_strip_pid "$u" "$pid")"
  vi=$(st_action_model vision);   [[ -n "$vi" ]] && echo "AISTACK_VISION=$(_strip_pid "$vi" "$pid")"

  local k v
  for k in TELEGRAM_BOT_TOKEN S3_BUCKET S3_ENDPOINT S3_ACCESS_KEY S3_SECRET_KEY RESTIC_PASSWORD; do
    v=$(st_secret "$k")
    [[ -n "$v" ]] && echo "$k=$v"
  done

  local d h; d=$(st_desktop); h=$(st_hermes)
  [[ -n "$d" ]] && echo "AISTACK_DESKTOP=$d"
  [[ -n "$h" ]] && echo "AISTACK_HERMES_EDITION=$h"

  # «действия» из settings.actions (кроме моделей)
  if [[ -r "$SET_ACTIONS" ]]; then
    local line
    while IFS='=' read -r k v; do
      [[ -n "$k" && "$k" != *:models_slots && "$k" != *:providers ]] || continue
      echo "# $k=$v"
    done < "$SET_ACTIONS"
  fi
}

# модели по ролям — из openclaw.json
st_action_model() {  # $1 = fallbacks|utility|vision
  python3 - "$1" <<'PY' 2>/dev/null
import json,sys
role=sys.argv[1]
try:
    d=json.load(open('/home/openclaw/.openclaw/openclaw.json'))
    a=d.get('agents',{}).get('defaults',{})
    if role=='fallbacks':
        print(((a.get('model') or {}).get('fallbacks') or [''])[0])
    elif role=='utility':
        print((a.get('utilityModel') or {}).get('primary',''))
    elif role=='vision':
        print((a.get('imageModel') or {}).get('primary',''))
except Exception: pass
PY
}

# выбор сервисов по факту установленных (если selected.list пуст)
st_selected_from_services() {
  local out="" f id chk kind
  local root="${AISTACK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
  for f in "$root"/services.d/*.yaml; do
    id=$(basename "$f" .yaml)
    # action-задачи (upgrade/verify/restore) в установку не идут
    kind=$(sed -n 's/^kind:[[:space:]]*//p' "$f" | head -1 | tr -d '"')
    [[ "$kind" == "action" ]] && continue
    chk=$(sed -n 's/^check:[[:space:]]*//p' "$f" | head -1 | sed 's/^"//; s/"$//')
    if [[ -n "$chk" ]] && timeout 5 bash -c "$chk" >/dev/null 2>&1; then
      out+="$id "
    fi
  done
  printf '%s' "$out"
}

# ── генерация cloud-init.yaml ──────────────────────────────────────
# $1 = файл назначения (по умолчанию SET_CLOUD)
st_write_cloud_init() {
  local out="${1:-$SET_CLOUD}"
  local answers; answers=$(st_collect_answers)
  local install_url="${AISTACK_INSTALL_URL:-https://raw.githubusercontent.com/L1Ner/AI-Stack/main/install.sh}"

  mkdir -p "$(dirname "$out")"
  {
    cat <<'HDR'
#cloud-config
# AI-Stack — готовая конфигурация установки.
# Вставьте этот файл в поле "Cloud-init / User data" при создании сервера.
#
# Что произойдёт: сервер скачает install.sh с GitHub, проверит подпись
# minisign, установит AI-Stack и применит настройки ниже.
#
# ⚠ В файле есть API-ключи и токены (открытым текстом) — не публикуйте его.

package_update: true
packages:
  - curl
  - ca-certificates

write_files:
  - path: /etc/aistack/answers.env
    permissions: '0600'
    content: |
HDR
    # answers: каждая строка с отступом 6 пробелов
    printf '%s\n' "$answers" | sed 's/^/      /'
    cat <<RUN

runcmd:
  - |
    curl -fsSL ${install_url} -o /tmp/aistack-install.sh
    AISTACK_ANSWERS=/etc/aistack/answers.env bash /tmp/aistack-install.sh
  - touch /var/lib/aistack-installed
RUN
  } > "$out"
  chmod 600 "$out"
  printf '%s' "$out"
}

# ── статус заполненности ───────────────────────────────────────────
# Возвращает строки: id|название|заполнено|всего|статус
st_overview() {
  local id name svcs st filled total mark
  while IFS='|' read -r id name svcs; do
    [[ -n "$id" ]] || continue
    st=$(st_section_stat "$svcs")
    filled=${st%% *}; total=${st##* }
    if (( total == 0 )); then mark="○"
    elif (( filled == 0 )); then mark="○"
    elif (( filled < total )); then mark="⚠"
    else mark="✓"
    fi
    printf '%s|%s|%s|%s|%s\n' "$id" "$name" "$filled" "$total" "$mark"
  done < <(st_sections)
}

# список незаполненных обязательных параметров (человеческим языком)
st_missing() {
  local domain email pid key
  domain=$(st_profile domain); email=$(st_profile acme_email)
  [[ -n "$domain" ]] || echo "домен сервера"
  [[ -n "$email"  ]] || echo "email для сертификата"
  pid=$(st_provider)
  if [[ -n "$pid" ]]; then
    key=$(st_llm_key "$pid")
    [[ -n "$key" ]] || echo "ключ провайдера $pid"
  fi
}

# итог для экрана: «Заполнено N из M» + чего не хватает
st_summary_line() {
  local filled=0 total=0 st
  while IFS='|' read -r _ _ _ svcs; do :; done < /dev/null 2>/dev/null || true
  local id name svcs
  while IFS='|' read -r id name svcs; do
    [[ -n "$id" ]] || continue
    st=$(st_section_stat "$svcs")
    filled=$(( filled + ${st%% *} ))
    total=$(( total + ${st##* } ))
  done < <(st_sections)
  printf 'Заполнено: %s из %s' "$filled" "$total"
}

# заполнен ли «action»-вопрос (выбор варианта) — по факту состояния
st_action_filled() {  # $1=сервис $2=ключ
  local svc="$1" key="$2"
  case "${svc}:${key}" in
    models:providers)     [[ -n "$(st_provider)" ]] ;;
    models:models_slots)  [[ -n "$(st_model)" ]] ;;
    stt:stt_provider)     python3 -c "
import json,sys
try:
    d=json.load(open('/home/openclaw/.openclaw/openclaw.json'))
    sys.exit(0 if (d.get('tools',{}).get('media',{}) or {}).get('models') else 1)
except Exception: sys.exit(1)" 2>/dev/null ;;
    tts:tts_setup)        python3 -c "
import json,sys
try:
    d=json.load(open('/home/openclaw/.openclaw/openclaw.json'))
    t=d.get('tts') or {}
    ok = bool(t.get('provider')) and t.get('auto') not in (None,'off')
    sys.exit(0 if ok else 1)
except Exception: sys.exit(1)" 2>/dev/null ;;
    web-search:search_provider) python3 -c "
import json,sys
try:
    d=json.load(open('/home/openclaw/.openclaw/openclaw.json'))
    sys.exit(0 if (d.get('tools',{}).get('web',{}).get('search',{}) or {}).get('enabled') else 1)
except Exception: sys.exit(1)" 2>/dev/null ;;
    agent-browser:browser_mode) [[ -n "$(st_desktop)" ]] ;;
    hermes:hermes_edition) [[ -n "$(st_hermes)" ]] ;;
    *) st_actions_get "${svc}:${key}" >/dev/null 2>&1 ;;
  esac
}

# ── выбор сервисов на диске (F4) ───────────────────────────────────
# Сохраняет список выбранных сервисов (по одному в строке).
st_save_selected() {  # $1.. = id через пробел
  mkdir -p "$(dirname "$SET_SELECTED")"
  local ids="$*" tmp
  tmp=$(mktemp "${SET_SELECTED}.XXXXXX") || return 1
  printf '%s\n' $ids | sed '/^$/d' > "$tmp"
  chmod 644 "$tmp"
  mv -f "$tmp" "$SET_SELECTED"
}

# Печатает сохранённый список (по одному в строке).
st_load_selected() {
  [[ -r "$SET_SELECTED" ]] && sed '/^$/d' "$SET_SELECTED"
}
