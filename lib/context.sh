#!/usr/bin/env bash
# Бюджет контекста: bootstrap-файлы агента и лимиты OpenClaw.
#
# ТРИ разных лимита (проверено в схеме OpenClaw 2026.12.10):
#   bootstrapMaxChars       20000 — на КАЖДЫЙ файл отдельно
#   bootstrapTotalMaxChars  60000 — на ВСЕ файлы вместе
#   USER_BOOTSTRAP_MAX_CHARS 4000 — только USER.md
# Считаются СИМВОЛЫ, не байты (кириллица: 1 символ = 2 байта).

CTX_USER_MAX="${CTX_USER_MAX:-4000}"
CTX_FILE_MAX="${CTX_FILE_MAX:-20000}"
CTX_TOTAL_MAX="${CTX_TOTAL_MAX:-60000}"

# файлы, участвующие в bootstrap
ctx_files() {
  printf '%s\n' AGENTS.md SOUL.md USER.md IDENTITY.md MEMORY.md HEARTBEAT.md
}

# сверить бюджеты; 0 — ок, 1 — превышение
context_check() {
  local ws="${1:-${OPENCLAW_HOME:-/home/openclaw}/.openclaw/workspace}"
  local umax="$CTX_USER_MAX" fmax="$CTX_FILE_MAX" tmax="$CTX_TOTAL_MAX"
  # переопределения из конфига, если заданы
  local cfg="${OPENCLAW_HOME:-/home/openclaw}/.openclaw/openclaw.json"
  if [[ -r "$cfg" ]]; then
    local fromconf
    fromconf=$(python3 -c "
import json
try:
    d=json.load(open('$cfg'))
    a=d.get('agents',{}).get('defaults',{})
    f=a.get('bootstrapMaxChars'); t=a.get('bootstrapTotalMaxChars')
    print(f'{f or \"\"}|{t or \"\"}')
except Exception: print('|')" 2>/dev/null)
    local cf ct
    cf=${fromconf%%|*}; ct=${fromconf##*|}
    [[ -n "$cf" ]] && fmax="$cf"
    [[ -n "$ct" ]] && tmax="$ct"
  fi

  python3 - "$ws" "$umax" "$fmax" "$tmax" <<'PY'
import os,sys
ws,umax,fmax,tmax=sys.argv[1],int(sys.argv[2]),int(sys.argv[3]),int(sys.argv[4])
files=['AGENTS.md','SOUL.md','USER.md','IDENTITY.md','MEMORY.md','HEARTBEAT.md']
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
print(f'  лимиты: файл {fmax} · всего {tmax} · USER.md {umax}')
print('=== bootstrap-файлы ===')
for f,n in rows:
    pct=n/fmax*100
    mark='✗' if n>fmax else ' '
    bar='█'*min(40,int(pct/2))
    print(f' {mark}{f:<{w}} {n:6} симв  {pct:5.1f}% от файла  {bar}')
print(f'   {"ИТОГО":<{w}} {total:6} симв  {total/tmax*100:5.1f}% от общего')
print()
ok=True
over=[f for f,n in rows if n>fmax]
if over:
    print(f'✗ превышен лимит файла: {", ".join(over)} (>{fmax})')
    ok=False
for f,n in rows:
    if n>fmax: print(f'   {f}: {n} > {fmax} — обрезается до {fmax}')
user=dict(rows).get('USER.md',0)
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

# что занимает больше всего в AGENTS.md (для понимания, без ложных выводов)
context_trim() {
  local ws="${1:-${OPENCLAW_HOME:-/home/openclaw}/.openclaw/workspace}"
  local f="$ws/AGENTS.md"
  [[ -r "$f" ]] || { echo "нет $f"; return 1; }
  echo "=== разделы AGENTS.md по размеру ==="
  python3 - "$f" <<'PY'
import re,sys
t=open(sys.argv[1],encoding='utf-8').read()
print(f'  всего: {len(t)} символов (лимит на файл: 20000)\n')
parts=re.split(r'(?m)^(## .+)$', t)
rows=[('(вступление)',len(parts[0]))]
for i in range(1,len(parts),2):
    h=parts[i].strip(); body=parts[i+1] if i+1<len(parts) else ''
    rows.append((h,len(h)+len(body)))
for h,n in sorted(rows,key=lambda x:-x[1]):
    print(f'  {n:5}  {h[:58]}')
print()
print('Для справки: TOOLS.md — устаревший файл, OpenClaw требует переносить')
print('его содержимое В AGENTS.md, а не наоборот. Вынос не сокращает бюджет.')
PY
}

# подробный статус: main + все агенты с собственным workspace
context_status() {
  local home="${OPENCLAW_HOME:-/home/openclaw}"
  local cfg="$home/.openclaw/openclaw.json"
  local rc=0
  local _main_ws="$home/.openclaw/workspace"
  echo "=== main ==="
  context_check "$_main_ws" || rc=1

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
