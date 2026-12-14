#!/usr/bin/env bash
# Аудит: каждая функция загружается, не падает при вызове без аргументов где это возможно
set -uo pipefail
# корень определяем от своего расположения (может быть /opt/appstack/current)
ROOT="${APPSTACK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
APPSTACK_BIN="$ROOT/appstack"
export APPSTACK_NO_MAIN=1 TERM=xterm-256color
cd "$ROOT/install/ui" || exit 1
# shellcheck disable=SC1091
source ./menu.sh >/dev/null 2>&1
echo "загружено функций: $(declare -F | wc -l)"
bad=0
while IFS= read -r fn; do
  # синтаксис функции — через declare уже проверен
  type "$fn" >/dev/null 2>&1 || { echo "✗ $fn не определена"; bad=1; }
done < <(grep -oE '^[a-z_][a-z0-9_]*\(\)' menu.sh | tr -d '()' | sort -u)
(( bad == 0 )) && echo "✓ все объявленные функции определены после source"
echo
echo "=== вызовы безопасных функций ==="
for fn in diag_cpu diag_cores diag_virt diag_ram diag_swap diag_disk diag_443 diag_tun diag_time diag_caddy diag_net svc_status count_sel sel_ids pending_setup; do
  out=$("$fn" 2>&1 | head -1)
  rc=${PIPESTATUS[0]}
  [[ $rc -eq 124 ]] && { echo "⚠ $fn: таймаут"; continue; }
  [[ $rc -ne 0 ]] && { echo "✗ $fn: rc=$rc $out"; continue; }
  printf '  ✓ %-16s %s\n' "$fn" "${out:0:60}"
done
