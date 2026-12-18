#!/usr/bin/env bash
# Неинтерактивная установка: облака (cloud-init), CI, автотесты.
# Все ответы берутся из окружения или answers-файла — вопросов не задаём.

ua_log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
ua_die() { printf '✗ %s\n' "$*" >&2; exit 1; }

# Читает answers-файл (KEY=VALUE) в окружение, не перетирая уже заданное.
ua_load_answers() {
  local f="${1:-}"
  [[ -n "$f" ]] || return 0
  [[ -r "$f" ]] || ua_die "answers-файл не читается: $f"
  local k v
  while IFS='=' read -r k v; do
    k="${k%%[[:space:]]*}"; k="${k#export }"
    [[ "$k" =~ ^[A-Z_][A-Z0-9_]*$ ]] || continue
    v="${v%\"}"; v="${v#\"}"
    [[ -n "${!k:-}" ]] || export "$k=$v"
  done < <(grep -vE '^\s*(#|$)' "$f" 2>/dev/null || true)
}

# Проверяет обязательные переменные.
ua_require() {
  local missing=()
  local v
  for v in "$@"; do [[ -n "${!v:-}" ]] || missing+=("$v"); done
  if (( ${#missing[@]} > 0 )); then
    ua_die "не заданы переменные: ${missing[*]}"
  fi
}

# Профили облаков: какие сервисы ставить и с какими значениями по умолчанию.
ua_apply_preset() {
  local p="${AISTACK_PRESET:-}"
  case "$p" in
    minimal)
      : "${AISTACK_SERVICES:=edge}"
      ;;
    ai)
      : "${AISTACK_SERVICES:=packages edge harden docker openclaw memory search models stt tts ghostdesk}"
      ;;
    full)
      : "${AISTACK_SERVICES:=packages edge harden docker openclaw memory search models stt tts ghostdesk n8n searxng ollama hermes backup}"
      ;;
    ""|custom)
      # custom: берём ровно то, что передал пользователь; дефолт только если пусто
      : "${AISTACK_SERVICES:=packages edge harden docker openclaw}"
      ;;
    *)
      ua_die "неизвестный профиль AISTACK_PRESET=$p (minimal|ai|full|custom)"
      ;;
  esac
  export AISTACK_SERVICES

  # Требования по фактическому набору сервисов, а не по имени профиля
  local svc=" $AISTACK_SERVICES "
  if [[ "$svc" == *" edge "* ]]; then
    ua_require AISTACK_DOMAIN AISTACK_EMAIL
  fi
  if [[ "$svc" == *" models "* ]]; then
    [[ -n "${AISTACK_PROVIDER:-}" ]] || ua_die "для models нужен AISTACK_PROVIDER (routerai|timeweb|lowrouter|yandex)"
    [[ -n "${AISTACK_KEY:-${AI_KEY:-}}" ]] || ua_die "для models нужен ключ: AISTACK_KEY или AI_KEY"
  fi
  if [[ "$svc" == *" backup "* ]]; then
    ua_require S3_ACCESS_KEY S3_SECRET_KEY RESTIC_PASSWORD
  fi
}

# Записывает профиль (домен, email) из переменных.
# ВАЖНО: движок и st_profile читают acme_email (не email), структура —
# плоская server: без обёртки profile:. Существующие ключи сохраняем.
ua_write_profile() {
  local f="${AISTACK_PROFILE_FILE:-/etc/aistack/profile.yaml}"
  mkdir -p "$(dirname "$f")"
  if [[ -s "$f" ]]; then
    python3 - "$f" "${AISTACK_DOMAIN:-}" "${AISTACK_EMAIL:-}" <<'PYEOF'
import sys, re
f, domain, email = sys.argv[1], sys.argv[2], sys.argv[3]
lines = open(f).read().splitlines()
out = []
has_srv = False
for l in lines:
    if re.match(r'^server:\s*$', l):
        if not has_srv:
            has_srv = True
            out.append('server:')
            out.append('  domain: ' + domain)
            out.append('  acme_email: ' + email)
        continue          # дубль блока server: — выбрасываем
    if re.match(r'^\s+(domain|acme_email):', l):
        continue          # старые значения заменяем на вставленные выше
    out.append(l)
if not has_srv:
    out = ['server:', '  domain: ' + domain, '  acme_email: ' + email] + out
open(f, 'w').write('\n'.join(out) + '\n')
PYEOF
  else
    {
      echo "server:"
      echo "  domain: ${AISTACK_DOMAIN:-}"
      echo "  acme_email: ${AISTACK_EMAIL:-}"
    } > "$f"
  fi
  chmod 600 "$f"
}

