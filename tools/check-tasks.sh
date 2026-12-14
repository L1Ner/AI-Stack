#!/usr/bin/env bash
# Проверяет, что каждый сервис из services.d/ есть в TASKS движка и наоборот.
# Переносимый вариант (без mapfile — его нет в bash 3.2 на macOS).
set -uo pipefail
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
ENG="$ROOT/install/ui/engine.sh"
bad=0

reg=$(ls "$ROOT"/services.d/*.yaml 2>/dev/null | xargs -n1 basename | sed 's/\.yaml$//' | sort)
eng=$(sed -n '/^TASKS=(/,/^)/p' "$ENG" | grep -oE '^ "[a-z0-9-]+' | tr -d ' "' | sort)

nreg=$(printf '%s\n' "$reg" | grep -c .)

for id in $reg; do
  printf '%s\n' "$eng" | grep -qx "$id" || { echo "✗ $id: есть в реестре, нет в TASKS"; bad=1; }
done
for id in $eng; do
  [[ -f "$ROOT/services.d/$id.yaml" ]] || { echo "✗ $id: есть в TASKS, нет в реестре"; bad=1; }
done

if (( bad == 0 )); then
  echo "✓ реестр и TASKS согласованы ($nreg задач)"
  exit 0
fi
exit 1
