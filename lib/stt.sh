#!/usr/bin/env bash
# Распознавание речи (STT): tools.media.audio + tools.media.models.
# Основной — Groq whisper (бесплатный лимит). Резерв — RouterAI whisper.

stt_status() {
  local state; state=$(oc_state)
  echo "Распознавание речи"
  echo "────────────────────────────────────────────"
  python3 - "$state/openclaw.json" <<'PY'
import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception: print('  конфиг не читается'); raise SystemExit
m=d.get('tools',{}).get('media') or {}
a=m.get('audio') or {}
print(f"  включено:  {a.get('enabled')}")
print(f"  язык:      {a.get('language','(не задан)')}")
print(f"  таймаут:   {a.get('timeoutSeconds','—')} с")
print()
print('  провайдеры (по порядку):')
ms=[x for x in (m.get('models') or []) if 'audio' in (x.get('capabilities') or [])]
if not ms: print('    (не заданы)')
for i,x in enumerate(ms,1):
    tag='основной' if i==1 else ('резерв' if i==2 else f'#{i}')
    print(f"    {i}. {x.get('provider')}/{x.get('model')}   [{tag}]")
PY
}

stt_set() {
  local primary="${1:-groq}" fallback="${2:-routerai}"
  local state; state=$(oc_state)
  local base=""
  [[ "$fallback" == "routerai" ]] && base='"baseUrl":"https://routerai.ru/api/v1",'
  cat > /tmp/stt.json <<JSON
{"tools":{"media":{
  "audio":{"enabled":true,"timeoutSeconds":180,"language":"ru"},
  "models":[
    {"provider":"${primary}","model":"whisper-large-v3-turbo","capabilities":["audio"],"type":"provider","timeoutSeconds":120},
    {"provider":"${fallback}","model":"openai/whisper-large-v3-turbo","capabilities":["audio"],"type":"provider",${base}"timeoutSeconds":180}
  ]}}}
JSON
  if oc_cli config patch --file /tmp/stt.json --dry-run >/dev/null 2>&1 \
     && oc_cli config patch --file /tmp/stt.json >/dev/null 2>&1; then
    echo "✓ распознавание речи: ${primary} (основной) → ${fallback} (резерв)"
    stt_status
  else
    echo "✗ не удалось применить" >&2
    return 1
  fi
}
