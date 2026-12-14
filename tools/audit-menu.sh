#!/usr/bin/env bash
# Детерминированный аудит меню. Каждая группа проверок — в своём bash -c,
# чтобы set -u из menu.sh не влиял на аудит.
set -uo pipefail
# корень определяем от своего расположения (может быть /opt/appstack/current)
ROOT="${APPSTACK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
APPSTACK_BIN="$ROOT/appstack"
bad=0
ok(){ printf '  \033[32m✓\033[0m %s\n' "$1"; }
no(){ printf '  \033[31m✗\033[0m %s\n' "$1"; bad=$((bad+1)); }
# source в подоболочке с set +u: иначе menu.sh с set -u ломает массивы
run(){ local cmd="$1"; bash -c "cd $(printf %q "$ROOT/install/ui") || exit 1; set +u; export APPSTACK_NO_MAIN=1 TERM=xterm; source ./menu.sh >/dev/null 2>&1; $cmd" 2>/dev/null; }

echo "=== 1. Команды appstack ==="
for c in "version" "help"; do
  $APPSTACK_BIN $c >/dev/null 2>&1 && ok "appstack $c" || no "appstack $c"
done
dc=$($APPSTACK_BIN doctor --group HOST >/dev/null 2>&1; echo $?)
# rc=0 — чисто, rc=2 — есть предупреждения (это норма), rc=1 — ошибки
[[ "$dc" == "0" || "$dc" == "2" ]] && ok "appstack doctor --group HOST (rc=$dc)" || no "doctor --group (rc=$dc)"
sm=$($APPSTACK_BIN self manifest /tmp/mtest >/dev/null 2>&1; echo $?)
[[ "$sm" == "0" ]] && ok "appstack self manifest" || no "self manifest (rc=$sm)"

echo "=== 2. Функции экранов ==="
miss=$(run 'for f in draw_main menu_services_list menu_card menu_setup menu_slots menu_providers provider_setup menu_baza menu_open embed_mode_menu tts_setup models_menu prov_menu prov_add prov_del prov_pick_models caddy_sync s3_probe tts_probe; do type "$f" >/dev/null 2>&1 || echo "$f"; done')
[[ -z "$miss" ]] && ok "все 20 функций экранов определены" || no "нет: $(echo $miss)"

echo "=== 3. Реестр ==="
n=$(run 'echo ${#REG_IDS[@]}')
(( ${n:-0} > 0 )) && ok "сервисов в реестре: $n" || no "реестр пуст"

echo "=== 4. Статусы всех сервисов ==="
st=$(run 'for i in "${!REG_IDS[@]}"; do id="${REG_IDS[$i]}"; echo "$id|$(svc_status "$id" 2>&1 | head -1)"; done')
while IFS='|' read -r id s; do
  [[ -z "$id" ]] && continue
  [[ -n "$s" ]] && printf '  ✓ %-16s %s\n' "$id" "${s:0:42}" || no "$id: пустой статус"
done <<< "$st"

echo "=== 5. Вопросы по сервисам ==="
q=$(run 'for i in "${!REG_IDS[@]}"; do id="${REG_IDS[$i]}"; echo "$id|$(questions_for "$id" 2>/dev/null | wc -l)"; done')
while IFS='|' read -r id c; do
  [[ -z "$id" ]] && continue
  printf '  · %-16s вопросов: %s\n' "$id" "$c"
done <<< "$q"

echo "=== 6. Файлы данных ==="
for f in /etc/appstack/profile.yaml /etc/appstack/providers.yaml /etc/appstack/web.yaml; do
  [[ -f "$f" ]] && ok "$(basename "$f")" || printf '  ○ %s (нет)\n' "$(basename "$f")"
done

echo
if (( bad == 0 )); then echo "ИТОГ: проблем нет"; exit 0; fi
echo "ИТОГ: проблем — $bad"; exit 1
