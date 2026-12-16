#!/usr/bin/env bash
# Резервное копирование по расписанию через systemd timer.
# Ежедневно в 03:30 (локальное время сервера), с рандомизацией до 15 минут.

BT_SERVICE=/etc/systemd/system/aistack-backup.service
BT_TIMER=/etc/systemd/system/aistack-backup.timer
BT_ONCAL="${AISTACK_BACKUP_ONCAL:-*-*-* 03:30:00}"

backup_timer_install() {
  local oncal="${1:-$BT_ONCAL}"
  local root; root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

  cat > "$BT_SERVICE" <<UNIT
[Unit]
Description=AI-Stack backup (restic + docker volumes)
Documentation=man:aistack(1)
After=docker.service network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/aistack backup
Nice=10
IOSchedulingClass=idle
# не запускать дважды
ExecStartPre=/bin/sh -c 'exec 9>/run/aistack-backup.lock; flock -n 9 || exit 1'
TimeoutStartSec=3h
UNIT

  cat > "$BT_TIMER" <<UNIT
[Unit]
Description=AI-Stack backup schedule
Documentation=man:aistack(1)

[Timer]
OnCalendar=${oncal}
RandomizedDelaySec=15m
Persistent=true
Unit=aistack-backup.service

[Install]
WantedBy=timers.target
UNIT

  systemctl daemon-reload
  systemctl enable --now aistack-backup.timer >/dev/null 2>&1
  echo "✓ бэкап по расписанию: ${oncal} (systemd timer)"
  echo "  служба: $BT_SERVICE"
  echo "  таймер: $BT_TIMER"
  echo "  следующий запуск: $(systemctl show aistack-backup.timer -p NextElapseUSecRealtime --value 2>/dev/null | cut -c1-19)"
}

backup_timer_status() {
  if [[ ! -f "$BT_TIMER" ]]; then
    echo "Таймер бэкапа не установлен"
    echo "  установить: aistack backup schedule on"
    return 1
  fi
  echo "Бэкап по расписанию"
  echo "────────────────────────────────────────────"
  printf '  таймер:   %s\n' "$(systemctl is-active aistack-backup.timer 2>/dev/null)"
  printf '  включён:  %s\n' "$(systemctl is-enabled aistack-backup.timer 2>/dev/null)"
  printf '  расписание: %s\n' "$(grep '^OnCalendar=' "$BT_TIMER" 2>/dev/null | cut -d= -f2-)"
  local next; next=$(systemctl show aistack-backup.timer -p NextElapseUSecRealtime --value 2>/dev/null | cut -c1-19)
  [[ -n "$next" ]] && printf '  следующий: %s\n' "$next"
  local last; last=$(systemctl show aistack-backup.service -p ExecMainExitTimestamp --value 2>/dev/null | cut -c1-19)
  [[ -n "$last" ]] && printf '  последний: %s\n' "$last"
  echo
  echo "  история бэкапов:"
  tail -3 /var/lib/aistack/backup-history.log 2>/dev/null | sed 's/^/    /'
}

backup_timer_remove() {
  systemctl disable --now aistack-backup.timer >/dev/null 2>&1 || true
  rm -f "$BT_TIMER" "$BT_SERVICE"
  systemctl daemon-reload
  echo "✓ таймер бэкапа удалён"
}

backup_schedule() {
  local mode="${1:-status}"
  shift || true
  case "$mode" in
    on|install) backup_timer_install "$@" ;;
    off|remove) backup_timer_remove ;;
    status|"")  backup_timer_status ;;
    *) echo "использование: aistack backup schedule [on|off|status] [OnCalendar]" >&2; return 1 ;;
  esac
}
