#!/usr/bin/env bash
# Проверка согласованности реестра: если в install/движке используется docker,
# в deps должен быть docker. Аналогично — openclaw для oc-команд.
set -uo pipefail
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
ENG="$ROOT/install/ui/engine.sh"
bad=0

for f in "$ROOT"/services.d/*.yaml; do
  id=$(basename "$f" .yaml)
  deps=$(sed -n 's/^deps:[[:space:]]*//p' "$f" | head -1 | tr -d '[]' | tr -d ' ')
  # блок задачи в движке
  block=$(awk -v t="    $id)" '$0==t{f=1;next} f&&/^    [a-z0-9_-]+\)/{exit} f' "$ENG")
  [[ -z "$block" ]] && continue

  # docker сам себя ставит; verify проверяет docker опционально
  if [[ "$id" != "docker" && "$id" != "verify" ]] && grep -qE '\bdocker (run|rm|ps|exec|compose)' <<<"$block"; then
    [[ ",$deps," == *",docker,"* ]] || { echo "✗ $id: использует docker, но deps: [${deps}]"; bad=1; }
  fi
  # oc требует openclaw (напрямую или через транзитивную зависимость models/memory)
  if grep -qE '(^|[^-])oc [a-z]' <<<"$block"; then
    case ",$deps," in
      *,openclaw,*|*,models,*) : ;;
      *) [[ "$id" == "openclaw" ]] || { echo "✗ $id: использует oc, но deps: [${deps}]"; bad=1; } ;;
    esac
  fi
done

(( bad == 0 )) && echo "✓ зависимости согласованы" || echo "найдены несоответствия"
exit $bad
