#!/usr/bin/env bash
# AI-Stack — текстовое меню: диагностика, сервисы, настройки, установка, проверка.
set -uo pipefail

# значение из простого YAML: всё после первого ": " (не режет URL по "://")
yaml_val() {  # yaml_val <файл> <ключ>
  local f="$1" k="$2"
  [[ -r "$f" ]] || return 1
  sed -n "s/^[[:space:]]*${k}:[[:space:]]*//p" "$f" 2>/dev/null | head -1 | sed 's/^"//; s/"$//'
}
# BASH_SOURCE работает и при запуске, и при source (иначе ломаются libs)
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=""
for _c in "$HERE" "$HERE/../.." /opt/aistack /root/ui; do
  [[ -d "$_c/services.d" ]] && { ROOT=$(cd "$_c" && pwd); break; }
done
ROOT="${ROOT:-$HERE}"
for lib in registry.sh providers.sh profile_save.sh keys.sh; do [[ -r "$HERE/$lib" ]] && . "$HERE/$lib"; done
# Функции из lib/ (oc_cli, bm_set, search_switch, backup_timer_*, catalog_save).
# Без этого пункты меню «Браузер агента», «Веб-поиск», «Бэкап по расписанию»
# молча не работали: команды не находились.
for _l in tui.sh oc.sh core.sh model-probe.sh models.sh browser-mode.sh desktop.sh search.sh backup-timer.sh catalog.sh settings.sh telegram-tuning.sh oc-tuning.sh tts-tuning.sh local-voice.sh preflight.sh; do
  [[ -r "$ROOT/lib/$_l" ]] && . "$ROOT/lib/$_l"
done
# страховка: TUI-хелперы из lib/tui.sh (если lib не подхватился — ищем рядом)
if ! declare -F box >/dev/null 2>&1; then
  for _t in "$ROOT/lib/tui.sh" "$HERE/../../lib/tui.sh"; do
    [[ -r "$_t" ]] && . "$_t" && break
  done
fi

# Путь к конфигу OpenClaw: Linux /home/openclaw, macOS $HOME/.openclaw
OC_JSON="${AISTACK_OC_JSON:-$(oc_json_path 2>/dev/null || echo /home/openclaw/.openclaw/openclaw.json)}"

registry_load 2>/dev/null || true
prov_load 2>/dev/null || true

B=$'\e[1m'; D=$'\e[2m'; R=$'\e[0m'
C1=$'\e[38;5;45m'; C2=$'\e[38;5;141m'; OK=$'\e[38;5;78m'
NO=$'\e[38;5;203m'; WARN=$'\e[38;5;214m'; DIM=$'\e[38;5;244m'
ST=/tmp/aistack-engine
W=74

preflight() {
  # На Linux AI-Stack управляет системой — нужен root.
  # На macOS это локальный инструмент: root не нужен, ставим только подсказку.
  if ! is_macos; then
    [[ $EUID -eq 0 ]] || { echo "нужен root"; exit 1; }
  fi
  local miss=() c
  for c in curl jq; do command -v "$c" >/dev/null || miss+=("$c"); done
  if (( ${#miss[@]} )); then
    if command -v apt-get >/dev/null 2>&1; then
      echo "${WARN}Устанавливаю минимум: ${miss[*]}${R}"
      apt-get install -y -qq curl jq >/dev/null 2>&1 || true
    elif command -v brew >/dev/null 2>&1; then
      echo "${WARN}Не хватает: ${miss[*]} — установите: brew install ${miss[*]}${R}"
    else
      echo "${WARN}Не хватает: ${miss[*]}${R}"
    fi
  fi
}

diag_cpu()  { awk -F': ' '/model name/{print $2; exit}' /proc/cpuinfo 2>/dev/null | sed 's/  */ /g' | cut -c1-22; }
diag_cores(){ nproc 2>/dev/null || echo "?"; }
diag_virt() { systemd-detect-virt 2>/dev/null || echo "—"; }
diag_ram()  { awk '/MemTotal/{t=$2}/MemAvailable/{a=$2}END{if(t>0)printf "%d/%d",(t-a)/1024,t/1024}' /proc/meminfo; }
diag_swap() { awk '/SwapTotal/{if($2==0)print "нет"; else printf "%dM",$2/1024}' /proc/meminfo; }
diag_disk() { df -h / 2>/dev/null | awk 'NR==2{gsub(/%/,"",$5);print $5}'; }
diag_443()  { ss -ltn 2>/dev/null | grep -q ':443 ' && echo "занят" || echo "свободен"; }
diag_tun()  { ip -o link show 2>/dev/null | grep -qE 'tun|wg' && echo "есть" || echo "нет"; }

# _clr / ctrunc / cpad / trunc / pad / row / hr — из lib/tui.sh

colored_log() {
  local line
  while IFS= read -r line; do
    case "$line" in
      *"✓"*) printf '%s%s%s\n' "$OK" "$line" "$R" ;;
      *"✗"*) printf '%s%s%s\n' "$NO" "$line" "$R" ;;
      *"⚠"*) printf '%s%s%s\n' "$WARN" "$line" "$R" ;;
      *"▶"*) printf '%s%s%s\n' "$C2" "$line" "$R" ;;
      *)     printf '%s\n' "$line" ;;
    esac
  done
}

status_plain() {
  local prog st d t pct
  prog=$(cat "$ST/progress" 2>/dev/null || echo "0/1")
  d=${prog%%/*}; t=${prog##*/}; (( t==0 )) && t=1
  pct=$(( d*100/t ))
  st=$(tail -n1 "$ST/status" 2>/dev/null || true)
  if job_running; then
    printf '◐ Установка  [%s] %d%%  %s' "$(bar $pct)" "$pct" "${st:-…}"
  elif [[ -n "$st" ]]; then
    printf '● Завершено  [%s] 100%%  %s' "$(bar 100)" "$st"
  else
    printf '○ Не запускалось  [%s] 0%%' "$(bar 0)"
  fi
}

# ─────────────── выбор сервисов ───────────────
ORDER=(); while read -r _k; do ORDER+=("$_k"); done < <(
  for i in "${!REG_IDS[@]}"; do
    k="${REG_KIND[$i]}"; [[ "$k" == "service" || "$k" == "config" ]] || continue
    printf '%s\t%s\n' "${REG_ORDER[$i]:-999}" "$i"
  done | sort -n | cut -f2)

# CHOSEN / NAME_OF / GROUP_OF / PARENT_OF — через aa_set/aa_get (bash 3.2)
for i in "${!REG_IDS[@]}"; do
  id="${REG_IDS[$i]}"; aa_set NAME_OF "$id" "${REG_NAME[$i]}"; aa_set GROUP_OF "$id" "${REG_GROUP[$i]}"
  aa_set PARENT_OF "$id" "${REG_PARENT[$i]}"
  aa_set CHOSEN "$id" 0
done
# Восстанавливаем сохранённый выбор сервисов (если есть).
if [[ -r "$SET_SELECTED" ]]; then
  while IFS= read -r _id; do
    if [[ -n "$_id" ]] && aa_has CHOSEN "$_id"; then aa_set CHOSEN "$_id" 1; fi
  done < "$SET_SELECTED"
fi
# В сервис-центричной модели ничего не выбирается заранее:
# пользователь заходит в сервис и устанавливает его из карточки.

sel_ids() { local i id o=""; for i in "${ORDER[@]}"; do id="${REG_IDS[$i]}"; [[ "$(aa_get CHOSEN "$id" 0)" == 1 ]] && o+="$id "; done; printf '%s' "$o"; }
cascade_off() {
  local pid="$1" i id c
  for i in "${ORDER[@]}"; do
    id="${REG_IDS[$i]}"
    for c in $(reg_children "$pid" 2>/dev/null); do
      [[ "$id" == "$c" ]] && aa_set CHOSEN "$id" 0
    done
  done
}


# ── роли сервера ────────────────────────────────────────────────────
role_files() {
  local f
  for f in "$ROOT/roles.d"/*.yaml; do
    [[ -r "$f" ]] || continue
    printf '%s\t%s\n' "$(sed -n 's/^order:[[:space:]]*//p' "$f" | head -1)" "$f"
  done | sort -n | cut -f2
}

# ROLE_SEL — через aa_set/aa_get (bash 3.2)
aa_set ROLE_SEL "vpn:none" 1

add_with_deps() {
  local id="$1" f="$ROOT/services.d/$1.yaml" deps d
  [[ "$(aa_get CHOSEN "$id" 0)" == 1 ]] && return 0
  aa_set CHOSEN "$id" 1
  [[ -r "$f" ]] || return 0
  deps=$(sed -n 's/^deps:[[:space:]]*//p' "$f" | head -1 | tr -d '[]"')
  for d in ${deps//,/ }; do [[ -n "$d" ]] && add_with_deps "$d"; done
}


# что требуется сервису (человеческим языком)
req_label() {
  case "$1" in
    vpn_domain|server.vpn_domain) echo "домен VPN";;
    domain|server.domain) echo "домен";;
    acme_email|server.acme_email) echo "email";;
    *) echo "${1##*.}";;
  esac
}
req_missing() {
  local id="$1" d="$ROOT/services.d/$1.yaml" req key val
  [[ -r "$d" ]] || return 1
  req=$(sed -n 's/^requires:[[:space:]]*//p' "$d" | head -1 | sed 's/#.*//' | tr -d '" ')
  [[ -z "$req" ]] && return 1
  key="${req##*.}"
  val=$(profile_get "$req" 2>/dev/null)
  [[ -z "$val" ]] && { printf '%s' "$(req_label "$req")"; return 0; }
  return 1
}


# ─────────────── настройки ───────────────
DOMAIN="${DOMAIN:-}"; ACME_EMAIL="${ACME_EMAIL:-}"


# ── окружение openclaw ─────────────────────────────────────────────
oc() {
  local u; u=$(id -u openclaw 2>/dev/null || echo 1000)
  # токен нужен CLI для config.*/models.* — берём из env-файла gateway
  local tok=""
  [[ -r /home/openclaw/.openclaw/gateway.systemd.env ]] && \
    tok=$(sed -n 's/^OPENCLAW_GATEWAY_TOKEN=//p' /home/openclaw/.openclaw/gateway.systemd.env | head -1)
  runuser -u openclaw -- env HOME=/home/openclaw USER=openclaw \
    XDG_RUNTIME_DIR=/run/user/$u DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$u/bus \
    ${tok:+OPENCLAW_GATEWAY_TOKEN=$tok} \
    PATH=/opt/openclaw/bin:/opt/openclaw/tools/node/bin:/usr/local/bin:/usr/bin:/bin \
    openclaw "$@"
}

# memory index — offline-only: останавливаем gateway, делаем, запускаем
oc_memory_index_offline() {
  local u; u=$(id -u openclaw 2>/dev/null || echo 1000)
  local tok=""
  [[ -r /home/openclaw/.openclaw/gateway.systemd.env ]] && \
    tok=$(sed -n 's/^OPENCLAW_GATEWAY_TOKEN=//p' /home/openclaw/.openclaw/gateway.systemd.env | head -1)
  runuser -u openclaw -- env XDG_RUNTIME_DIR=/run/user/$u systemctl --user stop openclaw-gateway >>"$ST/engine.log" 2>&1 || true
  sleep 3
  runuser -u openclaw -- env HOME=/home/openclaw USER=openclaw \
    XDG_RUNTIME_DIR=/run/user/$u DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$u/bus \
    ${tok:+OPENCLAW_GATEWAY_TOKEN=$tok} \
    PATH=/opt/openclaw/bin:/opt/openclaw/tools/node/bin:/usr/local/bin:/usr/bin:/bin \
    openclaw memory index >>"$ST/engine.log" 2>&1
  local rc=$?
  runuser -u openclaw -- env XDG_RUNTIME_DIR=/run/user/$u systemctl --user start openclaw-gateway >>"$ST/engine.log" 2>&1 || true
  sleep 6
  return $rc
}


# ── вопросы сервисов ────────────────────────────────────────────────
questions_for() {
  local id="$1" f="$ROOT/services.d/$id.yaml"
  [[ -r "$f" ]] || return 0
  awk '
    /^questions:/ {inq=1; next}
    inq && /^[a-zA-Z_]+:/ {inq=0}
    inq && /^  - key:/ {if(k!="")print k"|"t"|"st"|"p"|"w"|"o"|"src"|"v;
                       k=$3; t="string"; st=""; p=""; w=""; o=""; src=""; v=""; next}
    inq && /^    type:/ {t=$2}
    inq && /^    store:/ {st=$2}
    inq && /^    prompt:/ {sub(/^    prompt: */,""); gsub(/^"|"$/,""); p=$0}
    inq && /^    why:/ {sub(/^    why: */,""); gsub(/^"|"$/,""); w=$0}
    inq && /^    options:/ {sub(/^    options: */,""); o=$0}
    inq && /^    source:/ {sub(/^    source: */,""); gsub(/^"|"$/,""); src=$0}
    inq && /^    validate:/ {sub(/^    validate: */,""); gsub(/^"|"$/,""); v=$0}
    END {if(k!="")print k"|"t"|"st"|"p"|"w"|"o"|"src"|"v}
  ' "$f"
}

profile_set() {  # profile_set путь значение
  python3 - "$1" "$2" <<'PY' 2>/dev/null
import sys,os
path,val=sys.argv[1],sys.argv[2]
f="/etc/aistack/profile.yaml"
d={}
if os.path.exists(f):
    stack=[]
    for line in open(f):
        if not line.strip() or line.startswith("services:") or line.startswith("  - ") or line.startswith("updated:"): continue
        import re
        m=re.match(r'^(\s*)([A-Za-z0-9_]+):\s*(.*)$',line)
        if not m: continue
        ind=len(m.group(1)); k=m.group(2); v=m.group(3).strip().strip('"')
        while stack and stack[-1][0]>=ind: stack.pop()
        cur=d
        for _,kk in stack: cur=cur.setdefault(kk,{})
        if v: cur[k]=v
        else: stack.append((ind,k)); cur.setdefault(k,{})
parts=path.split("."); cur=d
for p in parts[:-1]: cur=cur.setdefault(p,{}) if isinstance(cur.get(p),dict) else cur.setdefault(p,{})
cur[parts[-1]]=val
def dump(o,ind=0):
    out=""
    for k,v in o.items():
        if isinstance(v,dict): out+=" "*ind+f"{k}:\n"+dump(v,ind+2)
        else: out+=" "*ind+f"{k}: {v}\n"
    return out
open(f,"w").write(dump(d))
PY
}

ask_question() {
  local key="$1" type="$2" store="$3" prompt="$4" why="$5" opts="$6" src="$7" val="$8"
  local a
  printf '\n   %s%s%s\n' "$B" "$prompt" "$R"
  [[ -n "$why" ]] && printf '   %sⓘ %s%s\n' "$DIM" "$why" "$R"
  local cur=""
  case "$store" in
    secrets.*) cur=$(keys_get "${store#secrets.}" 2>/dev/null) ;;
    profile.*) cur=$(profile_get "${store#profile.}" 2>/dev/null) ;;
  esac
  [[ -n "$cur" ]] && printf '   %sсейчас: %s%s\n' "$OK" "$cur" "$R"
  hr
  case "$type" in
    choice)
      [[ -n "$opts" ]] && printf '   %sварианты: %s%s\n' "$DIM" "$opts" "$R"
      printf '   %sEnter — пропустить · b — назад · q — выйти%s\n   %s> %s' "$DIM" "$R" "$C2" "$R"
      IFS= read -r a || a="" ;;
    secret)
      printf '   %sb — назад · q — выйти%s\n   %sввод скрыт> %s' "$DIM" "$R" "$C2" "$R"
      IFS= read -rs a; echo ;;
    *)
      printf '   %s> %s' "$C2" "$R"
      IFS= read -r a || a="" ;;
  esac
  [[ "$a" == "b" || "$a" == "B" ]] && return 1
  [[ "$a" == "q" || "$a" == "Q" ]] && return 2
  [[ -z "$a" ]] && return 0
  # пароль restic — сразу в файл 0600 (нужен при восстановлении)
  if [[ "$key" == "restic_password" ]]; then
    printf '%s' "$a" > /etc/aistack/restic-password.txt
    chmod 600 /etc/aistack/restic-password.txt
    printf '   %s✓ пароль сохранён в /etc/aistack/restic-password.txt%s\n' "$OK" "$R"
  fi
  # S3 endpoint — проверяем, что хранилище достижимо
  if [[ "$key" == "s3_endpoint" ]]; then
    if s3_probe "$a"; then
      printf '   %s✓ хранилище отвечает (TCP 443) %s\n' "$OK" "$R"
    else
      printf '   %s✗ хранилище недоступно с этого IP: %s %s\n' "$NO" "$a" "$R"
      printf '   %sⓘ проверьте whitelist IP на стороне провайдера S3%s\n' "$DIM" "$R"
      printf '   всё равно сохранить? (y/n) '; local _ov; IFS= read -r _ov
      [[ "$_ov" == "y" ]] || return 0
    fi
  fi
  case "$store" in
    *domain*)
      if ! [[ "$a" =~ ^[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]]; then
        printf '\n   %s✗ не похоже на домен: %s%s\n   Enter — повторить' "$NO" "$a" "$R"; read -r _; return 0
      fi
      local ip me
      ip=$(getent hosts "$a" 2>/dev/null | awk '{print $1; exit}')
      me=$(timeout 5 curl -s https://api.ipify.org 2>/dev/null)
      if [[ -n "$ip" && -n "$me" && "$ip" != "$me" ]]; then
        printf '\n   %s⚠ домен указывает на %s, а сервер %s%s\n   всё равно сохранить? (y/n) ' "$WARN" "$ip" "$me" "$R"
        local ok; IFS= read -r ok
        [[ "$ok" == "y" || "$ok" == "Y" ]] || return 0
      fi ;;
    *email*)  [[ "$a" =~ ^[^@]+@[^@]+\.[A-Za-z]{2,}$ ]] || { printf '\n   %s✗ не похоже на email: %s%s\n   Enter — повторить' "$NO" "$a" "$R"; read -r _; return 0; } ;;
  esac
  case "$store" in
    secrets.*) keys_set "${store#secrets.}" "$a" >/dev/null 2>&1 || true ;;
    profile.*) profile_set "${store#profile.}" "$a" ;;
  esac
}




EMB_RE='(embed|bge|e5|gte|nomic|mxbai|jina)'
GEN_RE='(dall-e|dalle|flux|sdxl|stable-diffusion|midjourney|imagen|clip)'
VIS_RE='(vl|vision|4o|gemini|claude|llava|pixtral|qwen-vl)'


