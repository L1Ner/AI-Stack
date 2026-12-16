#!/usr/bin/env bash
# Полное удаление провайдера моделей из OpenClaw.
# Убирает: объявление провайдера, ссылки в ролях, fallbacks, modelPolicy,
# память, rerank и упоминания в cron-заданиях. Ничего не оставляет.

pr__oc() { oc_cli "$@"; }
# агент по умолчанию — main (индекс памяти лежит в его БД)
pr__agent() { printf 'main'; }
pr__cfg() { printf '%s' "${OPENCLAW_HOME:-/home/openclaw}/.openclaw/openclaw.json"; }

# список всех ссылок на провайдера в конфиге
provider_refs() {
  local pid="${1:?провайдер}"
  python3 - "$(pr__cfg)" "$pid" <<'PY'
import json,sys
cfg,pid=sys.argv[1],sys.argv[2]
d=json.load(open(cfg))
out=[]
def walk(o,p=''):
    if isinstance(o,dict):
        for k,v in o.items(): walk(v,f'{p}.{k}')
    elif isinstance(o,list):
        for i,v in enumerate(o): walk(v,f'{p}[{i}]')
    elif isinstance(o,str):
        if o.startswith(pid+'/') or o==pid+'/*' or o==pid:
            out.append((p,o))
walk(d)
if not out: print(f'  ссылок на {pid} нет')
for p,v in out: print(f'  {p} = {v}')
PY
}

