#!/usr/bin/env bash
# Управление сервисами: запуск/остановка/статус + автозапуск.
# GhostDesk — docker-контейнер, Ollama — systemd-служба.
# Остановка НЕ удаляет данные: они на диске (bind-mount / docker volume).

_svc_kind() {  # docker | systemd | unknown
  case "$1" in
    ghostdesk) echo docker ;;
    ollama)    echo systemd ;;
    n8n|searxng|hermes|redroid) echo docker ;;
    ws-scrcpy) echo systemd ;;
    *)         echo unknown ;;
  esac
}

_svc_data() {  # где данные (для честного сообщения)
  case "$1" in
    ghostdesk) echo "/opt/ghostdesk/home" ;;
    ollama)    echo "/usr/share/ollama" ;;
    n8n)       echo "docker volume n8n_data" ;;
    hermes)    echo "/root/.hermes" ;;
    searxng)   echo "/etc/aistack/searxng" ;;
    redroid)   echo "/opt/redroid/data" ;;
    ws-scrcpy) echo "/opt/ws-scrcpy" ;;
    *)         echo "—" ;;
  esac
}

_svc_mem() {
  local id="$1" kind; kind=$(_svc_kind "$id")
  case "$kind" in
    docker)
      docker stats --no-stream --format '{{.MemUsage}}' "$id" 2>/dev/null | head -1 | cut -d/ -f1 | tr -d ' ' ;;
    systemd)
      local b; b=$(systemctl show "$id" -p MemoryCurrent --value 2>/dev/null)
      [[ -n "$b" && "$b" != "[not set]" && "$b" -gt 0 ]] 2>/dev/null && \
        awk -v b="$b" 'BEGIN{printf "%.0f MiB", b/1048576}' || echo "0 MiB" ;;
    *) echo "—" ;;
  esac
}

_svc_state() {
  local id="$1" kind; kind=$(_svc_kind "$id")
  case "$kind" in
    docker)
      docker inspect "$id" --format '{{.State.Status}}' 2>/dev/null | tr -d '\n' || echo "нет" ;;
    systemd)
      systemctl is-active "$id" 2>/dev/null || echo "inactive" ;;
    *) echo "неизвестно" ;;
  esac
}

_svc_autostart() {
  local id="$1" kind; kind=$(_svc_kind "$id")
  case "$kind" in
    docker)
      local p; p=$(docker inspect "$id" --format '{{.HostConfig.RestartPolicy.Name}}' 2>/dev/null)
      [[ "$p" == "unless-stopped" || "$p" == "always" ]] && echo "вкл" || echo "выкл" ;;
    systemd)
      systemctl is-enabled "$id" >/dev/null 2>&1 && echo "вкл" || echo "выкл" ;;
    *) echo "—" ;;
  esac
}

svc_status_one() {
  local id="$1"
  printf '  %-12s %-12s память: %-10s автозапуск: %-4s данные: %s\n' \
    "$id" "$(_svc_state "$id")" "$(_svc_mem "$id")" "$(_svc_autostart "$id")" "$(_svc_data "$id")"
}

svc_list() {
  echo "Сервисы"
  echo "──────────────────────────────────────────────────────────────────────"
  local id
  for id in ghostdesk ollama n8n searxng hermes redroid ws-scrcpy; do
    svc_status_one "$id"
  done
  echo
  echo "Остановка не удаляет данные: они на диске."
  echo "Автозапуск: aistack <сервис> autostart on|off"
}

svc_stop() {
  local id="${1:?сервис}" kind; kind=$(_svc_kind "$id")
  [[ "$kind" == unknown ]] && { echo "неизвестный сервис: $id" >&2; return 1; }
  local st; st=$(_svc_state "$id")
  if [[ "$st" == "exited" || "$st" == "inactive" || "$st" == "нет контейнера" ]]; then
    echo "→ $id уже остановлен"
    return 0
  fi
  local mem; mem=$(_svc_mem "$id")
  echo "→ останавливаю $id (освободится ~$mem)"
  case "$kind" in
    docker)  docker stop "$id" >/dev/null 2>&1 ;;
    systemd) systemctl stop "$id" >/dev/null 2>&1 ;;
  esac
  sleep 2
  echo "  состояние: $(_svc_state "$id")"
  echo "  данные целы: $(_svc_data "$id")"
  [[ "$id" == "ghostdesk" ]] && echo "  ⚠ MCP ghostdesk недоступен, пока контейнер остановлен"
  [[ "$id" == "ollama" ]] && echo "  ⚠ локальные модели недоступны, пока служба остановлена"
}

