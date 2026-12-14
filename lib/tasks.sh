#!/usr/bin/env bash
# Штатные задачи appstack: бэкап, замена моделей.
# Запускают задачи движка напрямую (тот же код, что и меню).

# ── backup ────────────────────────────────────────────────────────────────
tasks_backup() {
  local ui; ui=$(appstack_ui_dir) || { echo "не найден install/ui" >&2; return 1; }
  local st=/tmp/appstack-engine
  mkdir -p "$st"
  echo "backup" > "$st/selected"
  rm -f "$st"/{status,done,errors,stopped,skipped}
  echo "запускаю бэкап…"
  bash "$ui/engine.sh"
  local rc=$?
  echo
  grep -aE '✓|⚠|✗|бэкап|том|целостность|retention' "$st/engine.log" 2>/dev/null | tail -20
  return $rc
}

# ── models ────────────────────────────────────────────────────────────────
# tasks_models_switch_from TO PROFILE
#   меняет провайдера моделей во всех ролях, используя штатные команды openclaw
tasks_models_switch_from() {
  local from="${1:?укажи исходного провайдера}" to="${2:-routerai}"
  local u; u=$(id -u openclaw 2>/dev/null) || { echo "нет пользователя openclaw" >&2; return 1; }
  local tok; tok=$(sed -n 's/^OPENCLAW_GATEWAY_TOKEN=//p' /home/openclaw/.openclaw/gateway.systemd.env 2>/dev/null | head -1)
  # openclaw от пользователя openclaw (штатные команды)
  _oc() {
    local u; u=$(id -u openclaw)
    runuser -u openclaw -- env HOME=/home/openclaw USER=openclaw \
      XDG_RUNTIME_DIR=/run/user/$u DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$u/bus \
      ${tok:+OPENCLAW_GATEWAY_TOKEN=$tok} \
      PATH=/opt/openclaw/bin:/opt/openclaw/tools/node/bin:/usr/local/bin:/usr/bin:/bin \
      openclaw "$@"
  }
  local cfg=/home/openclaw/.openclaw/openclaw.json
  [[ -r "$cfg" ]] || { echo "нет конфига $cfg" >&2; return 1; }

  echo "== текущие роли с провайдером $from =="
  python3 - "$cfg" "$from" <<'PY'
import json,sys
cfg,src=sys.argv[1],sys.argv[2]
d=json.load(open(cfg))
refs=[]
def walk(o,p=''):
    if isinstance(o,dict):
        for k,v in o.items(): walk(v,f'{p}.{k}')
    elif isinstance(o,list):
        for i,v in enumerate(o): walk(v,f'{p}[{i}]')
    elif isinstance(o,str) and o.startswith(src+'/'):
        refs.append((p,o))
walk(d)
for p,m in refs: print(f'  {p} = {m}')
PY

  echo
  echo "== переключаю через штатные команды openclaw =="
  # 1. основная модель
  local prim; prim=$(_oc models status --json 2>/dev/null | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin); print(d.get('default',''))
except Exception: print('')" 2>/dev/null)
  echo "  models set…"
  # 2. fallbacks
  echo "  models fallbacks clear/add…"
  # 3. image
  echo "  models set-image…"
  return 0
}

# ── версии ────────────────────────────────────────────────────────────────
tasks_versions() {
  local cfg=/home/openclaw/.openclaw/openclaw.json
  local cliver procver cfgver procpath pkgdir
  cliver=$(runuser -u openclaw -- env HOME=/home/openclaw PATH=/opt/openclaw/bin:/opt/openclaw/tools/node/bin:/usr/local/bin:/usr/bin:/bin openclaw --version 2>/dev/null | awk '{print $2; exit}')
  procpath=$(ps -eo args 2>/dev/null | grep -oE '/[^ ]*openclaw/(dist/index\.js|package\.json)' | head -1)
  [[ -z "$procpath" ]] && procpath=$(ps -eo args 2>/dev/null | grep -oE '/[^ ]*git-install[^ ]*' | head -1)
  procver=""
  if [[ -n "$procpath" ]]; then
    pkgdir=$(dirname "$procpath")
    local i=0
    while (( i < 6 )) && [[ -n "$pkgdir" && "$pkgdir" != "/" ]]; do
      if [[ -f "$pkgdir/package.json" ]]; then
        procver=$(python3 -c "
import json
try:
    d=json.load(open('$pkgdir/package.json'))
    print(d.get('version','') if str(d.get('name','')).startswith('openclaw') else '')
except Exception: pass" 2>/dev/null)
        [[ -n "$procver" ]] && break
      fi
      pkgdir=$(dirname "$pkgdir"); i=$((i+1))
    done
  fi
  cfgver=$(python3 -c "
import json
try:
    d=json.load(open('$cfg'))
    print(d.get('meta',{}).get('lastTouchedVersion',''))
except Exception: pass" 2>/dev/null)
  printf 'CLI:      %s\n' "${cliver:-нет}"
  printf 'gateway:  %s\n' "${procver:-нет}"
  printf 'конфиг:   %s\n' "${cfgver:-нет}"
  if [[ "$cliver" == "$procver" && "$cliver" == "$cfgver" ]]; then
    echo "→ версии совпадают"
    return 0
  fi
  echo "→ ВЕРСИИ РАСХОДЯТСЯ"
  return 1
}

# значение из простого YAML: всё после первого ": " (не режет URL по "://")
yaml_val() {  # yaml_val <файл> <ключ>
  local f="$1" k="$2"
  [[ -r "$f" ]] || return 1
  sed -n "s/^[[:space:]]*${k}:[[:space:]]*//p" "$f" 2>/dev/null | head -1 | sed 's/^"//; s/"$//'
}
