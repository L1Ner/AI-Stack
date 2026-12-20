#!/usr/bin/env bash
# Проверка всех агентов OpenClaw коротким запросом (1 токен ответа).
# Использует oc_cli из lib/oc.sh — CLI пользователя openclaw, не root.
set -o pipefail
ROOT="${AISTACK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
# shellcheck disable=SC1091
source "$ROOT/lib/core.sh"
source "$ROOT/lib/oc.sh"

CFG="${AISTACK_OC_JSON:-$(oc_json_path 2>/dev/null || echo /home/openclaw/.openclaw/openclaw.json)}"
[[ -r "$CFG" ]] || { echo "нет конфига $CFG" >&2; exit 1; }

AGENTS=(); while IFS= read -r _al; do [[ -n "$_al" ]] && AGENTS+=("$_al"); done < <(python3 -c "
import json
d=json.load(open('$CFG'))
a=d.get('agents',{})
print('main')
for k in (a.get('entries') or {}): print(k)
" 2>/dev/null | awk '!seen[$0]++')

PASS=0; FAIL=0
printf 'проверяю агентов: %s\n\n' "${#AGENTS[@]}"
for a in "${AGENTS[@]}"; do
  printf '  %-12s ' "$a"
  out=$( ( oc_cli agent --agent "$a" --session-key "test-$(date +%s)-$a" -m "Ответь одним словом: ok" ) 2>&1 & pid=$!
          ( sleep 90; kill -TERM "$pid" 2>/dev/null ) & watcher=$!
          wait "$pid"; rc=$?
          kill -TERM "$watcher" 2>/dev/null
          exit $rc )
  # ответ может прийти с rc=0, но содержать ошибку провайдера
  if grep -qiE 'billing error|\| 40[0-9]|insufficient|quota exceeded|provider.*error' <<< "$out"; then
    printf '\033[31m✗\033[0m ошибка провайдера: %s\n' "$(printf '%s' "$out" | tr '\n' ' ' | tail -c 110)"
    FAIL=$((FAIL+1))
  elif (( rc == 0 )) && [[ -n "$out" ]]; then
    line=$(printf '%s' "$out" | tr '\n' ' ' | tail -c 90)
    printf '\033[32m✓\033[0m %s\n' "$line"
    PASS=$((PASS+1))
  else
    printf '\033[31m✗\033[0m rc=%s %s\n' "$rc" "$(printf '%s' "$out" | tr '\n' ' ' | tail -c 120)"
    FAIL=$((FAIL+1))
  fi
done
echo
printf 'итог: %d ok · %d ошибок\n' "$PASS" "$FAIL"
(( FAIL > 0 )) && exit 1
exit 0
