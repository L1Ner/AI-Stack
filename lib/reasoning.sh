#!/usr/bin/env bash
# Управление видимостью размышлений агента.
#   reasoningDefault — показывать ли размышления (off|on|stream)  ← главное
#   verboseDefault   — подробность служебных сообщений (off|on|full)
#   thinkingDefault  — глубина размышлений модели (off|minimal|…|max)
#                      НЕ путать: это про токены и качество, не про показ.

reasoning__oc() { oc_cli "$@"; }

reasoning_status() {
  python3 - "${OPENCLAW_HOME:-/home/openclaw}/.openclaw/openclaw.json" <<'PY'
import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception as e: print('нет конфига:',e); sys.exit(1)
a=d.get('agents',{}).get('defaults',{})
def val(k):
    v=a.get(k)
    return v if v is not None else '(дефолт)'
print('=== agents.defaults ===')
for k in ('reasoningDefault','verboseDefault','thinkingDefault'):
    print(f'  {k:18} {val(k)}')
ent=d.get('agents',{}).get('entries',{}) or {}
ov=[(n,{k:e[k] for k in ('reasoningDefault','verboseDefault','thinkingDefault') if k in e}) for n,e in ent.items()]
ov=[x for x in ov if x[1]]
print()
if ov:
    print('=== переопределения у агентов ===')
    for n,o in ov: print(f'  {n:12} {o}')
else:
    print('переопределений у агентов нет')
PY
}

# reasoning <off|on|stream> [--agents] [--dry-run]
reasoning_set() {
  local mode="${1:-}"; shift || true
  local all_agents=0 dry=0
  for a in "$@"; do
    case "$a" in
      --agents|--all) all_agents=1 ;;
      --dry-run) dry=1 ;;
    esac
  done
  case "$mode" in
    off|on|stream) ;;
    *) echo "укажи: off | on | stream" >&2; return 1 ;;
  esac
  local args=()
  (( dry )) && args+=(--dry-run)
  echo "→ reasoningDefault = $mode (все агенты)"
  reasoning__oc config set agents.defaults.reasoningDefault "$mode" "${args[@]}" 2>&1 | tail -2
  if (( all_agents )); then
    python3 -c "
import json
try:
    d=json.load(open('${OPENCLAW_HOME:-/home/openclaw}/.openclaw/openclaw.json'))
    for k in (d.get('agents',{}).get('entries') or {}): print(k)
except Exception: pass" 2>/dev/null | while read -r ag; do
      [[ -z "$ag" ]] && continue
      echo "  агент $ag"
      reasoning__oc config set "agents.entries.$ag.reasoningDefault" "$mode" "${args[@]}" 2>&1 | tail -1
    done
  fi
  (( dry )) || echo "→ применить: перезапустить gateway (appstack doctor покажет статус)"
}

# выключить размышления и служебные сообщения разом
reasoning_quiet() {
  local dry=0; [[ "${1:-}" == "--dry-run" ]] && dry=1
  local args=(); (( dry )) && args+=(--dry-run)
  echo "→ тихий режим: reasoning=off, verbose=off"
  reasoning__oc config set agents.defaults.reasoningDefault off "${args[@]}" 2>&1 | tail -1
  reasoning__oc config set agents.defaults.verboseDefault off "${args[@]}" 2>&1 | tail -1
  (( dry )) || echo "→ перезапустить gateway"
}
