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
print()
print('  ⓘ reasoningDefault — скрыть размышления')
print('  ⓘ thinkingDefault=off — модель НЕ генерирует их (экономит токены)')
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
  (( dry )) || echo "→ применить: перезапустить gateway (aistack doctor покажет статус)"
}

# выключить размышления и служебные сообщения разом
reasoning_quiet() {
  local dry=0; [[ "${1:-}" == "--dry-run" ]] && dry=1
  local args=(); (( dry )) && args+=(--dry-run)
  echo "→ тихий режим: reasoning=off, verbose=off, thinking=off"
  # ВАЖНО: reasoningDefault только СКРЫВАЕТ размышления.
  # thinkingDefault=off заставляет модель их не генерировать вовсе —
  # без этого reasoning-модели могут отдавать английский текст в content.
  reasoning__oc config set agents.defaults.reasoningDefault off "${args[@]}" 2>&1 | tail -1
  reasoning__oc config set agents.defaults.verboseDefault off "${args[@]}" 2>&1 | tail -1
  reasoning__oc config set agents.defaults.thinkingDefault off "${args[@]}" 2>&1 | tail -1

  # ── Главное для агрегаторов (RouterAI) ────────────────────────────
  # thinkingDefault=off OpenClaw передаёт как reasoning_effort/enable_thinking,
  # но RouterAI понимает ТОЛЬКО chat_template_kwargs.enable_thinking=false.
  # Берётся он из agents.defaults.models["<pid>/<mid>"].params.
  if (( dry == 0 )); then
    local _rp
    _rp=$(python3 - "${OPENCLAW_HOME:-/home/openclaw}/.openclaw/openclaw.json" <<'PYRP'
import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception: raise SystemExit
skip=('embed','rerank','bge','whisper','asr','tts')
cur=((d.get('agents') or {}).get('defaults') or {}).get('models') or {}
out=dict(cur)
for pid,p in (d.get('models',{}).get('providers') or {}).items():
    for m in (p.get('models') or []):
        mid=str(m.get('id',''))
        if any(k in mid.lower() for k in skip): continue
        key=f"{pid}/{mid}"
        e=dict(out.get(key) or {})
        pp=dict(e.get('params') or {})
        pp['chat_template_kwargs']={'enable_thinking':False}
        e['params']=pp
        out[key]=e
print(json.dumps({"agents":{"defaults":{"models":out}}},ensure_ascii=False))
PYRP
)
    if [[ -n "$_rp" ]]; then
      printf '%s\n' "$_rp" > /tmp/oc-reasoning-params.json
      reasoning__oc config patch --file /tmp/oc-reasoning-params.json 2>&1 | tail -1
      rm -f /tmp/oc-reasoning-params.json
      echo "→ chat_template_kwargs.enable_thinking=false для chat-моделей"
    fi
  fi
  (( dry )) || echo "→ перезапустить gateway"
}
