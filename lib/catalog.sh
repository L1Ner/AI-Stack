#!/usr/bin/env bash
# Кэш каталога моделей провайдера.
# Файл: /etc/appstack/model-catalogs/<provider>.json (не sha1 — понятное имя)
# Живёт 24 часа; старше — считается устаревшим и перезапрашивается.

CATALOG_DIR=/etc/appstack/model-catalogs
CATALOG_TTL=$((24 * 3600))

catalog_path() { printf '%s/%s.json' "$CATALOG_DIR" "${1:?provider}"; }

# свежий ли кэш: 0 = свежий, 1 = нет файла, 2 = устарел
catalog_fresh() {
  local f; f=$(catalog_path "$1")
  [[ -r "$f" ]] || return 1
  local age=$(( $(date +%s) - $(stat -c %Y "$f" 2>/dev/null || echo 0) ))
  (( age < CATALOG_TTL )) && return 0
  return 2
}

# сохранить ответ API (JSON с data[]) — оставляем только нужные поля
catalog_save() {  # $1=provider $2=файл-с-ответом
  local pid="$1" src="$2"
  mkdir -p "$CATALOG_DIR"
  python3 - "$src" "$(catalog_path "$pid")" <<'PY'
import json,sys
src,dst=sys.argv[1:3]
try:
    d=json.load(open(src))
except Exception:
    raise SystemExit(1)
rows = d.get('data') if isinstance(d, dict) else d
if not isinstance(rows, list):
    raise SystemExit(1)
out=[]
for m in rows:
    if not isinstance(m, dict): continue
    e={'id': m.get('id')}
    for k in ('mode','max_input_tokens','max_output_tokens'):
        if m.get(k) is not None: e[k]=m[k]
    out.append(e)
json.dump({'provider': sys.argv[0], 'models': out}, open(dst,'w'), ensure_ascii=False)
PY
  # provider записываем отдельно — проще
  python3 - "$pid" "$(catalog_path "$pid")" <<'PY'
import json,sys
pid,p=sys.argv[1:3]
d=json.load(open(p)); d['provider']=pid
json.dump(d, open(p,'w'), ensure_ascii=False)
PY
}

# список id моделей из кэша
catalog_ids() {
  local f; f=$(catalog_path "$1")
  [[ -r "$f" ]] || return 1
  python3 -c "
import json
try:
    d=json.load(open('$f'))
    for m in d.get('models', d.get('data',[])): print(m.get('id',''))
except Exception: pass"
}

catalog_status() {
  echo "Каталоги моделей"
  echo "────────────────────────────────────────────"
  local f pid age
  shopt -s nullglob
  local any=0
  for f in "$CATALOG_DIR"/*.json; do
    any=1
    pid=$(basename "$f" .json)
    age=$(( ($(date +%s) - $(stat -c %Y "$f")) / 3600 ))
    local n; n=$(python3 -c "
import json
d=json.load(open('$f'))
print(len(d.get('models', d.get('data',[]))))" 2>/dev/null || echo '?')
    printf '  %-14s %3s моделей · %2s ч назад · %s\n' "$pid" "$n" "$age" \
      "$([[ $age -lt 24 ]] && echo свежий || echo УСТАРЕЛ)"
  done
  (( any )) || echo "  (пусто)"
}