# Записывает секреты из переменных <NAME>_KEY / <NAME>_TOKEN.
ua_write_secrets() {
  local f=/etc/aistack/secrets.yaml
  mkdir -p /etc/aistack
  : > "$f"
  chmod 600 "$f"
  local v name
  for v in AI_KEY TELEGRAM_BOT_TOKEN S3_ACCESS_KEY S3_SECRET_KEY RESTIC_PASSWORD; do
    name="${!v:-}"
    if [[ -n "$name" ]]; then
      printf '%s: %s\n' "$v" "$name" >> "$f" || true
    fi
  done
  return 0
}

# Точка входа: unattended-установка.
ua_run() {
  ua_log "AI-Stack: неинтерактивная установка"
  mkdir -p /tmp/aistack-engine
  ua_load_answers "${AISTACK_ANSWERS:-}"
  ua_apply_preset
  # R7: preflight — проверить критичные хосты до установки
  if [[ -r "${AISTACK_ROOT:-.}/lib/preflight.sh" ]]; then
    # shellcheck disable=SC1091
    . "${AISTACK_ROOT:-.}/lib/preflight.sh"
    local _pf_args=()
    [[ -n "${AISTACK_PROVIDER:-}" ]] && _pf_args+=(--provider "$AISTACK_PROVIDER")
    local _s3e=""
    [[ -r /etc/aistack/secrets.yaml ]] && _s3e=$(sed -n 's/^S3_ENDPOINT:[[:space:]]*//p' /etc/aistack/secrets.yaml 2>/dev/null | head -1 | tr -d '"')
    [[ -z "$_s3e" ]] && _s3e="${S3_ENDPOINT:-}"
    [[ -n "$_s3e" ]] && _pf_args+=(--s3 "$_s3e")
    if ! pf_run "${_pf_args[@]}" --quiet >/dev/null 2>&1; then
      ua_log "⚠ preflight: часть хостов недоступна"
      pf_run "${_pf_args[@]}" 2>/dev/null | grep -E '✗|⚠' | while IFS= read -r _l; do ua_log "  $_l"; done
      if [[ "${AISTACK_PF_FORCE:-0}" != "1" ]]; then
        ua_die "preflight не пройден. Продолжить всё равно: AISTACK_PF_FORCE=1"
      fi
    fi
  fi
  ua_write_profile
  ua_write_secrets
  ua_log "профиль: ${AISTACK_PRESET:-custom}"
  ua_log "сервисы: ${AISTACK_SERVICES}"
  [[ -n "${AISTACK_DOMAIN:-}" ]] && ua_log "домен: ${AISTACK_DOMAIN}"
  # передаём выбор движку (каталог должен существовать ДО записи selected)
  mkdir -p /tmp/aistack-engine
  printf '%s\n' ${AISTACK_SERVICES} > /tmp/aistack-engine/selected
  rm -f /tmp/aistack-engine/status /tmp/aistack-engine/done /tmp/aistack-engine/errors /tmp/aistack-engine/stopped
  local rc=0
  bash "${AISTACK_ROOT}/install/ui/engine.sh" || rc=$?
  if [[ -s /tmp/aistack-engine/errors ]]; then
    ua_log "ошибки: $(tr '\n' ' ' < /tmp/aistack-engine/errors)"
    return 1
  fi
  ua_log "готово: $(tr '\n' ' ' < /tmp/aistack-engine/done 2>/dev/null)"
  return "$rc"
}

# ── Провайдер моделей: какой ключ куда ──────────────────────────────
# AISTACK_PROVIDER — id из providers.d (routerai, timeweb, lowrouter, yandex)
# AI_KEY — ключ этого провайдера
# AISTACK_MODEL / AISTACK_FALLBACK / AISTACK_UTILITY / AISTACK_VISION —
#   какие модели назначить (если пусто — берутся из roles провайдера).

ua_provider_file() {
  local pid="${1:?provider}"
  local root="${AISTACK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
  local f="$root/providers.d/$pid.json"
  [[ -r "$f" ]] || return 1
  printf '%s' "$f"
}