# ── провайдеры ──────────────────────────────────────────────────────
PROVYAML=/etc/aistack/providers.yaml
prov_used_slots() {   # $1 = provider id -> строки вида "слот: model"
  local pid="$1" slot val
  for slot in model fallbacks utilityModel decisionModel imageModel voiceModel pdfModel embedModel; do
    val=$(profile_get "ai.$slot" 2>/dev/null)
    [[ -z "$val" ]] && continue
    if [[ "$slot" == "fallbacks" ]]; then
      local IFS=','; local f
      for f in $val; do [[ "$f" == "$pid/"* ]] && printf '%s: %s\n' "$slot" "$f"; done
    else
      [[ "$val" == "$pid/"* ]] && printf '%s: %s\n' "$slot" "$val"
    fi
  done
}

prov_models_used() {  # $1 = provider id -> сколько моделей провайдера назначено
  prov_used_slots "$1" | wc -l | tr -d ' '
}


prov_list() {
  # на проде провайдер мог быть добавлен не через меню → providers.yaml нет
  if [[ ! -r "$PROVYAML" ]] && type providers_sync_from_oc >/dev/null 2>&1; then
    providers_sync_from_oc 2>/dev/null || true
  fi
  [[ -r "$PROVYAML" ]] || return 0
  local id ep key nmodels h has
  local tmp; tmp=$(mktemp)
  awk -v OFS='|' '
    /^  - id:/ { if (id != "") print id, e, k; id = $3; e = ""; k = ""; next }
    /^    endpoint:/ { e = $2 }
    /^    key:/ { k = $2 }
    END { if (id != "") print id, e, k }
  ' "$PROVYAML" > "$tmp"
  while IFS='|' read -r id ep key; do
    [[ -n "$id" ]] || continue
    nmodels=0
    h=$(printf '%s' "$ep" | sha1sum | cut -c1-12)
    local _cf="/etc/aistack/model-catalogs/$id.json"
    [[ -r "$_cf" ]] || _cf="/etc/aistack/model-catalogs/$h.json"
    if [[ -r "$_cf" ]]; then
      nmodels=$(python3 -c "
import json
d=json.load(open('$_cf'))
print(len(d.get('models', d.get('data',[]))))" 2>/dev/null || echo 0)
    fi
    has="○"
    [[ -n "$(keys_get "$key" 2>/dev/null)" ]] && has="✓"
    printf '%s|%s|%s|%s|%s\n' "$id" "$ep" "$key" "$has" "$nmodels"
  done < "$tmp"
  rm -f "$tmp"
}
prov_add() { local id="$1" ep="$2" key="$3"; mkdir -p /etc/aistack; touch "$PROVYAML"
  if grep -q "^  - id: $id$" "$PROVYAML"; then
    python3 - "$PROVYAML" "$id" "$ep" <<'PY'
import sys,re
f,i,e=sys.argv[1],sys.argv[2],sys.argv[3]
s=open(f).read()
s=re.sub(r'(  - id: '+re.escape(i)+r'\n    endpoint: ).*', r'\g<1>'+e, s)
open(f,'w').write(s)
PY
  else
    [[ -s "$PROVYAML" ]] || echo "providers:" > "$PROVYAML"
    printf '  - id: %s\n    endpoint: %s\n    key: LLM_%s_KEY\n' "$id" "$ep" "$(up "$id")" >> "$PROVYAML"
  fi
}
prov_del() { local id="$1"; [[ -r "$PROVYAML" ]] || return 0
  python3 - "$PROVYAML" "$id" <<'PY'
import sys,re
f,i=sys.argv[1],sys.argv[2]
s=open(f).read()
s=re.sub(r'  - id: '+re.escape(i)+r'\n(    .*\n)*', '', s)
open(f,'w').write(s)
PY
}
prov_pick_models() {   # $1=id $2=endpoint -> файл со списком моделей
  local id="$1" ep="$2" h catalog a n sel=() rec=()
  h=$(printf '%s' "$ep" | sha1sum | cut -c1-12)
  catalog="/etc/aistack/model-catalogs/$id.json"
  # совместимость со старым именем по sha1
  [[ -r "$catalog" ]] || catalog="/etc/aistack/model-catalogs/$h.json"
  if [[ ! -r "$catalog" ]]; then
    printf '%s' "[]" > "/tmp/models-$id.json"; return 0
  fi
  # рекомендации: первая chat-модель, первая embedding, первая vision
  # bash 3.2: без mapfile — читаем строки в массив через while read
  rec=()
  while IFS= read -r _rl; do [[ -n "$_rl" ]] && rec+=("$_rl"); done < <(python3 - "$catalog" <<'PY'
import json,sys,re
d=json.load(open(sys.argv[1]))
rows=d.get('models') or d.get('data') or (d if isinstance(d,list) else [])
ids=[m.get('id') for m in rows if m.get('id')]
emb=re.compile(r'(embed|bge|e5|gte|nomic|mxbai)',re.I)
vis=re.compile(r'(vl|vision|4o|gemini|claude|llava)',re.I)
gen=re.compile(r'(dall-e|flux|sdxl|stable-diffusion|imagen)',re.I)
chat=[i for i in ids if not emb.search(i) and not gen.search(i)]
embm=[i for i in ids if emb.search(i)]
vism=[i for i in ids if vis.search(i)]
for lst in (chat[:3], vism[:1], embm[:1]):
    for x in lst: print(x)
PY
)
  while :; do
    _clr
    box "Модели провайдера $id" \
      "  В каталоге: $(python3 -c "import json;print(len(json.load(open('$catalog')).get('data',[])))" 2>/dev/null || echo 0) моделей" \
      "" \
      "  1) Загрузить ВСЕ модели в конфиг" \
      "     ⓘ конфиг станет большим, но все модели доступны" \
      "  2) Только рекомендованные (${#rec[@]})" \
      "$(printf '     · %s\n' "${rec[@]}" | head -5)" \
      "  3) Выбрать вручную" \
      "  4) Не загружать сейчас (провайдер будет черновиком)" \
      "" "  0) Назад"
    ask_num "Выбор [0-4]: " || continue
    a="$REPLY"
    case "$a" in
      0) return 1 ;;
      1) python3 -c "
import json
d=json.load(open('$catalog'))
rows=d.get('data', d if isinstance(d,list) else [])
print(json.dumps([m['id'] for m in rows if m.get('id')]))
" > "/tmp/models-$id.json"; return 0 ;;
      2) printf '%s\n' "${rec[@]}" | python3 -c "
import sys,json
print(json.dumps([l.strip() for l in sys.stdin if l.strip()]))
" > "/tmp/models-$id.json"; return 0 ;;
      3) break ;;
      4) printf '[]' > "/tmp/models-$id.json"; return 0 ;;
    esac
  done
  # ручной выбор
  local lines=() ids=()
  while IFS= read -r a; do ids+=("$a"); done < <(python3 -c "
import json
d=json.load(open('$catalog'))
print('\n'.join(m['id'] for m in d.get('data',[]) if m.get('id')))
")
  local q="" w ok mid
  while :; do
    _clr
    lines=("  поиск: ${q:-*} · номера через пробел · Enter — готово" "")
    n=0; sel=()
    for mid in "${ids[@]}"; do
      ok=1; for w in $q; do [[ "$(lo "$mid")" == *"$(lo "$w")"* ]] || { ok=0; break; }; done
      (( ok )) || continue
      n=$((n+1)); (( n > 20 )) && continue
      lines+=("  $(printf '%2d' $n)) $mid")
    done
    lines+=("" "  найдено: $n")
    box "Выберите модели (ввод номеров: 1 3 5)" "${lines[@]}"
    IFS= read -r a
    case "$a" in
      "") break ;;
      "*") q=""; continue ;;
    esac
    if [[ "$a" =~ ^[0-9\ ]+$ ]]; then
      local nn=0
      for mid in "${ids[@]}"; do
        ok=1; for w in $q; do [[ "$(lo "$mid")" == *"$(lo "$w")"* ]] || { ok=0; break; }; done
        (( ok )) || continue; nn=$((nn+1)); sel+=("$nn:$mid")
      done
      printf '%s\n' "${sel[@]}" > "/tmp/models-$id.json"
      break
    fi
    q="$a"
  done
  # sel содержит "номер:модель" — оставим только модели
  printf '%s\n' "${sel[@]}" | sed 's/^[0-9]*://' | python3 -c "
import sys,json
print(json.dumps([l.strip() for l in sys.stdin if l.strip()]))
" > "/tmp/models-$id.json"
  return 0
}


materialize() { local id="$1" ep="$2"; local k; k=$(keys_get "LLM_$(up "$id")_KEY" 2>/dev/null)
  # ключ передаётся в имя, указанное в providers.yaml (по умолчанию LLM_<ID>_KEY)
  local keyname; keyname=$(awk -v p="$id" '$0 ~ "- id: "p"$"{f=1} f&&/key:/{print $2;exit}' "$PROVYAML" 2>/dev/null)
  keyname=${keyname:-LLM_$(up "$id")_KEY}
  [[ -n "$k" && -n "$ep" ]] || { echo "   ${WARN}нет ключа для $id${R}"; return 1; }
  # дублируем в secret store — это OFFLINE-операция, gateway нужно остановить
  local ocb; ocb=$(command -v openclaw 2>/dev/null || echo /opt/openclaw/bin/openclaw)
  local u; u=$(id -u openclaw 2>/dev/null || echo 1000)
  local store_ok=0
  _oc_store_set() {
    printf '%s' "$k" | runuser -u openclaw -- env HOME=/home/openclaw \
      XDG_RUNTIME_DIR=/run/user/$u PATH="/opt/openclaw/bin:/opt/openclaw/tools/node/bin:/usr/local/bin:/usr/bin:/bin" \
      "$ocb" secrets store set "$keyname" --kind secret >/dev/null 2>&1
  }
  # 1) попытка на живом gateway
  _oc_store_set && store_ok=1
  # 2) если не вышло — стоп gateway, запись, старт
  if (( store_ok == 0 )); then
    runuser -u openclaw -- env XDG_RUNTIME_DIR=/run/user/$u systemctl --user stop openclaw-gateway >>"$ST/engine.log" 2>&1 || true
    sleep 3
    _oc_store_set && store_ok=1
    runuser -u openclaw -- env XDG_RUNTIME_DIR=/run/user/$u systemctl --user start openclaw-gateway >>"$ST/engine.log" 2>&1 || true
  fi
  if (( store_ok == 0 )); then
    echo "   ${WARN}⚠ не удалось записать секрет $keyname в store${R}"
    return 1
  fi
  # модели: список из файла (если задан) или пустой
  local models="[]" mfile="${3:-}"
  if [[ -n "$mfile" && -r "$mfile" ]]; then
    # reasoning:true обязателен (иначе размышления склеиваются с ответом),
    # а агрегаторам (RouterAI/OpenRouter) нужен ещё chat_template_kwargs —
    # верхнеуровневый enable_thinking они игнорируют.
    # Yandex AI Studio: id модели = gpt://<folder>/<model>
    local _fld=""
    if [[ -r "$ROOT/providers.d/$id.json" ]] && grep -q '"requiresFolderId"' "$ROOT/providers.d/$id.json" 2>/dev/null; then
      _fld=$(yaml_val /etc/aistack/profile.yaml yandex_folder_id 2>/dev/null || true)
    fi
    models=$(python3 - "$mfile" "$ep" "$_fld" <<'PYMOD'
import json,sys
try:
    ids=json.load(open(sys.argv[1]))
except Exception:
    ids=[]
folder = sys.argv[3] if len(sys.argv) > 3 else ""
def full(i):
    if not folder: return i
    if i.startswith(('gpt://','emb://')): return i
    emb = any(x in i.lower() for x in ('embed','bge','rerank'))
    return ('emb://' if emb else 'gpt://') + folder + '/' + i
base=sys.argv[2]
out=[]
for i in ids:
    mid=full(i)
    m={'id':mid,'name':mid}
    # reasoning:true нужен, иначе размышления склеиваются с ответом.
    # params НЕ ставим: проверено, что они не доходят до API.
    # Размышления отключаются через --thinking off (cron) / /think off.
    if not any(x in i.lower() for x in ('embed','bge','rerank')):
        m['reasoning']=True
    out.append(m)
print(json.dumps(out,ensure_ascii=False))
PYMOD
)
  fi
  cat > /tmp/prov.patch.json <<JSON
{"models":{"providers":{"$id":{"name":"$id","baseUrl":"$ep","auth":"api-key","apiKey":{"source":"store","provider":"store","id":"$keyname"},"models":$models}}}}
JSON
  oc config patch --file /tmp/prov.patch.json --dry-run >>"$ST/engine.log" 2>&1 \
    && oc config patch --file /tmp/prov.patch.json >>"$ST/engine.log" 2>&1 && return 0
  return 1
}

menu_providers() {
  local a id ep k n lines
  while :; do
    lines=("  СВОИ"); n=0
    while IFS='|' read -r id ep k has nm; do
      [[ -n "$id" ]] || continue
      n=$((n+1))
      local used_txt=""
      used_txt=$(prov_used_slots "$id" 2>/dev/null | awk -F': ' '{printf "%s, ", $1}' | sed 's/, $//')
      lines+=("   $(printf '%2d' $n)) $(printf '%-12s' "$id") $has ключ · ${nm:-0} моделей")
      lines+=("        $ep")
      [[ -n "$used_txt" ]] && lines+=("        используется в: $used_txt")
    done < <(prov_list)
    (( n == 0 )) && lines+=("   пока нет своих провайдеров")
    lines+=("" "  ВСТРОЕННЫЕ (OpenClaw)" "   Groq · Anthropic · OpenAI · Google · OpenRouter · GitHub Copilot" "   ⓘ подключить ключом здесь или входом в интерфейсе OpenClaw" "" "  a) добавить свой   b) подключить встроенный" "  d) удалить         c) обновить каталог" "  0) Назад")
    _clr
    box "Провайдеры" "${lines[@]}"
    printf '%s> %s' "$C2" "$R"
    IFS= read -r a || return 0
    case "$a" in
      ""|0) return 0 ;;
      a|A) printf '\n   id провайдера (латиницей, напр. tw): '; IFS= read -r id
           [[ -z "$id" ]] && continue
           printf '   endpoint (https://…/v1): '; IFS= read -r ep
           # провайдеры, которым нужен folder id (Yandex AI Studio):
           # модели адресуются gpt://<folder>/<model>, folder влияет на биллинг
           local _pf="$ROOT/providers.d/$id.json" _folder=""
           if [[ -r "$_pf" ]] && grep -q '"requiresFolderId"' "$_pf" 2>/dev/null; then
             local _pk _pp _pw
             _pk=$(python3 -c "import json;print(json.load(open('$_pf'))['requiresFolderId']['key'])" 2>/dev/null)
             _pp=$(python3 -c "import json;print(json.load(open('$_pf'))['requiresFolderId']['prompt'])" 2>/dev/null)
             _pw=$(python3 -c "import json;print(json.load(open('$_pf'))['requiresFolderId'].get('why',''))" 2>/dev/null)
             _clr; box "Folder ID" "  ${_pw}" ""
             printf '   %s: ' "${_pp:-Folder ID}"
             IFS= read -r _folder
             if [[ -z "$_folder" ]]; then
               echo "   ${WARN}без folder id провайдер работать не будет${R}"; continue
             fi
             # сохраняем в профиль
             if [[ -f /etc/aistack/profile.yaml ]]; then
               if grep -q "^  ${_pk}:" /etc/aistack/profile.yaml 2>/dev/null; then
                 sed -i.bak "s|^  ${_pk}:.*|  ${_pk}: ${_folder}|" /etc/aistack/profile.yaml
                 rm -f /etc/aistack/profile.yaml.bak
               else
                 printf '  %s: %s\n' "$_pk" "$_folder" >> /etc/aistack/profile.yaml
               fi
             else
               mkdir -p /etc/aistack
               printf 'server:\n  user_tz: Europe/Moscow\n  %s: %s\n' "$_pk" "$_folder" > /etc/aistack/profile.yaml
             fi
             echo "   ${OK}✓ folder id сохранён${R}"
           fi
           printf '   API-ключ (скрыто): '; IFS= read -rs k; echo
           if [[ -z "$k" ]]; then echo "   ${WARN}без ключа провайдер останется черновиком${R}"; continue; fi
           keys_set "LLM_$(up "$id")_KEY" "$k" >/dev/null 2>&1
           prov_add "$id" "$ep" "$k"
           # скачиваем каталог моделей
           code=$(timeout 20 curl -s -o "/tmp/cat-$id.json" -w '%{http_code}' -H "Authorization: Bearer $k" "${ep%/}/models" 2>/dev/null)
           if [[ "$code" == "200" ]]; then
             mkdir -p /etc/aistack/model-catalogs
             # каталог храним как <provider>.json с обрезанными полями (TTL 24ч)
             if type catalog_save >/dev/null 2>&1; then
               catalog_save "$id" "/tmp/cat-$id.json"
             else
               cp "/tmp/cat-$id.json" "/etc/aistack/model-catalogs/$id.json"
             fi
           fi
           if prov_pick_models "$id" "$ep"; then
             if materialize "$id" "$ep" "/tmp/models-$id.json"; then
               echo "   ${OK}✓ провайдер записан в OpenClaw${R}"
             else
               echo "   ${WARN}⚠ не удалось записать — см. лог${R}"
             fi
           else
             prov_add "$id" "$ep" "$k"
             echo "   ${WARN}провайдер сохранён как черновик (без моделей)${R}"
           fi
           sleep 2 ;;
      b|B) clear; box "Встроенные провайдеры OpenClaw (файл в providers.d не нужен)" \
             "  1) OpenAI          6) OpenRouter" \
             "  2) Anthropic       7) xAI (Grok)" \
             "  3) Google          8) DeepSeek" \
             "  4) Groq            9) Moonshot (Kimi)" \
             "  5) Ollama         10) Z.AI (GLM)" \
             "" "  0) Назад"
           ask_num "Выбор: " || continue
           case "$REPLY" in
             1) id=openai ;; 2) id=anthropic ;; 3) id=google ;; 4) id=groq ;;
             5) id=ollama ;; 6) id=openrouter ;; 7) id=xai ;; 8) id=deepseek ;;
             9) id=moonshot ;; 10) id=zai ;; *) continue ;;
           esac
           _clr; box "Подключение: $id" "  1) API-ключ" "  2) Вход через OpenClaw (OAuth)"
           ask_num "Выбор: " || continue
           if [[ "$REPLY" == "2" ]]; then
             _clr; box "Вход: $id" "  запускаю openclaw models auth login…"
             oc models auth login "$id" || echo "   вход не завершён"
             pause
           else
             printf '   API-ключ (скрыто): '; IFS= read -rs k; echo
             [[ -n "$k" ]] && keys_set "LLM_$(up "$id")_KEY" "$k" >/dev/null 2>&1 && echo "   ✓ ключ сохранён"
             sleep 1
           fi ;;
      d|D) clear; box "Удаление провайдера" "  id провайдера (пусто — отмена):"
           IFS= read -r id
           [[ -z "$id" ]] && continue
           local used; used=$(prov_models_used "$id")
           if (( used > 0 )); then
             _clr
             box "Нельзя удалить: $id" \
               "  Модели этого провайдера назначены на слоты:" \
               "$(prov_used_slots "$id" | sed 's/^/    · /')" \
               "" \
               "  Сначала переназначьте эти слоты на другого провайдера."
             pause
             continue
           fi
           local nmod; nmod=$(prov_list | awk -F'|' -v p="$id" '$1==p{print $5}')
           _clr
           box "Удалить провайдера $id?" \
             "  Моделей в каталоге: ${nmod:-0}" \
             "  Слоты не используют его модели — удаление безопасно" "" \
             "  Введите YES для подтверждения:"
           IFS= read -r a
           [[ "$a" != "YES" ]] && continue
           prov_del "$id"
           keys_unset "LLM_$(up "$id")_KEY" 2>/dev/null || true
           oc secrets store rm "LLM_$(up "$id")_KEY" >/dev/null 2>&1 || true
           oc config unset "models.providers.$id" >>"$ST/engine.log" 2>&1 || true
           echo "   ✓ удалён: $id"; pause ;;
      c|C) echo "   обновление каталогов — в карточке провайдера"; sleep 1 ;;
    esac
  done
}


