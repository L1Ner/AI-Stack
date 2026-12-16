#!/usr/bin/env bash
# Проверка кодовой базы по конституции AI-Stack (10 принципов).
# Запуск: bash tools/audit-constitution.sh
set -uo pipefail

ROOT="${AISTACK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
bad=0
warn=0

ok()   { printf '  ✓ %s\n' "$1"; }
no()   { printf '  ✗ %s\n' "$1"; bad=$((bad+1)); }
wn()   { printf '  ⚠ %s\n' "$1"; warn=$((warn+1)); }

cd "$ROOT" || exit 1

echo "════════════════════════════════════════════════════════════"
echo " Аудит конституции AI-Stack"
echo "════════════════════════════════════════════════════════════"

# ── I. Личный сервер, не платформа ────────────────────────────────
echo
echo "I. Личный сервер, не платформа"
# ищем только признаки ПЛАТФОРМЫ, не упоминания в комментариях про Yandex
hits=$(grep -rnE "multitenant|мультитенант|billing_enabled|тарифн|subscription" \
  lib/ install/ui/*.sh services.d/ 2>/dev/null \
  | grep -vE "^\s*#|audit-constitution|влияет на биллинг" || true)
if [[ -z "$hits" ]]; then ok "нет следов мультитенанта/биллинга"
else no "упоминания платформы: $(tr '\n' ' ' <<< "$hits")"; fi

# ── II. Сервис — сменная деталь ───────────────────────────────────
echo
echo "II. Сервис — сменная деталь"
no_kind=""
for f in services.d/*.yaml; do
  [[ -r "$f" ]] || continue
  grep -q '^kind:' "$f" 2>/dev/null || no_kind+="$(basename "$f" .yaml) "
done
if [[ -z "$no_kind" ]]; then ok "у всех сервисов есть kind"
else no "без kind: $no_kind"; fi

# ── III. Проверено на живом сервере ───────────────────────────────
echo
echo "III. Проверено на живом сервере"
doc_n=$(grep -c 'rep ok\|rep warn\|rep err' lib/doctor.sh 2>/dev/null || echo 0)
self_n=$(grep -cE 'ok "|no "|sk "' tools/selftest.sh 2>/dev/null || echo 0)
if (( doc_n > 30 && self_n > 20 )); then
  ok "doctor: $doc_n проверок, selftest: $self_n"
else
  wn "мало проверок: doctor=$doc_n selftest=$self_n"
fi

# ── IV. Провайдер — источник правды ───────────────────────────────
echo
echo "IV. Провайдер — источник правды"
hard=$(grep -rn "contextWindow\s*[:=]\s*[0-9]\{5,\}" lib/*.sh install/ui/*.sh 2>/dev/null \
  | grep -v probe_mark || true)
if [[ -z "$hard" ]]; then ok "контекст не захардкожен — берётся из каталога"
else no "захардкоженный контекст: $(tr '\n' ' ' <<< "$hard" | head -c 120)"; fi

# ── V. Не врать в интерфейсе ──────────────────────────────────────
echo
echo "V. Не врать в интерфейсе"
# ищем rep ok с текстом «работает» в doctor — должно быть после проверки
lies=$(grep -n 'rep ok.*«.*»' lib/doctor.sh 2>/dev/null | head -3 || true)
if [[ -z "$lies" ]]; then ok "нет подозрительных «✓» в doctor"
else wn "проверить вручную: $(head -1 <<< "$lies" | cut -c1-80)"; fi

# ── VI. Состояние — на диск ───────────────────────────────────────
echo
echo "VI. Состояние — на диск"
no_state=""
for f in services.d/*.yaml; do
  [[ -r "$f" ]] || continue
  grep -q '^kind:[[:space:]]*service' "$f" 2>/dev/null || continue
  grep -qE '^(check|uninstall):' "$f" 2>/dev/null || no_state+="$(basename "$f" .yaml) "
done
if [[ -z "$no_state" ]]; then ok "у всех сервисов есть check и uninstall"
else wn "без check/uninstall: $no_state"; fi

# ── VII. Offline требует стоп gateway ─────────────────────────────
echo
echo "VII. Offline-операции останавливают gateway"
stop_n=$(grep -rc "systemctl --user stop openclaw-gateway" lib/*.sh install/ui/*.sh 2>/dev/null \
  | awk -F: '{s+=$2} END{print s+0}')
if (( stop_n >= 3 )); then ok "остановка gateway: $stop_n мест"
else wn "только $stop_n мест — проверить secrets/memory/models"; fi

# ── VIII. Ошибки не глотать ───────────────────────────────────────
echo
echo "VIII. Ошибки не глотать"
unguarded=$(grep -rn "grep -c" lib/*.sh install/ui/*.sh 2>/dev/null \
  | grep -vE "\|\| true|\|\| echo 0|^[^:]+:[0-9]+:\s*#" || true)
if [[ -z "$unguarded" ]]; then ok "все grep -c защищены"
else no "grep -c без защиты: $(wc -l <<< "$unguarded") мест"; fi

# ── IX. Меню и код — один реестр ──────────────────────────────────
echo
echo "IX. Меню и код — один реестр"
if bash tools/check-tasks.sh >/dev/null 2>&1; then ok "реестр ↔ TASKS согласованы"
else no "реестр и TASKS расходятся"; fi

# ── X. Документация рядом с решением ──────────────────────────────
# В публичном репозитории docs/ нет (личные заметки). Проверяем README:
# он должен описывать установку и что делает проект.
echo
echo "X. Документация рядом с решением"
if [[ -s README.md ]] && grep -q "## Установка" README.md 2>/dev/null; then
  ok "README.md: $(wc -l < README.md | tr -d ' ') строк, есть раздел «Установка»"
else
  no "README.md отсутствует или без раздела «Установка»"
fi

echo
echo "════════════════════════════════════════════════════════════"
if (( bad == 0 )); then
  echo " ИТОГ: 10 принципов проверено · нарушений нет"
  (( warn > 0 )) && echo " предупреждений: $warn"
  exit 0
fi
echo " ИТОГ: нарушений — $bad · предупреждений — $warn"
exit 1
