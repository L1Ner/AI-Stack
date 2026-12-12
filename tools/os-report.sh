#!/usr/bin/env bash
# Снимок ОС и версий пакетов, важных для appstack.
set -uo pipefail
. /etc/os-release 2>/dev/null || true
echo "ОС:        ${PRETTY_NAME:-неизвестно}"
echo "ID:        ${ID:-?} ${VERSION_ID:-?}"
echo "Ядро:      $(uname -r)"
echo "systemd:   $(systemctl --version 2>/dev/null | head -1)"
echo
printf '%-14s %-28s %s\n' "ПАКЕТ" "ВЕРСИЯ (apt)" "ИСТОЧНИК"
for p in python3 systemd sqlite3 curl git restic nodejs docker.io ufw jq caddy gum; do
  v=$(apt-cache policy "$p" 2>/dev/null | awk '/Candidate:/{print $2; exit}')
  case "$p" in
    nodejs) src="nodesource (ставим сами)" ;;
    caddy)  src="оф. репозиторий Caddy (ставим сами)" ;;
    docker.io) src="docker-ce (ставим сами)" ;;
    gum)    src="charm apt-репозиторий" ;;
    *)      src="дистрибутив" ;;
  esac
  printf '%-14s %-28s %s\n' "$p" "${v:-нет}" "$src"
done
echo
echo "Проверка зависимостей appstack:"
for c in bash curl jq python3 systemctl flock ss; do
  command -v "$c" >/dev/null 2>&1 && echo "  ✓ $c" || echo "  ✗ $c — НЕТ"
done