SLOTS="model imageModel voiceModel embedModel fallbacks utilityModel decisionModel imageGenModel pdfModel"
SLOT_MAIN_COUNT=4
slot_title() { case "$1" in
  model) echo "Основная модель (обязательно)";;
  fallbacks) echo "Резервные модели (fallbacks)";;
  utilityModel) echo "Вспомогательная (дешёвая)";;
  decisionModel) echo "Модель принятия решений";;
  imageModel) echo "Распознавание картинок";;
  imageGenModel) echo "Генерация картинок";;
  voiceModel) echo "Голос: распознавание (STT)";;
  pdfModel) echo "PDF-документы";;
  embedModel) echo "Модель эмбеддингов (память)";;
esac; }

all_models() {
  # каждый каталог привязан к endpoint; id провайдера берём из providers.yaml
  local f ep pid h
  while IFS='|' read -r pid ep _k _has _nm; do
    [[ -n "$pid" && -n "$ep" ]] || continue
    f=$(catalog_find "$pid" "$ep" 2>/dev/null) || continue
    [[ -r "$f" ]] || continue
    python3 - "$f" "$pid" <<'PY' 2>/dev/null
import json,sys
d=json.load(open(sys.argv[1])); pid=sys.argv[2]
rows=d.get('data', d if isinstance(d,list) else [])
for m in rows:
    i=m.get('id') or m.get('name')
    # алиасы RouterAI с ведущей ~ для OpenClaw бесполезны (он срезает ~ → 400)
    if i and not str(i).startswith('~'): print(f"{pid}/{i}")
PY
  done < <(prov_list)
}


apply_slots() {
  local m f u d im ig v p e
  m=$(profile_get ai.model 2>/dev/null); f=$(profile_get ai.fallbacks 2>/dev/null)
  u=$(profile_get ai.utilityModel 2>/dev/null); d=$(profile_get ai.decisionModel 2>/dev/null)
  im=$(profile_get ai.imageModel 2>/dev/null); ig=$(profile_get ai.imageGenModel 2>/dev/null)
  v=$(profile_get ai.voiceModel 2>/dev/null); p=$(profile_get ai.pdfModel 2>/dev/null)
  [[ -z "$m" ]] && return 0
  # алиасы RouterAI (~...) → канонические ID; модель должна быть объявлена
  m=$(models_resolve_ref "$m" 2>/dev/null || printf '%s' "$m")
  if [[ -n "$f" ]]; then
    local _f2="" _one
    for _one in ${f//,/ }; do
      _f2="${_f2:+$_f2,}$(models_resolve_ref "$_one" 2>/dev/null || printf '%s' "$_one")"
    done
    f="$_f2"
  fi
  models_ensure_ref "$m" >/dev/null 2>&1 || true
  if [[ -n "$f" ]]; then
    local _one
    for _one in ${f//,/ }; do models_ensure_ref "$_one" >/dev/null 2>&1 || true; done
  fi
  python3 - "$m" "$f" "$u" "$d" "$im" "$ig" "$v" "$p" <<'PY' > /tmp/slots.patch.json 2>/dev/null
import json,sys
m,f,u,d,im,ig,v,p=sys.argv[1:9]
def slot(x):
    if not x: return None
    parts=[y for y in x.split(",") if y]
    return parts[0] if len(parts)==1 else {"primary":parts[0],"fallbacks":parts[1:]}
out={}
if m: out["model"]=slot(f if False else m) if not f else {"primary":m,"fallbacks":[y for y in f.split(",") if y]}
if u: out["utilityModel"]=u
if d: out["decisionModel"]=d
if im: out["imageModel"]=im
if ig: out["mediaModels"]={"image":ig}
if v: out["voiceModel"]=v
if p: out["pdfModel"]=p
json.dump({"agents":{"defaults":out}},open(1,"w"),ensure_ascii=False)
PY
  oc config patch --file /tmp/slots.patch.json --dry-run >>"$ST/engine.log" 2>&1 \
    && oc config patch --file /tmp/slots.patch.json >>"$ST/engine.log" 2>&1 \
    || return 1
  # сессии с закреплённой моделью (modelOverrideSource) — сбрасываем,
  # иначе после смены default они продолжат ходить в старую модель
  models_clear_session_overrides >/dev/null 2>&1 || true
  return 0
}
prov_of_model() {   # $1=tw/model -> id провайдера
  printf '%s' "${1%%/*}"
}
prov_endpoint() {   # $1=id -> endpoint
  awk -v p="$1" '$0 ~ "- id: "p"$"{f=1} f&&/endpoint:/{print $2;exit}' /etc/aistack/providers.yaml 2>/dev/null
}
prov_keyname() {    # $1=id -> имя секрета
  awk -v p="$1" '$0 ~ "- id: "p"$"{f=1} f&&/key:/{print $2;exit}' /etc/aistack/providers.yaml 2>/dev/null
}


embed_mode_menu() {
  local a cur cloud_model local_model
  cur=$(profile_get ai.embed_mode 2>/dev/null)
  while :; do
    _clr
    box "Память агента: где хранить векторы" \
      "  сейчас: ${cur:-не выбрано}" \
      "" \
      "  1) Только облако" \
      "     эмбеддинги у провайдера (например Timeweb bge-m3)" \
      "     ⓘ нужен ключ провайдера; при сбое память перестанет работать" \
      "" \
      "  2) Облако + локальный резерв (Ollama)" \
      "     основной — облачный, резерв — nomic-embed-text на сервере" \
      "     ⓘ надёжнее: если облако недоступно, память продолжит работать" \
      "" \
      "  3) Только локально (Ollama)" \
      "     всё на сервере, без ключей и интернета" \
      "" \
      "  0) Назад"
    ask_num "Выбор [0-3]: " || continue
    a="$REPLY"
    case "$a" in 0) return 0 ;; 1|2|3) ;; *) continue ;; esac

    cloud_model=$(profile_get ai.embedModel 2>/dev/null)
    local_model=$(profile_get ai.embed_local 2>/dev/null)
    [[ -z "$local_model" ]] && local_model="nomic-embed-text"
    local ep
    ep=$(profile_get ai.embed_provider 2>/dev/null)

    if [[ "$a" == "1" || "$a" == "2" ]]; then
      if [[ -z "$cloud_model" || "$cloud_model" == ollama/* ]]; then
        echo "   ${WARN}сначала выберите ОБЛАЧНУЮ модель эмбеддингов в слоте 4${R}"
        pause; return 0
      fi
      # модель должна быть эмбеддингом, а не чатом
      case "$(lo "$cloud_model")" in
        *bge*|*embed*|*e5*|*gte*|*nomic*|*mxbai*|*jina*) : ;;
        *) echo "   ${NO}✗ «$cloud_model» не похожа на модель эмбеддингов${R}"
           echo "   ${DIM}нужна модель с bge/embed/e5/gte/nomic в имени${R}"
           echo "   ${DIM}например: tw/timeweb/bge-m3${R}"
           pause; return 0 ;;
      esac
    fi

    if [[ "$a" == "2" || "$a" == "3" ]]; then
      if ! command -v ollama >/dev/null 2>&1; then
        echo "   ${WARN}Ollama не установлена — добавлю сервис в очередь${R}"
        add_with_deps ollama 2>/dev/null || true
        printf 'ollama\n' >> "$ST/queue" 2>/dev/null || true
      fi
    fi

    case "$a" in
      1) profile_set ai.embed_mode "cloud"
         local _pid _pep _pkey
         _pid=$(prov_of_model "$cloud_model")
         _pep=$(prov_endpoint "$_pid"); _pkey=$(prov_keyname "$_pid")
         printf '{"memory":{"search":{"enabled":true,"provider":"openai-compatible","model":"%s","fallback":"none","remote":{"baseUrl":"%s","apiKey":{"source":"store","provider":"store","id":"%s"}}}}}' \
           "${cloud_model#*/}" "$_pep" "$_pkey" > /tmp/emb.json ;;
      2) profile_set ai.embed_mode "cloud+local"
         profile_set ai.embed_local "$local_model"
         local _pid2 _pep2 _pkey2
         _pid2=$(prov_of_model "$cloud_model")
         _pep2=$(prov_endpoint "$_pid2"); _pkey2=$(prov_keyname "$_pid2")
         printf '{"memory":{"search":{"enabled":true,"provider":"openai-compatible","model":"%s","fallback":"ollama","remote":{"baseUrl":"%s","apiKey":{"source":"store","provider":"store","id":"%s"}}}}}' \
           "${cloud_model#*/}" "$_pep2" "$_pkey2" > /tmp/emb.json
         printf '{"models":{"providers":{"ollama":{"name":"Ollama","baseUrl":"http://127.0.0.1:11434/v1","auth":"api-key","apiKey":"ollama","models":[{"id":"%s","name":"%s"}]}}}}' \
           "$local_model" "$local_model" > /tmp/ol.json
         oc config patch --file /tmp/ol.json --dry-run >>"$ST/engine.log" 2>&1 \
           && oc config patch --file /tmp/ol.json >>"$ST/engine.log" 2>&1 || true ;;
      3) profile_set ai.embed_mode "local"
         profile_set ai.embed_local "$local_model"
         printf '{"memory":{"search":{"enabled":true,"provider":"ollama","model":"%s","fallback":"none","remote":{"baseUrl":"http://127.0.0.1:11434/v1"}}}}' "$local_model" > /tmp/emb.json ;;
    esac

    if python3 -c "import json;json.load(open('/tmp/emb.json'))" 2>/dev/null \
       && oc config patch --file /tmp/emb.json --dry-run >>"$ST/engine.log" 2>&1 \
       && oc config patch --file /tmp/emb.json >>"$ST/engine.log" 2>&1; then
      cur=$(profile_get ai.embed_mode 2>/dev/null)
      echo "   ${OK}✓ режим памяти: $cur${R}"
      printf '   пересобрать индекс сейчас? (y/n) '; IFS= read -r a
      if [[ "$a" == "y" ]]; then
        if oc_memory_index_offline; then echo "   ${OK}✓ индекс пересобран${R}"
        else echo "   ${WARN}⚠ индекс не пересобран — см. лог${R}"; fi
      fi
    else
      echo "   ${WARN}⚠ конфиг не применён — см. лог${R}"
    fi
    pause
    return 0
  done
}


sync_profile_from_oc() {
  # подтягивает назначения моделей из конфига OpenClaw в profile.yaml
  local cfg="$OC_JSON"
  [[ -r "$cfg" ]] || return 0
  command -v oc >/dev/null 2>&1 || return 0
  local j
  j=$(runuser -u openclaw -- env HOME=/home/openclaw PATH=/opt/openclaw/bin:/opt/openclaw/tools/node/bin:/usr/local/bin:/usr/bin:/bin \
      python3 - "$cfg" <<'PY' 2>/dev/null
import json,sys
d=json.load(open(sys.argv[1]))
a=d.get("agents",{}).get("defaults",{})
def val(x):
    if isinstance(x,dict): return x.get("primary","")
    return x or ""
m=val(a.get("model"))
fb=a.get("model",{})
fbs=fb.get("fallbacks",[]) if isinstance(fb,dict) else []
print("model|"+m)
print("fallbacks|"+",".join(fbs))
for k in ("utilityModel","decisionModel","imageModel","voiceModel","pdfModel"):
    print(k+"|"+val(a.get(k)))
print("embedModel|"+val(d.get("memory",{}).get("search",{}).get("model")))
PY
)
  local slot v
  while IFS='|' read -r slot v; do
    [[ -n "$v" ]] && profile_set "ai.$slot" "$v" 2>/dev/null || true
  done <<< "$j"
}


