#!/usr/bin/env bash
# Наблюдение за обновлением OpenClaw на сервере.
# Запускать НА СЕРВЕРЕ в фоне: он пишет снимки состояния в журнал.
#   watch-openclaw-update.sh start|stop|status|report
set -uo pipefail
ROOT="${APPSTACK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
WSTATE=/var/lib/appstack/oc-watch
WLOG="$WSTATE/watch.log"
WINTERVAL="${WINTERVAL:-10}"

_w_snapshot() {
  local u; u=$(id -u openclaw 2>/dev/null || echo 1000)
  local cli gw pkg cfg md5 rels
  cli=$(runuser -u openclaw -- env HOME=/home/openclaw PATH=/usr/local/bin:/usr/bin:/bin \
        openclaw --version 2>/dev/null | awk '{print $2}')
  gw=$(runuser -u openclaw -- env XDG_RUNTIME_DIR=/run/user/$u systemctl --user is-active openclaw-gateway 2>/dev/null)
  pkg=$(python3 -c "
import json
try: print(json.load(open('/home/openclaw/.openclaw/git-install/openclaw/package.json')).get('version',''))
except Exception: print('')" 2>/dev/null)
  cfg=$(python3 -c "
import json
try: print(json.load(open('/home/openclaw/.openclaw/openclaw.json')).get('meta',{}).get('lastTouchedVersion',''))
except Exception: print('')" 2>/dev/null)
  md5=$(md5sum /home/openclaw/.openclaw/openclaw.json 2>/dev/null | cut -c1-12)
  rels=$(ls /home/openclaw/.openclaw/git-install/releases/ 2>/dev/null | grep -c . )
  printf '%s cli=%s gw=%s pkg=%s cfg=%s rels=%s md5=%s\n' \
    "$(date -Is)" "${cli:-—}" "${gw:-—}" "${pkg:-—}" "${cfg:-—}" "${rels:-0}" "${md5:-—}"
}

w_start() {
  mkdir -p "$WSTATE"
  if pgrep -f "watch-openclaw-update.sh run" >/dev/null 2>&1; then
    echo "наблюдатель уже работает"; return 0
  fi
  echo "начало наблюдения: $(date -Is)" >> "$WLOG"
  _w_snapshot >> "$WLOG"
  setsid nohup bash "$0" run >>"$WLOG" 2>&1 < /dev/null &
  echo "✓ наблюдатель запущен (интервал ${WINTERVAL}s), журнал: $WLOG"
}

w_run() {
  local prev=""
  while :; do
    local cur; cur=$(_w_snapshot)
    if [[ "$cur" != "$prev" ]]; then
      echo "$cur" >> "$WLOG"
      prev="$cur"
    fi
    sleep "$WINTERVAL"
  done
}

w_stop() {
  pkill -f "watch-openclaw-update.sh run" 2>/dev/null && echo "✓ наблюдатель остановлен" || echo "наблюдатель не работал"
  echo "конец наблюдения: $(date -Is)" >> "$WLOG" 2>/dev/null
}

w_status() {
  if pgrep -f "watch-openclaw-update.sh run" >/dev/null 2>&1; then
    echo "наблюдатель: работает"
  else
    echo "наблюдатель: остановлен"
  fi
  echo "журнал: $WLOG ($(wc -l < "$WLOG" 2>/dev/null || echo 0) строк)"
}

w_report() {
  echo "История OpenClaw (изменения состояния)"
  echo "──────────────────────────────────────────────────────────────"
  [[ -r "$WLOG" ]] || { echo "журнала нет"; return 1; }
  # показываем только строки, где что-то изменилось
  awk '{key=$2" "$3" "$4" "$5" "$6" "$7; if(key!=prev){print; prev=key}}' "$WLOG"
}

case "${1:-status}" in
  start)  w_start ;;
  stop)   w_stop ;;
  status) w_status ;;
  report) w_report ;;
  run)    w_run ;;
  snap)   _w_snapshot ;;
  *) echo "использование: $0 start|stop|status|report|snap" >&2; exit 1 ;;
esac
