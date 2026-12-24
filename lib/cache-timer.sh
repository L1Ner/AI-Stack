#!/usr/bin/env bash
# Автотюн провайдеров RouterAI по статистике кэша (systemd timer).
# Ежедневно в 04:15: aistack models cache-rank --apply
# (sticky: первый провайдер меняется только если новый дешевле >10%).

CT_SERVICE=/etc/systemd/system/aistack-cache-tune.service
CT_TIMER=/etc/systemd/system/aistack-cache-tune.timer
CT_ONCAL="${AISTACK_CACHE_ONCAL:-*-*-* 04:15:00}"

cache_tune_timer_install() {
  local oncal="${1:-$CT_ONCAL}"

  cat > "$CT_SERVICE" <<UNIT
[Unit]
Description=AI-Stack cache-tune (RouterAI provider order by cache hit rate)
Documentation=man:aistack(1)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/aistack models cache-rank --apply
Nice=10
TimeoutStartSec=10min
UNIT

  cat > "$CT_TIMER" <<UNIT
[Unit]
Description=AI-Stack cache-tune schedule
Documentation=man:aistack(1)

[Timer]
OnCalendar=${oncal}
RandomizedDelaySec=10m
Persistent=true
Unit=aistack-cache-tune.service

[Install]
WantedBy=timers.target
UNIT

  systemctl daemon-reload
  systemctl enable --now aistack-cache-tune.timer >/dev/null 2>&1
  echo "✓ автотюн провайдеров по кэшу: ${oncal} (systemd timer)"
  echo "  служба: $CT_SERVICE"
  echo "  таймер: $CT_TIMER"
  echo "  следующий запуск: $(systemctl show aistack-cache-tune.timer -p NextElapseUSecRealtime --value 2>/dev/null | cut -c1-19)"
}

cache_tune_timer_remove() {
  systemctl disable --now aistack-cache-tune.timer >/dev/null 2>&1 || true
  rm -f "$CT_TIMER" "$CT_SERVICE"
  systemctl daemon-reload
  echo "✓ автотюн по кэшу выключен"
}

cache_tune_timer_status() {
  if [[ ! -f "$CT_TIMER" ]]; then
    echo "Автотюн провайдеров по кэшу не установлен"
    echo "  включить: aistack models cache-tune on"
    return 1
  fi
  echo "Автотюн провайдеров по кэшу"
  echo "────────────────────────────────────────────"
  echo "  таймер: $(systemctl is-active aistack-cache-tune.timer 2>/dev/null) / $(systemctl is-enabled aistack-cache-tune.timer 2>/dev/null)"
  echo "  расписание: $(systemctl show aistack-cache-tune.timer -p TimersCalendar --value 2>/dev/null | head -1)"
  echo "  следующий запуск: $(systemctl show aistack-cache-tune.timer -p NextElapseUSecRealtime --value 2>/dev/null | cut -c1-19)"
  echo "  последний запуск: $(systemctl show aistack-cache-tune.service -p ExecMainExitTimestamp --value 2>/dev/null | cut -c1-19) (код: $(systemctl show aistack-cache-tune.service -p ExecMainStatus --value 2>/dev/null))"
  local stf=/var/lib/aistack/cache-tune-state.json
  if [[ -r "$stf" ]]; then
    echo "  состояние primary (sticky, смена не чаще --min-interval):"
    python3 - "$stf" <<'PYST' 2>/dev/null || true
import json, sys, time
try: d = json.load(open(sys.argv[1]))
except Exception: raise SystemExit
now = int(time.time())
for m, v in (d.get("models") or {}).items():
    ch = int(v.get("changed_at") or 0)
    age = ("%.1f дн назад" % ((now - ch) / 86400)) if ch else "—"
    print("   %-44s %-16s %s" % (m[:44], v.get("primary") or "—", age))
PYST
  fi
}

# Команда: aistack models cache-tune on|off|status|run
models_cache_tune() {
  case "${1:-status}" in
    on)     cache_tune_timer_install "${2:-}" ;;
    off)    cache_tune_timer_remove ;;
    status|"") cache_tune_timer_status ;;
    run)    shift || true; models_cache_rank --apply "$@" ;;
    *)      echo "использование: aistack models cache-tune on|off|status|run" >&2; return 1 ;;
  esac
}