menu_slots() {
  local a slot ids=() q="" n mid w ok cur
  sync_profile_from_oc
  while :; do
    _clr
    local lines=("  номер — назначить · 0) Назад")
    n=0
    for slot in $SLOTS; do
      n=$((n+1))
      (( n == SLOT_MAIN_COUNT + 1 )) && { lines+=(""); lines+=("  Дополнительно (необязательно)"); }
      cur=$(profile_get "ai.$slot" 2>/dev/null)
      if [[ -n "$cur" ]]; then lines+=("  ✓ $(printf '%2d' $n)) $(slot_title "$slot")  —  $cur")
      else lines+=("  ○ $(printf '%2d' $n)) $(slot_title "$slot")"); fi
    done
    lines+=("" "  ? — пояснения слотов · c) обновить каталог")
    box "Модели по назначениям" "${lines[@]}"
    printf '%s> %s' "$C2" "$R"
    IFS= read -r a || return 0
    [[ -z "$a" || "$a" == "0" ]] && return 0
    if [[ "$a" == "?" ]]; then
      _clr
      box "Что значит каждый слот" \
        "  Основная       — с ней агент отвечает в чате. Обязательна." \
        "  Резервные      — включаются, если основная недоступна." \
        "  Вспомогательная — дешёвая для служебного. НЕ обязательна." \
        "  Решения        — почти никогда не нужна. НЕ обязательна." \
        "  Распознавание картинок — читает присланные изображения." \
        "  Генерация картинок     — создаёт изображения по описанию." \
        "  Голос (STT)    — превращает речь в текст." \
        "  PDF            — если не задана, берётся распознавание картинок." \
        "  Эмбеддинги     — память; смена модели требует переиндексации."
      printf '%s╚%s╝%s\n\n   Enter — назад' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
      read -r _; continue
    fi
    if [[ "$a" == "c" ]]; then
      echo "   обновляю каталоги моделей…"
      catalog_refresh_all 2>&1 | tail -6
      sleep 1; continue
    fi
    [[ "$a" =~ ^[0-9]+$ ]] || continue
    slot=$(echo $SLOTS | cut -d' ' -f"$a")
    [[ -n "$slot" ]] || continue
    ids=(); while IFS= read -r _ml; do [[ -n "$_ml" ]] && ids+=("$_ml"); done < <(all_models)
    if (( ${#ids[@]} == 0 )); then
      echo "   ${WARN}каталогов нет — сначала подключите провайдера и скачайте каталог${R}"; sleep 2; continue
    fi
    # для слота эмбеддингов оставляем только embedding-модели
    if [[ "$slot" == "embedModel" ]]; then
      local _emb=() _m
      for _m in "${ids[@]}"; do
        case "$(lo "$_m")" in
          *bge*|*embed*|*e5/*|*gte*|*nomic*|*mxbai*|*jina*) _emb+=("$_m") ;;
        esac
      done
      if (( ${#_emb[@]} > 0 )); then ids=("${_emb[@]}")
      else echo "   ${WARN}в каталоге нет моделей эмбеддингов${R}"; sleep 2; fi
    fi
    q=""
    while :; do
      _clr
      printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
      row "$(slot_title "$slot")" "$B"
      row "каталог: все провайдеры, где введён ключ · поиск по названию" "$DIM"
      row "поиск: ${q:-*} · 0) ввести вручную · 9) не задавать" "$DIM"; hr
      n=0
      # рекомендации только из реально доступных моделей, первыми, без дублей
      local recs="" _r _mid _seen=""
      local _all=()
      for _r in $(sed -n '/^recommended:/,$p' "$ROOT/presets/recommended-models.yaml" 2>/dev/null | sed -n 's/^[[:space:]]*-[[:space:]]*\([A-Za-z0-9_.-]*\/[^[:space:]]*\).*/\1/p'); do
        for _mid in "${ids[@]}"; do
          if [[ "$_mid" == "$_r" || "$_mid" == */"${_r#*/}" ]]; then
            [[ " $recs " == *" $_mid "* ]] || recs+="$_mid "
          fi
        done
      done
      # порядок: рекомендации, затем остальное (без дублей)
      local _ordered=()
      for _mid in $recs; do _ordered+=("$_mid"); _seen+=" $_mid"; done
      for _mid in "${ids[@]}"; do
        [[ "$_seen" == *" $_mid "* ]] && continue
        _ordered+=("$_mid"); _seen+=" $_mid"
      done
      for mid in "${_ordered[@]}"; do
        ok=1; for w in $q; do [[ "$(lo "$mid")" == *"$(lo "$w")"* ]] || { ok=0; break; }; done
        (( ok )) || continue
        n=$((n+1)); (( n > 15 )) && continue
        if [[ " $recs " == *" $mid "* ]]; then row "  $(printf '%2d' $n)) ★ $mid"; continue; fi
        local base="${mid#*/}" dup
        dup=$(printf '%s\n' "${ids[@]}" | awk -F/ -v b="$base" '$NF==b' | wc -l)
        if (( dup > 1 )); then row "  $(printf '%2d' $n)) $mid  [${dup} провайдера]" "$DIM"
        else row "  $(printf '%2d' $n)) $mid"; fi
      done
      row "найдено: $n из ${#_ordered[@]}" "$DIM"
      printf '%s╚%s╝%s\n\n   %s> %s' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R" "$C2" "$R"
      IFS= read -r a || break
      [[ -z "$a" ]] && break
      [[ "$a" == "*" ]] && { q=""; continue; }
      if [[ "$a" == "9" ]]; then profile_set "ai.$slot" ""; break; fi
      if [[ "$a" == "0" ]]; then printf '   модель: '; IFS= read -r mid
        [[ -n "$mid" ]] && profile_set "ai.$slot" "$mid"; break; fi
      if [[ "$a" =~ ^[0-9]+$ ]]; then
        n=0
        # перебираем _ordered — тот же список, что показан на экране
        for mid in "${_ordered[@]}"; do
          ok=1; for w in $q; do [[ "$(lo "$mid")" == *"$(lo "$w")"* ]] || { ok=0; break; }; done
          (( ok )) || continue; n=$((n+1))
          if (( n==a )); then
            if [[ "$slot" == "fallbacks" ]]; then
              local oldf; oldf=$(profile_get ai.fallbacks 2>/dev/null)
              profile_set ai.fallbacks "${oldf:+$oldf,}$mid"
            else
              profile_set "ai.$slot" "$mid"
            fi
            break
          fi
        done
        break
      fi
      q="$a"
    done
    apply_slots && echo "   ${OK}✓ применено в конфиг OpenClaw${R}" || echo "   ${WARN}⚠ не применено — см. лог${R}"
    if [[ "$slot" == "embedModel" ]]; then
      embed_mode_menu
      return 0
    fi
  done
}

provider_setup() {
  local ep key code ids=() mid a q="" n i mname
  local purpose="${1:-chat}"
  _clr
  box "Провайдер AI · шаг 1 из 4" \
    "  Адрес провайдера" \
    "  ⓘ URL API моделей, обычно заканчивается на /v1" \
    "  сейчас: $(keys_get LLM_ENDPOINT 2>/dev/null || echo —)"
  printf '%s> %s' "$C2" "$R"
  IFS= read -r ep; ep="${ep%/}"
  [[ -z "$ep" ]] && return 1
  keys_set LLM_ENDPOINT "$ep" >/dev/null 2>&1
  profile_set ai.embed_base "$ep" 2>/dev/null || true

  # проверка доступности endpoint
  code=$(timeout 10 curl -s -o /dev/null -w '%{http_code}' "$ep/models" 2>/dev/null)
  if [[ "$code" == "000" ]]; then
    printf '\n   %s✗ endpoint недоступен (нет ответа)%s\n   Enter — повторить' "$NO" "$R"; read -r _; return 1
  fi
  printf '\n   %s✓ endpoint отвечает (HTTP %s)%s\n' "$OK" "$code" "$R"

  # ключ
  printf '\n   API-ключ (ввод скрыт): '
  IFS= read -rs key; echo
  if [[ -z "$key" ]]; then
    printf '   %sпропущено — модели спросим позже%s\n' "$WARN" "$R"; sleep 1; return 0
  fi
  keys_set LLM_API_KEY "$key" >/dev/null 2>&1

  code=$(timeout 15 curl -s -o /tmp/oc-models.json -w '%{http_code}' \
           -H "Authorization: Bearer $key" "$ep/models" 2>/dev/null)
  if [[ "$code" == "200" ]]; then
    mkdir -p /etc/aistack/model-catalogs
    local h; h=$(printf '%s' "$ep" | sha1sum | cut -c1-12)
    cp /tmp/oc-models.json "/etc/aistack/model-catalogs/$h.json"
    ids=(); while IFS= read -r _ml; do [[ -n "$_ml" ]] && ids+=("$_ml"); done < <(python3 -c "
import json;d=json.load(open('/tmp/oc-models.json'));rows=d.get('data',d if isinstance(d,list) else [])
print('\n'.join([m.get('id','') for m in rows if m.get('id')]))" 2>/dev/null)
    if (( ${#ids[@]} == 0 )); then
      printf '   %s⚠ провайдер вернул пустой список моделей%s\n' "$WARN" "$R"
      printf '   введите имя модели вручную: '
      IFS= read -r mname
      [[ -z "$mname" ]] && return 0
      ids=("$mname")
    else
      printf '   %s✓ ключ верный, моделей: %s%s\n' "$OK" "${#ids[@]}" "$R"
    fi
  else
    printf '   %s⚠ список моделей не получен (HTTP %s)%s\n' "$WARN" "$code" "$R"
    printf '   введите имя модели вручную: '
    IFS= read -r mname
    [[ -z "$mname" ]] && return 0
    ids=("$mname")
  fi

  # выбор основной модели
  while :; do
    _clr
    local mlines=("  Основная модель агента")
    mlines+=("")
    mlines+=("  поиск: ${q:-*}   (слова через пробел, * — сброс)" "  0) ввести имя модели вручную")
    n=0; local w ok shown=0 tag
    for mid in "${ids[@]}"; do
      ok=1
      for w in $q; do
        [[ "$(lo "$mid")" == *"$(lo "$w")"* ]] || { ok=0; break; }
      done
      (( ok )) || continue
      # для чата скрываем чистые эмбеддинги; для эмбеддингов — только они
      case "$purpose" in
        chat)  [[ "$(lo "$mid")" =~ $EMB_RE || "$(lo "$mid")" =~ $GEN_RE ]] && continue ;;
        embed) [[ "$(lo "$mid")" =~ $EMB_RE ]] || continue ;;
        vision) [[ "$(lo "$mid")" =~ $VIS_RE ]] || continue ;;
      esac
      n=$((n+1))
      (( n > 20 )) && continue          # ограничение вывода
      tag=""
      if [[ "$(lo "$mid")" =~ $EMB_RE ]]; then tag=" ${C2}[E]${R}"
      elif [[ "$(lo "$mid")" =~ $GEN_RE ]]; then tag=" ${NO}[G]${R}"
      elif [[ "$(lo "$mid")" =~ $VIS_RE ]]; then tag=" ${WARN}[V]${R}"
      fi
      mlines+=("  $(printf '%2d' $n)) $mid$tag")
      shown=$((shown+1))
    done
    mlines+=("  найдено: $n из ${#ids[@]}")
    [[ $n == 0 ]] && mlines+=("  ничего не найдено — * для сброса")
    box "Провайдер AI · шаг 3 из 4 · модель" "${mlines[@]}"
    printf '%s> %s' "$C2" "$R"
    IFS= read -r a || return 0
    [[ -z "$a" ]] && return 0
    [[ "$a" == "*" ]] && { q=""; continue; }
    if [[ "$a" == "0" ]]; then
      printf '\n   имя модели: '; IFS= read -r mname
      [[ -n "$mname" ]] && { MODELS_PRIMARY="$mname"; break; }
      continue
    fi
    if [[ "$a" =~ ^[0-9]+$ ]] && (( a>=1 && a<=n )); then
      n=0
      # перебираем ids с тем же фильтром, что и показ выше
      for mid in "${ids[@]}"; do
        ok=1; for w in $q; do [[ "$(lo "$mid")" == *"$(lo "$w")"* ]] || { ok=0; break; }; done
        (( ok )) || continue
        case "$purpose" in
          chat)   [[ "$(lo "$mid")" =~ $EMB_RE || "$(lo "$mid")" =~ $GEN_RE ]] && continue ;;
          embed)  [[ "$(lo "$mid")" =~ $EMB_RE ]] || continue ;;
          vision) [[ "$(lo "$mid")" =~ $VIS_RE ]] || continue ;;
        esac
        n=$((n+1)); (( n==a )) && MODELS_PRIMARY="$mid"
      done
      break
    fi
    q="$a"
  done
  profile_set ai.model "${MODELS_PRIMARY:-}"
  keys_set LLM_MODEL "${MODELS_PRIMARY:-}" >/dev/null 2>&1

  printf '\n   %s✓ сохранено: %s · каталог выгружается целиком%s\n' "$OK" "${MODELS_PRIMARY:-—}" "$R"
  sleep 1
  return 0
}


menu_setup() {
  local ids id line key type store prompt why opts src v
  local scope="${1:-}"
  if [[ -n "$scope" ]]; then
    ids="$scope"
    local j; for j in "${!REG_IDS[@]}"; do
      [[ "${REG_PARENT[$j]:-}" == "$scope" ]] && ids+=" ${REG_IDS[$j]}"
    done
  else
    ids=$(sel_ids)
  fi
  if [[ -z "$ids" ]]; then clear; echo "   ${WARN}сначала выберите роли (пункт 1)${R}"; sleep 2; return; fi
  local qs=()
  # базовые сервисы тоже имеют вопросы (домен, email у Caddy)
  local i
  for i in "${!REG_IDS[@]}"; do
    [[ "${REG_KIND[$i]}" == "base" ]] && ids="$ids ${REG_IDS[$i]}"
  done
  for id in $ids; do
    while IFS= read -r line; do [[ -n "$line" ]] && qs+=("$id|$line"); done < <(questions_for "$id")
  done
  if (( ${#qs[@]} == 0 )); then clear; echo "   у выбранных сервисов нет настроек"; sleep 2; return; fi
  local a n cursvc v2 mswarn=""
  mswarn=$(cat "$ST/models_warn" 2>/dev/null || echo 0)
  ( if command -v openclaw >/dev/null 2>&1; then
      n=$(oc models status 2>/dev/null | grep -icE 'error|unauthorized|invalid' || true)
      echo "${n:-0}" > "$ST/models_warn"
    fi ) >/dev/null 2>&1 &
  while :; do
    _clr
    local lines=("  номер — ответить · Enter — назад")
    [[ "${mswarn:-0}" != "0" ]] && lines+=("  ⚠ models status: есть проблемы с авторизацией")
    lines+=("")
    n=0; cursvc=""
    for line in "${qs[@]}"; do
      id="${line%%|*}"; rest="${line#*|}"
      IFS='|' read -r key type store prompt why opts src v <<<"$rest"
      if [[ "$id" != "$cursvc" ]]; then
        local note=""
        if mm=$(req_missing "$id"); then note="  ⏸ нужен: $mm"
        else
          local nd; nd=$(sed -n 's/^needs:[[:space:]]*//p' "$ROOT/services.d/$id.yaml" 2>/dev/null | head -1)
          [[ -n "$nd" ]] && note="  ⚠ без настроек не заработает"
        fi
        lines+=(""); lines+=("  $(aa_get NAME_OF "$id" "$id")$note"); cursvc="$id"
      fi
      n=$((n+1))
      v2=""
      case "$store" in
        secrets.*) v2=$(keys_get "${store#secrets.}" 2>/dev/null) ;;
        profile.*) v2=$(profile_get "${store#profile.}" 2>/dev/null) ;;
      esac
      if [[ -n "$v2" ]]; then
        [[ "$type" == "secret" ]] && v2="••••${v2: -4}"
        lines+=("    ✓ $(printf '%2d' $n)) $prompt  —  $v2")
      else
        lines+=("    ○ $(printf '%2d' $n)) $prompt")
      fi
    done
    lines+=("")
    local filled=0
    for line in "${qs[@]}"; do
      rest="${line#*|}"
      IFS='|' read -r key type store prompt why opts src v <<<"$rest"
      case "$store" in
        secrets.*) [[ -n "$(keys_get "${store#secrets.}" 2>/dev/null)" ]] && filled=$((filled+1)) ;;
        profile.*) [[ -n "$(profile_get "${store#profile.}" 2>/dev/null)" ]] && filled=$((filled+1)) ;;
      esac
    done
    lines+=("  Заполнено: $filled из ${#qs[@]}")
    lines+=("" "  0) Назад")
    box "Настройка выбранных сервисов" "${lines[@]}"
    ask_num "Выбор [0-${#qs[@]}]: " || continue
    a="$REPLY"
    [[ "$a" == "0" ]] && return 0
    [[ -z "$a" ]] && return 0
    if [[ "$a" =~ ^[0-9]+$ ]] && (( a>=1 && a<=${#qs[@]} )); then
      line="${qs[$((a-1))]}"
      id="${line%%|*}"; rest="${line#*|}"
      IFS='|' read -r key type store prompt why opts src v <<<"$rest"
      if [[ "$key" == "hermes_edition" ]]; then
        hermes_setup; continue
      elif [[ "$key" == "browser_mode" ]]; then
        browser_setup; continue
      elif [[ "$key" == "search_provider" ]]; then
        search_setup; continue
      elif [[ "$key" == "tts_setup" ]]; then
        tts_setup; continue
      elif [[ "$key" == "providers" ]]; then
        menu_providers
      elif [[ "$key" == "models_slots" ]]; then
        menu_slots
      elif [[ "$key" == "provider" ]]; then
        provider_setup
      else
        STEP=$a; TOTAL=${#qs[@]}
        ask_question "$key" "$type" "$store" "$prompt" "$why" "$opts" "$src" ""
        if ! req_missing "$id" >/dev/null 2>&1; then
          local q; q=$(cat "$ST/queue" 2>/dev/null || true)
          [[ "$q" != *"$id"* ]] && printf '%s\n' "${q:+$q }$id" > "$ST/queue" 2>/dev/null || true
          job_running || echo "   ${OK}✓ требования выполнены — задача $id уйдёт в очередь${R}"
        fi
      fi
    fi
  done
}


# ── раздел настроек: список вопросов сервисов раздела ──────────────
settings_section() {  # $1=id раздела $2=название
  local sid="$1" sname="$2"
  local svcs; svcs=$(st_sections | awk -F'|' -v id="$sid" '$1==id{print $3}')
  local -a ids; IFS=',' read -r -a ids <<< "$svcs"
  local a id line key type store prompt why
  local -a qs=()
  for id in "${ids[@]}"; do
    while IFS= read -r line; do
      [[ -n "$line" ]] || continue
      qs+=("$id|$line")
    done < <(st_questions_for "$id")
  done
  while :; do
    _clr
    local lines=("")
    local n=0
    if (( ${#qs[@]} == 0 )); then
      lines+=("  у этого раздела нет параметров")
    fi
    for line in "${qs[@]}"; do
      id="${line%%|*}"; local rest="${line#*|}"
      IFS='|' read -r key type store prompt why <<< "$rest"
      n=$((n+1))
      local cur="" mark="○"
      case "$store" in
        secrets.*) cur=$(st_secret "${store#secrets.}" 2>/dev/null || true) ;;
        profile.*) cur=$(st_profile "${store#profile.}" 2>/dev/null || true) ;;
        none|"")   [[ "$type" == "action" ]] && { st_action_filled "$id" "$key" && mark="✓"; } ;;
      esac
      [[ -n "$cur" ]] && mark="✓"
      [[ "$type" == "action" ]] && cur="(выбор варианта)"
      local shown="${cur:-не задано}"
      # секреты не показываем
      case "$store" in secrets.*) [[ -n "$cur" ]] && shown="•••••";; esac
      lines+=("  ${mark} $(printf '%2d' $n)) $(cpad "$(ctrunc "$prompt" 30)" 30) ${shown}")
    done
    lines+=("")
    lines+=("  0) Назад")
    box "$sname" "${lines[@]}"
    ask_num "Выбор [0-$n]: " || continue
    a="$REPLY"
    [[ "$a" == "0" ]] && return 0
    [[ "$a" =~ ^[0-9]+$ ]] || continue
    local idx=0 target=""
    for line in "${qs[@]}"; do
      idx=$((idx+1))
      (( idx == a )) && { target="$line"; break; }
    done
    [[ -n "$target" ]] || continue
    id="${target%%|*}"; local rest="${target#*|}"
    IFS='|' read -r key type store prompt why <<< "$rest"

    _clr
    if [[ "$type" == "action" ]]; then
      # «действие» = простой выбор варианта, без проверок
      settings_action_choose "$id" "$key" "$prompt"
    else
      # обычный вопрос — переиспользуем ask_question из menu.sh
      ask_question "$key" "$type" "$store" "$prompt" "$why" "" "" ""
    fi
  done
}

# выбор варианта для action-вопроса (сохраняется в settings.actions)
settings_action_choose() {  # $1=сервис $2=ключ $3=prompt
  local svc="$1" key="$2" prompt="$3" cur a
  cur=$(st_actions_get "${svc}:${key}" 2>/dev/null || true)
  local -a opts=()
  case "${svc}:${key}" in
    agent-browser:browser_mode) opts=("встроенный браузер" "obscura" "ghostdesk") ;;
    agent-browser:browser_topology) opts=("browser-node (Chrome → нода Mac → gateway)" "direct-remote (Chrome → gateway напрямую)" "local (Chrome → локальный gateway)") ;;
    hermes:hermes_edition)      opts=("обычный (stable)" "с рабочим столом (stable-desktop)") ;;
    models:providers)           opts=("настроить в разделе «Провайдер и модели»") ;;
    models:models_slots)        opts=("настроить роли моделей") ;;
    stt:stt_provider)           opts=("groq" "routerai") ;;
    tts:tts_setup)              opts=("открыть настройки TTS") ;;
    web-search:search_provider) opts=("tavily" "searxng") ;;
    *)                          opts=("включено" "выключено") ;;
  esac
  local -a lines=("  ${B}${prompt}${R}" "")
  [[ -n "$cur" ]] && lines+=("  сейчас: ${cur}" "")
  local i=0
  for a in "${opts[@]}"; do i=$((i+1)); lines+=("  $i) $a"); done
  lines+=("" "  0) Назад")
  _clr; box "Выбор" "${lines[@]}"
  ask_num "Выбор [0-$i]: " || return 0
  a="$REPLY"
  [[ "$a" == "0" ]] && return 0
  [[ "$a" =~ ^[0-9]+$ ]] && (( a >= 1 && a <= ${#opts[@]} )) || return 0
  local chosen="${opts[$((a-1))]}"
  st_actions_set "${svc}:${key}" "$chosen"
  # применяем сразу, если это известный переключатель
  case "${svc}:${key}" in
    agent-browser:browser_mode)
      case "$chosen" in
        *встроенный*) bm_set builtin >/dev/null 2>&1 || true ;;
        obscura)      bm_set obscura >/dev/null 2>&1 || true ;;
        ghostdesk)    bm_set ghostdesk >/dev/null 2>&1 || true ;;
      esac ;;
    agent-browser:browser_topology)
      case "$chosen" in
        browser-node*)  bm_topology_set node >/dev/null 2>&1 || true ;;
        direct-remote*) bm_topology_set direct >/dev/null 2>&1 || true ;;
      esac ;;
    web-search:search_provider) search_switch "$chosen" >/dev/null 2>&1 || true ;;
  esac
  printf '\n   %s✓ выбрано: %s%s\n' "$OK" "$chosen" "$R"; sleep 1
}

