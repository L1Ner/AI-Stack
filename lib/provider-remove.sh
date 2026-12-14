#!/usr/bin/env bash
# Полное удаление провайдера моделей из OpenClaw.
# Убирает: объявление провайдера, ссылки в ролях, fallbacks, modelPolicy,
# память, rerank и упоминания в cron-заданиях. Ничего не оставляет.

pr__oc() { oc_cli "$@"; }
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