svc_start() {
  local id="${1:?сервис}" kind; kind=$(_svc_kind "$id")
  [[ "$kind" == unknown ]] && { echo "неизвестный сервис: $id" >&2; return 1; }
  echo "→ запускаю $id"
  case "$kind" in
    docker)
      docker start "$id" >/dev/null 2>&1 || { echo "  ✗ контейнер $id не создан — установите сервис" >&2; return 1; }
      local i=0
      while (( i < 20 )); do
        [[ "$(docker inspect "$id" --format '{{.State.Health.Status}}' 2>/dev/null)" == "healthy" ]] && break
        sleep 2; i=$((i+1))
      done ;;
    systemd)
      systemctl start "$id" >/dev/null 2>&1
      sleep 3 ;;
  esac
  echo "  состояние: $(_svc_state "$id")  память: $(_svc_mem "$id")"
}

svc_autostart_set() {
  local id="${1:?сервис}" mode="${2:?on|off}" kind; kind=$(_svc_kind "$id")
  [[ "$kind" == unknown ]] && { echo "неизвестный сервис: $id" >&2; return 1; }
  case "$mode" in
    on|off) ;;
    *) echo "укажи: on | off" >&2; return 1 ;;
  esac
  case "$kind" in
    docker)
      if [[ "$mode" == "on" ]]; then
        docker update --restart unless-stopped "$id" >/dev/null 2>&1
      else
        docker update --restart no "$id" >/dev/null 2>&1
      fi ;;
    systemd)
      if [[ "$mode" == "on" ]]; then systemctl enable "$id" >/dev/null 2>&1
      else systemctl disable "$id" >/dev/null 2>&1; fi ;;
  esac
  # запомнить в профиле
  if [[ -f /etc/aistack/profile.yaml ]]; then
    if grep -q "^  ${id}_autostart:" /etc/aistack/profile.yaml 2>/dev/null; then
      sed -i.bak "s|^  ${id}_autostart:.*|  ${id}_autostart: $mode|" /etc/aistack/profile.yaml
    else
      printf '  %s_autostart: %s\n' "$id" "$mode" >> /etc/aistack/profile.yaml
    fi
    rm -f /etc/aistack/profile.yaml.bak
  fi
  echo "✓ автозапуск $id: $mode (сейчас: $(_svc_autostart "$id"))"
}

# общая память: используется контейнерами/службами и свободно ли
svc_memory_report() {
  local total avail used
  total=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)
  avail=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
  used=$((total - avail))
  echo "Память сервера"
  echo "──────────────────────────────────────────────────────────"
  printf '  всего: %s МБ · занято: %s МБ · свободно: %s МБ\n' "$total" "$used" "$avail"
  echo
  local id
  for id in ghostdesk ollama n8n searxng hermes; do
    local st; st=$(_svc_state "$id")
    [[ "$st" == "running" || "$st" == "active" ]] || continue
    printf '  %-12s %s\n' "$id" "$(_svc_mem "$id")"
  done
}

