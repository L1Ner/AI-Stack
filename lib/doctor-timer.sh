#!/usr/bin/env bash
# Диагностика по расписанию: systemd timer → aistack doctor --notify.
# Отчёт уходит в Telegram. Ежедневно в 09:00 (локальное время сервера).

DT_SERVICE=/etc/systemd/system/aistack-doctor.service
DT_TIMER=/etc/systemd/system/aistack-doctor.timer
DT_ONCAL="${AISTACK_DOCTOR_ONCAL:-*-*-* 09:00:00}"

doctor_timer_install() {
  local oncal="${1:-$DT_ONCAL}"

  cat > "$DT_SERVICE" <<UNIT
[Unit]
Description=AI-Stack doctor (ежедневная диагностика с отчётом в Telegram)
Documentation=man:aistack(1)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/aistack doctor --notify
# doctor возвращает 2, если есть только предупреждения — это не падение
SuccessExitStatus=0 2
Nice=10
TimeoutStartSec=15min
UNIT

  cat > "$DT_TIMER" <<UNIT
[Unit]
Description=AI-Stack doctor schedule
Documentation=man:aistack(1)

[Timer]
OnCalendar=${oncal}
RandomizedDelaySec=10m
Persistent=true
Unit=aistack-doctor.service

[Install]
WantedBy=timers.target
UNIT

  systemctl daemon-reload
  systemctl enable --now aistack-doctor.timer >/dev/null 2>&1
  echo "✓ диагностика по расписанию: ${oncal} (systemd timer)"
  echo "  служба: $DT_SERVICE"
  echo "  таймер: $DT_TIMER"
  echo "  отчёт:  aistack doctor --notify → Telegram"
  echo "  следующий запуск: $(systemctl show aistack-doctor.timer -p NextElapseUSecRealtime --value 2>/dev/null | cut -c1-19)"
}

doctor_timer_remove() {
  systemctl disable --now aistack-doctor.timer >/dev/null 2>&1 || true
  rm -f "$DT_SERVICE" "$DT_TIMER"
  systemctl daemon-reload
  echo "✓ диагностика по расписанию выключена"
}

doctor_timer_status() {
  echo "Диагностика по расписанию"
  echo "──────────────────────────────────────────────────────"
  printf '  таймер:   %s\n' "$(systemctl is-active aistack-doctor.timer 2>/dev/null || echo нет)"
  printf '  включён:  %s\n' "$(systemctl is-enabled aistack-doctor.timer 2>/dev/null || echo нет)"
  printf '  расписание: %s\n' "$(grep '^OnCalendar=' "$DT_TIMER" 2>/dev/null | cut -d= -f2- || echo '—')"
  printf '  следующий: %s\n' "$(systemctl show aistack-doctor.timer -p NextElapseUSecRealtime --value 2>/dev/null | cut -c1-19 || echo '—')"
  printf '  последний: %s\n' "$(systemctl show aistack-doctor.service -p ExecMainExitTimestamp --value 2>/dev/null | cut -c1-19 || echo '—')"
}