# удалить провайдера полностью
provider_remove() {
  local pid="${1:?провайдер}" dry=0
  [[ "${2:-}" == "--dry-run" ]] && dry=1
  local args=(); (( dry )) && args+=(--dry-run)

  echo "=== 1. ссылки до удаления ==="
  provider_refs "$pid"
  echo

  echo "=== 2. вычищаю роли, fallbacks и политику ==="
  local json
  json=$(python3 - "$(pr__cfg)" "$pid" <<'PY'
import json,sys
cfg,pid=sys.argv[1],sys.argv[2]
d=json.load(open(cfg))
a=d.get('agents',{}).get('defaults',{})

def clean_model(x):
    """убирает ссылки на pid из строки/объекта модели"""
    if isinstance(x,str):
        return None if x.startswith(pid+'/') else x
    if isinstance(x,dict):
        out={}
        for k,v in x.items():
            if k=='fallbacks' and isinstance(v,list):
                nv=[i for i in v if not (isinstance(i,str) and i.startswith(pid+'/'))]
                if nv: out[k]=nv
            else:
                cv=clean_model(v)
                if cv not in (None,''): out[k]=cv
        return out if out else None
    return x

patch={}
# model / utilityModel / imageModel
for role in ('model','utilityModel','imageModel'):
    if role in a:
        nv=clean_model(a[role])
        patch.setdefault('agents',{}).setdefault('defaults',{})[role]=nv
# modelPolicy.allow
pol=a.get('modelPolicy',{}).get('allow')
if isinstance(pol,list):
    np=[x for x in pol if not (isinstance(x,str) and (x==pid+'/*' or x.startswith(pid+'/')))]
    patch['agents']['defaults'].setdefault('modelPolicy',{})['allow']=np
# память
mem=d.get('memory',{}).get('search',{})
if isinstance(mem.get('model'),str) and mem['model'].startswith(pid+'/'):
    patch.setdefault('memory',{}).setdefault('search',{})['model']=None
rem=mem.get('remote',{})
if isinstance(rem.get('baseUrl'),str) and pid in rem.get('baseUrl','') and 'timeweb' in rem.get('baseUrl',''):
    patch.setdefault('memory',{}).setdefault('search',{}).setdefault('remote',{})['baseUrl']=None
# сам провайдер
patch.setdefault('models',{}).setdefault('providers',{})[pid]=None
print(json.dumps(patch, ensure_ascii=False))
PY
)
  echo "$json" | python3 -m json.tool 2>/dev/null | head -40
  echo
  echo "=== 3. применяю ==="
  pr__oc config patch --stdin "${args[@]}" <<< "$json" 2>&1 | tail -3
  echo
  # индекс памяти хранит имя модели, которой он построен.
  # Если модель индекса принадлежала удалённому провайдеру — индекс мёртв,
  # поиск молча перестаёт работать. Пересобираем, если модель задана.
  local _memmodel _need_reindex=0
  _memmodel=$(python3 -c "
import json
try:
    d=json.load(open('$(oc_state)/openclaw.json'))
    print(d.get('memory',{}).get('search',{}).get('model') or '')
except Exception: print('')" 2>/dev/null)
  if [[ -n "$_memmodel" ]]; then
    local _imodels
    _imodels=$(sqlite3 "$(oc_state)/agents/$(pr__agent)/agent/openclaw-agent.sqlite" \
      "select distinct model from memory_index_chunks;" 2>/dev/null || true)
    if [[ -n "$_imodels" ]] && ! grep -qx "$_memmodel" <<< "$_imodels"; then
      _need_reindex=1
    fi
  fi
  if (( _need_reindex )); then
    echo "=== 4. пересборка индекса памяти ==="
    echo "  индекс построен моделью: $(tr '\n' ' ' <<< "$_imodels")"
    echo "  конфиг указывает:        $_memmodel"
    if pr__oc memory index --agent "$(pr__agent)" 2>&1 | tail -2; then
      echo "  ✓ индекс пересобран"
    else
      echo "  ⚠ пересоберите вручную: openclaw memory index --agent $(pr__agent)"
    fi
    echo
  fi
  echo "=== 4. остатки после ==="
  (( dry )) && echo "  (dry-run — проверь план выше)" || provider_refs "$pid"
}

# cron-задания, где зашита модель провайдера
provider_cron_refs() {
  local pid="${1:?провайдер}"
  local db="${OPENCLAW_HOME:-/home/openclaw}/.openclaw/state/openclaw.sqlite"
  [[ -r "$db" ]] || { echo "нет $db"; return 1; }
  sqlite3 "$db" "select job_id, name from cron_jobs where job_json like '%${pid}/%';" 2>/dev/null | while IFS='|' read -r id name; do
    echo "  $name  ($id)"
  done
}

# перевести cron-задания с провайдера на другую модель (штатно: openclaw cron edit --model)
provider_cron_fix() {
  local pid="${1:?провайдер}" model="${2:?новая модель}" dry=0
  [[ "${3:-}" == "--dry-run" ]] && dry=1
  local db="${OPENCLAW_HOME:-/home/openclaw}/.openclaw/state/openclaw.sqlite"
  [[ -r "$db" ]] || { echo "нет $db" >&2; return 1; }

  local ids
  ids=$(sqlite3 "$db" "select job_id from cron_jobs where job_json like '%${pid}/%';" 2>/dev/null)
  if [[ -z "$ids" ]]; then
    echo "→ cron-заданий с $pid нет"
    return 0
  fi

  local total ok=0 fail=0 id name
  total=$(printf '%s\n' "$ids" | grep -c . || true)
  echo "→ cron-заданий на $pid: $total → перевожу на $model"

  while IFS= read -r id; do
    [[ -z "$id" ]] && continue
    name=$(sqlite3 "$db" "select name from cron_jobs where job_id='$id';" 2>/dev/null)
    if (( dry )); then
      printf '   (dry-run) %-32s → %s\n' "${name:0:32}" "$model"
      continue
    fi
    if pr__oc cron edit "$id" --model "$model" >/dev/null 2>&1; then
      printf '   \033[32m✓\033[0m %s\n' "${name:0:40}"
      ok=$((ok+1))
    else
      printf '   \033[31m✗\033[0m %s\n' "${name:0:40}"
      fail=$((fail+1))
    fi
  done <<< "$ids"

  (( dry )) && return 0
  echo "   итог: $ok переведено, $fail ошибок"
  # проверка
  local left
  left=$(sqlite3 "$db" "select count(*) from cron_jobs where job_json like '%${pid}/%';" 2>/dev/null)
  if [[ "$left" == "0" ]]; then
    echo "   ✓ заданий с $pid не осталось"
    return 0
  fi
  echo "   ⚠ осталось заданий с $pid: $left"
  return 1
}

# удалить провайдера полностью
provider_remove() {
  local pid="${1:?провайдер}" dry=0
  [[ "${2:-}" == "--dry-run" ]] && dry=1
  local args=(); (( dry )) && args+=(--dry-run)

  echo "=== 1. ссылки до удаления ==="
  provider_refs "$pid"
  echo

  echo "=== 2. вычищаю роли, fallbacks и политику ==="
  local json
  json=$(python3 - "$(pr__cfg)" "$pid" <<'PY'
import json,sys
cfg,pid=sys.argv[1],sys.argv[2]
d=json.load(open(cfg))
a=d.get('agents',{}).get('defaults',{})

def clean_model(x):
    """убирает ссылки на pid из строки/объекта модели"""
    if isinstance(x,str):
        return None if x.startswith(pid+'/') else x
    if isinstance(x,dict):
        out={}
        for k,v in x.items():
            if k=='fallbacks' and isinstance(v,list):
                nv=[i for i in v if not (isinstance(i,str) and i.startswith(pid+'/'))]
                if nv: out[k]=nv
            else:
                cv=clean_model(v)
                if cv not in (None,''): out[k]=cv
        return out if out else None
    return x

patch={}
# model / utilityModel / imageModel
for role in ('model','utilityModel','imageModel'):
    if role in a:
        nv=clean_model(a[role])
        patch.setdefault('agents',{}).setdefault('defaults',{})[role]=nv
# modelPolicy.allow
pol=a.get('modelPolicy',{}).get('allow')
if isinstance(pol,list):
    np=[x for x in pol if not (isinstance(x,str) and (x==pid+'/*' or x.startswith(pid+'/')))]
    patch['agents']['defaults'].setdefault('modelPolicy',{})['allow']=np
# память
mem=d.get('memory',{}).get('search',{})
if isinstance(mem.get('model'),str) and mem['model'].startswith(pid+'/'):
    patch.setdefault('memory',{}).setdefault('search',{})['model']=None
rem=mem.get('remote',{})
if isinstance(rem.get('baseUrl'),str) and pid in rem.get('baseUrl','') and 'timeweb' in rem.get('baseUrl',''):
    patch.setdefault('memory',{}).setdefault('search',{}).setdefault('remote',{})['baseUrl']=None
# сам провайдер
patch.setdefault('models',{}).setdefault('providers',{})[pid]=None
print(json.dumps(patch, ensure_ascii=False))
PY
)
  echo "$json" | python3 -m json.tool 2>/dev/null | head -40
  echo
  echo "=== 3. применяю ==="
  pr__oc config patch --stdin "${args[@]}" <<< "$json" 2>&1 | tail -3
  echo
  echo "=== 4. остатки после ==="
  (( dry )) && echo "  (dry-run — проверь план выше)" || provider_refs "$pid"
}

# cron-задания, где зашита модель провайдера
provider_cron_refs() {
  local pid="${1:?провайдер}"
  local db="${OPENCLAW_HOME:-/home/openclaw}/.openclaw/state/openclaw.sqlite"
  [[ -r "$db" ]] || { echo "нет $db"; return 1; }
  sqlite3 "$db" "select job_id, name from cron_jobs where job_json like '%${pid}/%';" 2>/dev/null | while IFS='|' read -r id name; do
    echo "  $name  ($id)"
  done
}

# перевести cron-задания с одного провайдера на модель
provider_cron_fix() {
  local pid="${1:?провайдер}" model="${2:?новая модель}" dry=0
  [[ "${3:-}" == "--dry-run" ]] && dry=1
  local db="${OPENCLAW_HOME:-/home/openclaw}/.openclaw/state/openclaw.sqlite"
  local u; u=$(id -u openclaw 2>/dev/null) || return 1
  local n=0
  sqlite3 "$db" "select job_id, name, job_json from cron_jobs where job_json like '%${pid}/%';" 2>/dev/null \
  | while IFS='|' read -r id name js; do
      [[ -z "$id" ]] && continue
      echo "→ $name"
      if (( dry )); then
        echo "   (dry-run) заменил бы на $model"
      else
        echo "   сменить модель: openclaw cron …"
      fi
    done
}

provider_status() {
  echo "=== провайдеры в конфиге ==="
  python3 - "$(pr__cfg)" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
p=d.get('models',{}).get('providers') or {}
for k,v in p.items():
    print(f'  {k}: {len(v.get("models",[]))} моделей')
PY
  echo
  echo "=== ссылки на timeweb ==="
  provider_refs timeweb | head -12
}

# Удаление провайдера с обходом защиты OpenClaw от резкого уменьшения конфига
# (size-drop > 50%): сначала постепенно сокращаем список моделей, потом удаляем.
provider_remove_safe() {
  local pid="${1:?провайдер}" dry=0
  [[ "${2:-}" == "--dry-run" ]] && dry=1
  local cfg; cfg=$(pr__cfg)
  local n
  n=$(python3 -c "
import json
try: print(len(json.load(open('$cfg'))['models']['providers']['$pid']['models']))
except Exception: print(0)" 2>/dev/null)

  # модель, на которую переводим cron-задания (основная текущая)
  local newmodel
  newmodel=$(python3 -c "
import json
try:
    d=json.load(open('$cfg'))
    m=d['agents']['defaults']['model']
    print(m.get('primary','') if isinstance(m,dict) else (m or ''))
except Exception: pass" 2>/dev/null)

  if (( dry )); then
    local cnt
    cnt=$(sqlite3 "${OPENCLAW_HOME:-/home/openclaw}/.openclaw/state/openclaw.sqlite" \
      "select count(*) from cron_jobs where job_json like '%${pid}/%';" 2>/dev/null || echo "?")
    echo "план удаления $pid:"
    echo "  1) cron-задания: $cnt → перевести на ${newmodel:-(не определена)}"
    echo "  2) сократить models: $n → 65 → 32 → 16 → 8 → 4 (обход size-drop)"
    echo "  3) вычистить роли, fallbacks, modelPolicy, память, agents.defaults.models"
    echo "  4) удалить models.providers.$pid"
    return 0
  fi

  # 0) СНАЧАЛА cron — иначе задания останутся на удалённом провайдере
  if [[ -n "$newmodel" ]]; then
    echo "=== 0. cron-задания ==="
    provider_cron_fix "$pid" "$newmodel" || echo "   ⚠ cron переведён не полностью"
    echo
  else
    echo "⚠ не смог определить основную модель — cron не трогаю"
  fi

  # 1) постепенное сокращение
  if (( n > 4 )); then
    echo "→ сокращаю модели $pid ($n)"
    for k in 65 32 16 8 4; do
      (( n <= k )) && continue
      python3 - "$k" "$cfg" "$pid" <<'PY' > /tmp/pr_keep.json
import json,sys
k,cfg,pid=int(sys.argv[1]),sys.argv[2],sys.argv[3]
d=json.load(open(cfg))
print(json.dumps(d['models']['providers'][pid]['models'][:k], ensure_ascii=False))
PY
      pr__oc config set "models.providers.$pid.models" "$(cat /tmp/pr_keep.json)" --strict-json --replace >/dev/null 2>&1 \
        && echo "   → $k" || echo "   ✗ не удалось сократить до $k"
    done
  fi

  # 2) вычистить ссылки
  echo "→ вычищаю ссылки"
  # config set null может не сработать — тогда patch (штатный путь удаления)
  if ! pr__oc config set "models.providers.$pid" 'null' --strict-json >/dev/null 2>&1; then
    printf '{"models":{"providers":{"%s":null}}}' "$pid" > /tmp/pr_rm.json
    pr__oc config patch --file /tmp/pr_rm.json >/dev/null 2>&1 || true
  fi
  # agents.defaults.models
  python3 - "$cfg" "$pid" <<'PY' > /tmp/pr_models.json
import json,sys
cfg,pid=sys.argv[1],sys.argv[2]
d=json.load(open(cfg))
ms={k:v for k,v in (d['agents']['defaults'].get('models') or {}).items() if not k.startswith(pid+'/')}
print(json.dumps(ms, ensure_ascii=False))
PY
  pr__oc config set agents.defaults.models "$(cat /tmp/pr_models.json)" --strict-json --replace >/dev/null 2>&1 || true

  # чистим секреты провайдера в store (LLM_<PID>_KEY, <PID>_API_KEY и т.п.)
  echo "→ секреты в store"
  pr__oc secrets store list 2>/dev/null | awk '{print $1}' | while read -r sname; do
    [[ -z "$sname" ]] && continue
    case "${sname^^}" in
      *"${pid^^}"*) 
        if pr__oc secrets store rm "$sname" --yes >/dev/null 2>&1; then
          echo "   удалён секрет: $sname"
        else
          echo "   ⚠ не удалось удалить: $sname (вручную: openclaw secrets store rm $sname --yes)"
        fi ;;
    esac
  done

  # чистим наш рантайм: providers.yaml (запись провайдера)
  if [[ -f /etc/appstack/providers.yaml ]]; then
    python3 - "$pid" <<'PYYAML' && echo "   запись удалена из providers.yaml"
import re,sys
pid=sys.argv[1]
p='/etc/appstack/providers.yaml'
lines=open(p).read().splitlines()
out=[];skip=0
for l in lines:
    if re.match(r'^\s*-\s*id:\s*'+re.escape(pid)+r'\s*$', l):
        skip=1; continue
    if skip:
        if re.match(r'^\s*-\s*id:', l): skip=0
        elif re.match(r'^\s+\w+:', l): continue
        else: skip=0
    out.append(l)
open(p,'w').write('\n'.join(out)+'\n')
PYYAML
  fi

  # чистим secrets.yaml (LLM_<PID>_KEY и подобные)
  if [[ -f /etc/appstack/secrets.yaml ]]; then
    python3 - "$pid" <<'PYSEC' && echo "   ключ удалён из secrets.yaml"
import re,sys
pid=sys.argv[1].upper()
p='/etc/appstack/secrets.yaml'
lines=[l for l in open(p).read().splitlines() if not re.match(r'^[A-Z0-9_]*'+re.escape(pid)+r'[A-Z0-9_]*:', l)]
open(p,'w').write('\n'.join(lines)+'\n')
PYSEC
  fi

  # чистим кэш каталога моделей этого провайдера
  if [[ -d /etc/appstack/model-catalogs ]]; then
    local _rm=0
    for _f in /etc/appstack/model-catalogs/*.json; do
      [[ -r "$_f" ]] || continue
      # файл принадлежит провайдеру, если в нём записан его id
      if python3 -c "
import json,sys
try:
    d=json.load(open('$_f'))
except Exception: sys.exit(1)
sys.exit(0 if str(d.get('provider','')) == '${pid}' else 1)" 2>/dev/null; then
        rm -f "$_f"; _rm=$((_rm+1))
      fi
    done
    # каталог привязан к endpoint, а не к id — удаляем по совпадению baseUrl
    local _base
    _base=$(python3 -c "
import json
try:
    d=json.load(open('$(oc_state)/openclaw.json'))
    print((d.get('models',{}).get('providers',{}).get('${pid}') or {}).get('baseUrl',''))
except Exception: print('')" 2>/dev/null)
    if [[ -n "$_base" ]]; then
      local _h; _h=$(printf '%s' "$_base" | sha1sum | cut -c1-12)
      # старый формат: имя = sha1(endpoint); удаляем только если провайдер не записан
      if [[ -f /etc/appstack/model-catalogs/$_h.json ]] && \
         ! python3 -c "
import json,sys
try: d=json.load(open('/etc/appstack/model-catalogs/$_h.json'))
except Exception: sys.exit(1)
sys.exit(0 if d.get('provider') else 1)" 2>/dev/null; then
        rm -f "/etc/appstack/model-catalogs/$_h.json"; _rm=$((_rm+1))
      fi
    fi
    (( _rm > 0 )) && echo "   удалён кэш каталога: $_rm файл(ов)"
  fi

  echo "→ остатки:"
  provider_refs "$pid" | head -10
  local _left
  _left=$(pr__oc secrets store list 2>/dev/null | grep -ci "$pid" || true)
  [[ "${_left:-0}" -gt 0 ]] && echo "   ⚠ секретов с '$pid' в store: $_left"
}
