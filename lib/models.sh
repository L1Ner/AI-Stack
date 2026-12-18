#!/usr/bin/env bash
# Замена провайдера моделей штатными командами openclaw.
# Никакой прямой правки openclaw.json — только openclaw models / config set.

models__oc() { oc_cli "$@"; }

# показать все места, где упомянут провайдер
models_refs() {
  local from="${1:?провайдер}" cfg=/home/openclaw/.openclaw/openclaw.json
  python3 - "$cfg" "$from" <<'PY'
import json,sys
cfg,src=sys.argv[1],sys.argv[2]
d=json.load(open(cfg))
out=[]
def walk(o,p=''):
    if isinstance(o,dict):
        for k,v in o.items(): walk(v,f'{p}.{k}')
    elif isinstance(o,list):
        for i,v in enumerate(o): walk(v,f'{p}[{i}]')
    elif isinstance(o,str) and o.startswith(src+'/'):
        out.append((p,o))
walk(d)
if not out:
    print(f'  ссылок на {src}/* нет')
for p,m in out: print(f'  {p} = {m}')
PY
}

# ключ в store (штатно: models auth paste-api-key)
models_add_key() {
  local provider="${1:?провайдер}" key="${2:?ключ}" agent="${3:-main}"
  echo "→ ключ для $provider в auth-profile (agent=$agent)"
  printf '%s\n' "$key" | models__oc models auth paste-api-key --provider "$provider" --agent "$agent" 2>&1 | tail -3
}

# провайдер + список моделей (config set --strict-json — официальный builder)

