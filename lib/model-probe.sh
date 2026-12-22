#!/usr/bin/env bash
# Определение возможностей модели пробным запросом к API провайдера.
# Главное: есть ли поле message.reasoning (без флага reasoning:true
# OpenClaw склеивает его с content → английские размышления в чате).

# ключ для пробы: env → secrets.yaml → gateway.systemd.env
mp__key() {
  local ref="${1:-}"
  [[ -n "$ref" ]] || return 1
  # 1) уже в окружении
  if [[ -n "${!ref:-}" ]]; then printf '%s' "${!ref}"; return 0; fi
  # 2) /etc/aistack/secrets.yaml
  local f=/etc/aistack/secrets.yaml v=""
  if [[ -r "$f" ]]; then
    v=$(sed -n "s/^[[:space:]]*${ref}:[[:space:]]*//p" "$f" 2>/dev/null | head -1 | sed 's/^"//; s/"$//')
  fi
  # 3) env-файл gateway
  if [[ -z "$v" ]]; then
    local ge=/home/openclaw/.openclaw/gateway.systemd.env
    [[ -r "$ge" ]] && v=$(sed -n "s/^${ref}=//p" "$ge" 2>/dev/null | head -1)
  fi
  # 4) secret store самого OpenClaw (state/openclaw.sqlite, secret_store_entries)
  #    Туда ключи кладёт `openclaw models auth paste-api-key` — на проде
  #    LLM_ROUTERAI_KEY есть только там.
  if [[ -z "$v" ]]; then
    local db
    db="$(oc_state 2>/dev/null || printf '/home/openclaw/.openclaw')/state/openclaw.sqlite"
    if [[ -r "$db" ]] && command -v python3 >/dev/null 2>&1; then
      v=$(python3 - "$db" "$ref" <<'PYDB' 2>/dev/null
import sqlite3, sys
try:
    con = sqlite3.connect(f'file:{sys.argv[1]}?mode=ro', uri=True)
    r = con.execute("select value from secret_store_entries where name=?", (sys.argv[2],)).fetchone()
    print(r[0] if r and r[0] else '')
except Exception:
    pass
PYDB
)
    fi
  fi
  [[ -n "$v" ]] && { printf '%s' "$v"; return 0; }
  return 1
}

# mp_probe <baseUrl> <apiKey> <modelId>
# stdout: JSON {"reasoning":bool,"vision":bool,"ctx":int|null,"error":str}
mp_probe() {
  local base="${1:?baseUrl}" key="${2:?key}" mid="${3:?model}"
  python3 - "$base" "$key" "$mid" <<'PY'
import json,sys,urllib.request,urllib.error
base,key,mid=sys.argv[1],sys.argv[2],sys.argv[3]
url=base.rstrip('/')+'/chat/completions'
body=json.dumps({
    "model": mid,
    "max_tokens": 256,
    # промпт должен ВЫЗЫВАТЬ размышления, иначе часть моделей не отдаёт reasoning
    "messages":[{"role":"user","content":"What is 17*23? Think step by step, then give the answer."}],
}).encode()
req=urllib.request.Request(url, data=body, method='POST',
    headers={'Authorization':f'Bearer {key}','Content-Type':'application/json'})
out={"reasoning":False,"vision":False,"ctx":None,"error":""}
try:
    with urllib.request.urlopen(req, timeout=60) as r:
        d=json.load(r)
    m=(d.get('choices') or [{}])[0].get('message') or {}
    # ВАЖНО: провайдер отдаёт поле reasoning ВСЕГДА, но пустым у моделей
    # без размышлений. Поэтому смотрим НАЛИЧИЕ поля, а не его содержимое:
    # если поле есть — модель reasoning-capable (иначе OpenClaw склеит
    # его с content и английские размышления попадут в чат).
    for f in ('reasoning','reasoning_content','thinking'):
        if f in m:
            out['reasoning']=True
            break
    # reasoning_details — маркер anthropic-подобных ответов
    if not out['reasoning'] and m.get('reasoning_details'):
        out['reasoning']=True
    # метаданные модели, если провайдер их отдаёт
    mm=d.get('model')
except urllib.error.HTTPError as e:
    out['error']=f'HTTP {e.code}'
except Exception as e:
    out['error']=str(e)[:120]
print(json.dumps(out, ensure_ascii=False))
PY
}

# mp_probe_list <baseUrl> <keyRef> <modelId...>
# печатает таблицу: модель, reasoning, ошибка
mp_probe_list() {
  local base="${1:?baseUrl}" ref="${2:?secretRef}"; shift 2
  local key; key=$(mp__key "$ref")
  if [[ -z "$key" ]]; then
    echo "✗ не найден ключ $ref в /etc/aistack/secrets.yaml" >&2
    return 1
  fi
  local m
  for m in "$@"; do
    local r
    r=$(mp_probe "$base" "$key" "$m")
    python3 -c "
import json,sys
d=json.loads('''$r''')
rm='reasoning ✓' if d['reasoning'] else 'reasoning —'
err=('  ошибка: '+d['error']) if d['error'] else ''
print(f'  {\"$m\":42} {rm}{err}')
" 2>/dev/null || echo "  $m  (ошибка разбора)"
  done
}
