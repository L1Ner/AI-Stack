#!/usr/bin/env bash
# Замена провайдера моделей штатными командами openclaw.
# Никакой прямой правки openclaw.json — только openclaw models / config set.

models__oc() {
  local u tok
  u=$(id -u openclaw 2>/dev/null) || { echo "нет пользователя openclaw" >&2; return 1; }
  tok=$(sed -n 's/^OPENCLAW_GATEWAY_TOKEN=//p' /home/openclaw/.openclaw/gateway.systemd.env 2>/dev/null | head -1)
  runuser -u openclaw -- env HOME=/home/openclaw USER=openclaw \
    XDG_RUNTIME_DIR=/run/user/$u DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$u/bus \
    ${tok:+OPENCLAW_GATEWAY_TOKEN=$tok} \
    PATH=/opt/openclaw/bin:/opt/openclaw/tools/node/bin:/usr/local/bin:/usr/bin:/bin \
    openclaw "$@"
}

# показать все места, где упомянут провайдер
models_refs() {
  local from="${1:?провайдер}" cfg=/home/openclaw/.openclaw/openclaw.json
  python3 - "$cfg" "$from" <<'PY'
import json,sys
cfg,src=sys.argv[1],sys.argv[2]
d=json.load(open(cfg))
out=[]
def walk(o,p=''):
    if isinstance(o,dict):
        for k,v in o.items(): walk(v,f'{p}.{k}')
    elif isinstance(o,list):
        for i,v in enumerate(o): walk(v,f'{p}[{i}]')
    elif isinstance(o,str) and o.startswith(src+'/'):
        out.append((p,o))
walk(d)
if not out:
    print(f'  ссылок на {src}/* нет')
for p,m in out: print(f'  {p} = {m}')
PY
}

# ключ в store (штатно: models auth paste-api-key)
models_add_key() {
  local provider="${1:?провайдер}" key="${2:?ключ}"
  echo "→ ключ для $provider в auth-profile"
  printf '%s\n' "$key" | models__oc models auth paste-api-key --provider "$provider" 2>&1 | tail -3
}

# провайдер + список моделей (config set --strict-json — официальный builder)

# значение из простого YAML: всё после первого ": " (не режет URL по "://")
yaml_val() {  # yaml_val <файл> <ключ>
  local f="$1" k="$2"
  [[ -r "$f" ]] || return 1
  sed -n "s/^[[:space:]]*${k}:[[:space:]]*//p" "$f" 2>/dev/null | head -1 | sed 's/^"//; s/"$//'
}
models_add_provider() {
  local id="${1:?id}" base="${2:?baseUrl}" keyref="${3:?secret}" models_json="${4:-[]}"
  local json
  json=$(python3 - "$id" "$base" "$keyref" "$models_json" <<'PY'
import json,sys
pid,base,keyref,ms=sys.argv[1:5]
print(json.dumps({
  "name": pid, "baseUrl": base, "auth": "api-key",
  "apiKey": {"source":"store","provider":"store","id":keyref},
  "models": json.loads(ms)
}, ensure_ascii=False))
PY
)
  echo "→ провайдер $id (dry-run)"
  models__oc config set "models.providers.$id" "$json" --strict-json --dry-run 2>&1 | tail -2
  echo "→ применяю"
  models__oc config set "models.providers.$id" "$json" --strict-json 2>&1 | tail -2
}

# роли: model, fallbacks, utility, image
models_set_roles() {
  local primary="${1:?primary}" fallback="${2:-}" utility="${3:-}" image="${4:-}"
  echo "→ models set $primary"
  models__oc models set "$primary" 2>&1 | tail -2
  if [[ -n "$fallback" ]]; then
    echo "→ fallbacks: $fallback"
    models__oc models fallbacks clear >/dev/null 2>&1 || true
    models__oc models fallbacks add "$fallback" 2>&1 | tail -2
  fi
  if [[ -n "$image" ]]; then
    echo "→ models set-image $image"
    models__oc models set-image "$image" 2>&1 | tail -2
  fi
  if [[ -n "$utility" ]]; then
    echo "→ utilityModel = $utility"
    models__oc config set agents.defaults.utilityModel \
      "{\"primary\":\"$utility\"}" --strict-json 2>&1 | tail -2
  fi
}

# политика
models_set_policy() {
  local allow="${1:?список}"
  echo "→ modelPolicy.allow = $allow"
  models__oc config set agents.defaults.modelPolicy.allow "$allow" --strict-json 2>&1 | tail -2
}

# статус
models_status() { models__oc models status 2>&1 | tail -20; }
