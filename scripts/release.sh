#!/usr/bin/env bash
# Сборка релиза: tarball + SHA256SUMS + подпись minisign.
#
#   scripts/release.sh 1.0.0
#   scripts/release.sh 1.0.0 --key ~/.minisign/aistack.key
#
# Результат — в dist/:
#   aistack.tar.gz
#   SHA256SUMS
#   SHA256SUMS.minisig   (если есть ключ)
set -Eeuo pipefail

ROOT="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${1:?укажи версию, например 1.0.0}"
shift || true

KEY=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --key) KEY="${2:?--key требует путь}"; shift 2 ;;
    *) echo "неизвестный аргумент: $1" >&2; exit 1 ;;
  esac
done

DIST="${ROOT}/dist"

# macOS tar добавляет xattr-заголовки, GNU tar ругается на них при распаковке.
# Выбираем поддерживаемый флаг один раз.
export COPYFILE_DISABLE=1
# bsdtar (macOS) понимает --no-mac-metadata, GNU tar — --no-xattrs.
# --help у bsdtar не перечисляет этот флаг, поэтому определяем по версии.
TAR_XATTR=()
if tar --version 2>/dev/null | head -1 | grep -qi 'bsdtar'; then
  TAR_XATTR=(--no-mac-metadata)
elif tar --version 2>/dev/null | head -1 | grep -qi 'gnu tar'; then
  TAR_XATTR=(--no-xattrs)
fi
WORK=$(mktemp -d "${TMPDIR:-/tmp}/aistack-release.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

echo "версия: ${VERSION}"

# CHANGELOG: предупредить, если секции для версии нет (релиз всё равно собираем).
if [[ -r "${ROOT}/CHANGELOG.md" ]] && ! CHANGELOG_FILE="${ROOT}/CHANGELOG.md" \
     bash "${ROOT}/scripts/changelog-extract.sh" "${VERSION}" >/dev/null 2>&1; then
  echo "⚠ в CHANGELOG.md нет секции для ${VERSION} — заметки релиза будут неполными" >&2
fi

echo "сборка: ${WORK}"

STAGE="${WORK}/aistack"
mkdir -p "$STAGE"

# копируем всё, кроме мусора
mkdir -p "$STAGE"
( cd "$ROOT" && tar -cf - \
    --exclude='./.git' \
    --exclude='.DS_Store' \
    --exclude='./dist' \
    --exclude='./releases' \
    --exclude='./docs' \
    --exclude='./specs' \
    --exclude='./.specify' \
    --exclude='./.dsh' \
    --exclude='./site' \
    --exclude='./.github' \
    --exclude='./.minisign' \
    --exclude='./backups' \
    --exclude='./interview' \
    --exclude='*.tgz' \
    --exclude='./MANIFEST.sha256' \
    --exclude='*.minisig' \
    . 2>/dev/null ) | ( cd "$STAGE" && tar -xf - 2>/dev/null )

printf '%s\n' "$VERSION" > "${STAGE}/VERSION"

# манифест целостности
( cd "$STAGE" && find . -type f ! -name 'MANIFEST.sha256' | sed 's#^\./##' | sort \
    | while IFS= read -r f; do sha256sum "$f"; done ) > "${STAGE}/MANIFEST.sha256"

chmod +x "${STAGE}/aistack" "${STAGE}"/scripts/*.sh "${STAGE}"/tests/*.sh 2>/dev/null || true

mkdir -p "$DIST"
TARBALL="${DIST}/aistack.tar.gz"

# Собираем архив через python tarfile: он не пишет xattr-заголовки
# (bsdtar на macOS делает это даже с --no-mac-metadata) и даёт
# воспроизводимый результат — фиксированные uid/gid/mtime.
python3 - "$WORK" "$TARBALL" <<'PYPACK'
import os, sys, tarfile

work, out = sys.argv[1], sys.argv[2]
root = os.path.join(work, "aistack")

def norm(ti):
    ti.uid = 0
    ti.gid = 0
    ti.uname = "root"
    ti.gname = "root"
    ti.mtime = 0
    return ti

with tarfile.open(out, "w:gz", format=tarfile.GNU_FORMAT) as tar:
    entries = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames.sort()
        filenames.sort()
        for name in dirnames + filenames:
            full = os.path.join(dirpath, name)
            entries.append(full)
    for full in sorted(entries):
        arc = os.path.relpath(full, work)
        tar.add(full, arcname=arc, recursive=False, filter=norm)
PYPACK

( cd "$DIST" && sha256sum aistack.tar.gz > SHA256SUMS )
echo "собрано: ${TARBALL}"
echo "сумма:   $(cut -d' ' -f1 "${DIST}/SHA256SUMS")"

if [[ -n "$KEY" ]]; then
  command -v minisign >/dev/null 2>&1 || { echo "minisign не установлен" >&2; exit 1; }
  [[ -f "$KEY" ]] || { echo "ключ не найден: $KEY" >&2; exit 1; }
  # -l: legacy-формат Ed25519 — его понимает minisign 0.12 (Debian/Ubuntu)
  minisign -S -l -m "${DIST}/SHA256SUMS" -s "$KEY"
  echo "подписано: ${DIST}/SHA256SUMS.minisig"
else
  echo "подпись не создана (--key не указан)"
fi
