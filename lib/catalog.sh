#!/usr/bin/env bash
# Кэш каталога моделей провайдера.
# Файл: /etc/aistack/model-catalogs/<provider>.json (не sha1 — понятное имя)
# Живёт 24 часа; старше — считается устаревшим и перезапрашивается.

CATALOG_DIR=/etc/aistack/model-catalogs
CATALOG_TTL=$((24 * 3600))

catalog_path() { printf '%s/%s.json' "$CATALOG_DIR" "${1:?provider}"; }

# свежий ли кэш: 0 = свежий, 1 = нет файла, 2 = устарел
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

# путь к кэшу каталога: <pid>.json, иначе старый <sha1(endpoint)>.json
catalog_find() {  # $1=provider [$2=endpoint]
  local f; f=$(catalog_path "$1")
  if [[ -r "$f" ]]; then printf '%s' "$f"; return 0; fi
  if [[ -n "${2:-}" ]]; then
    local h; h=$(printf '%s' "$2" | sha1sum | cut -c1-12)
    f="/etc/aistack/model-catalogs/$h.json"
    [[ -r "$f" ]] && { printf '%s' "$f"; return 0; }
  fi
  return 1
}

# список id моделей из кэша
catalog_ids() {
  local f; f=$(catalog_find "$1" "${2:-}") || return 1
  [[ -r "$f" ]] || return 1
  python3 -c "
import json
try:
    d=json.load(open('$f'))
    for m in d.get('models', d.get('data',[])): print(m.get('id',''))
except Exception: pass"
}

# скачать /models у провайдера и сохранить кэш
# catalog_fetch <provider> <baseUrl> <key>
catalog_fetch() {
  local pid="${1:?provider}" base="${2:?baseUrl}" key="${3:-}" tmp code
  mkdir -p "$CATALOG_DIR"
  tmp=$(mktemp)
  if [[ -n "$key" ]]; then
    code=$(curl -s -m 25 -o "$tmp" -w '%{http_code}' -H "Authorization: Bearer $key" "${base%/}/models" 2>/dev/null)
  else
    code=$(curl -s -m 25 -o "$tmp" -w '%{http_code}' "${base%/}/models" 2>/dev/null)
  fi
  if [[ "$code" == "200" ]] && catalog_save "$pid" "$tmp"; then
    rm -f "$tmp"; return 0
  fi
  rm -f "$tmp"; return 1
}

# синхронизировать /etc/aistack/providers.yaml из models.providers OpenClaw
# (на проде провайдер мог быть добавлен не через меню → файла нет)
providers_sync_from_oc() {
  local cfg yaml; cfg=$(oc_json_path 2>/dev/null || printf '/home/openclaw/.openclaw/openclaw.json')
  yaml="${AISTACK_ETC:-/etc/aistack}/providers.yaml"
  [[ -r "$cfg" ]] || return 1
  mkdir -p "$(dirname "$yaml")"
  python3 - "$cfg" "$yaml" <<'PYPS'
import json, os, re, sys
cfg, yaml = sys.argv[1], sys.argv[2]
try:
    d = json.load(open(cfg))
except Exception:
    sys.exit(1)
provs = ((d.get('models') or {}).get('providers') or {})
# internal-провайдеры (эмбеддинги/реранкер) в меню выбора модели не нужны
skip = {'ollama-fallback', 'rerank'}
items = []
for pid, p in provs.items():
    if pid in skip or not isinstance(p, dict): continue
    ep = (p.get('baseUrl') or '').strip()
    if not ep: continue
    items.append((pid, ep))
if not items:
    sys.exit(0)
cur = ''
if os.path.isfile(yaml):
    cur = open(yaml).read()
lines = cur.splitlines()
ids = set(re.findall(r'^  - id:\s*(\S+)', cur, re.M))
if not lines or not any(l.strip() == 'providers:' for l in lines):
    lines = ['providers:']
for pid, ep in items:
    if pid in ids:
        # обновить endpoint существующей записи
        lines = re.sub(r'(  - id: ' + re.escape(pid) + r'\n    endpoint: ).*', r'\g<1>' + ep,
                       '\n'.join(lines)).splitlines()
        continue
    lines += ['  - id: %s' % pid, '    endpoint: %s' % ep, '    key: LLM_%s_KEY' % pid.upper().replace('-', '_')]
open(yaml, 'w').write('\n'.join(lines) + '\n')
PYPS
  chmod 600 "$yaml" 2>/dev/null || true
}

# обновить каталоги всех провайдеров (сначала синхронизируем providers.yaml)
catalog_refresh_all() {
  providers_sync_from_oc 2>/dev/null || true
  local yaml="${AISTACK_ETC:-/etc/aistack}/providers.yaml"
  [[ -r "$yaml" ]] || { echo "  providers.yaml не найден"; return 1; }
  local id ep key n=0 tok
  while IFS='|' read -r id ep key; do
    [[ -n "$id" && -n "$ep" ]] || continue
    tok=$(mp__key "$key" 2>/dev/null || mp__key "$(printf '%s' "$id" | tr 'a-z-' 'A-Z_')_API_KEY" 2>/dev/null || true)
    if catalog_fetch "$id" "$ep" "$tok"; then
      printf '  ✓ %-14s каталог обновлён\n' "$id"; n=$((n+1))
    else
      printf '  ⚠ %-14s каталог не получен\n' "$id"
    fi
  done < <(awk -v OFS='|' '
    /^  - id:/ { if (id != "") print id, e, k; id = $3; e = ""; k = ""; next }
    /^    endpoint:/ { e = $2 }
    /^    key:/ { k = $2 }
    END { if (id != "") print id, e, k }' "$yaml")
  return 0
}

# Удалить устаревшие кэши каталогов (старше CATALOG_TTL); --all — все
catalog_clean() {
  local all=0; [[ "${1:-}" == "--all" ]] && all=1
  local f pid age n=0 now
  now=$(date +%s)
  shopt -s nullglob
  for f in "$CATALOG_DIR"/*.json; do
    pid=$(basename "$f" .json)
    age=$(( now - $(file_mtime "$f" 2>/dev/null || echo 0) ))
    if (( all )) || (( age > CATALOG_TTL )); then
      rm -f "$f"
      echo "  удалён: $pid (возраст $((age/3600)) ч)"
      n=$((n+1))
    fi
  done
  (( n )) || echo "  устаревших каталогов нет"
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
    age=$(( ($(date +%s) - $(file_mtime "$f")) / 3600 ))
    local n; n=$(python3 -c "
import json
d=json.load(open('$f'))
print(len(d.get('models', d.get('data',[]))))" 2>/dev/null || echo '?')
    printf '  %-14s %3s моделей · %2s ч назад · %s\n' "$pid" "$n" "$age" \
      "$([[ $age -lt 24 ]] && echo свежий || echo УСТАРЕЛ)"
  done
  (( any )) || echo "  (пусто)"
}