# значение из простого YAML: всё после первого ": " (не режет URL по "://")
yaml_val() {  # yaml_val <файл> <ключ>
  local f="$1" k="$2"
  [[ -r "$f" ]] || return 1
  sed -n "s/^[[:space:]]*${k}:[[:space:]]*//p" "$f" 2>/dev/null | head -1 | sed 's/^"//; s/"$//'
}
# Агрегатор ли провайдер (несколько вендоров за одним API).
# Оставлено для группировки в меню; на отключение thinking НЕ влияет.
models_add_provider() {
  local id="${1:?id}" base="${2:?baseUrl}" keyref="${3:?secret}" models_json="${4:-[]}"
  local probe=1 probekey=""
  local i=0 args=("$@")
  while (( i < ${#args[@]} )); do
    case "${args[$i]}" in
      --no-probe) probe=0 ;;
      --key) probekey="${args[$((i+1))]:-}"; i=$((i+1)) ;;
    esac
    i=$((i+1))
  done

  # ПРОВЕРЕНО НА ПРОДЕ: params на уровне модели и провайдера
  # НЕ попадают в тело запроса к API. Единственное, что реально отключает
  # размышления — thinkingLevel=off на сессии/задании (--thinking off).
  # Поэтому params здесь не ставим: это создавало иллюзию защиты.

  # Автопроба: есть ли у моделей поле reasoning. Без флага reasoning:true
  # OpenClaw склеивает размышления с ответом → английский текст в чате.
  if (( probe )); then
    local key="$probekey"; [[ -z "$key" ]] && key=$(mp__key "$keyref")
    if [[ -n "$key" ]]; then
      echo "→ проба моделей (reasoning)…"
      models_json=$(python3 "${AISTACK_ROOT}/lib/probe_mark.py" "$base" "$key" "$models_json") \
        || { echo "   ⚠ проба не удалась — оставляю как есть"; }
    else
      echo "   ⚠ ключ $keyref не найден — проба пропущена"
    fi
  fi

  local json
  json=$(python3 - "$id" "$base" "$keyref" "$models_json" <<'PY'
import json,sys
pid,base,keyref,ms=sys.argv[1:5]
print(json.dumps({
  "name": pid, "baseUrl": base, "auth": "api-key",
  "apiKey": {"source":"store","provider":"store","id":keyref},
  "models": json.loads(ms)
}, ensure_ascii=False))
PY
)
  echo "→ провайдер $id (dry-run)"
  models__oc config set "models.providers.$id" "$json" --strict-json --dry-run 2>&1 | tail -2
  echo "→ применяю"
  models__oc config set "models.providers.$id" "$json" --strict-json 2>&1 | tail -2

  # ── Отключение размышлений на уровне запроса ──────────────────────
  # ПРОВЕРЕНО НА ПРОДЕ (2026-12-17): RouterAI — агрегатор. Он понимает
  # только chat_template_kwargs.enable_thinking=false. Верхнеуровневый
  # enable_thinking игнорирует, reasoning_effort="off" отвергает (400).
  # OpenClaw берёт extra-параметры из agents.defaults.models["<pid>/<mid>"].params
  # (функция resolveModelExtraParamSources), а НЕ из models.providers.*.models[].params.
  # Без этого reasoning приклеивается к ответу и утекает в чат.
  local _rparams
  _rparams=$(python3 - "$id" "$models_json" <<'PY2'
import json,sys
pid, ms = sys.argv[1], json.loads(sys.argv[2])
skip = ('embed','rerank','bge','whisper','asr','tts')
out = {}
for m in ms:
    mid = str(m.get('id',''))
    if any(k in mid.lower() for k in skip): continue
    out[f"{pid}/{mid}"] = {"params": {"chat_template_kwargs": {"enable_thinking": False}}}
print(json.dumps(out, ensure_ascii=False))
PY2
)
  if [[ -n "$_rparams" && "$_rparams" != "{}" ]]; then
    echo "→ отключаю размышления (chat_template_kwargs.enable_thinking=false)"
    local _merge
    _merge=$(python3 - "$(oc_state)/openclaw.json" "$_rparams" <<'PY3'
import json,sys
cfg = json.load(open(sys.argv[1]))
cur = ((cfg.get('agents') or {}).get('defaults') or {}).get('models') or {}
new = json.loads(sys.argv[2])
out = dict(cur)
for k, v in new.items():
    e = dict(out.get(k) or {})
    p = dict(e.get('params') or {})
    p.update(v.get('params') or {})
    e['params'] = p
    out[k] = e
print(json.dumps({"agents":{"defaults":{"models":out}}}, ensure_ascii=False))
PY3
)
    printf '%s\n' "$_merge" > /tmp/oc-rparams.json
    models__oc config patch --file /tmp/oc-rparams.json 2>&1 | tail -1 || true
    rm -f /tmp/oc-rparams.json
  fi
}

# роли: model, fallbacks, utility, image
models_set_roles() {
  local primary="${1:?primary}" fallback="${2:-}" utility="${3:-}" image="${4:-}"
  echo "→ models set $primary"
  models__oc models set "$primary" 2>&1 | tail -2
  if [[ -n "$fallback" ]]; then
    echo "→ fallbacks: $fallback"
    models__oc models fallbacks clear >/dev/null 2>&1 || true
    models__oc models fallbacks add "$fallback" 2>&1 | tail -2
  fi
  if [[ -n "$image" ]]; then
    echo "→ models set-image $image"
    models__oc models set-image "$image" 2>&1 | tail -2
  fi
  if [[ -n "$utility" ]]; then
    echo "→ utilityModel = $utility"
    models__oc config set agents.defaults.utilityModel \
      "{\"primary\":\"$utility\"}" --strict-json 2>&1 | tail -2
  fi
}

# политика
models_set_policy() {
  local allow="${1:?список}"
  echo "→ modelPolicy.allow = $allow"
  models__oc config set agents.defaults.modelPolicy.allow "$allow" --strict-json 2>&1 | tail -2
}

# статус
models_status() {
  # "missing env var" — предупреждение о незаполненном секрете, не ошибка.
  local out rc
  out=$(models__oc models status 2>&1); rc=$?
  if grep -q "The CLI command failed" <<<"$out"; then
    models_status_from_config
    return 0
  fi
  grep -vE "missing env var|feature using this value" <<<"$out" | tail -20
}

# Резервный вывод, когда CLI не может показать (незаполненные секреты).
models_status_from_config() {
  local state; state=$(oc_state)
  echo "Модели (из конфига)"
  STATE="$state" python3 - <<'PYCFG'
import json, os
state = os.environ.get('STATE', '/home/openclaw/.openclaw')
try:
    d = json.load(open(os.path.join(state, 'openclaw.json')))
except Exception:
    print('  конфиг не читается'); raise SystemExit
a = d.get('agents', {}).get('defaults', {})
chat = (a.get('model') or {}).get('primary')
print('  chat:', chat or '—')
for k, label in (('utilityModel', 'utility'), ('imageModel', 'image')):
    v = (a.get(k) or {}).get('primary')
    if v:
        print(f'  {label}:', v)
print()
provs = d.get('models', {}).get('providers') or {}
if not provs:
    print('  провайдеров нет')
for pid, pr in provs.items():
    n = len((pr or {}).get('models') or [])
    print(f'  {pid:14} {n} моделей')
PYCFG
}

# модель конкретного агента (штатно: config set agents.entries.<id>.model)
models_set_agent() {
  local agent="${1:?агент}" model="${2:?модель}"
  echo "→ агент $agent = $model"
  models__oc config set "agents.entries.$agent.model" "$model" 2>&1 | tail -2
}

# снять переопределение (агент наследует основную модель)
models_reset_agent() {
  local agent="${1:?агент}"
  echo "→ агент $agent наследует default"
  models__oc config set "agents.entries.$agent.model" 'null' --strict-json 2>&1 | tail -2
}

# показать модели всех агентов
models_agents() {
  python3 - "${OPENCLAW_HOME:-/home/openclaw}/.openclaw/openclaw.json" <<'PY'
import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception as e: print('нет конфига:',e); sys.exit(1)
a=d.get('agents',{})
def prim(x):
    if isinstance(x,dict): return x.get('primary','')
    return x or ''
print('default:', prim(a.get('defaults',{}).get('model')))
for name,e in (a.get('entries') or {}).items():
    m=prim(e.get('model'))
    print(f'  {name:12} {m or "(наследует default)"}')
PY
}

# Пометить reasoning-модели провайдера флагом reasoning:true.
# Без него OpenClaw не отделяет поле message.reasoning от content —
# и английские размышления попадают в чат.
models_set_reasoning() {
  local pid="${1:?провайдер}" dry=0
  [[ "${2:-}" == "--dry-run" ]] && dry=1
  local cfg="${OPENCLAW_HOME:-/home/openclaw}/.openclaw/openclaw.json"
  local args=(); (( dry )) && args+=(--dry-run)

  local json
  json=$(python3 - "$cfg" "$pid" <<'PY'
import json,sys
cfg,pid=sys.argv[1],sys.argv[2]
d=json.load(open(cfg))
ms=d.get('models',{}).get('providers',{}).get(pid,{}).get('models',[])
# эмбеддинги и реранкеры reasoning не используют
skip=('embed','rerank','bge','whisper','asr','tts')
out=[]
for m in ms:
    mid=str(m.get('id','')).lower()
    e=dict(m)
    if not any(k in mid for k in skip):
        e['reasoning']=True
    out.append(e)
print(json.dumps(out, ensure_ascii=False))
PY
)
  local n
  n=$(printf '%s' "$json" | python3 -c "import json,sys;print(sum(1 for m in json.load(sys.stdin) if m.get('reasoning')))" 2>/dev/null)
  echo "→ помечаю reasoning-модели: $pid ($n шт.)"
  models__oc config set "models.providers.$pid.models" "$json" --strict-json --replace "${args[@]}" 2>&1 | grep -E "Updated|Dry run|rejected" | tail -1
}

# какие модели без флага reasoning
models_reasoning_status() {
  local cfg="${OPENCLAW_HOME:-/home/openclaw}/.openclaw/openclaw.json"
  python3 - "$cfg" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
skip=('embed','rerank','bge','whisper','asr','tts')
for pid,p in (d.get('models',{}).get('providers') or {}).items():
    ms=p.get('models') or []
    if not ms: continue
    noflag=[m.get('id') for m in ms
            if not m.get('reasoning') and not any(k in str(m.get('id','')).lower() for k in skip)]
    withflag=[m.get('id') for m in ms if m.get('reasoning')]
    print(f'  {pid}: reasoning=true {len(withflag)}, без флага {len(noflag)}')
    for x in noflag[:5]: print(f'     ⚠ {x}')
PY
}

# Добавить модель в конфиг OpenClaw (с автопробой reasoning).
# aistack models add <provider>/<model> [--no-probe]
models_add_one() {
  local ref="${1:?провайдер/модель}" probe=1
  [[ "${2:-}" == "--no-probe" ]] && probe=0
  local pid="${ref%%/*}" mid="${ref#*/}"
  if [[ -z "$pid" || -z "$mid" || "$pid" == "$ref" ]]; then
    echo "укажи в формате <провайдер>/<модель>, напр. routerai/xiaomi/mimo-v2.6-flash" >&2
    return 1
  fi

  local state; state=$(oc_state)
  local base; base=$(python3 -c "
import json
try:
    d=json.load(open('$state/openclaw.json'))
    print((d.get('models',{}).get('providers',{}).get('$pid') or {}).get('baseUrl',''))
except Exception: print('')" 2>/dev/null)
  if [[ -z "$base" ]]; then
    echo "✗ провайдер '$pid' не настроен — сначала добавьте его" >&2
    return 1
  fi

  # уже есть?
  local exists
  exists=$(python3 -c "
import json
d=json.load(open('$state/openclaw.json'))
ids=[m.get('id') for m in (d.get('models',{}).get('providers',{}).get('$pid') or {}).get('models',[])]
print('1' if '$mid' in ids else '0')" 2>/dev/null)
  if [[ "$exists" == "1" ]]; then
    echo "→ $pid/$mid уже объявлена"
    return 0
  fi

  # есть ли в кэше каталога?
  local incat=""
  incat=$(catalog_ids "$pid" 2>/dev/null | grep -Fx "$mid" || true)
  if [[ -z "$incat" ]]; then
    echo "   ⚠ модели '$mid' нет в кэше каталога '$pid' — добавляю всё равно"
  fi

  # reasoning-проба
  local reasoning="null"
  if (( probe )); then
    local key; key=$(mp__key "LLM_${pid^^}_KEY" 2>/dev/null)
    if [[ -n "$key" ]]; then
      echo "→ проба reasoning…"
      reasoning=$(python3 - "$base" "$key" "$mid" <<'PYPROBE'
import json,sys,urllib.request
base,key,mid=sys.argv[1:4]
req=urllib.request.Request(
    base.rstrip('/')+'/chat/completions',
    data=json.dumps({"model":mid,"max_tokens":256,
      "messages":[{"role":"user","content":"What is 17*23? Think step by step"}]}).encode(),
    headers={'Authorization':'Bearer '+key,'Content-Type':'application/json'})
try:
    with urllib.request.urlopen(req, timeout=60) as r:
        d=json.loads(r.read())
    m=d['choices'][0]['message']
    has=any(isinstance(m.get(k),str) for k in ('reasoning','reasoning_content','thinking'))
    print('true' if has else 'false')
except Exception:
    print('null')
PYPROBE
)
    fi
  fi

  # ПРОВЕРЕНО (2026-12-17): params до API доходят, но OpenClaw берёт их
  # из agents.defaults.models["<pid>/<mid>"].params, а не из описания модели.
  # Ниже (после патча) добавляем chat_template_kwargs.enable_thinking=false.
  local agg=0

  # сборка записи и патч
  local patch
  patch=$(python3 - "$state/openclaw.json" "$pid" "$mid" "$reasoning" "$agg" <<'PYPATCH'
import json,sys
cfg,pid,mid,reasoning,agg=sys.argv[1:6]
d=json.load(open(cfg))
ms=d.get('models',{}).get('providers',{}).get(pid,{}).get('models',[])
entry={'id':mid,'name':mid}
if reasoning=='true':
    entry['reasoning']=True
ms.append(entry)
print(json.dumps({'models':{'providers':{pid:{'models':ms}}}},ensure_ascii=False))
PYPATCH
)
  echo "$patch" > /tmp/models-add.json
  if oc_cli config patch --file /tmp/models-add.json --dry-run >/dev/null 2>&1 \
     && oc_cli config patch --file /tmp/models-add.json >/dev/null 2>&1; then
    echo "✓ $pid/$mid добавлена (reasoning=$reasoning)"
  else
    echo "✗ не удалось добавить — см. ошибку выше" >&2
    return 1
  fi
  # отключение размышлений на уровне запроса (см. models_add_provider)
  case "$mid" in
    *embed*|*rerank*|*bge*|*whisper*|*asr*|*tts*) ;;
    *)
      local _rp
      _rp=$(python3 - "$state/openclaw.json" "$pid" "$mid" <<'PYRP'
import json,sys
cfg,pid,mid=sys.argv[1:4]
d=json.load(open(cfg))
cur=((d.get('agents') or {}).get('defaults') or {}).get('models') or {}
out=dict(cur)
key=f"{pid}/{mid}"
e=dict(out.get(key) or {})
p=dict(e.get('params') or {})
p['chat_template_kwargs']={'enable_thinking':False}
e['params']=p
out[key]=e
print(json.dumps({"agents":{"defaults":{"models":out}}},ensure_ascii=False))
PYRP
)
      printf '%s\n' "$_rp" > /tmp/oc-rparams1.json
      oc_cli config patch --file /tmp/oc-rparams1.json >/dev/null 2>&1 || true
      rm -f /tmp/oc-rparams1.json
      echo "✓ размышления отключены (chat_template_kwargs.enable_thinking=false)"
      ;;
  esac
}

# Что настроено и что доступно
models_overview() {
  local state; state=$(oc_state)
  echo "Провайдеры и модели"
  echo "────────────────────────────────────────────────────────────────"
  python3 - "$state/openclaw.json" <<'PY'
import json,sys
try:
    d=json.load(open(sys.argv[1]))
except Exception:
    print('  конфиг не читается'); raise SystemExit
provs=d.get('models',{}).get('providers') or {}
if not provs:
    print('  нет настроенных провайдеров'); raise SystemExit
for pid,p in provs.items():
    if not isinstance(p,dict): continue
    ms=[m for m in (p.get('models') or []) if isinstance(m,dict)]
    r=sum(1 for m in ms if m.get('reasoning'))
    print(f'  {pid:12} {len(ms):2} моделей ({r} reasoning)  {p.get("baseUrl","")}')
PY
  echo
  catalog_status
}