ua_providers_list() {
  local root="${AISTACK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
  local f
  for f in "$root"/providers.d/*.json; do
    [[ -r "$f" ]] || continue
    python3 -c "
import json,sys
d=json.load(open('$f'))
print('  %-10s %-16s %s' % (d.get('id',''), d.get('name',''), (d.get('howToGet') or '')[:50]))" 2>/dev/null
  done
}

# Применяет выбранного провайдера в OpenClaw: store + провайдер + роли.
ua_apply_provider() {
  local pid="${AISTACK_PROVIDER:-}"
  [[ -n "$pid" ]] || { ua_log "провайдер моделей не задан (AISTACK_PROVIDER) — models пропущены"; return 0; }

  local pf; pf=$(ua_provider_file "$pid") || {
    ua_die "неизвестный провайдер '$pid'. Доступны: $(ua_providers_list | awk '{print $1}' | tr '\n' ' ')"
  }

  local secret base
  secret=$(python3 -c "import json;print(json.load(open('$pf')).get('key',{}).get('secretName',''))" 2>/dev/null)
  base=$(python3 -c "import json;print(json.load(open('$pf')).get('baseUrl',''))" 2>/dev/null)
  [[ -n "$secret" && -n "$base" ]] || ua_die "в $pf не заданы key.secretName или baseUrl"

  # ключ: AI_KEY → переменная с именем secret → secrets.yaml
  local key="${AISTACK_KEY:-${!secret:-}}"
  if [[ -z "$key" ]] && [[ -r /etc/aistack/secrets.yaml ]]; then
    key=$(sed -n "s/^[[:space:]]*$secret:[[:space:]]*//p" /etc/aistack/secrets.yaml 2>/dev/null | head -1 | tr -d '"')
  fi
  [[ -n "$key" ]] || ua_die "ключ для $pid не задан: AISTACK_KEY или $secret или /etc/aistack/secrets.yaml"

  ua_log "провайдер: $pid · $base · секрет $secret"

  # 1) секрет в store OpenClaw (штатно)
  oc_cli config set secrets.providers.store --provider-source store >>/tmp/aistack-engine/engine.log 2>&1 || true
  printf '%s\n' "$key" | oc_cli secrets store set "$secret" --kind secret >>/tmp/aistack-engine/engine.log 2>&1 \
    || ua_log "⚠ ключ не сохранён в store (возможно нужен стоп gateway)"

  # 2) каталог моделей
  local cat="/tmp/aistack-cat-$pid.json"
  local code
  code=$(curl -s -o "$cat" -w '%{http_code}' --max-time 25 \
    -H "Authorization: Bearer $key" "${base%/}/models" 2>/dev/null || echo 000)
  local ids=()
  if [[ "$code" == "200" ]]; then
    ids=($(python3 -c "
import json
d=json.load(open('$cat'))
for m in (d.get('data') or []):
    if m.get('id'): print(m['id'])" 2>/dev/null | head -200))
    ua_log "каталог: ${#ids[@]} моделей"
  else
    ua_log "⚠ каталог моделей недоступен (HTTP $code) — беру recommended из providers.d"
  fi

  # 3) какой набор моделей регистрировать
  local want=()
  if [[ -n "${AISTACK_MODELS:-}" ]]; then
    read -r -a want <<< "$AISTACK_MODELS"
  else
    # recommended из providers.d (строки или объекты {id})
    want=($(python3 -c "
import json
d=json.load(open('$pf'))
r=d.get('recommended') or []
for x in r:
    print(x.get('id') if isinstance(x,dict) else x)" 2>/dev/null))
  fi
  (( ${#want[@]} )) || want=("${ids[@]:0:40}")
  (( ${#want[@]} )) || ua_die "нет моделей для $pid: задайте AISTACK_MODELS"

  # 4) роли провайдера (chat/utility/vision/embedding) или явные
  local m_chat="${AISTACK_MODEL:-}" m_fb="${AISTACK_FALLBACK:-}" m_util="${AISTACK_UTILITY:-}" m_vis="${AISTACK_VISION:-}"
  if [[ -z "$m_chat$m_util$m_vis" ]]; then
    m_chat=$(python3 -c "import json;d=json.load(open('$pf'));r=d.get('roles',{}).get('chat');print(r.get('model','') if isinstance(r,dict) else (r or ''))" 2>/dev/null)
    m_util=$(python3 -c "import json;d=json.load(open('$pf'));r=d.get('roles',{}).get('utility');print(r.get('model','') if isinstance(r,dict) else (r or ''))" 2>/dev/null)
    m_vis=$(python3 -c "import json;d=json.load(open('$pf'));r=d.get('roles',{}).get('vision');print(r.get('model','') if isinstance(r,dict) else (r or ''))" 2>/dev/null)
  fi
  ua_log "роли: chat=${m_chat:-—} utility=${m_util:-—} vision=${m_vis:-—}"

  # 5) объявляем провайдера: все want + авто-разметка input/contextWindow через probe_mark
  local models_json
  models_json=$(python3 - "${want[@]}" <<'PY' 2>/dev/null
import json,sys
out=[]
for i in sys.argv[1:]:
    m={'id':i,'name':i,'api':'openai-completions'}
    low=i.lower()
    if any(x in low for x in ('embed','bge','rerank')):
        m['input']=['text']
    else:
        m['input']=['text']
        m['reasoning']=True
    out.append(m)
print(json.dumps(out,ensure_ascii=False))
PY
)
  # обогащаем из каталога (contextWindow, input image)
  if [[ "$code" == "200" ]]; then
    models_json=$(AISTACK_CAT="$cat" python3 - "$models_json" <<'PY' 2>/dev/null
import json,os,sys
ms=json.loads(sys.argv[1])
cat=json.load(open(os.environ['AISTACK_CAT']))
by={m.get('id'):m for m in (cat.get('data') or [])}
for m in ms:
    c=by.get(m['id']) or {}
    cw=c.get('context_length')
    if cw: m['contextWindow']=int(cw)
    arch=c.get('architecture') or {}
    mods=(arch.get('input_modalities') or [])
    if 'image' in mods:
        m['input']=['text','image']
print(json.dumps(ms,ensure_ascii=False))
PY
)
  fi
  oc_cli config set secrets.providers.store --provider-source store >>/tmp/aistack-engine/engine.log 2>&1 || true
  local patch
  patch=$(python3 - "$pid" "$base" "$secret" "$models_json" <<'PY'
import json,sys
pid,base,secret,ms=sys.argv[1:5]
print(json.dumps({'models':{'providers':{pid:{'name':pid,'baseUrl':base,'auth':'api-key',
      'apiKey':{'source':'store','provider':'store','id':secret},
      'models':json.loads(ms)}}}},ensure_ascii=False))
PY
)
  printf '%s\n' "$patch" > /tmp/aistack-provider.json
  if oc_cli config set "models.providers.$pid" "$(python3 -c "import json;print(json.dumps(json.load(open('/tmp/aistack-provider.json'))['models']['providers']['$pid']))")" --strict-json >>/tmp/aistack-engine/engine.log 2>&1; then
    ua_log "✓ провайдер $pid объявлен (${#want[@]} моделей)"
  else
    ua_log "⚠ не удалось объявить провайдера $pid"
    return 0
  fi

  # 5b) отключение размышлений на уровне запроса
  # ПРОВЕРЕНО: RouterAI понимает только chat_template_kwargs.enable_thinking=false;
  # OpenClaw читает их из agents.defaults.models["<pid>/<mid>"].params.
  local _rparams
  _rparams=$(python3 - "$pid" "$models_json" <<'PYR'
import json,sys
pid, ms = sys.argv[1], json.loads(sys.argv[2])
skip=('embed','rerank','bge','whisper','asr','tts')
out={}
for m in ms:
    mid=str(m.get('id',''))
    if any(k in mid.lower() for k in skip): continue
    out[f"{pid}/{mid}"]={"params":{"chat_template_kwargs":{"enable_thinking":False}}}
print(json.dumps({"agents":{"defaults":{"models":out}}},ensure_ascii=False))
PYR
)
  if [[ -n "$_rparams" ]]; then
    printf '%s\n' "$_rparams" > /tmp/aistack-rparams.json
    oc_cli config patch --file /tmp/aistack-rparams.json >>/tmp/aistack-engine/engine.log 2>&1 \
      && ua_log "✓ размышления отключены (chat_template_kwargs.enable_thinking=false)" \
      || ua_log "⚠ не удалось прописать params размышлений"
    rm -f /tmp/aistack-rparams.json
  fi

  # 6) роли
  if [[ -n "$m_chat" ]]; then
    oc_cli models set "$pid/$m_chat" >>/tmp/aistack-engine/engine.log 2>&1 && ua_log "✓ основная: $pid/$m_chat" || ua_log "⚠ models set не удался"
  fi
  if [[ -n "$m_fb" ]]; then
    oc_cli models fallbacks add "$pid/$m_fb" >>/tmp/aistack-engine/engine.log 2>&1 && ua_log "✓ резервная: $pid/$m_fb" || true
  fi
  if [[ -n "$m_util" ]]; then
    oc_cli config set agents.defaults.utilityModel "{\"primary\":\"$pid/$m_util\"}" --strict-json >>/tmp/aistack-engine/engine.log 2>&1 && ua_log "✓ utility: $pid/$m_util" || true
  fi
  if [[ -n "$m_vis" ]]; then
    oc_cli models set-image "$pid/$m_vis" >>/tmp/aistack-engine/engine.log 2>&1 && ua_log "✓ картинки: $pid/$m_vis" || true
  fi
  return 0
}
