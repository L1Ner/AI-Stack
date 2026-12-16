#!/usr/bin/env bash
# install.sh — установка aistack из подписанного релиза.
#
#   bash install.sh
#   bash install.sh --url https://.../releases/latest/download
#   bash install.sh --prefix /opt/aistack
#   bash install.sh --allow-unsigned      # только для отладки
#
# Проверяет подпись SHA256SUMS (minisign), затем контрольную сумму tarball.
set -Eeuo pipefail

AISTACK_PREFIX="${AISTACK_PREFIX:-/opt/aistack}"
AISTACK_TRUST_DIR="${AISTACK_TRUST_DIR:-/etc/aistack/trust}"
# по умолчанию — последний релиз на GitHub
AISTACK_UPDATE_URL="${AISTACK_UPDATE_URL:-https://github.com/L1Ner/AI-Stack/releases/latest/download}"
ALLOW_UNSIGNED="${AISTACK_ALLOW_UNSIGNED:-0}"
ASSUME_YES=0

# Публичный ключ minisign. Заполняется при релизе:
#   minisign -G -p aistack.pub -s aistack.key
#   затем вставь содержимое aistack.pub сюда.
MINISIGN_PUBKEY='RWTpzYGO9Ixh2CY2/DP6iF5HP5ksPjbOsbi2uxq+R7Cftft2mqONWIAV'

usage() {
  sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --url)            AISTACK_UPDATE_URL="${2:?--url требует адрес}"; shift 2 ;;
    --prefix)         AISTACK_PREFIX="${2:?--prefix требует путь}"; shift 2 ;;
    --allow-unsigned) ALLOW_UNSIGNED=1; shift ;;
    --yes|-y)         ASSUME_YES=1; shift ;;
    -h|--help)        usage; exit 0 ;;
    *) echo "неизвестный аргумент: $1" >&2; exit 1 ;;
  esac
done

[[ "$(id -u)" -eq 0 ]] || { echo "нужен root" >&2; exit 1; }
command -v curl >/dev/null 2>&1 || { echo "нужен curl" >&2; exit 1; }
command -v tar  >/dev/null 2>&1 || { echo "нужен tar" >&2; exit 1; }

if [[ -z "$AISTACK_UPDATE_URL" ]]; then
  echo "не задан адрес релиза." >&2
  echo "  bash install.sh --url https://github.com/L1Ner/AI-Stack/releases/latest/download" >&2
  exit 1
fi

echo "== aistack installer =="
echo "источник: ${AISTACK_UPDATE_URL}"
echo "префикс:  ${AISTACK_PREFIX}"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/aistack-install.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

BASE="${AISTACK_UPDATE_URL%/}"
for f in SHA256SUMS aistack.tar.gz; do
  printf '  загрузка %s... ' "$f"
  if curl -fsSL --max-time 180 -o "${TMP}/${f}" "${BASE}/${f}"; then
    echo "ok"
  else
    echo "ОШИБКА"
    exit 1
  fi
done

# подпись опциональна: её отсутствие ловится проверкой ниже
printf '  загрузка %s... ' "SHA256SUMS.minisig"
if curl -fsSL --max-time 60 -o "${TMP}/SHA256SUMS.minisig" "${BASE}/SHA256SUMS.minisig" 2>/dev/null; then
  echo "ok"
else
  echo "нет (релиз без подписи)"
  rm -f "${TMP}/SHA256SUMS.minisig"
fi

# --- подпись ---
echo "== проверка подписи =="
SIGNED=0
if [[ -n "$MINISIGN_PUBKEY" ]]; then
  mkdir -p "$AISTACK_TRUST_DIR"
  # minisign требует файл ключа с untrusted comment в первой строке,
  # одной base64-строки недостаточно
  if [[ "$MINISIGN_PUBKEY" == untrusted\ comment:* ]]; then
    printf '%s\n' "$MINISIGN_PUBKEY" > "${AISTACK_TRUST_DIR}/minisign.pub"
  else
    printf 'untrusted comment: AI-Stack release key\n%s\n' "$MINISIGN_PUBKEY" \
      > "${AISTACK_TRUST_DIR}/minisign.pub"
  fi
  chmod 0644 "${AISTACK_TRUST_DIR}/minisign.pub"
fi

if [[ -f "${AISTACK_TRUST_DIR}/minisign.pub" ]]; then
  if command -v minisign >/dev/null 2>&1; then
    if minisign -Vm "${TMP}/SHA256SUMS" -p "${AISTACK_TRUST_DIR}/minisign.pub" >/dev/null 2>&1; then
      echo "  ✓ подпись верна"
      SIGNED=1
    else
      echo "  ✗ ПОДПИСЬ НЕВЕРНА — установка отменена" >&2
      exit 1
    fi
  else
    echo "  ⚠ minisign не установлен — ставлю"
    if command -v apt-get >/dev/null 2>&1; then
      apt-get install -y -qq minisign >/dev/null 2>&1 || true
    elif command -v dnf >/dev/null 2>&1; then
      dnf install -y -q minisign >/dev/null 2>&1 || true
    elif command -v apk >/dev/null 2>&1; then
      apk add --quiet minisign >/dev/null 2>&1 || true
    fi
    if command -v minisign >/dev/null 2>&1 && \
       minisign -Vm "${TMP}/SHA256SUMS" -p "${AISTACK_TRUST_DIR}/minisign.pub" >/dev/null 2>&1; then
      echo "  ✓ minisign установлен, подпись верна"
      SIGNED=1
    else
      echo "  ✗ minisign поставить не удалось — подпись не проверена" >&2
      echo "    apt-get install -y minisign, затем повторить" >&2
      exit 1
    fi
  fi