# S) Сохранить → cloud-init.yaml
settings_save() {
  local out
  out=$(st_write_cloud_init 2>/dev/null) || { printf '\n   %s✗ не удалось сохранить%s\n' "$NO" "$R"; pause; return 1; }
  _clr
  local lines=("  ${OK}✓ Сохранено: ${out}${R}" "")
  lines+=("  $(st_summary_line)")
  local miss; miss=$(st_missing | tr '\n' ',' | sed 's/,$//; s/,/, /g')
  if [[ -n "$miss" ]]; then
    lines+=("" "  ${WARN}⚠ не хватает: ${miss}${R}")
    lines+=("  ${WARN}⚠ с такими настройками unattended-установка не пройдёт${R}")
  fi
  lines+=("")
  lines+=("  Скопируйте файл и вставьте в поле Cloud-init у хостинга.")
  lines+=("" "  Enter — назад")
  box "Сохранено" "${lines[@]}"
  pause
}

# P) Показать cloud-init
settings_show() {
  local f="$SET_CLOUD"
  [[ -r "$f" ]] || { _clr; box "cloud-init" "  файла нет — сначала нажмите S (Сохранить)"; pause; return 0; }
  _clr
  printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  row "cloud-init.yaml" "$B"; hr
  sed -E 's/(API_KEY|TOKEN|PASSWORD|SECRET|_KEY)=.*/\1=••••••/' "$f" | head -80 | colored_log
  printf '%s╚%s╝%s\n\n   Enter — назад' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  read -r _ || true
}

# I) Установить сейчас
settings_install_now() {
  local f="$SET_CLOUD"
  _clr
  if [[ ! -r "$f" ]]; then
    box "Установить сейчас" "  сначала нажмите S (Сохранить) — нужен cloud-init.yaml"
    pause; return 0
  fi
  if ! job_running; then
    local ans
    box "Установить сейчас" \
      "  Будет применён cloud-init.yaml:" \
      "  $(st_summary_line)" "" \
      "  Установка пойдёт в фоне. Продолжить? (y/n)"
    printf '   > '; IFS= read -r ans
    [[ "$ans" == "y" || "$ans" == "Y" ]] || return 0
    local sel; sel=$(st_selected)
    mkdir -p "$ST"
    printf '%s\n' $sel > "$ST/selected"
    if type pf_gate >/dev/null 2>&1; then pf_gate || return 0; fi
    setsid bash "$HERE/engine.sh" >"$ST/engine.log" 2>&1 </dev/null &
    printf '   %s✓ установка запущена в фоне%s\n' "$OK" "$R"; sleep 2
  else
    box "Установить сейчас" "  установка уже идёт"
    pause
  fi
}

# ── R13: «Назначение сервера» — выбор ролей ─────────────────────────
# Роль = набор сервисов (roles.d/*.yaml). Выбор роли отмечает её сервисы
# в CHOSEN; дальше обычный экран «Сервисы» показывает состав.
role_opt_includes() {  # role_opt_includes <файл роли> <id опции>
  local f="$1" opt="$2"
  python3 - "$f" "$opt" <<'PYEOF' 2>/dev/null
import sys, re
f, opt = sys.argv[1], sys.argv[2]
cur = None
for l in open(f, encoding='utf-8'):
    m = re.match(r'^\s*-\s*id:\s*(\S+)', l)
    if m:
        cur = m.group(1).strip('"'); continue
    if cur == opt:
        m2 = re.search(r'includes:\s*\[([^\]]*)\]', l)
        if m2:
            print(' '.join(x.strip() for x in m2.group(1).split(',') if x.strip()))
            break
PYEOF
}

role_read() {  # role_read <файл> <ключ> — простое поле верхнего уровня
  sed -n "s/^${2}:[[:space:]]*//p" "$1" 2>/dev/null | head -1 | tr -d '"'
}

role_options() {  # role_options <файл> — строки "id|name"
  python3 - "$1" <<'PYEOF' 2>/dev/null
import sys, re
cur = None
for l in open(sys.argv[1], encoding='utf-8'):
    m = re.match(r'^\s*-\s*id:\s*(\S+)', l)
    if m: cur = m.group(1).strip('"'); continue
    if cur:
        m2 = re.match(r'^\s*name:\s*(.+)$', l)
        if m2:
            print(f"{cur}|{m2.group(1).strip().strip(chr(34))}")
            cur = None
PYEOF
}

menu_roles() {
  local a i=0 f rid rname rwhy ropt rlabel cur
  local -a rfiles=()
  while IFS= read -r f; do [[ -n "$f" ]] && rfiles+=("$f"); done < <(role_files)
  if (( ${#rfiles[@]} == 0 )); then
    _clr; box "Назначение сервера" "  роли не найдены (roles.d/)"; pause; return 0
  fi
  while :; do
    local lines=("  Что должен делать сервер. Выбор роли отметит нужные сервисы." "")
    i=0
    for f in "${rfiles[@]}"; do
      i=$((i+1))
      rid=$(role_read "$f" id); rname=$(role_read "$f" name); rwhy=$(role_read "$f" why)
      lines+=("  $(printf '%2d' $i)) $(cpad "$rname" 22) $(ctrunc "$rwhy" 36)")
    done
    lines+=("")
    lines+=("  отмечено сервисов: $(sel_ids | wc -w | tr -d ' ')")
    lines+=("  0) Назад")
    _clr
    box "Назначение сервера" "${lines[@]}"
    ask_num "Выбор [0-$i]: " || continue
    a="$REPLY"
    [[ "$a" == "0" ]] && return 0
    if [[ "$a" =~ ^[0-9]+$ ]] && (( a >= 1 && a <= i )); then
      f="${rfiles[$((a-1))]}"
      role_choose "$f"
    fi
  done
}

# role_choose <файл роли> — выбрать вариант(ы) роли
role_choose() {
  local f="$1" rid rname rwhy multi a i=0 opt oname
  rid=$(role_read "$f" id); rname=$(role_read "$f" name); rwhy=$(role_read "$f" why)
  multi=$(role_read "$f" multi)
  local -a opts=() onames=()
  while IFS='|' read -r opt oname; do
    [[ -n "$opt" ]] || continue
    opts+=("$opt"); onames+=("$oname")
  done < <(role_options "$f")
  if (( ${#opts[@]} == 0 )); then
    _clr; box "$rname" "  у роли нет вариантов"; pause; return 0
  fi
  while :; do
    local lines=("  ${DIM}${rwhy}${R}" "")
    i=0
    for opt in "${opts[@]}"; do
      i=$((i+1))
      local mark=" "; [[ "$(aa_get ROLE_SEL "$rid:$opt" 0)" == "1" ]] && mark="x"
      lines+=("  [$mark] $i) ${onames[$((i-1))]}")
    done
    lines+=("")
    if [[ "$multi" == "true" ]]; then
      lines+=("  можно выбрать несколько · Enter — применить · 0) Назад")
    else
      lines+=("  0) Назад")
    fi
    _clr
    box "$rname" "${lines[@]}"
    ask_num "Выбор [0-$i]: " || continue
    a="$REPLY"
    [[ "$a" == "0" ]] && return 0
    if [[ "$a" =~ ^[0-9]+$ ]] && (( a >= 1 && a <= i )); then
      opt="${opts[$((a-1))]}"
      if [[ "$multi" == "true" ]]; then
        if [[ "$(aa_get ROLE_SEL "$rid:$opt" 0)" == "1" ]]; then
          aa_set ROLE_SEL "$rid:$opt" 0
          role_apply "$rid:$opt" 0
        else
          aa_set ROLE_SEL "$rid:$opt" 1
          role_apply "$rid:$opt" 1
        fi
      else
        # одиночный выбор: снять остальные варианты этой роли
        local o2
        for o2 in "${opts[@]}"; do
          [[ "$(aa_get ROLE_SEL "$rid:$o2" 0)" == "1" ]] && { aa_set ROLE_SEL "$rid:$o2" 0; role_apply "$rid:$o2" 0; }
        done
        aa_set ROLE_SEL "$rid:$opt" 1
        role_apply "$rid:$opt" 1
        return 0
      fi
    fi
  done
}

# role_apply <role:opt> <1|0> — отметить/снять сервисы роли в CHOSEN
role_apply() {
  local key="$1" on="$2" rid="${1%%:*}" opt="${1#*:}" f inc s
  for f in $(role_files); do
    [[ "$(role_read "$f" id)" == "$rid" ]] && break
  done
  inc=$(role_opt_includes "$f" "$opt")
  for s in $inc; do
    if [[ "$on" == "1" ]]; then
      add_with_deps "$s"
    else
      aa_set CHOSEN "$s" 0
    fi
  done
  type st_save_selected >/dev/null 2>&1 && st_save_selected $(sel_ids) 2>/dev/null || true
}


# ── «Telegram-канал: тонкая настройка» ──────────────────────────────
tg_menu() {
  # Единый сгруппированный экран Telegram-настроек (тот же, что «Настройки OpenClaw → telegram»).
  # Раньше здесь был отдельный плоский список из 38 ключей — дубль каталога.
  oct_menu_group telegram
}

# tg_menu_edit <key> <path> <type> <enum> <why> — изменить одну настройку
tg_menu_edit() {
  local key="$1" path="$2" type="$3" enum="$4" why="$5"
  local cur; cur=$(tg_show_val "$path")
  _clr
  local lines=("  ${B}${key}${R}" "  $why" "" "  путь: ${path}" "  сейчас: ${cur}" "")
  case "$type" in
    bool)
      lines+=("  1) true (вкл)" "  2) false (выкл)" "" "  0) Назад")
      box "$key" "${lines[@]}"
      ask_num "Выбор [0-2]: " || return 0
      case "$REPLY" in
        1) tg_set "$key" true && printf '   ✓ %s = true\n' "$key" ;;
        2) tg_set "$key" false && printf '   ✓ %s = false\n' "$key" ;;
        *) return 0 ;;
      esac ;;
    choice)
      local -a vals; IFS=',' read -r -a vals <<< "$enum"
      local i=0 v
      for v in "${vals[@]}"; do i=$((i+1)); lines+=("  $i) $v"); done
      lines+=("" "  0) Назад")
      box "$key" "${lines[@]}"
      ask_num "Выбор [0-$i]: " || return 0
      if [[ "$REPLY" =~ ^[0-9]+$ ]] && (( REPLY >= 1 && REPLY <= i )); then
        tg_set "$key" "${vals[$((REPLY-1))]}" && printf '   ✓ %s = %s\n' "$key" "${vals[$((REPLY-1))]}"
      fi ;;
    int|text|"")
      lines+=("  введите значение (Enter — оставить как есть):")
      box "$key" "${lines[@]}"
      printf '   > '; local val; IFS= read -r val || val=""
      [[ -n "$val" ]] && tg_set "$key" "$val" && printf '   ✓ %s = %s\n' "$key" "$val" ;;
  esac
  sleep 1
}

# ── «Настройки»: разделы параметров + Сохранить → cloud-init ─────────
settings_menu() {
  local a id name filled total mark svcs
  while :; do
    local lines=("  Все параметры установки. Можно заполнить и нажать S — получится cloud-init.")
    lines+=("")
    local nsec=0
    while IFS='|' read -r id name filled total mark; do
      [[ -n "$id" ]] || continue
      nsec=$((nsec+1))
      lines+=("  ${nsec}) $(cpad "$mark" 2) $(cpad "$name" 22) ${filled} из ${total}")
    done < <(st_overview)
    lines+=("")
    lines+=("  $(st_summary_line)")
    local miss; miss=$(st_missing | tr '\n' ',' | sed 's/,$//; s/,/, /g')
    [[ -n "$miss" ]] && lines+=("  ${WARN}не хватает: ${miss}${R}")
    lines+=("")
    lines+=("  S) ${B}Сохранить → cloud-init.yaml${R}")
    lines+=("  P) Показать cloud-init")
    lines+=("  I) Установить сейчас")
    lines+=("  T) ${B}Telegram-канал: тонкая настройка${R}")
    lines+=("  U) ${B}OpenClaw: тонкая настройка${R}")
    lines+=("  0) Назад")
    _clr
    box "Настройки" "${lines[@]}"
    printf '%s> %s' "$C2" "$R"
    IFS= read -r a || return 0
    case "$a" in
      0|q|Q) return 0 ;;
      s|S) settings_save ;;
      p|P) settings_show ;;
      i|I) settings_install_now ;;
      t|T) tg_menu ;;
      u|U) oct_menu ;;
      [1-8])
        local nth=0
        while IFS='|' read -r id name filled total mark; do
          [[ -n "$id" ]] || continue
          nth=$((nth+1))
          (( nth == a )) && { settings_section "$id" "$name"; break; }
        done < <(st_overview) ;;
      "") : ;;
    esac
  done
}

# ─────────────── главное меню ───────────────
diag_caddy() {
  command -v caddy >/dev/null 2>&1 || { printf 'нет'; return; }
  systemctl is-active --quiet caddy 2>/dev/null && printf 'активен' || printf 'не активен'
}
diag_net() {
  local ok=0
  curl -s -o /dev/null -m 4 https://registry.npmjs.org/-/ping 2>/dev/null && ok=$((ok+1))
  curl -s -o /dev/null -m 4 https://api.telegram.org 2>/dev/null && ok=$((ok+1))
  curl -s -o /dev/null -m 4 https://github.com 2>/dev/null && ok=$((ok+1))
  printf '%s/3' "$ok"
}

