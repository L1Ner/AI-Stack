#!/usr/bin/env bash
# Печатает секцию CHANGELOG.md для версии.
#   scripts/changelog-extract.sh 0.12.17     → текст секции без заголовка "## [0.12.17] — …"
#   scripts/changelog-extract.sh --heading 0.12.17 → с заголовком
# Код возврата: 0 — секция найдена, 1 — не найдена.
set -Eeuo pipefail

ROOT="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FILE="${CHANGELOG_FILE:-${ROOT}/CHANGELOG.md}"
heading=0
[[ "${1:-}" == "--heading" ]] && { heading=1; shift; }
VER="${1:?укажи версию, например 0.12.17}"
VER="${VER#v}"

[[ -r "$FILE" ]] || { echo "нет $FILE" >&2; exit 1; }

python3 - "$FILE" "$VER" "$heading" <<'PY'
import re, sys
path, ver, heading = sys.argv[1], sys.argv[2], sys.argv[3] == '1'
lines = open(path, encoding='utf-8').read().splitlines()
# ищем "## [X.Y.Z]" (допускаем -префикс версии)
pat = re.compile(r'^## \[v?' + re.escape(ver) + r'\]')
start = next((i for i, l in enumerate(lines) if pat.match(l)), None)
if start is None:
    sys.exit(1)
end = next((i for i in range(start + 1, len(lines)) if lines[i].startswith('## [')), len(lines))
block = lines[start:end]
while block and not block[-1].strip():
    block.pop()
if not heading:
    block = block[1:]
    while block and not block[0].strip():
        block.pop(0)
print('\n'.join(block))
PY
