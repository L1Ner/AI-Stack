#!/usr/bin/env bash
# Бюджет контекста: bootstrap-файлы агента и лимиты OpenClaw.
#   USER.md      — 4000 символов отдельно
#   всё вместе   — 20000 символов (bootstrapMaxChars)
# Считаются СИМВОЛЫ, не байты.

CTX_USER_MAX=4000
CTX_TOTAL_MAX="${CTX_TOTAL_MAX:-20000}"

# файлы, участвующие в bootstrap
ctx_files() {
  printf '%s\n' AGENTS.md SOUL.md USER.md IDENTITY.md MEMORY.md TOOLS.md BOOTSTRAP.md HEARTBEAT.md
}

# сверить бюджеты; 0 — ок, 1 — превышение
context_check() {
  local ws="${1:-${OPENCLAW_HOME:-/home/openclaw}/.openclaw/workspace}"
  python3 - "$ws" "$CTX_USER_MAX" "$CTX_TOTAL_MAX" <<'PY'
import os,sys
ws,umax,tmax=sys.argv[1],int(sys.argv[2]),int(sys.argv[3])
files=['AGENTS.md','SOUL.md','USER.md','IDENTITY.md','MEMORY.md','TOOLS.md','BOOTSTRAP.md','HEARTBEAT.md']
rows=[]; total=0
for f in files:
    p=os.path.join(ws,f)
    if not os.path.exists(p): continue
    n=len(open(p,encoding='utf-8').read())
    total+=n
    rows.append((f,n))
if not rows:
    print('нет bootstrap-файлов в',ws); sys.exit(1)
w=max(len(r[0]) for r in rows)
print('=== bootstrap-файлы ===')
for f,n in rows:
    pct=n/tmax*100
    bar='█'*int(pct/2)
    print(f'  {f:<{w}} {n:6} симв  {pct:5.1f}%  {bar}')
print(f'  {"ИТОГО":<{w}} {total:6} симв  {total/tmax*100:5.1f}%')
print()
user=dict(rows).get('USER.md',0)
ok=True
if user>umax:
    print(f'✗ USER.md: {user} > {umax} — обрезается')
    ok=False
else:
    print(f'✓ USER.md: {user} из {umax} ({user/umax*100:.0f}%)')
if total>tmax:
    print(f'✗ всего: {total} > {tmax} — превышение на {total-tmax}')
    ok=False
else:
    print(f'✓ всего: {total} из {tmax} (запас {tmax-total})')
sys.exit(0 if ok else 1)
PY
}

# что можно вынести (крупные разделы AGENTS.md)
context_trim() {
  local ws="${1:-${OPENCLAW_HOME:-/home/openclaw}/.openclaw/workspace}"
  local f="$ws/AGENTS.md"
  [[ -r "$f" ]] || { echo "нет $f"; return 1; }
  echo "=== разделы AGENTS.md по размеру ==="
  python3 - "$f" <<'PY'
import re,sys
t=open(sys.argv[1],encoding='utf-8').read()
print(f'  всего: {len(t)} символов\n')
parts=re.split(r'(?m)^(## .+)$', t)
rows=[('(вступление)',len(parts[0]))]
for i in range(1,len(parts),2):
    h=parts[i].strip(); body=parts[i+1] if i+1<len(parts) else ''
    rows.append((h,len(h)+len(body)))
for h,n in sorted(rows,key=lambda x:-x[1]):
    print(f'  {n:5}  {h[:58]}')
print()
print('кандидаты на вынос в TOOLS.md:')
for h,n in sorted(rows,key=lambda x:-x[1]):
    if any(k in h for k in ('Браузер','YouTube','Telegram','изображен','Weeek','Cron')):
        print(f'  {n:5}  {h[:58]}')
PY
}

# подробный статус: main + все агенты с workspace
context_status() {
  local home="${OPENCLAW_HOME:-/home/openclaw}"
  local cfg="$home/.openclaw/openclaw.json"
  local rc=0
  echo "=== main ==="
  context_check "$home/.openclaw/workspace" || rc=1
  local _main_ws="$home/.openclaw/workspace"

  # остальные агенты с собственным workspace
  python3 - "$cfg" <<'PY' 2>/dev/null | while IFS='|' read -r name ws; do
import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception: sys.exit(0)
for n,e in (d.get('agents',{}).get('entries') or {}).items():
    w=e.get('workspace')
    if w: print(f'{n}|{w}')
PY
    [[ "$ws" == "$_main_ws" ]] && continue
    echo
    echo "=== агент: $name ($ws) ==="
    context_check "$ws" || true
  done
  return $rc
}