# Пересобрать индексы памяти у всех агентов (после смены модели эмбеддингов).
svc_memory_reindex() {
  local state; state=$(oc_state 2>/dev/null || echo /home/openclaw/.openclaw)
  local cfg="$state/openclaw.json"
  local u; u=$(id -u openclaw 2>/dev/null || echo 1000)
  local memmodel
  memmodel=$(python3 -c "
import json
try: print(json.load(open('$cfg')).get('memory',{}).get('search',{}).get('model','') or '')
except Exception: print('')" 2>/dev/null)

  echo "Переиндексация памяти"
  echo "────────────────────────────────────────────"
  echo "  модель в конфиге: ${memmodel:-не задана}"

  # 1. какие SecretRef в конфиге не разрешаются?
  local missing
  missing=$(runuser -u openclaw -- env HOME=/home/openclaw XDG_RUNTIME_DIR=/run/user/$u \
    PATH=/usr/local/bin:/usr/bin:/bin openclaw secrets store list 2>/dev/null | awk '{print $1}' | sort)
  local refs
  refs=$(python3 - "$cfg" <<'PY'
import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception: raise SystemExit
out=set()
def walk(o):
    if isinstance(o,dict):
        if o.get('source')=='store' and o.get('id'): out.add(o['id'])
        for v in o.values(): walk(v)
    elif isinstance(o,list):
        for v in o: walk(v)
walk(d)
print('\n'.join(sorted(out)))
PY
)
  local miss=""
  local r
  for r in $refs; do
    grep -qx "$r" <<< "$missing" 2>/dev/null || miss+="$r "
  done

  if [[ -n "$miss" ]]; then
    echo
    echo "  ⚠ нет в store: $miss"
    echo "  ⓘ memory index резолвит ВСЕ секреты конфига — с отсутствующими упадёт."
    echo "    Временно отключаю ссылки, после переиндексации верну как было."
    cp "$cfg" /tmp/aistack-memreindex.bak 2>/dev/null
    python3 - "$cfg" $miss <<'PY'
import json,sys
cfg=sys.argv[1]; missing=set(sys.argv[2:])
d=json.load(open(cfg))
def strip(o):
    if isinstance(o,dict):
        if o.get('source')=='store' and o.get('id') in missing:
            return None
        return {k: strip(v) for k,v in o.items() if strip(v) is not None or not isinstance(v,dict)}
    if isinstance(o,list):
        return [strip(v) for v in o if strip(v) is not None]
    return o
# выключаем провайдеров/плагины/каналы, у которых ключ отсутствует
for pid,pr in list((d.get('models',{}).get('providers') or {}).items()):
    k=(pr or {}).get('apiKey')
    if isinstance(k,dict) and k.get('id') in missing:
        d['models']['providers'].pop(pid)
for sec in ('plugins','skills'):
    for name,e in list((d.get(sec,{}).get('entries') or {}).items()):
        txt=json.dumps(e)
        if any(m in txt for m in missing): e['enabled']=False
tg=(d.get('channels',{}) or {}).get('telegram')
if tg and isinstance(tg.get('botToken'),dict) and tg['botToken'].get('id') in missing:
    tg['enabled']=False
json.dump(d,open(cfg,'w'),ensure_ascii=False,indent=2)
print('    временный конфиг записан')
PY
    chown openclaw:openclaw "$cfg" 2>/dev/null || true
    local restored=1
  else
    echo "  ✓ все секреты на месте"
    local restored=0
  fi

  # 2. gateway должен быть остановлен (offline-операция)
  local was_active
  was_active=$(runuser -u openclaw -- env XDG_RUNTIME_DIR=/run/user/$u systemctl --user is-active openclaw-gateway 2>/dev/null || true)
  if [[ "$was_active" == "active" ]]; then
    echo "  → останавливаю gateway (memory index — offline)"
    runuser -u openclaw -- env XDG_RUNTIME_DIR=/run/user/$u systemctl --user stop openclaw-gateway >/dev/null 2>&1
    sleep 4
  fi

  # 3. переиндексация по всем агентам
  echo
  local a done_n=0 fail_n=0
  for a in $(python3 -c "
import json
try:
    d=json.load(open('$cfg'))
    print(' '.join((d.get('agents',{}).get('entries') or {}).keys()))
except Exception: pass" 2>/dev/null); do
    printf '  %-12s ' "$a"
    if runuser -u openclaw -- env HOME=/home/openclaw XDG_RUNTIME_DIR=/run/user/$u \
         PATH=/usr/local/bin:/usr/bin:/bin timeout 180 \
         openclaw memory index --agent "$a" >/tmp/_mi.log 2>&1; then
      local _n _no; _n=$(grep -oE '[0-9]+ files indexed' /tmp/_mi.log 2>/dev/null | head -1 || true)
      _no=$(grep -c "No memory files" /tmp/_mi.log 2>/dev/null || true)
      if [[ "${_no:-0}" -gt 0 ]]; then echo "— нет файлов памяти"; else echo "✓ ${_n:-готово}"; fi
      done_n=$((done_n+1))
    else
      local _e; _e=$(grep -oE 'unresolved|ECONNREFUSED|No memory files' /tmp/_mi.log 2>/dev/null | head -1 || true)
      echo "✗ ${_e:-ошибка}"
      fail_n=$((fail_n+1))
    fi
  done
  rm -f /tmp/_mi.log

  # 4. вернуть конфиг и поднять gateway
  if (( restored )); then
    cp /tmp/aistack-memreindex.bak "$cfg" 2>/dev/null
    chown openclaw:openclaw "$cfg" 2>/dev/null || true
    rm -f /tmp/aistack-memreindex.bak
    echo
    echo "  ✓ конфиг восстановлен"
  fi
  if [[ "$was_active" == "active" ]]; then
    runuser -u openclaw -- env XDG_RUNTIME_DIR=/run/user/$u systemctl --user start openclaw-gateway >/dev/null 2>&1
    sleep 12
    echo "  gateway: $(runuser -u openclaw -- env XDG_RUNTIME_DIR=/run/user/$u systemctl --user is-active openclaw-gateway)"
  fi

  echo
  echo "  переиндексировано: $done_n, ошибок: $fail_n"
  return 0
}
