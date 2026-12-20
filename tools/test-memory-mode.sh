#!/usr/bin/env bash
# Тест режимов памяти: вызывает embed_mode_menu с подставленным вводом.
set -uo pipefail
export AISTACK_NO_MAIN=1
export TERM=xterm-256color
ROOT="${AISTACK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
cd "$ROOT/install/ui" || exit 1
# shellcheck disable=SC1091
source ./menu.sh >/dev/null 2>&1 || true

if [[ $# -lt 2 ]]; then
  echo "использование: test-memory-mode.sh <1|2|3> <cloud|cloud+local|local>" >&2
  exit 2
fi
mode="$1"     # 1|2|3
expect="$2"   # cloud|cloud+local|local

# подставной ask_num: сразу возвращает нужный номер
ask_num() { REPLY="$mode"; return 0; }
pause() { :; }

profile_set ai.embed_mode "" 2>/dev/null || true
embed_mode_menu >/tmp/mem-test.out 2>&1
rc=$?

actual=$(profile_get ai.embed_mode 2>/dev/null)
cfg=$(python3 -c "
import json
d=json.load(open('/home/openclaw/.openclaw/openclaw.json'))
m=d.get('memory',{}).get('search',{})
print(m.get('provider',''), m.get('model',''), m.get('fallback',''))" 2>/dev/null)

echo "режим $mode → profile=$actual | config: $cfg"
[[ "$actual" == "$expect" ]] && { echo "  ✓ профиль верный"; exit 0; }
echo "  ✗ ожидался $expect"; exit 1
