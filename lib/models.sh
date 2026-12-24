#!/usr/bin/env bash
# Замена провайдера моделей штатными командами openclaw.
# Никакой прямой правки openclaw.json — только openclaw models / config set.

models__oc() { oc_cli "$@"; }

# показать все места, где упомянут провайдер
models_refs() {
  local from="${1:?провайдер}" cfg="$(oc_json_path)"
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


# ── Процедура смены модели (учтены грабли OpenClaw + RouterAI) ────────
# 1) RouterAI отдаёт алиасы с ведущей «~» (~deepseek/deepseek-v4-flash-latest).
#    OpenClaw срезает «~» перед запросом (normalizeOpenRouterModelFamilyId)
#    → провайдер отвечает 400 Model not found. Алиас нужно заменить на
#    канонический ID (deepseek/deepseek-v4.1-flash-1214).
# 2) Модель должна быть объявлена в models.providers.<pid>.models и в
#    agents.defaults.models["<pid>/<mid>"].params (enable_thinking=false).
# 3) Сессии могут держать закреплённую модель (modelOverrideSource=user) —
#    после смены default они продолжают ходить в старую модель. Сбрасываем
#    через gateway RPC sessions.patch {key, model: null}.

# Разрешить <pid>/<mid>: вернуть канонический <pid>/<mid> (stdout).
# Если mid — алиас (~...), ищем канонический ID по имени модели в каталоге
# провайдера; если каталог недоступен — просто снимаем «~».
models_resolve_ref() {
  local ref="${1:?провайдер/модель}"
  local pid="${ref%%/*}" mid="${ref#*/}"
  [[ -n "$pid" && -n "$mid" && "$pid" != "$ref" ]] || { printf '%s' "$ref"; return 0; }

  local state base key tmp
  state=$(oc_state)
  base=$(python3 -c "
import json
try:
    d=json.load(open('$state/openclaw.json'))
    print((d.get('models',{}).get('providers',{}).get('$pid') or {}).get('baseUrl',''))
except Exception: pass" 2>/dev/null)
  key=$(mp__key "LLM_$(up "$pid")_KEY" 2>/dev/null || true)

  local resolved=""
  if [[ -n "$base" ]]; then
    tmp=$(mktemp)
    if [[ -n "$key" ]]; then
      curl -s -m 20 -H "Authorization: Bearer $key" "${base%/}/models" -o "$tmp" 2>/dev/null || true
    else
      curl -s -m 20 "${base%/}/models" -o "$tmp" 2>/dev/null || true
    fi
    resolved=$(python3 - "$tmp" "$mid" <<'PYRES'
import json,sys
try:
    d=json.load(open(sys.argv[1]))
except Exception:
    sys.exit(0)
mid=sys.argv[2]
rows=d.get('data') if isinstance(d,dict) else d
if not isinstance(rows,list): sys.exit(0)
by_id={}
for m in rows:
    if isinstance(m,dict) and m.get('id'): by_id[m['id']]=m.get('name') or ''
if mid in by_id and not mid.startswith('~'):
    print(mid); sys.exit(0)
alias = mid if mid.startswith('~') else '~'+mid
if alias in by_id:
    name=by_id[alias]
    for i,n in by_id.items():
        if not i.startswith('~') and name and n==name:
            print(i); sys.exit(0)
PYRES
)
    rm -f "$tmp"
  fi
  if [[ -z "$resolved" ]]; then
    resolved="${mid#\~}"
  fi
  printf '%s/%s' "$pid" "$resolved"
}

# Убедиться, что модель объявлена у провайдера и ей выключен thinking.
models_ensure_ref() {
  local ref="${1:?провайдер/модель}"
  local pid="${ref%%/*}" mid="${ref#*/}"
  local state; state=$(oc_state)

  local have
  have=$(python3 -c "
import json
try:
    d=json.load(open('$state/openclaw.json'))
    ids=[m.get('id') for m in (d.get('models',{}).get('providers',{}).get('$pid') or {}).get('models',[])]
    print('1' if '$mid' in ids else '0')
except Exception: print('0')" 2>/dev/null)
  if [[ "$have" != "1" ]]; then
    echo "  модель $pid/$mid не объявлена — добавляю"
    models_add_one "$pid/$mid" --no-probe >/dev/null 2>&1 || true
  fi

  # params enable_thinking=false (как у остальных моделей провайдера)
  case "$mid" in
    *embed*|*rerank*|*bge*|*whisper*|*asr*|*tts*) ;;
    *)
      local patch
      patch=$(python3 - "$state/openclaw.json" "$pid" "$mid" <<'PYRP'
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
      printf '%s\n' "$patch" > /tmp/oc-rparams2.json
      models__oc config patch --file /tmp/oc-rparams2.json >/dev/null 2>&1 || true
      rm -f /tmp/oc-rparams2.json
      ;;
  esac
}

# Сбросить закреплённые модели сессий (modelOverrideSource), чтобы они
# подхватили новый default. Использует gateway RPC sessions.list/patch.
# $1 — id агента (по умолчанию main); чужие сессии не трогаем.
models_clear_session_overrides() {
  local agent="${1:-main}" out
  out=$(models__oc gateway call sessions.list --params '{"limit":500}' --json 2>/dev/null) || return 0
  local keys
  keys=$(printf '%s' "$out" | AGENT="$agent" python3 -c "
import json,sys,os
agent=os.environ.get('AGENT','main')
prefix='' if agent in ('--all','all') else 'agent:'+agent+':'
s=sys.stdin.read(); i=s.find('{')
if i<0: sys.exit(0)
try: d=json.loads(s[i:])
except Exception: sys.exit(0)
for x in (d.get('sessions') or []):
    k=x.get('key','')
    if prefix and not k.startswith(prefix): continue
    if x.get('modelOverrideSource') == 'user' or (x.get('modelOverride') and not x.get('modelOverrideSource')):
        print(k)
" 2>/dev/null)
  [[ -n "$keys" ]] || { echo "  закреплённых моделей в сессиях нет"; return 0; }
  local n=0 k params
  while IFS= read -r k; do
    [[ -n "$k" ]] || continue
    params=$(python3 -c 'import json,sys;print(json.dumps({"key":sys.argv[1],"model":None}))' "$k")
    if models__oc gateway call sessions.patch --params "$params" --json >/dev/null 2>&1; then
      echo "  ✓ сброшен override: $k"; n=$((n+1))
    else
      echo "  ⚠ не удалось сбросить: $k"
    fi
  done <<< "$keys"
}

# Сбросить закреплённые пользователем модели сессий.
# aistack models reset-pins [agent|--all]
models_reset_pins() {
  local target="${1:-main}"
  if [[ "$target" == "--all" || "$target" == "all" ]]; then
    models_clear_session_overrides --all
  else
    models_clear_session_overrides "$target"
  fi
}

# Проверить модель одним запросом (infer model run).
models_verify_ref() {
  local ref="${1:?провайдер/модель}"
  local out
  out=$(models__oc infer model run --model "$ref" --prompt 'Reply with exactly one word: OK' --json 2>&1) || {
    echo "  ✗ проверка $ref не прошла"
    printf '%s' "$out" | tail -3 | cut -c1-200
    return 1
  }
  printf '%s' "$out" | python3 -c "
import json,sys
s=sys.stdin.read(); i=s.find('{')
if i<0: print('  ⚠ ответ не JSON'); sys.exit(0)
try: d=json.loads(s[i:])
except Exception: print('  ⚠ не разобран ответ'); sys.exit(0)
outs=[o.get('text','') for o in (d.get('outputs') or []) if isinstance(o,dict)]
txt=(outs[0] if outs else '').strip().replace('\n',' ')[:60]
print('  ✓ модель отвечает: ' + (txt or '(пусто)'))
" 2>/dev/null || echo "  ⚠ не удалось разобрать ответ"
}

# роли: model, fallbacks, utility, image
models_set_roles() {
  local primary="${1:?primary}" fallback="${2:-}" utility="${3:-}" image="${4:-}"
  # 1) разрешаем алиасы (~...) в канонические ID
  local r
  r=$(models_resolve_ref "$primary"); [[ "$r" != "$primary" ]] && echo "  ⚠ алиас: $primary → $r"
  primary="$r"
  if [[ -n "$fallback" ]]; then
    r=$(models_resolve_ref "$fallback"); [[ "$r" != "$fallback" ]] && echo "  ⚠ алиас: $fallback → $r"
    fallback="$r"
  fi
  # 2) модель объявлена + enable_thinking=false
  models_ensure_ref "$primary"
  [[ -n "$fallback" ]] && models_ensure_ref "$fallback"
  # 3) ставим роли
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
  # 4) сбрасываем закреплённые модели сессий
  echo "→ сброс закреплённых моделей сессий"
  models_clear_session_overrides
  # 5) проверяем модель запросом
  echo "→ проверка модели"
  models_verify_ref "$primary" || true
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
  python3 - "$(oc_json_path)" <<'PY'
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
  local cfg="$(oc_json_path)"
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
  models__oc config set "models.providers.$pid.models" "$json" --strict-json --replace ${args[@]+"${args[@]}"} 2>&1 | grep -E "Updated|Dry run|rejected" | tail -1
}

# какие модели без флага reasoning
models_reasoning_status() {
  local cfg="$(oc_json_path)"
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
  ref=$(models_resolve_ref "$ref")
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
    local key; key=$(mp__key "LLM_$(up "$pid")_KEY" 2>/dev/null)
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

# Статистика OpenClaw по кэшу промптов (из БД агентов).
#   aistack models cache-stats [--days 7] [--agent main] [--json]
models_cache_stats() {
  local py="${AISTACK_ROOT:-$(dirname "${BASH_SOURCE[0]}")/..}/lib/oc_usage.py"
  [[ -r "$py" ]] || { echo "не найден $py" >&2; return 1; }
  python3 "$py" table "$@"
}

# Hit rate по каждому провайдеру RouterAI (через /api/v1/generation по responseId).
#   aistack models cache-providers [--days 7] [--sample 60] [--json]
models_cache_providers() {
  local key; key=$(mp__key LLM_ROUTERAI_KEY 2>/dev/null || true)
  [[ -n "$key" ]] || { echo "не найден ключ LLM_ROUTERAI_KEY" >&2; return 1; }
  local py="${AISTACK_ROOT:-$(dirname "${BASH_SOURCE[0]}")/..}/lib/oc_usage.py"
  [[ -r "$py" ]] || { echo "не найден $py" >&2; return 1; }
  ROUTERAI_KEY="$key" python3 "$py" providers "$@"
}

# Ранжирование провайдеров RouterAI по эффективной цене входа с учётом кэша.
#   aistack models cache-rank [--days 7] [--top 4] [--apply] [--include-tiers]
#                             [--no-sticky] [--min-save 0.10] [--cache-hit H]
#                             [routerai/<model> ...]
# Берёт pricing из /api/v1/models/{author}/{model}/endpoints и реальный hit rate
# из статистики OpenClaw (oc_usage.py):
#   eff = hit*cache_read + (1-hit)*prompt + out_ratio*completion
# --apply пишет agents.defaults.models["routerai/…"].params.extra_body.provider (топ-N):
# OpenClaw мержит extra_body в тело запроса; params.provider он игнорирует.
# Sticky: если текущий первый провайдер не дороже лучшего более чем на --min-save,
# он остаётся первым — смена провайдера сбрасывает кэш.
models_cache_rank() {
  local hit="" top="4" apply=0 days=7 include_tiers=0 sticky=1 min_save="0.10" use_pstats=1
  local min_interval="3" payback_days="7" pin="" quant_policy="no-fp4" stf=/var/lib/aistack/cache-tune-state.json
  local ignore_list="" ignfile=/etc/aistack/routerai-ignore.txt
  [[ -r "$ignfile" ]] && ignore_list=$(sed 's/#.*//' "$ignfile" | tr -s ',[:space:]' '\n' | grep -v '^$' | paste -sd, - 2>/dev/null || true)
  local -a mlist=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --cache-hit)  hit="${2:-0.98}"; shift 2 ;;
      --top)        top="${2:-4}"; shift 2 ;;
      --days)       days="${2:-7}"; shift 2 ;;
      --apply)      apply=1; shift ;;
      --include-tiers) include_tiers=1; shift ;;
      --no-sticky)  sticky=0; shift ;;
      --no-provider-stats) use_pstats=0; shift ;;
      --min-save)   min_save="${2:-0.10}"; shift 2 ;;
      --min-interval) min_interval="${2:-3}"; shift 2 ;;
      --payback-days) payback_days="${2:-7}"; shift 2 ;;
      --quant-policy) quant_policy="${2:-no-fp4}"; shift 2 ;;
      --ignore) ignore_list="${2:-}"; shift 2 ;;
      --pin)        pin="${2:-}"; shift 2 ;;
      -h|--help)
        echo "использование: aistack models cache-rank [--days 7] [--top 4] [--apply] [--include-tiers] [--no-sticky] [--min-save 0.10] [--min-interval 3] [--payback-days 7] [--quant-policy no-fp4|any|prefer|strict] [--ignore <p1,p2>] [--pin <provider>] [--cache-hit H] [routerai/<model> ...]"
        return 0 ;;
      *) mlist+=("$1"); shift ;;
    esac
  done
  local key; key=$(mp__key LLM_ROUTERAI_KEY 2>/dev/null || true)
  [[ -n "$key" ]] || { echo "не найден ключ LLM_ROUTERAI_KEY" >&2; return 1; }

  # статистика OpenClaw: hit rate и out_ratio по моделям
  local py="${AISTACK_ROOT:-$(dirname "${BASH_SOURCE[0]}")/..}/lib/oc_usage.py"
  local stats="{}"
  [[ -r "$py" ]] && stats=$(python3 "$py" json --days "$days" 2>/dev/null || echo "{}")

  if (( ${#mlist[@]} == 0 )); then
    local out
    out=$(python3 - "$(oc_json_path)" <<'PYML' 2>/dev/null || true
import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception: raise SystemExit
a=(d.get('agents') or {}).get('defaults') or {}
keys=set()
for k in ((a.get('models') or {}).keys()):
    if isinstance(k,str) and k.startswith('routerai/'): keys.add(k)
for f in ('model','utilityModel','imageModel'):
    v=a.get(f)
    if isinstance(v,dict):
        for x in [v.get('primary')]+list(v.get('fallbacks') or []):
            if isinstance(x,str) and x.startswith('routerai/'): keys.add(x)
    elif isinstance(v,str) and v.startswith('routerai/'): keys.add(v)
# модели из каталога провайдера routerai (чтобы выбор работал для всех моделей, не только deepseek)
for x in ((((d.get('models') or {}).get('providers') or {}).get('routerai') or {}).get('models') or []):
    mid=x.get('id') if isinstance(x,dict) else None
    if isinstance(mid,str) and mid: keys.add('routerai/'+mid)
for k in sorted(keys): print(k)
PYML
)
    local x
    while IFS= read -r x; do [[ -n "$x" ]] && mlist+=("$x"); done <<< "$out"
  fi
  (( ${#mlist[@]} > 0 )) || { echo "нет моделей routerai/* в конфиге" >&2; return 1; }

  # per-provider hit rate через /api/v1/generation (инкрементальный кэш)
  local pstats="{}" psample="40"
  if (( use_pstats )); then
    pstats=$(ROUTERAI_KEY="$key" python3 "$py" providers --json --days "$days" --sample "$psample" 2>/dev/null || echo "{}")
    [[ -n "$pstats" ]] || pstats="{}"
  fi

  local m mid resp orders
  for m in ${mlist[@]+"${mlist[@]}"}; do
    mid="${m#routerai/}"
    echo "=== $m ==="
    resp=$(curl -s -m 20 -H "Authorization: Bearer $key" "https://routerai.ru/api/v1/models/${mid}/endpoints" 2>/dev/null || true)
    if [[ -z "$resp" ]]; then echo "  не удалось получить endpoints"; continue; fi
    # текущий порядок из конфига (для sticky)
    local cur_order
    cur_order=$(python3 - "$(oc_json_path)" "$m" <<'PYML' 2>/dev/null || true
import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception: raise SystemExit
e=((d.get('agents') or {}).get('defaults') or {}).get('models',{}).get(sys.argv[2]) or {}
p=e.get('params') or {}
o=((p.get('extra_body') or {}).get('provider') or {}).get('order') or ((p.get('provider') or {}).get('order')) or []
print(json.dumps(o))
PYML
)
    [[ -z "$cur_order" ]] && cur_order="[]"
    local lastchg=0
    if [[ -r "$stf" ]]; then
      lastchg=$(python3 - "$stf" "$mid" <<'PYST' 2>/dev/null || echo 0
import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception: raise SystemExit
print(int(((d.get('models') or {}).get(sys.argv[2]) or {}).get('changed_at') or 0))
PYST
)
    fi
    [[ -n "$lastchg" ]] || lastchg=0
    orders=$(printf '%s' "$resp" | STATS="$stats" CUR="$cur_order" HIT_FIX="$hit" PSTATS="$pstats" LASTCHG="$lastchg" NOW="$(date +%s)" PIN="$pin" QUANT="$quant_policy" IGNORE="$ignore_list" python3 -c '
import json,os,sys,time
hit_fix=os.environ.get("HIT_FIX","")
top=int(sys.argv[1]); days=sys.argv[2]; tiers=int(sys.argv[3]); sticky=int(sys.argv[4]); min_save=float(sys.argv[5])
model_id=sys.argv[6]; min_int=float(sys.argv[7]); payback_limit=float(sys.argv[8])
last_chg=int(os.environ.get("LASTCHG") or 0); now=int(os.environ.get("NOW") or time.time()); pin=(os.environ.get("PIN") or "").strip()
qpolicy=(os.environ.get("QUANT") or "no-fp4").strip().lower()
ignored={x.strip() for x in (os.environ.get("IGNORE") or "").split(",") if x.strip()}
HQ={"fp8","bf16","fp16","fp32"}; LQ={"fp4","mxfp4","nvfp4","int4"}
try: st=json.loads(os.environ.get("STATS") or "{}")
except Exception: st={}
try: cur=json.loads(os.environ.get("CUR") or "[]")
except Exception: cur=[]
try: ps=json.loads(os.environ.get("PSTATS") or "{}")
except Exception: ps={}
provs=(((ps.get("models") or {}).get(model_id) or {}).get("providers") or {})
ms=st.get("models") or {}
ms_model=ms.get(model_id) or {}
hit=float(hit_fix) if hit_fix else float(ms_model.get("hit") or st.get("hit") or 0.98)
out_ratio=float(ms_model.get("out_ratio") or st.get("out_ratio") or 0.0015)
try: d=json.load(sys.stdin)["data"]
except Exception: print("ERR"); raise SystemExit
eps=d.get("endpoints") or []
rows=[]
for e in eps:
    if e.get("status") not in (0, None): continue
    tag=e.get("tag") or "?"
    if not tiers and (tag.endswith("/flex") or tag.endswith("/priority")): continue
    if tag in ignored or tag.split("/")[0] in ignored: continue
    sp=e.get("supported_parameters") or []
    if "tools" not in sp: continue
    p=e.get("pricing") or {}
    cr=p.get("input_cache_read"); pr=p.get("prompt"); co=p.get("completion") or 0.0
    if cr is None or pr is None: continue
    pv=provs.get(tag) or provs.get(tag.split("/")[0]) or {}
    h=float(pv.get("hit")) if pv.get("calls") else hit
    eff=h*cr + (1-h)*pr + out_ratio*co
    q=str(e.get("quantization") or "unknown").strip().lower()
    rows.append((eff, tag, cr*1e6, pr*1e6, co*1e6, bool(e.get("preferred")), h, bool(pv.get("calls")), q))
# учёт квантования весов:
#   no-fp4 (дефолт) — не брать 4-битные (fp4/mxfp4/nvfp4/int4), остальные (fp8/bf16/fp16/fp32/unknown/none) можно
#   prefer — не брать 4-битные, только если есть fp8+
#   strict — только fp8/bf16/fp16/fp32
if qpolicy=="no-fp4":
    rows=[r for r in rows if r[8] not in LQ]
elif qpolicy=="prefer" and any(r[8] in HQ for r in rows):
    rows=[r for r in rows if r[8] not in LQ]
elif qpolicy=="strict":
    rows=[r for r in rows if r[8] in HQ]
rows.sort()
if not rows: print("NONE"); raise SystemExit
by_tag={r[1]: r for r in rows}
best=rows[0]
chosen=[r[1] for r in rows[:top]]
note=""
primary=best[1]; switched=1
if pin and pin in by_tag:
    primary=pin
    chosen=[pin]+[t for t in chosen if t!=pin]
    chosen=chosen[:top]
    switched=0 if (cur and cur[0]==pin) else 1
    note="pin: приоритет закреплён за %s" % pin
elif sticky and cur and cur[0] in by_tag:
    c0=by_tag[cur[0]]
    if c0[0] <= best[0]*(1+min_save):
        primary=cur[0]; switched=0
        chosen=[cur[0]]+[t for t in chosen if t!=cur[0]]
        chosen=chosen[:top]
        if cur[0]!=best[1]:
            note="sticky: оставлен %s (дороже лучшего на %.1f%% < %.0f%%)" % (cur[0], (c0[0]/best[0]-1)*100, min_save*100)
    elif last_chg and (now-last_chg) < min_int*86400:
        primary=cur[0]; switched=0
        chosen=[cur[0]]+[t for t in chosen if t!=cur[0]]
        chosen=chosen[:top]
        left=(min_int*86400-(now-last_chg))/86400
        note="отложено: %s дороже %s на %.1f%%, но смена была %.1f дн назад (интервал %.0f дн, ждать ещё %.1f дн)" % (
            cur[0], best[1], (c0[0]/best[0]-1)*100, (now-last_chg)/86400, min_int, left)
    else:
        # payback: окупает ли экономия холодный старт кэша нового провайдера
        tok=float(ms_model.get("tokens") or 0); days_n=float(st.get("days") or days or 1)
        payback=0.0; cold_cost=0.0; daily_save=0.0
        if tok>0 and days_n>0:
            per_day=tok/days_n
            cold_cost=(per_day/24.0)*max(0.0,(best[3]-best[2]))/1e6
            daily_save=(c0[0]-best[0])*per_day
            payback=(cold_cost/daily_save) if daily_save>0 else 9e9
        if payback_limit>0 and payback>payback_limit:
            primary=cur[0]; switched=0
            chosen=[cur[0]]+[t for t in chosen if t!=cur[0]]
            chosen=chosen[:top]
            note="не окупается: %s дороже %s на %.1f%%, холодный старт ~$%.2f, экономия ~$%.2f/день, payback %.1f дн > %.0f" % (
                cur[0], best[1], (c0[0]/best[0]-1)*100, cold_cost, daily_save, payback, payback_limit)
        else:
            primary=best[1]; switched=1
            note="переключение: %s дороже %s на %.1f%% (> %.0f%%), payback ~%.1f дн" % (
                cur[0], best[1], (c0[0]/best[0]-1)*100, min_save*100, payback)
else:
    primary=best[1]
    switched=0 if (cur and cur[0]==best[1]) else 1
print("HIT|%.4f|%.5f" % (hit, out_ratio))
for eff,tag,cr,pr,co,pref,h,measured,q in rows[:max(top,8)]:
    mark="*" if tag in chosen else " "
    print("ROW|%s|%s|%.4f|%.4f|%.4f|%.4f|%s|%.4f|%s|%s" % (mark, tag, eff*1e6, cr, pr, co, "да" if pref else "", h, "изм" if measured else "модель", q))
for r in rows:
    if r[5]: print("PREF|%s|%.4f" % (r[1], r[0]*1e6)); break
if cur: print("CUR|" + "|".join(cur))
print("ORDER|" + "|".join(chosen))
print("NOTE|" + note)
print("STATE|%s|%d" % (primary, switched))
' "$top" "$days" "$include_tiers" "$sticky" "$min_save" "$mid" "$min_interval" "$payback_days" 2>/dev/null || true)
    case "$orders" in
      ERR*|NONE*|"") echo "  нет подходящих провайдеров (tools + cache_read)"; continue ;;
    esac
    local line hitv outr
    hitv=$(printf '%s\n' "$orders" | grep '^HIT|' | cut -d'|' -f2)
    outr=$(printf '%s\n' "$orders" | grep '^HIT|' | cut -d'|' -f3)
    echo "  статистика: hit=${hitv} (${days} дн) · out/in=${outr}"
    printf '  %-18s %-9s %-9s %-8s %-8s %-6s %-6s %-8s %s\n' "provider" "eff/1M" "cache/1M" "prompt" "compl" "hit" "pref" "quant" ""
    while IFS='|' read -r kind mark tag eff cr pr co pref phit psrc pq; do
      [[ "$kind" == "ROW" ]] && printf '  %-18s %-9s %-9s %-8s %-8s %-6s %-6s %-8s %s\n' "$tag" "$eff" "$cr" "$pr" "$co" "$phit" "$pref" "$pq" "$mark"
    done <<< "$orders"
    local pref_line cur_line note order_list
    pref_line=$(printf '%s\n' "$orders" | grep '^PREF|' | head -1 || true)
    cur_line=$(printf '%s\n' "$orders" | grep '^CUR|' | head -1 || true)
    note=$(printf '%s\n' "$orders" | grep '^NOTE|' | head -1 | cut -d'|' -f2- || true)
    order_list=$(printf '%s\n' "$orders" | grep '^ORDER|' | head -1 | cut -d'|' -f2- || true)
    [[ -n "$pref_line" ]] && echo "  preferred у RouterAI: $(printf '%s' "$pref_line" | cut -d'|' -f2) (eff $(printf '%s' "$pref_line" | cut -d'|' -f3)/1M)"
    [[ -n "$cur_line" ]] && echo "  сейчас в конфиге: $(printf '%s' "$cur_line" | cut -d'|' -f2-)"
    [[ -n "$note" ]] && echo "  $note"
    if (( apply )) && [[ -n "$order_list" ]]; then
      local ebody
      ebody=$(python3 -c 'import json,sys
order=sys.argv[1].split("|"); ign=[x for x in sys.argv[2].split(",") if x]
prov={"order":order,"allow_fallbacks":True}
if ign: prov["ignore"]=ign
print(json.dumps({"provider":prov}))' "$order_list" "$ignore_list")
      if oc_cli config set "agents.defaults.models[\"$m\"].params.extra_body" "$ebody" --strict-json >/dev/null 2>&1; then
        echo "  ✓ записан params.extra_body.provider: $order_list"
      else
        echo "  ✗ не удалось записать params.extra_body"
      fi
      # старый (не работает) params.provider — удалить
      printf '{"agents":{"defaults":{"models":{"%s":{"params":{"provider":null}}}}}}\n' "$m" \
        | oc_cli config patch --stdin >/dev/null 2>&1 || true
      # состояние автотюна: primary + время последней смены (для --min-interval)
      local state_line prim sw
      state_line=$(printf '%s\n' "$orders" | grep '^STATE|' | head -1 || true)
      prim=$(printf '%s' "$state_line" | cut -d'|' -f2 || true)
      sw=$(printf '%s' "$state_line" | cut -d'|' -f3 || true)
      if [[ -n "$prim" ]]; then
        mkdir -p "$(dirname "$stf")" 2>/dev/null || true
        python3 - "$stf" "$mid" "$prim" "${sw:-0}" <<'PYST' 2>/dev/null || true
import json, os, sys, time
path, model, primary, switched = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4] == "1"
try: d = json.load(open(path, encoding="utf-8"))
except Exception: d = {}
ms = d.setdefault("models", {})
cur = ms.get(model) or {}
entry = {"primary": primary, "changed_at": int(time.time()) if (switched or not cur.get("changed_at")) else cur["changed_at"]}
if cur.get("primary") and cur.get("primary") != primary:
    hist = (cur.get("history") or [])[-9:]
    hist.append({"from": cur["primary"], "to": primary, "at": int(time.time())})
    entry["history"] = hist
elif cur.get("history"):
    entry["history"] = cur["history"]
ms[model] = entry
tmp = path + ".tmp"
json.dump(d, open(tmp, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
os.replace(tmp, path)
PYST
      fi
      # маршрут для локального прокси (OpenClaw не передаёт params.provider в тело)
      local rp=/etc/aistack/routerai-routing.json
      if [[ -d /etc/aistack || "$(id -u)" -eq 0 ]]; then
        mkdir -p /etc/aistack 2>/dev/null || true
        if python3 - "$rp" "$mid" "$order_list" "$ignore_list" <<'PYR' 2>/dev/null
import json, os, sys
path, model, order = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    d = json.load(open(path, encoding="utf-8"))
except Exception:
    d = {}
ms = d.setdefault("models", {})
ign = [x for x in (sys.argv[4] if len(sys.argv) > 4 else "").split(",") if x]
entry = {"order": [x for x in order.split("|") if x], "allow_fallbacks": True}
if ign: entry["ignore"] = ign
ms[model] = entry
tmp = path + ".tmp"
json.dump(d, open(tmp, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
os.replace(tmp, path)
PYR
        then
          echo "  ✓ маршрут прокси: $RP_ROUTING ($mid)"
        fi
      fi
    elif [[ -n "$order_list" ]]; then
      echo "  будет записано: $order_list"
    fi
  done
  if (( apply )); then
    echo "→ применено. Проверь: aistack models status; новые запросы пойдут по новому порядку"
  else
    echo "→ чтобы применить: aistack models cache-rank --apply"
  fi
}