fi

if [[ "$SIGNED" != "1" ]]; then
  if [[ "$ALLOW_UNSIGNED" == "1" ]]; then
    echo "  ⚠ подпись не проверена (--allow-unsigned)"
  elif [[ -z "$MINISIGN_PUBKEY" ]] && [[ ! -f "${AISTACK_TRUST_DIR}/minisign.pub" ]]; then
    # в репозитории пока нет релизного ключа — не блокируем первого пользователя,
    # но честно предупреждаем. Контрольная сумма SHA256 всё равно проверяется.
    echo "  ⚠ релизный ключ не задан — проверяю только SHA256"
    echo "    для строгой проверки: AISTACK_REQUIRE_SIGNATURE=1"
    [[ "${AISTACK_REQUIRE_SIGNATURE:-0}" == "1" ]] && { echo "  ✗ подпись обязательна" >&2; exit 1; }
  else
    echo "  ✗ подпись не проверена — установка отменена" >&2
    echo "    осознанно: --allow-unsigned" >&2
    exit 1
  fi
fi

# --- контрольная сумма ---
echo "== проверка контрольной суммы =="
if ! ( cd "$TMP" && grep ' aistack.tar.gz$' SHA256SUMS | sha256sum -c --quiet - ); then
  echo "  ✗ сумма не совпадает" >&2
  exit 1
fi
echo "  ✓ сумма совпадает"

# --- распаковка ---
echo "== установка =="
VERSION=$(tar -xOzf "${TMP}/aistack.tar.gz" aistack/VERSION 2>/dev/null | head -1 || true)
[[ -n "$VERSION" ]] || VERSION=$(date +%Y%m%d-%H%M%S)
RELEASES="${AISTACK_PREFIX}/releases"
STAGE="${RELEASES}/${VERSION}"

mkdir -p "$RELEASES"
if [[ -d "$STAGE" ]]; then
  echo "  версия ${VERSION} уже установлена, переустанавливаю"
  rm -rf "$STAGE"
fi
mkdir -p "$STAGE"
tar -xzf "${TMP}/aistack.tar.gz" -C "$STAGE" --strip-components=1
chown -R root:root "$STAGE" 2>/dev/null || true
chmod +x "${STAGE}/aistack" 2>/dev/null || true

if [[ -f "${STAGE}/MANIFEST.sha256" ]]; then
  if ( cd "$STAGE" && sha256sum -c --quiet MANIFEST.sha256 >/dev/null 2>&1 ); then
    echo "  ✓ дерево релиза цело"
  else
    echo "  ✗ дерево релиза повреждено" >&2
    rm -rf "$STAGE"
    exit 1
  fi
fi

CURRENT="${AISTACK_PREFIX}/current"
PREV=""
[[ -L "$CURRENT" ]] && PREV=$(readlink "$CURRENT")
ln -sfn "$STAGE" "$CURRENT"
[[ -n "$PREV" ]] && printf '%s\n' "$PREV" > "${AISTACK_PREFIX}/.previous"

if [[ -w /usr/local/bin ]]; then
  ln -sfn "${CURRENT}/aistack" /usr/local/bin/aistack
  LINK_OK=1
else
  LINK_OK=0
fi

echo
echo "установлено: ${VERSION}"
echo "  ${CURRENT} → ${STAGE}"
if [[ "${LINK_OK:-0}" == "1" ]]; then
  echo "  /usr/local/bin/aistack → ${CURRENT}/aistack"
else
  echo "  ⚠ /usr/local/bin недоступен для записи, симлинк не создан"
  echo "    ln -sfn ${CURRENT}/aistack /usr/local/bin/aistack"
fi
echo
echo "проверка:"
"${CURRENT}/aistack" version || true
echo
# неинтерактивная установка: если задан профиль/сервисы — сразу ставим
if [[ -n "${AISTACK_PRESET:-}${AISTACK_SERVICES:-}" ]]; then
  echo "== неинтерактивная установка =="
  AISTACK_ROOT="$CURRENT" "${CURRENT}/aistack" unattended || {
    echo "  ✗ установка сервисов не удалась" >&2
    exit 1
  }
  echo
  echo "готово. проверка:"
  AISTACK_ROOT="$CURRENT" "${CURRENT}/aistack" doctor || true
else
  echo "дальше: aistack           (интерактивно)"
  echo "   или: AISTACK_PRESET=ai aistack unattended   (без вопросов)"
fi
