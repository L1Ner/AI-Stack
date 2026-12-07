#!/usr/bin/env bash
# Минимальный smoke-тест: appstack не падает и отдаёт корректный JSON.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail=0
check() {
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then
    printf '  ✓ %s\n' "$name"
  else
    printf '  ✗ %s\n' "$name"; fail=1
  fi
}

# принимает коды 0 (ok) и 2 (только предупреждения)
check_ok_or_warn() {
  local name="$1"; shift
  local rc=0
  "$@" >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -eq 0 || "$rc" -eq 2 ]]; then
    printf '  ✓ %s\n' "$name"
  else
    printf '  ✗ %s (exit=%s)\n' "$name" "$rc"; fail=1
  fi
}

echo "smoke:"
check "version"        "$ROOT/appstack" version
check "help"           "$ROOT/appstack" help
check "doctor --json"  bash -c "$ROOT/appstack doctor --json | python3 -m json.tool >/dev/null"
check_ok_or_warn "doctor --group HOST" "$ROOT/appstack" doctor --group HOST

# doctor возвращает 1 при ошибках — это нормально, проверяем что JSON валиден
json=$("$ROOT/appstack" doctor --json || true)
if printf '%s' "$json" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert set(d)>={"ok","warn","fail","skip","items"}'; then
  printf '  ✓ структура JSON\n'
else
  printf '  ✗ структура JSON\n'; fail=1
fi

exit "$fail"