user_tz_get() {
  local cached ip tz
  cached=$(profile_get server.user_tz 2>/dev/null)
  [[ -n "$cached" ]] && { printf '%s' "$cached"; return; }
  ip="${SSH_CLIENT%% *}"
  if [[ -n "$ip" ]]; then
    tz=$(curl -s -m 4 "https://ipinfo.io/$ip/timezone" 2>/dev/null)
  fi
  if [[ "$tz" == */* ]]; then
    profile_set server.user_tz "$tz" 2>/dev/null
    printf '%s' "$tz"
  fi
}
diag_time() {
  local st ut
  st=$(timedatectl show -p Timezone --value 2>/dev/null)
  [[ -z "$st" ]] && st=$(cat /etc/timezone 2>/dev/null)
  st="${st:-UTC}"
  ut=$(user_tz_get)
  if [[ -n "$ut" && "$ut" != "$st" ]]; then
    printf '%s · вы %s' "$st" "$ut"
  else
    printf '%s' "$st"
  fi
}

s3_probe() {   # $1=endpoint -> 0 если TCP 443 доступен
  local ep="$1" host
  host=$(printf '%s' "$ep" | sed -E 's#^https?://##; s#/.*$##')
  [[ -z "$host" ]] && return 2
  timeout 10 bash -c "cat < /dev/null > /dev/tcp/$host/443" 2>/dev/null && return 0
  return 1
}


tts_probe() {   # $1=provider-label $2=profile-ai-tts_model $3=voice -> 0 если синтез удался
  local prov="$1" model="$2" voice="$3" ep key code out sz
  case "$prov" in
    "локальный CLI"|espeak|tts-local-cli)
      command -v espeak-ng >/dev/null 2>&1 || return 1
      out=$(mktemp --suffix=.wav)
      espeak-ng -v ru -w "$out" "Проверка синтеза речи" >/dev/null 2>&1 || { rm -f "$out"; return 1; }
      sz=$(file_size "$out"); rm -f "$out"
      (( sz > 1000 )) && return 0 || return 1 ;;
    "Timeweb (gpt-4o-mini-tts)")
      ep="https://api.timeweb.ai/v1"; key=$(keys_get TIMEWEB_AI_KEY 2>/dev/null)
      model="${model:-openai/gpt-4o-mini-tts}" ;;
    "RouterAI (fish-audio/s2-pro)")
      ep="https://routerai.ru/api/v1"; key=$(keys_get LLM_ROUTERAI_KEY 2>/dev/null)
      model="${model:-fish-audio/s2-pro}" ;;
    *) return 2 ;;
  esac
  [[ -n "$key" ]] || return 1
  out=$(mktemp); code=$(curl -s -o "$out" -w '%{http_code}' --max-time 40 \
    -H "Authorization: Bearer $key" -H "Content-Type: application/json" \
    -d "{\"model\":\"$model\",\"input\":\"Проверка синтеза речи\",\"voice\":\"${voice:-alloy}\",\"response_format\":\"mp3\"}" \
    "${ep%/}/audio/speech" 2>/dev/null)
  sz=$(file_size "$out"); rm -f "$out"
  [[ "$code" == "200" ]] && (( sz > 3000 )) && return 0
  return 1
}

# Выбор провайдера веб-поиска: Tavily (основной) / SearXNG (локальный резерв).
# OpenClaw использует ОДИН провайдер за раз — переключение явное.
search_setup() {
  local a
  while :; do
    _clr
    local cur; cur=$(grep '^  *provider:' "$OC_JSON" 2>/dev/null | head -1 | awk '{print $2}' | tr -d '",')
    local tav="○ не настроен" sea="○ не запущен"
    grep -q '"tavily"' "$OC_JSON" 2>/dev/null && tav="✓ ключ есть"
    [[ "$(docker inspect searxng --format '{{.State.Status}}' 2>/dev/null)" == "running" ]] && sea="✓ работает"
    box "Веб-поиск агента" \
      "  сейчас: ${cur:-не задан}" \
      "" \
      "  1) Tavily — основной, по ключу        $tav" \
      "  2) SearXNG — локальный резерв         $sea" \
      "" \
      "  ⓘ OpenClaw использует один провайдер за раз." \
      "    Переключение вручную — при сбое основного." \
      "" "  0) Назад"
    ask_num "Выбор [0-2]: " || continue
    a="$REPLY"
    case "$a" in
      0) return 0 ;;
      1|2)
        local to=tavily; [[ "$a" == "2" ]] && to=searxng
        _clr
        echo "   переключаю на $to…"
        if search_switch "$to"; then
          box "Веб-поиск" "  ${OK}✓ провайдер: $to${R}"
        else
          box "Веб-поиск" "  ${NO}✗ не удалось переключить${R}" "" "  см. подсказку выше"
        fi
        pause ;;
    esac
  done
}

tts_setup() {
  local a
  while :; do
    _clr
    local prov model voice auto mode sum fb
    prov=$(tt_read tts.provider); model=$(tt_read tts.providers.openrouter.model)
    voice=$(tt_read tts.providers.openrouter.speakerVoice)
    auto=$(tt_read tts.auto); mode=$(tt_read tts.mode)
    sum=$(tt_read tts.summaryModel); fb=$(tt_read tts.providers.openai.model)
    box "Синтез речи (TTS)" \
      "  провайдер: ${prov:-—}" \
      "  модель:    ${model:-—} · голос: ${voice:-—}" \
      "  резерв:    ${fb:-—} · суммариз.: ${sum:-основная модель}" \
      "  озвучка:   auto=${auto:-—} · mode=${mode:-—}" \
      "" \
      "  1) ${B}Модель и голос RouterAI${R} — каталог с ценами и проверкой" \
      "  2) Когда отвечать голосом (tts.auto)" \
      "  3) Резервная модель (fallback: Fish Audio и др.)" \
      "  4) Экономия: модель суммаризации и лимит символов" \
      "  5) ${B}Локальный резерв${R} (Piper, без сети и без денег)" \
      "  0) Назад"
    ask_num "Выбор [0-5]: " || continue
    a="$REPLY"
    case "$a" in
      0) return 0 ;;
      1) tt_menu; continue ;;
      2) tts_choose_auto; continue ;;
      3) tts_choose_fallback; continue ;;
      4) tts_choose_economy; continue ;;
      5) tts_local_menu; continue ;;
    esac
  done
}

# Выбор tts.auto: off | inbound | always | tagged
tts_choose_auto() {
  local cur a i=0 opt
  cur=$(tt_read tts.auto)
  local -a opts=(off inbound always tagged)
  local -a desc=("никогда не озвучивать" "только ответы на входящие голосовые" "каждый ответ — голосом (дорого)" "только по метке [[tts:...]]")
  _clr
  local lines=("  ${B}Когда отвечать голосом${R}" "" "  сейчас: ${cur:-—}" "")
  for opt in "${opts[@]}"; do
    i=$((i+1)); local mk="  "; [[ "$opt" == "$cur" ]] && mk="✓ "
    lines+=("  ${mk}$i) $(cpad "$opt" 9) ${desc[$((i-1))]}")
  done
  lines+=("" "  0) Назад")
  box "Синтез речи: когда" "${lines[@]}"
  ask_num "Выбор [0-$i]: " || return 0
  if [[ "$REPLY" =~ ^[0-9]+$ ]] && (( REPLY >= 1 && REPLY <= i )); then
    oc_cli config set tts.auto "\"${opts[$((REPLY-1))]}\"" --strict-json >/dev/null 2>&1 \
      && printf '   ✓ tts.auto = %s\n' "${opts[$((REPLY-1))]}" || printf '   ✗ не удалось\n'
    pause
  fi
}

# Резервная модель: отдельный провайдер openai с baseUrl RouterAI (model fish-audio/s3-pro)
tts_choose_fallback() {
  local cur_model cur_voice m v res
  cur_model=$(tt_read tts.providers.openai.model); cur_voice=$(tt_read tts.providers.openai.voice)
  _clr
  box "Резервная модель (fallback)" \
    "  Если основная модель упадёт, OpenClaw попробует этот провайдер." \
    "  Это отдельный провайдер openai с baseUrl RouterAI." "" \
    "  сейчас: модель ${cur_model:-—} · голос ${cur_voice:-—}" "" \
    "  Enter — оставить как есть" "" \
    "  модель (например fish-audio/s3-pro):"
  IFS= read -r m || return 0
  m="${m:-$cur_model}"
  box "Резервная модель" "  голос (для Fish Audio обычно alloy; Enter — как есть):"
  IFS= read -r v || return 0
  v="${v:-$cur_voice}"
  [[ -n "$m" ]] || return 0
  local rkey; rkey=$(tt_key) || { printf '  ✗ нет ключа RouterAI\n'; pause; return 1; }
  res=$(curl -s -m 60 -o /tmp/tts-fb.bin -w '%{http_code}' -X POST "$TT_EP/audio/speech" \
    -H "Authorization: Bearer $rkey" -H "Content-Type: application/json" \
    -d "$(python3 -c "import json,sys; print(json.dumps({'model':sys.argv[1],'input':'Проверка резерва','voice':sys.argv[2],'response_format':'mp3'}))" "$m" "$v")" 2>/dev/null)
  local sz; sz=$(file_size /tmp/tts-fb.bin); rm -f /tmp/tts-fb.bin
  if [[ "$res" != "200" ]] || (( sz < 3000 )); then
    _clr; box "Резервная модель" "  ${NO}✗ синтез не удался (http=$res, $sz Б)${R}" "" "  конфиг не изменён"; pause; return 1
  fi
  oc_cli config set tts.providers.openai \
    "$(python3 -c "import json,sys; print(json.dumps({'baseUrl':sys.argv[1],'apiKey':{'source':'store','provider':'store','id':'LLM_ROUTERAI_KEY'},'model':sys.argv[2],'voice':sys.argv[3],'responseFormat':'mp3'}, ensure_ascii=False))" "$TT_EP" "$m" "$v")" \
    --strict-json >/dev/null 2>&1 || { _clr; box "Резервная модель" "  ${NO}✗ не удалось записать конфиг${R}"; pause; return 1; }
  _clr; box "Резервная модель" "  ${OK}✓ синтез ok, конфиг записан${R}" "" "  модель: $m · голос: $v" "" \
    "  Порядок fallback: openrouter → openai (резерв) → microsoft"
  pause
}

# Экономия: tts.summaryModel и tts.maxTextLength
tts_choose_economy() {
  local cur_sum cur_max m x
  cur_sum=$(tt_read tts.summaryModel); cur_max=$(tt_read tts.maxTextLength)
  _clr
  box "Экономия TTS" \
    "  summaryModel — чем суммаризировать длинный ответ перед озвучкой" \
    "  (по умолчанию — основная модель, это дорого)." \
    "  сейчас: ${cur_sum:-основная} · maxTextLength: ${cur_max:-дефолт}" "" \
    "  1) сменить модель суммаризации" \
    "  2) сменить maxTextLength" \
    "  0) Назад"
  ask_num "Выбор [0-2]: " || return 0
  case "$REPLY" in
    1)
      box "Модель суммаризации" "  введи model id (например routerai/deepseek/deepseek-v4.1-flash-1214):"
      IFS= read -r m || return 0
      [[ -n "$m" ]] || return 0
      oc_cli config set tts.summaryModel "\"$m\"" --strict-json >/dev/null 2>&1 \
        && printf '   ✓ tts.summaryModel = %s\n' "$m" || printf '   ✗ не удалось\n'
      pause ;;
    2)
      box "maxTextLength" "  максимум символов на один синтез (Enter — сбросить в дефолт):"
      IFS= read -r x || return 0
      if [[ -z "$x" ]]; then
        oc_cli config unset tts.maxTextLength >/dev/null 2>&1 && printf '   ✓ сброшено\n' || printf '   (уже не задано)\n'
      elif [[ "$x" =~ ^[0-9]+$ ]]; then
        oc_cli config set tts.maxTextLength "$x" --strict-json >/dev/null 2>&1 \
          && printf '   ✓ tts.maxTextLength = %s\n' "$x" || printf '   ✗ не удалось\n'
      else
        printf '   ✗ нужно число\n'
      fi
      pause ;;
    *) return 0 ;;
  esac
}

tts_local_menu() {
  local a st
  st=$(lv_tts_installed && echo установлен || echo нет)
  _clr
  box "Локальный резерв TTS (Piper)" \
    "  Синтез на этом же сервере: без интернета, без оплаты." \
    "  Работает последним в цепочке, если упали Grok, Fish и Microsoft." "" \
    "  сейчас: ${st}" "" \
    "  1) включить / проверить установку" \
    "  2) выключить из конфига (файлы остаются)" \
    "  0) Назад"
  ask_num "Выбор [0-2]: " || return 0
  a="$REPLY"
  case "$a" in
    1) _clr; lv_tts_on; pause ;;
    2) _clr; lv_tts_off; pause ;;
    *) return 0 ;;
  esac
}

menu_service() {
  local a
  while :; do
    _clr
    box "Диагностика" \
      "  1) Обновить систему (apt upgrade)" \
      "  2) Обновления безопасности: $([ -f /etc/cron.d/aistack-auto ] && echo вкл || echo выкл)" \
      "  3) Версии компонентов" \
      "  4) Лог (с фильтром)" \
      "  5) Повторить упавшую задачу" \
      "  6) Домены сервисов" \
      "  7) Язык: ${AISTACK_LANG:-ru}" \
      "  8) О программе" \
      "  9) Полная проверка (aistack doctor)" \
      "  10) Обновить AI-Stack" \
      "  11) Бэкап по расписанию: $(systemctl is-active aistack-backup.timer 2>/dev/null || echo нет)" \
      "" "  0) Назад"
    ask_num "Выбор [0-11]: " || continue
    a="$REPLY"
    case "$a" in
      0) return 0 ;;
      11) _clr
          local bst; bst=$(systemctl is-active aistack-backup.timer 2>/dev/null || echo "нет")
          box "Бэкап по расписанию" \
            "  сейчас: $bst" \
            "  расписание: $(grep '^OnCalendar=' /etc/systemd/system/aistack-backup.timer 2>/dev/null | cut -d= -f2- || echo '—')" \
            "" \
            "  1) Включить (ежедневно 03:30)" \
            "  2) Выключить" \
            "  3) Показать статус и историю" \
            "" "  0) Назад"
          ask_num "Выбор [0-3]: " || continue
          case "$REPLY" in
            1) backup_timer_install >/dev/null 2>&1; _clr; box "Бэкап по расписанию" "  ${OK}✓ включён, ежедневно 03:30${R}"; pause ;;
            2) backup_timer_remove >/dev/null 2>&1; _clr; box "Бэкап по расписанию" "  ${WARN}⚠ выключен${R}"; pause ;;
            3) _clr; backup_timer_status | colored_log | less -R ;;
          esac ;;
      1) clear; box "Обновление системы" "  запускаю apt upgrade…"
         printf "upgrade\n" > "$ST/selected"; run_action bash "$HERE/engine.sh" >/dev/null 2>&1
         _clr; box "Обновление системы" "$(grep -aE '✓|⚠' "$ST/engine.log" | tail -3)"; pause ;;
      2) if [[ -f /etc/cron.d/aistack-auto ]]; then rm -f /etc/cron.d/aistack-auto
         else printf '0 4 * * * root cd /root/ui && bash engine.sh >> /var/log/aistack-auto.log 2>&1\n' > /etc/cron.d/aistack-auto
              chmod 644 /etc/cron.d/aistack-auto; fi; sleep 1 ;;
      3) clear; box "Версии компонентов" \
           "  ОС:       $(. /etc/os-release; echo "$PRETTY_NAME")" \
           "  ядро:     $(uname -r)" \
           "  OpenClaw: $(oc --version 2>/dev/null | awk '{print $2}')" \
           "  Node:     $(node -v 2>/dev/null || echo —)" \
           "  Caddy:    $(caddy version 2>/dev/null | awk '{print $1}' || echo —)" \
           "  Docker:   $(docker --version 2>/dev/null | awk '{print $3}' | tr -d , || echo —)" \
           "  Ollama:   $(ollama --version 2>/dev/null | awk '{print $NF}' || echo —)" \
           "  restic:   $(restic version 2>/dev/null | awk '{print $2}' || echo —)"; pause ;;
      5) _clr
          # повтор упавшей задачи: берём из ERRS последнего прогона
          local errf="$ST/errors" failed=""
          [[ -r "$errf" ]] && failed=$(tr '\n' ' ' < "$errf" 2>/dev/null)
          if [[ -z "$failed" ]]; then
            box "Повторить упавшую задачу" "  ${OK}неудачных задач нет${R}" "" "  0) Назад"
            pause; continue
          fi
          _clr
          box "Повторить упавшую задачу" \
            "  упали в прошлый раз: $failed" \
            "" \
            "  1) Повторить только их" \
            "  2) Повторить и показать лог" \
            "" "  0) Назад"
          ask_num "Выбор [0-2]: " || continue
          case "$REPLY" in
            1|2)
              _clr
              echo "  перезапускаю: $failed"
              printf '%s\n' $failed > "$ST/selected"
              rm -f "$ST/status" "$ST/done" "$ST/errors" "$ST/stopped"
              run_action bash "$HERE/engine.sh" >/dev/null 2>&1
              _clr
              box "Результат" "$(grep -aE '✓|✗|⚠' "$ST/engine.log" 2>/dev/null | tail -5)"
              [[ "$REPLY" == "2" ]] && { grep -a '✗' "$ST/engine.log" 2>/dev/null | colored_log | less -R; }
              pause ;;
          esac ;;
      4) clear; box "Лог" "  1) только ошибки" "  2) ошибки и предупреждения" "  3) всё" "  4) поиск" "" "  0) Назад"
         ask_num "Выбор: " || continue
         case "$REPLY" in
           1) grep -a '✗' "$ST/engine.log" | colored_log | less -R ;;
           2) grep -aE '✗|⚠' "$ST/engine.log" | colored_log | less -R ;;
           3) colored_log < "$ST/engine.log" | less -R ;;
           4) printf '   слово: '; IFS= read -r a; grep -a -- "$a" "$ST/engine.log" | colored_log | less -R ;;
         esac ;;
      6) local kl=()
         if [[ -r /etc/aistack/web.yaml ]]; then
           while IFS=':' read -r svc host; do
             svc=$(echo "$svc" | tr -d ' '); host=$(echo "$host" | tr -d ' "')
             [[ -z "$svc" || "$svc" == "hosts" || "$svc" == "web" ]] && continue
             if [[ -z "$host" ]]; then kl+=("  $(printf '%-12s' "$svc") только localhost")
             else kl+=("  $(printf '%-12s' "$svc") https://$host"); fi
           done < /etc/aistack/web.yaml
         else kl+=("  web.yaml не найден"); fi
         _clr; box "Домены сервисов" "${kl[@]}"; pause ;;
      7) clear; box "Язык" "  1) Русский" "  2) English" "" "  0) Назад"
         ask_num "Выбор: " || continue
         [[ "$REPLY" == "1" ]] && AISTACK_LANG=ru
         [[ "$REPLY" == "2" ]] && AISTACK_LANG=en ;;
      10) local ab2; ab2=$(aistack_bin)
         if [[ -z "$ab2" ]]; then clear; box "Обновление AI-Stack" "  aistack не найден"; pause; continue; fi
         _clr; box "Обновление AI-Stack" "  текущая: $("$ab2" version | awk '{print $2}')" "" "  запускаю self update…"
         "$ab2" self update 2>&1 | tail -20
         pause ;;
      9) local ab; ab=$(aistack_bin)
         if [[ -z "$ab" ]]; then clear; box "Полная проверка" "  aistack не найден"; pause; continue; fi
         _clr; box "Полная проверка" "  запускаю aistack doctor…"
         "$ab" doctor 2>&1 | tail -40
         pause ;;
      8) clear; box "О программе" "  AI-Stack — управление личным сервером" "  версия 0.3 · личное использование" "  документация: docs.openclaw.ai"; pause ;;
    esac
  done
}





menu_open() {
  local f=/etc/aistack/web.yaml svc host lines=()
  if [[ -r "$f" ]]; then
    while IFS=':' read -r svc host; do
      svc=$(echo "$svc" | tr -d ' '); host=$(echo "$host" | tr -d ' "')
      [[ -z "$svc" || "$svc" == "hosts" || "$svc" == "web" ]] && continue
      if [[ -z "$host" ]]; then lines+=("  $(printf '%-12s' "$svc") только localhost")
      else lines+=("  $(printf '%-12s' "$svc") https://$host"); fi
    done < "$f"
  else
    lines+=("  web.yaml не найден — домены не настроены")
  fi
  lines+=("" "  Служебные (только с сервера):")
  docker ps --format '{{.Names}}' 2>/dev/null | grep -qx ghostdesk && lines+=("  GhostDesk MCP   http://127.0.0.1:3000/mcp")
  docker ps --format '{{.Names}}' 2>/dev/null | grep -qx n8n && lines+=("  N8N             http://127.0.0.1:5678")
  systemctl is-active --quiet ollama 2>/dev/null && lines+=("  Ollama          http://127.0.0.1:11434")
  docker ps --format '{{.Names}}' 2>/dev/null | grep -qx searxng && lines+=("  SearXNG         http://127.0.0.1:8888")
  _clr
  box "Ссылки" "${lines[@]}"
  pause
}


# Память и автозапуск сервисов: что ест память, что можно остановить.
menu_memory() {
  local a id st kind mem as mode
  while :; do
    _clr
    local lines=()
    lines+=("  Память сервера")
    local total avail used
    total=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)
    avail=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
    used=$((total - avail))
    lines+=("  всего ${total} МБ · занято ${used} МБ · свободно ${avail} МБ")
    lines+=("")
    lines+=("  Сервис        Состояние     Память      Автозапуск")
    for id in ghostdesk ollama n8n searxng; do
      st=$(docker inspect "$id" --format '{{.State.Status}}' 2>/dev/null || systemctl is-active "$id" 2>/dev/null || echo "нет")
      mem=$(docker stats --no-stream --format '{{.MemUsage}}' "$id" 2>/dev/null | cut -d/ -f1 | tr -d ' ')
      [[ -z "$mem" || "$st" != "running" && "$st" != "active" ]] && mem="—"
      case "$id" in
        ghostdesk|n8n|searxng)
          local rp; rp=$(docker inspect "$id" --format '{{.HostConfig.RestartPolicy.Name}}' 2>/dev/null)
          [[ "$rp" == "unless-stopped" || "$rp" == "always" ]] && as="вкл" || as="выкл" ;;
        ollama) systemctl is-enabled ollama >/dev/null 2>&1 && as="вкл" || as="выкл" ;;
        *) as="—" ;;
      esac
      lines+=("$(printf '  %-13s %-13s %-11s %s' "$id" "$st" "$mem" "$as")")
    done
    lines+=("")
    lines+=("  1) Остановить сервис (данные сохранятся)")
    lines+=("  2) Запустить сервис")
    lines+=("  3) Включить/выключить автозапуск")
    lines+=("  0) Назад")
    box "Память и автозапуск" "${lines[@]}"
    ask_num "Выбор [0-3]: " || continue
    a="$REPLY"
    case "$a" in
      0) return 0 ;;
      1|2|3)
        _clr
        box "Какой сервис?" "  1) ghostdesk" "  2) ollama" "  3) n8n" "  4) searxng" "" "  0) Назад"
        ask_num "Выбор: " || continue
        case "$REPLY" in
          1) id=ghostdesk ;; 2) id=ollama ;; 3) id=n8n ;; 4) id=searxng ;; *) continue ;;
        esac
        case "$a" in
          1)
            _clr
            mem=$(docker stats --no-stream --format '{{.MemUsage}}' "$id" 2>/dev/null | cut -d/ -f1 | tr -d ' ')
            box "Остановить $id?" \
              "  освободится памяти: ${mem:-—}" \
              "  данные сохранятся" \
              "  ⚠ сервис станет недоступен, пока не запустите снова" "" \
              "  1) Да, остановить" "  0) Отмена"
            ask_num "Выбор: " || continue
            if [[ "$REPLY" == "1" ]]; then
              if [[ "$id" == "ollama" ]]; then systemctl stop ollama 2>/dev/null
              else docker stop "$id" >/dev/null 2>&1; fi
              echo "   ✓ $id остановлен"; pause
            fi ;;
          2)
            if [[ "$id" == "ollama" ]]; then systemctl start ollama 2>/dev/null
            else docker start "$id" >/dev/null 2>&1; fi
            sleep 3
            echo "   $id: $(docker inspect "$id" --format '{{.State.Status}}' 2>/dev/null || systemctl is-active "$id" 2>/dev/null)"
            pause ;;
          3)
            _clr
            box "Автозапуск $id" "  1) Включить (стартует при загрузке)" "  2) Выключить (только вручную)" "" "  0) Назад"
            ask_num "Выбор: " || continue
            case "$REPLY" in
              1) mode=on ;; 2) mode=off ;; *) continue ;;
            esac
            if [[ "$id" == "ollama" ]]; then
              [[ "$mode" == "on" ]] && systemctl enable ollama >/dev/null 2>&1 || systemctl disable ollama >/dev/null 2>&1
            else
              if [[ "$mode" == "on" ]]; then docker update --restart unless-stopped "$id" >/dev/null 2>&1
              else docker update --restart no "$id" >/dev/null 2>&1; fi
            fi
            echo "   ✓ автозапуск $id: $mode"; pause ;;
        esac ;;
    esac
  done
}

menu_baza() {
  _clr
  box "Система" \
    "  Базовые пакеты   ✓ $(dpkg -l 2>/dev/null | grep -c '^ii' || echo 0) пакетов" \
    "  SSH              $(systemctl is-active ssh 2>/dev/null) · пароль $([ -s /etc/ssh/sshd_config ] && grep -qi '^PasswordAuthentication no' /etc/ssh/sshd_config && echo выключен || echo включён)" \
    "  Firewall         ufw $(ufw status 2>/dev/null | head -1 | awk '{print $2}') · fail2ban $(systemctl is-active fail2ban 2>/dev/null)" \
    "  Caddy            $(caddy version 2>/dev/null | awk '{print $1}' || echo —) · $(systemctl is-active caddy 2>/dev/null)" \
    "  Docker           $(docker --version 2>/dev/null | awk '{print $3}' | tr -d , || echo —) · compose $(docker compose version 2>/dev/null | awk '{print $4}' || echo —)" \
    "" "  Enter — проверить заново · 0) Назад"
  read -r _ || true
}


svc_status() {
  local id="${1:-}" name chk mm
  [[ -z "$id" ]] && { printf '—'; return 0; }
  name="$(aa_get NAME_OF "$id" "$id")"
  chk=$(sed -n 's/^check:[[:space:]]*//p' "$ROOT/services.d/$id.yaml" 2>/dev/null | head -1 | sed 's/^"//; s/"$//')
  if [[ -n "$chk" ]] && timeout 6 bash -c "$chk" >/dev/null 2>&1; then
    if mm=$(req_missing "$id"); then printf '◔ не настроен: %s' "$mm"; else printf '✓ работает'; fi
    return
  fi
  if grep -qa "✓ $name — готово" "$ST/engine.log" 2>/dev/null; then printf '◔ не настроен'; return; fi
  if job_running && grep -qa "$id" "$ST/selected" 2>/dev/null; then printf '⏳ установка'; return; fi
  if mm=$(req_missing "$id"); then printf '◔ не настроен: %s' "$mm"; return; fi
  printf '○ не установлен'
}

menu_services_list() {
  local a i n id grp curg="" vn
  local ids=() lines=()
  for i in "${!REG_IDS[@]}"; do
    [[ "${REG_KIND[$i]}" == "service" ]] || continue
    ids+=("${REG_IDS[$i]}")
  done
  local _ord=(vpn ai other) _g _sorted=()
  for _g in "${_ord[@]}"; do
    for id in "${ids[@]}"; do
      grp=$(sed -n 's/^group:[[:space:]]*//p' "$ROOT/services.d/$id.yaml" 2>/dev/null | head -1 | tr -d '"')
      case "$grp" in vpn) grp=vpn;; ai) grp=ai;; *) grp=other;; esac
      [[ "$grp" == "$_g" ]] && _sorted+=("$id")
    done
  done
  ids=("${_sorted[@]}")
  while :; do
    lines=(); n=0; curg=""
    for id in "${ids[@]}"; do
      grp=$(sed -n 's/^group:[[:space:]]*//p' "$ROOT/services.d/$id.yaml" 2>/dev/null | head -1 | tr -d '"')
      case "$grp" in vpn) grp="VPN";; ai) grp="AI-АГЕНТЫ";; *) grp="ДОПОЛНИТЕЛЬНЫЕ";; esac
      if [[ "$grp" != "$curg" ]]; then lines+=(""); lines+=("  $grp"); curg="$grp"; fi
      n=$((n+1))
      lines+=("  $(printf '%2d' $n)) $(printf '%-22s' "$(aa_get NAME_OF "$id" "$id")") $(svc_status "$id")")
    done
    lines+=("" \
      "  база: caddy $(systemctl is-active caddy 2>/dev/null) · docker $(systemctl is-active docker 2>/dev/null) · ssh $(systemctl is-active ssh 2>/dev/null)" \
      "  m) память и автозапуск · b) состояние базы · 0) Назад")
    _clr
    box "Сервисы" "${lines[@]}"
    ask_num "Выбор [0-$n]: " || continue
    a="$REPLY"
    [[ "$a" == "0" ]] && return 0
    [[ "$a" == "b" ]] && { menu_baza; continue; }
    [[ "$a" == "m" ]] && { menu_memory; continue; }
    (( a>=1 && a<=n )) && menu_card "${ids[$((a-1))]}"
  done
}

