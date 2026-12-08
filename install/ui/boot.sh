#!/usr/bin/env bash
# Стартовый этап: диагностика, apt update, базовые пакеты, apt upgrade.
set -Eeuo pipefail
STATE=/tmp/appstack-engine; mkdir -p "$STATE"
LOG="$STATE/engine.log"; : > "$LOG"
say() { echo "$*" >> "$LOG"; printf '%s\n' "$*"; }

say "⚙ $(awk -F: '/model name/{print $2;exit}' /proc/cpuinfo | sed 's/^ *//' | cut -c1-30) · ◉$(nproc) · $(systemd-detect-virt 2>/dev/null || echo '?')"
RAM=$(awk '/MemTotal/{printf "%d",$2/1024}' /proc/meminfo)
SW=$(awk '/SwapTotal/{printf "%d",$2/1024}' /proc/meminfo)
DISK=$(df -Ph / | awk 'NR==2{print $4" ("$5")"}')
say "RAM ${RAM} МБ · SWAP $([[ $SW -gt 0 ]] && echo "${SW} МБ" || echo 'нет') · диск ${DISK} · $(lsblk -dno ROTA 2>/dev/null | head -1 | sed 's/0/SSD/;s/1/HDD/')"
P443=$(ss -ltn 2>/dev/null | awk '{print $4}' | grep -q ':443$' && echo 'занят' || echo 'свободен')
say ":443 ${P443} · TUN $([[ -c /dev/net/tun ]] && echo 'есть' || echo 'нет') · страна $(curl -sS --max-time 5 https://ipinfo.io/country 2>/dev/null || echo '?')"
say ""

say "→ apt-get update"
DEBIAN_FRONTEND=noninteractive apt-get update -qq >>"$LOG" 2>&1 && say "✓ список пакетов обновлён" || say "⚠ update не удался"

say ""
say "Установить базовые пакеты? [Y/n]"
say "  curl wget git jq ufw fail2ban unzip ca-certificates"
read -r a || true
if [[ "${a:-y}" != "n" ]]; then
  say "→ устанавливаю пакеты…"
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl wget git jq ufw fail2ban unzip ca-certificates >>"$LOG" 2>&1 \
    && say "✓ базовые пакеты установлены" || say "⚠ не все пакеты установились"
else
  say "⚠ без базовых пакетов установка невозможна"
fi

say ""
say "Выполнить полное обновление системы? [Y/n]"
say "  apt-get upgrade · может потребоваться перезагрузка"
read -r b || true
if [[ "${b:-y}" != "n" ]]; then
  say "→ обновляю систему…"
  DEBIAN_FRONTEND=noninteractive apt-get upgrade -y -qq >>"$LOG" 2>&1 && say "✓ система обновлена" || say "⚠ обновление частично"
  [[ -f /var/run/reboot-required ]] && say "⚠ требуется перезагрузка"
else
  say "· обновление пропущено"
fi
say ""
say "✓ Подготовка завершена"