caddy_sync() {
  # синхронизирует Caddyfile с web.yaml: openclaw→18789, n8n→5678, wpp→8080
  local wy=/etc/aistack/web.yaml cf=/etc/caddy/Caddyfile svc host port
  [[ -r "$wy" ]] || return 0
  mkdir -p /etc/systemd/system/caddy.service.d
  if [[ ! -f /etc/systemd/system/caddy.service.d/10-admin-socket.conf ]]; then
    cat > /etc/systemd/system/caddy.service.d/10-admin-socket.conf <<'CADDYADMIN'
[Service]
RuntimeDirectory=caddy
RuntimeDirectoryMode=0700
ExecReload=/usr/bin/caddy reload --config /etc/caddy/Caddyfile --force --address unix//run/caddy/admin.sock
CADDYADMIN
    systemctl daemon-reload >/dev/null 2>&1 || true
  fi
  local tmp _em; tmp=$(mktemp --suffix=.caddyfile)
  _em=$(profile_get server.acme_email 2>/dev/null)
  {
    echo "{"
    echo "admin unix//run/caddy/admin.sock"
    [[ -n "$_em" ]] && echo "email $_em"
    echo "}"
    echo
    while IFS=':' read -r svc host; do
      svc=$(echo "$svc" | tr -d ' '); host=$(echo "$host" | tr -d ' "')
      [[ -z "$svc" || "$svc" == hosts || "$svc" == web || -z "$host" ]] && continue
      case "$svc" in
        openclaw) port=18789 ;;
        n8n)      port=5678 ;;
        wpp)      port=8080 ;;
        searxng)  port=8888 ;;
        hermes)   port=9119 ;;
        ghostdesk) port=6080 ;;
        *)        continue ;;
      esac
      echo "$host {"
      echo "encode zstd gzip"
      if [[ "$svc" == "ghostdesk" ]]; then
        local _gp; _gp=$(yaml_val /etc/aistack/secrets.yaml GHOSTDESK_VNC_PASSWORD)
        if [[ -n "$_gp" ]]; then
          echo "basic_auth {"
          echo "desk $(caddy hash-password --plaintext "$_gp" 2>/dev/null)"
          echo "}"
        fi
        # внутри контейнера noVNC по http — Caddy даёт HTTPS снаружи.
        # header_up допустим только внутри блока reverse_proxy.
        echo "reverse_proxy 127.0.0.1:6080 {"
        echo "header_up X-Forwarded-For {remote_host}"
        echo "header_up X-Real-IP {remote_host}"
        echo "}"
      else
        echo "reverse_proxy 127.0.0.1:$port"
      fi
      echo "}"
      echo
    done < "$wy"
  } > "$tmp"
  if caddy validate --adapter caddyfile --config "$tmp" >/dev/null 2>&1; then
    cp /etc/caddy/Caddyfile "/etc/caddy/Caddyfile.bak.$(date +%s)" 2>/dev/null || true
    mv "$tmp" "$cf"
    chown root:caddy "$cf" 2>/dev/null || true
    chmod 640 "$cf"
    systemctl reload caddy >/dev/null 2>&1 || true
    return 0
  fi
  rm -f "$tmp"; return 1
}


menu_card() {
  local id="$1" a qs=0 _l r rel vo vn _miss
  local _sd="${ROOT:-$HERE}/services.d"
  local _files=("$_sd/$id.yaml") _f _pid
  for _f in "$_sd"/*.yaml; do
    [[ -r "$_f" ]] || continue
    _pid=$(sed -n 's/^parent:[[:space:]]*//p' "$_f" | head -1 | tr -d '" ')
    [[ "$_pid" == "$id" ]] && _files+=("$_f")
  done
  qs=$(awk '/^questions:/{f=1;next} f&&/^[a-zA-Z]/{f=0} f&&/^  - key:/{n++} END{print n+0}' "${_files[@]}" 2>/dev/null)
  vo=$(sed -n 's/^variant_of:[[:space:]]*//p' "$ROOT/services.d/$id.yaml" 2>/dev/null | head -1 | tr -d '"')
  vn=$(sed -n 's/^variant_name:[[:space:]]*//p' "$ROOT/services.d/$id.yaml" 2>/dev/null | head -1 | tr -d '"')
  while :; do
    local lines=()
    [[ -n "$vn" ]] && lines+=("  реализация: $vn")
    if _miss=$(req_missing "$id"); then lines+=("  ⓘ чтобы заработал, заполните: $_miss"); fi
    # нумерация без дыр: 7-й пункт виден всегда, но недоступен без variant_of
    lines+=("" "  1) Настройки            ($qs вопросов)" "  2) Установить / Обновить" "  3) Статус и логи" "  4) Бэкап и восстановление" "  5) Связанные сервисы" "  6) Домен")
    if [[ -n "$vo" ]]; then
      lines+=("  7) Сменить реализацию")
    else
      lines+=("  7) Сменить реализацию    ${DIM}(нет альтернатив)${R}")
    fi
    lines+=("  8) Удалить сервис" "" "  0) Назад")
    _clr
    box "$(aa_get NAME_OF "$id" "$id") · $(svc_status "$id")" "${lines[@]}"
    ask_num "Выбор: " || continue
    a="$REPLY"
    case "$a" in
      0) return 0 ;;
      1) menu_setup "$id" ;;
      2) if [[ "$id" == "openclaw" ]] && [[ "$(svc_status "$id")" == ✓* ]]; then
           _clr; box "Обновление OpenClaw" "  текущая: $(oc --version 2>/dev/null | awk '{print $2}')" "" "  запускаю openclaw update…"
           oc update 2>&1 | tail -6
           oc_stamp_config_version 2>/dev/null || true
           pause
         else
           printf '%s\n' "$id" > "$ST/selected"
           setsid bash "$HERE/engine.sh" >/dev/null 2>&1 < /dev/null &
           printf '   ✓ установка %s запущена в фоне\n' "$id"; sleep 2
         fi ;;
      3) clear; box "Статус: $(svc_status "$id")" "$(grep -aE '✓|⚠|✗' "$ST/engine.log" 2>/dev/null | tail -8)"; pause ;;
      4) clear; box "Бэкап" "  1) Сделать сейчас" "  2) Восстановить из последнего" "" "  0) Назад"
         ask_num "Выбор: " || continue
         case "$REPLY" in
           1) printf 'backup\n' > "$ST/selected"; bash "$HERE/engine.sh" >/dev/null 2>&1; clear; box "Бэкап" "$(grep -aE '✓|⚠|✗' "$ST/engine.log" | tail -4)"; pause ;;
           2) printf 'restore\n' > "$ST/selected"; bash "$HERE/engine.sh" >/dev/null 2>&1; clear; box "Восстановление" "$(grep -aE '✓|⚠|✗' "$ST/engine.log" | tail -4)"; pause ;;
         esac ;;
      5) rel=$(sed -n '/^relations:/,/^[a-z]/p' "$ROOT/services.d/$id.yaml" 2>/dev/null | grep -oE 'service: [a-z0-9-]+' | awk '{print $2}')
         local rl=(); if [[ -z "$rel" ]]; then rl+=("  нет связей"); else for r in $rel; do rl+=("  • $(aa_get NAME_OF "$r" "$r") ($(svc_status "$r"))"); done; fi
         _clr; box "Связанные сервисы" "${rl[@]}"; pause ;;
      6) local cur; cur=$(awk -v k="$id" '$1==k":"{print $2}' /etc/aistack/web.yaml 2>/dev/null | tr -d '"')
         _clr; box "Домен" "  сейчас: ${cur:-не задан}" "" \
           "  введите домен (например n8n.example.com)" \
           "  Enter — оставить как есть · - — убрать публикацию"
         IFS= read -r a
         # валидация: либо пусто, либо настоящий FQDN
         if [[ "$a" == "-" ]]; then a=""; fi
         if [[ -n "$a" && ! "$a" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?\.[A-Za-z]{2,}$ ]]; then
           _clr; box "Домен" "  ${NO}✗ это не похоже на домен: $a${R}" "" "  пример: n8n.example.com"
           pause; continue
         fi
         if [[ -n "$a" || "$a" == "" ]]; then
           python3 - "$id" "$a" <<'PY' 2>/dev/null
import sys,re,os
sid,host=sys.argv[1],sys.argv[2]
f='/etc/aistack/web.yaml'
lines=open(f).read().splitlines() if os.path.exists(f) else ['web:','  hosts:']
out=[];done=False
for l in lines:
    if re.match(r'\s+'+re.escape(sid)+r':',l): out.append(f'    {sid}: {host}'); done=True
    else: out.append(l)
if not done: out.append(f'    {sid}: {host}')
open(f,'w').write('\n'.join(out)+'\n')
PY
           echo "   ✓ домен сохранён: $a"; sleep 1
         fi ;;
      7) local alts=() _i2 _vn2; for _i2 in "${!REG_IDS[@]}"; do
           _vn2=$(sed -n 's/^variant_of:[[:space:]]*//p' "$ROOT/services.d/${REG_IDS[$_i2]}.yaml" 2>/dev/null | head -1 | tr -d '"')
           # пустой variant_of не должен совпадать с пустым vo — иначе
           # «альтернативами» станут все сервисы без variant_of
           [[ -n "$_vn2" && "$_vn2" == "$vo" ]] && alts+=("${REG_IDS[$_i2]}")
         done
         if (( ${#alts[@]} == 0 )); then
           _clr; box "Сменить реализацию" \
             "  У этого сервиса нет альтернативных реализаций." \
             "" "  Альтернативы появляются, когда в реестре есть сервис" \
             "  с полем variant_of, указывающим на этот." "" "  0) Назад"
           pause; continue
         fi
         local vl=() _k=0; for _i2 in "${alts[@]}"; do _k=$((_k+1)); vl+=("  $_k) $(aa_get NAME_OF "$_i2" "$_i2")"); done
         _clr; box "Реализация" "${vl[@]}"; ask_num "Выбор: " || continue
         (( REPLY>=1 && REPLY<=${#alts[@]} )) && id="${alts[$((REPLY-1))]}" ;;
      8) clear
         local has_data="нет"
         docker ps -a --format '{{.Names}}' 2>/dev/null | grep -qx "$id" && has_data="да (контейнер)"
         box "Удалить $(aa_get NAME_OF "$id" "$id")?" \
           "  Будет удалено:" \
           "    · контейнер и том (если есть): $has_data" \
           "    · запись в web.yaml" \
           "    · настройки в профиле" \
           "  НЕ будет удалено:" \
           "    · бэкапы в S3" \
           "    · пакеты базы" "" \
           "  Введите YES для подтверждения:"
         IFS= read -r a
         if [[ "$a" == "YES" ]]; then
           printf '   удаляю %s…\n' "$id"
           # 1) команда из реестра (если объявлена)
           local ucmd
           ucmd=$(sed -n 's/^uninstall:[[:space:]]*//p' "$ROOT/services.d/$id.yaml" 2>/dev/null | head -1 | sed 's/^"//; s/"$//')
           if [[ -n "$ucmd" ]]; then
             bash -c "$ucmd" >>"$ST/engine.log" 2>&1 || true
           fi
           # 2) docker (если контейнер есть)
           docker rm -f "$id" >/dev/null 2>&1 || true
           docker volume rm "${id}_data" >/dev/null 2>&1 || true
           python3 - "$id" <<'PY' 2>/dev/null
import sys,re,os
sid=sys.argv[1]; f='/etc/aistack/web.yaml'
if os.path.exists(f):
    lines=[l for l in open(f).read().splitlines() if not re.match(r'\s+'+re.escape(sid)+r':', l)]
    open(f,'w').write('\n'.join(lines)+'\n')
PY
           # Caddyfile должен обновиться — иначе домен останется и даст 502
           if caddy_sync; then
             printf '   ✓ Caddyfile обновлён (домен убран)\n'
           else
             printf '   ⚠ Caddyfile не обновлён — проверьте вручную\n'
           fi
           printf '   ✓ %s удалён (настройки в профиле сохранены)\n' "$id"
           pause
           return 0
         fi ;;
    esac
  done
}


# ── мини-библиотека UI (рефакторинг) ────────────────────────────────
aistack_bin() {
  local c
  for c in "${ROOT}/aistack" /root/aistack /opt/aistack/aistack "$(command -v aistack 2>/dev/null)"; do
    [[ -n "$c" && -x "$c" ]] && { printf '%s' "$c"; return 0; }
  done
  return 1
}


# box / ask_num / pause — из lib/tui.sh
run_action() {               # run_action функция [аргументы]
  "$@"; local rc=$?
  (( rc != 0 )) && { printf '%s⚠ действие завершилось с кодом %s%s\n' "$WARN" "$rc" "$R"; }
  return 0
}


# ── Главный экран ────────────────────────────────────────────────────────
# Три состояния: чистый / установка идёт / настроен.
# Технические детали — в меню «Система» (menu_baza), здесь только суть.

# публичные сервисы (kind=service) в порядке показа
main_services() {
  # порядок важен: OpenClaw — основа, остальные после него
  local want="openclaw ghostdesk ollama searxng n8n" id f
  for id in $want; do
    f="$ROOT/services.d/$id.yaml"
    [[ -r "$f" ]] || continue
    grep -q '^kind:[[:space:]]*service' "$f" 2>/dev/null || continue
    printf '%s\n' "$id"
  done
}

# дочерние настройки провайдера (kind=config с parent)
main_children() {  # $1 = id родителя
  local f id p
  for f in "$ROOT"/services.d/*.yaml; do
    [[ -r "$f" ]] || continue
    grep -q '^kind:[[:space:]]*config' "$f" 2>/dev/null || continue
    p=$(sed -n 's/^parent:[[:space:]]*//p' "$f" 2>/dev/null | head -1 | tr -d '"')
    [[ "$p" == "$1" ]] || continue
    id=$(basename "$f" .yaml)
    # показываем только те, что реально настраиваются пользователем
    case "$id" in
      models|memory|stt|tts|web-search|channels) printf '%s\n' "$id" ;;
    esac
  done
}

# короткое имя для главного экрана
main_label() {
  case "$1" in
    openclaw)   printf 'OpenClaw — AI-агент' ;;
    ghostdesk)  printf 'GhostDesk — рабочий стол' ;;
    ollama)     printf 'Ollama — локальные модели' ;;
    searxng)    printf 'SearXNG — поиск' ;;
    n8n)        printf 'N8N — автоматизация' ;;
    wpp)        printf 'Web Panel Proxy' ;;
    *)          printf '%s' "$(aa_get NAME_OF "$1" "$1")" ;;
  esac
}

main_child_label() {
  case "$1" in
    models)     printf 'модели и провайдеры' ;;
    memory)     printf 'память' ;;
    stt)        printf 'распознавание речи' ;;
    tts)        printf 'синтез речи' ;;
    web-search) printf 'веб-поиск' ;;
    channels)   printf 'каналы Telegram' ;;
    *)          printf '%s' "$1" ;;
  esac
}

# готово ли (установлено и работает)
main_ready() {
  local st; st=$(svc_status "$1" 2>/dev/null)
  [[ "$st" == *"✓"* || "$st" == *"работает"* ]]
}

# сколько настроено из скольких
main_progress() {
  local id total=0 done=0
  for id in $(main_services); do
    # VPN не считаем — в бэклоге
    [[ "$id" == "wpp" ]] && continue
    total=$((total+1))
    main_ready "$id" && done=$((done+1))
  done
  printf '%d %d' "$done" "$total"
}

draw_main() {
  local l1 l2
  _clr
  printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"

  # ── заголовок: имя + общий статус
  local _p _d _t
  _p=$(main_progress); _d=${_p% *}; _t=${_p#* }
  local overall ocol="$DIM"
  if job_running; then
    overall="◐ установка"; ocol="$WARN"
  elif (( _d == _t && _t > 0 )); then
    overall="$_d из $_t · всё работает"; ocol="$OK"
  elif (( _d > 0 )); then
    overall="$_d из $_t · настроен частично"; ocol="$WARN"
  else
    overall="0 из $_t · не настроен"
  fi
  local hdr="AI-Stack · $(hostname -s)"
  # правая колонка со статусом
  local pad=$(( W - ${#hdr} - ${#overall} ))
  (( pad < 1 )) && pad=1
  printf '%s║ %s%s%*s%s%s ║%s\n' "$C1" "$B" "$hdr" "$pad" "" "$ocol" "$overall" "$R"
  hr

  # ── установка идёт: прогресс + текущий шаг
  if job_running; then
    local prog st d t pct
    prog=$(cat "$ST/progress" 2>/dev/null || echo "0/1")
    d=${prog%%/*}; t=${prog##*/}; (( t==0 )) && t=1
    pct=$(( d*100/t ))
    st=$(tail -n1 "$ST/status" 2>/dev/null || echo "…")
    row "  Установка  [$(bar $pct)] $pct%   $d из $t" "$WARN"
    row "  сейчас: $st" "$DIM"
    row ""
  # ── завершено недавно: показываем итог
  elif [[ -s "$ST/status" ]]; then
    local lst; lst=$(tail -n1 "$ST/status" 2>/dev/null)
    if [[ -n "$lst" ]]; then
      row "  $lst" "$OK"
      row ""
    fi
  fi

  # ── список сервисов с подпунктами
  local id kids k first=1
  for id in $(main_services); do
    [[ "$id" == "wpp" ]] && continue          # в бэклоге
    if main_ready "$id"; then
      row "  $(printf '%-2s' '✓') $(main_label "$id")" "$OK"
    else
      row "  $(printf '%-2s' '○') $(main_label "$id")" "$DIM"
    fi
    # подпункты: только у OpenClaw, и только если он установлен
    if [[ "$id" == "openclaw" ]] && main_ready "$id"; then
      kids=$(main_children "$id")
      first=1
      for k in $kids; do
        local mark="·" kc="$DIM"
        # проверяем, настроено ли
        case "$k" in
          models)    python3 -c "
import json,sys
try:
    d=json.load(open('$OC_JSON'))
    sys.exit(0 if (d.get('agents',{}).get('defaults',{}).get('model') or {}).get('primary') else 1)
except Exception: sys.exit(1)" 2>/dev/null && { mark="✓"; kc="$OK"; } ;;
          memory)    python3 -c "
import json,sys
try:
    d=json.load(open('$OC_JSON'))
    sys.exit(0 if (d.get('memory',{}).get('search',{}) or {}).get('model') else 1)
except Exception: sys.exit(1)" 2>/dev/null && { mark="✓"; kc="$OK"; } ;;
          stt|tts|web-search|channels)
                     python3 -c "
import json,sys
k='$k'
try:
    d=json.load(open('$OC_JSON'))
except Exception: sys.exit(1)
if k=='stt': sys.exit(0 if (d.get('tools',{}).get('media',{}) or {}).get('models') else 1)
if k=='tts':
    t=d.get('tts') or {}
    sys.exit(0 if t.get('provider') and t.get('auto') not in (None,'off') else 1)
if k=='web-search': sys.exit(0 if (d.get('tools',{}).get('web',{}).get('search') or {}).get('enabled') else 1)
if k=='channels': sys.exit(0 if (d.get('channels',{}).get('telegram') or {}).get('enabled') else 1)
sys.exit(1)" 2>/dev/null && { mark="✓"; kc="$OK"; } ;;
        esac
        row "       $mark $(main_child_label "$k")" "$kc"
      done
    fi
  done

  # ── подсказка, если чего-то не хватает
  local hint=""
  if ! main_ready openclaw; then
    hint="OpenClaw не установлен — начните с 1) Сервисы"
  elif ! python3 -c "
import json,sys
try:
    d=json.load(open('$OC_JSON'))
    sys.exit(0 if (d.get('agents',{}).get('defaults',{}).get('model') or {}).get('primary') else 1)
except Exception: sys.exit(1)" 2>/dev/null; then
    hint="Модель агента не выбрана — 1) Сервисы → OpenClaw → Настройки"
  fi
  if [[ -n "$hint" ]]; then
    row ""
    row "  ⚠ $hint" "$WARN"
  fi

  row ""
  row "  1) Сервисы"
  row "  2) Назначение сервера"
  row "  3) Настройки"
  row "  4) Система"
  row "  5) Диагностика"
  row "  6) Ссылки"
  row "  0) Выход"
  printf '%s╚%s╝%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"

  printf '\n'
  if job_running; then
    printf '   %sУстановка идёт — можно менять выбор (попадёт в очередь) · Enter обновить · 7 лог · 0 выход%s\n' "$WARN" "$R"
  else
    printf '   %sномер + Enter · пустой Enter — обновить%s\n' "$DIM" "$R"
  fi
  printf '   %s> %s' "$C2" "$R"
}

# Hermes Agent: выбор образа — обычный или с рабочим столом.
hermes_setup() {
  local a cur
  cur=$(grep -m1 '^HERMES_EDITION=' /etc/aistack/hermes.env 2>/dev/null | cut -d= -f2)
  cur=${cur:-stable}
  while :; do
    _clr
    box "Hermes Agent" \
      "  сейчас: $cur" \
      "" \
      "  1) Обычный           2.2 ГБ" \
      "     Чат, инструменты, терминал, каналы." \
      "" \
      "  2) С рабочим столом  5.5 ГБ" \
      "     Плюс VNC, Chromium и computer-use (cua-driver)." \
      "     Агент видит экран и кликает — как у ChatGPT." \
      "" \
      "  ⓘ образ скачивается один раз, дальше переключение мгновенно" \
      "" "  0) Назад"
    ask_num "Выбор [0-2]: " || continue
    a="$REPLY"
    case "$a" in
      0) return 0 ;;
      1|2)
        local img=stable
        [[ "$a" == "2" ]] && img=stable-desktop
        mkdir -p /etc/aistack
        if grep -q '^HERMES_EDITION=' /etc/aistack/hermes.env 2>/dev/null; then
          sed -i.bak "s|^HERMES_EDITION=.*|HERMES_EDITION=$img|" /etc/aistack/hermes.env
          rm -f /etc/aistack/hermes.env.bak
        else
          printf 'HERMES_EDITION=%s\n' "$img" > /etc/aistack/hermes.env
        fi
        chmod 600 /etc/aistack/hermes.env
        _clr
        echo "   образ: nousresearch/hermes-agent:$img"
        echo "   пересоздаю контейнер…"
        if type bm_set >/dev/null 2>&1 || [[ -n "${BASH_SOURCE[0]:-}" ]]; then :; fi
        # перезапуск через движок
        echo "hermes" > "$ST/selected"
        rm -f "$ST/status" "$ST/done" "$ST/errors" "$ST/stopped"
        run_action bash "$HERE/engine.sh" >/dev/null 2>&1
        _clr
        box "Hermes Agent" "$(grep -aE '✓|⚠|✗' "$ST/engine.log" 2>/dev/null | tail -4)"
        pause ;;
    esac
  done
}

# Выбор рабочего окружения агента (три варианта, взаимоисключающие).
browser_setup() {
  # рабочие окружения агента (можно несколько одновременно): dk_status/dk_set/dk_off
  local a
  while :; do
    _clr
    dk_status
    echo
    echo "  1) вкл/выкл builtin    2) вкл/выкл ghostdesk   3) вкл/выкл obscura   4) вкл/выкл hermes"
    echo "  5) pairing Chrome-расширения / топология"
    echo "  0) Назад"
    ask_num "Выбор [0-4]: " || continue
    a="$REPLY"
    local mode=""
    case "$a" in
      0) return 0 ;;
      1) mode=builtin ;;
      2) mode=ghostdesk ;;
      3) mode=obscura ;;
      4) mode=hermes ;;
      5)
        _clr
        bm_topology_status
        echo
        if oc_is_remote; then
          bm_pair node || true
        else
          echo "  pairing для Chrome-расширения:"
          echo "    browser-node (Chrome → Mac → gateway): на Mac выполни  aistack browser pair node"
          echo "    direct-remote (Chrome → gateway):       здесь выполни  aistack browser pair direct wss://<домен>"
        fi
        pause
        continue ;;
      *) continue ;;
    esac
    # переключаем состояние выбранного окружения
    case "$mode" in
      builtin)  if dk_builtin_on  2>/dev/null; then dk_off builtin;   else dk_set builtin;   fi ;;
      ghostdesk) if dk_ghostdesk_on 2>/dev/null; then dk_off ghostdesk; else dk_set ghostdesk; fi ;;
      obscura)  if dk_obscura_on  2>/dev/null; then dk_off obscura;   else dk_set obscura;   fi ;;
      hermes)   if dk_hermes_on   2>/dev/null; then dk_off hermes;    else dk_set hermes;    fi ;;
    esac
    sleep 2
  done
}

# ── Первый запуск: выбор сервисов прямо на главном экране ────────────────
# Показывается, когда ничего не установлено. Цифры переключают галочки,
# Enter запускает установку выбранного.

draw_first_run() {
  _clr
  printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  local hdr="AI-Stack · $(hostname -s)" ov="○ первый запуск"
  local pad=$(( W - ${#hdr} - ${#ov} ))
  (( pad < 1 )) && pad=1
  printf '%s║ %s%s%*s%s%s ║%s\n' "$C1" "$B" "$hdr" "$pad" "" "$DIM" "$ov" "$R"
  hr
  row ""
  row "  Выберите, что установить. Потом можно изменить в «Сервисы»." "$DIM"
  row ""

  local id i=0 mark extra k
  for id in $(main_services); do
    [[ "$id" == "wpp" ]] && continue
    i=$((i+1))
    mark=" "; [[ "$(aa_get CHOSEN "$id" 0)" == 1 ]] && mark="x"
    extra=""
    [[ "$id" == "openclaw" ]] && extra="   основа"
    row "   [$mark] $i) $(printf '%-26s' "$(main_label "$id")")$extra" 
    if [[ "$id" == "openclaw" ]]; then
      for k in models memory stt web-search tts channels; do
        row "          · $(main_child_label "$k")" "$DIM"
      done
    fi
  done
  row ""
  row "  Понадобится: API-ключ провайдера моделей (RouterAI, Timeweb и др.)" "$DIM"
  row "               домен — если нужен доступ снаружи" "$DIM"
  row ""
  printf '%s╚%s╝%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
  printf '\n'
  printf '   %sцифра — выбрать/снять · Enter — установить · 0 — выйти%s\n' "$DIM" "$R"
  printf '   %s> %s' "$C2" "$R"
}

# обработка ввода на экране первого запуска: возвращает 0 — выйти из режима
first_run_input() {  # $1 = ввод
  local a="$1" ids id i=0
  if [[ -z "$a" ]]; then
    # Enter: установить выбранное
    ids=$(sel_ids)
    if [[ -z "$ids" ]]; then
      echo "   ${WARN}ничего не выбрано — отметьте хотя бы OpenClaw${R}"; sleep 1; return 1
    fi
    printf '%s\n' $ids > "$ST/selected" 2>/dev/null || { mkdir -p "$ST"; printf '%s\n' $ids > "$ST/selected"; }
    # R7: preflight — проверить критичные хосты до старта установки
    if type pf_gate >/dev/null 2>&1; then
      _clr
      pf_gate || return 1
    fi
    setsid bash "$HERE/engine.sh" >"$ST/engine.log" 2>&1 </dev/null &
    echo "   ${OK}Установка запущена: $ids${R}"; sleep 2
    return 0
  fi
  case "$a" in
    0|q|Q) clear; exit 0 ;;
    *)
      if [[ "$a" =~ ^[0-9]+$ ]]; then
        for id in $(main_services); do
          [[ "$id" == "wpp" ]] && continue
          i=$((i+1))
          if (( a == i )); then
            if [[ "$(aa_get CHOSEN "$id" 0)" == 1 ]]; then aa_set CHOSEN "$id" 0; else add_with_deps "$id"; fi
            type st_save_selected >/dev/null 2>&1 && st_save_selected $(sel_ids)
            break
          fi
        done
      fi ;;
  esac
  return 1
}


# первый запуск: пока OpenClaw не установлен — экран выбора сервисов
first_run_mode() {
  main_ready openclaw && return 1
  return 0
}


# Если AISTACK_NO_MAIN=1 — только загружаем функции (для тестов/автоматизации)
if [[ -z "${AISTACK_NO_MAIN:-}" ]]; then
preflight
mkdir -p "$ST"
if ! job_running; then rm -f "$ST/status" "$ST/progress"; echo "0/0" > "$ST/progress"; fi
trap 'stty sane 2>/dev/null; _clr' EXIT

PROVIDER_IDX="${PROVIDER_IDX:-0}"
while :; do
  if first_run_mode; then
    draw_first_run
    if IFS= read -r ans; then
      first_run_input "$ans" && continue
    fi
    continue
  fi
  draw_main
  if IFS= read -r ans; then
    case "$ans" in
      1) menu_services_list
         if job_running; then
           sel_ids > "$ST/queue" 2>/dev/null || true
           echo "   ${OK}Добавлено в очередь: $(sel_ids)${R}"; sleep 1
         fi ;;
      2) menu_roles ;;
      3) settings_menu ;;
      4) menu_baza ;;
      5) menu_service
         if job_running; then echo "   ${WARN}установка уже идёт${R}"; sleep 1
         else
           ids=$(sel_ids)
           if [[ -z "$ids" ]]; then echo "   ${NO}не выбрано ни одного сервиса${R}"; sleep 1
           else
             printf '%s\n' $ids > "$ST/selected"
             SELECTED="$ids" PROVIDER_NAME="${PROV_NAMES[$PROVIDER_IDX]:-}" \
               DOMAIN="$DOMAIN" ACME_EMAIL="$ACME_EMAIL" profile_save >/dev/null 2>&1 || true
             setsid bash "$HERE/engine.sh" >"$ST/engine.log" 2>&1 </dev/null &
             echo "   ${OK}Установка запущена в фоне${R}"; sleep 1
           fi
         fi ;;
      v) mkdir -p "$ST"; printf 'verify\n' > "$ST/selected"
         bash "$HERE/engine.sh" >/dev/null 2>&1
         _clr; printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         row "Проверка сервера" "$B"; hr
         tail -n 14 "$ST/engine.log" 2>/dev/null | colored_log
         printf '%s╚%s╝%s\n\n   Enter — назад' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         read -r _ ;;
      6) menu_open ;;
      7) clear; printf '%sЛог установки (q — назад)%s\n\n' "$B" "$R"
         tail -n 40 "$ST/engine.log" 2>/dev/null | colored_log | less -R ;;
      e|E) clear; printf '%s╔%s╗%s\n' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         row "Ошибка — последние строки" "$NO"; hr
         grep -a '✗\|⚠\|rror' "$ST/engine.log" 2>/dev/null | tail -10 | colored_log
         printf '%s╚%s╝%s\n\n   Enter — назад' "$C1" "$(printf '═%.0s' $(seq 1 $((W+2))))" "$R"
         read -r _ ;;
      0|q|Q) clear; exit 0 ;;
      l|L) [[ "${AISTACK_LANG:-ru}" == "ru" ]] && AISTACK_LANG=en || AISTACK_LANG=ru
           echo "   язык: $AISTACK_LANG"; sleep 1 ;;
      "") : ;;
    esac
  fi
done
fi
