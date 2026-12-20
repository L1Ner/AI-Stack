#!/usr/bin/env bash
# Детерминированный аудит меню. Каждая группа проверок — в своём bash -c,
# чтобы set -u из menu.sh не влиял на аудит.
set -uo pipefail
# корень определяем от своего расположения (может быть /opt/aistack/current)
ROOT="${AISTACK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
AISTACK_BIN="$ROOT/aistack"
bad=0
ok(){ printf '  \033[32m✓\033[0m %s\n' "$1"; }
no(){ printf '  \033[31m✗\033[0m %s\n' "$1"; bad=$((bad+1)); }
# source в подоболочке с set +u: иначе menu.sh с set -u ломает массивы
run(){ local cmd="$1"; bash -c "cd $(printf %q "$ROOT/install/ui") || exit 1; set +u; export AISTACK_NO_MAIN=1 TERM=xterm; source ./menu.sh >/dev/null 2>&1; $cmd" 2>/dev/null; }

echo "=== 1. Команды aistack ==="
for c in "version" "help"; do
  $AISTACK_BIN $c >/dev/null 2>&1 && ok "aistack $c" || no "aistack $c"
done
dc=$($AISTACK_BIN doctor --group HOST >/dev/null 2>&1; echo $?)
# rc=0 — чисто, rc=2 — есть предупреждения (это норма), rc=1 — ошибки
[[ "$dc" == "0" || "$dc" == "2" ]] && ok "aistack doctor --group HOST (rc=$dc)" || no "doctor --group (rc=$dc)"
sm=$($AISTACK_BIN self manifest /tmp/mtest >/dev/null 2>&1; echo $?)
[[ "$sm" == "0" ]] && ok "aistack self manifest" || no "self manifest (rc=$sm)"

echo "=== 2. Функции экранов ==="
miss=$(run 'for f in draw_main menu_services_list menu_card menu_setup menu_slots menu_providers provider_setup menu_baza menu_open embed_mode_menu tts_setup prov_add prov_del prov_pick_models caddy_sync s3_probe tts_probe; do type "$f" >/dev/null 2>&1 || echo "$f"; done')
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

echo "=== 6. Пункты меню ↔ обработчики ==="
# Для каждого экрана: пункты из box ДО главного case должны иметь ветку
# в ЭТОМ ЖЕ главном case. Вложенные подменю не учитываем.
python3 - <<'PYAUDIT'
import re, sys
src = open('install/ui/menu.sh').read()
DRAW_ONLY = {'draw_main'}
bad = 0

for m in re.finditer(r'^([a-z_][a-z0-9_]*)\(\)\s*\{(.*?)^\}', src, re.M|re.S):
    fn, body = m.group(1), m.group(2)
    if fn in DRAW_ONLY or not body.strip():
        continue
    lines = body.splitlines()
    # главный case: первый на отступе ровно 4
    main_case = None
    for i, l in enumerate(lines):
        if re.match(r'^    case ', l):
            main_case = i; break
    if main_case is None:
        continue
    # пункты объявлены ДО главного case
    items = set()
    for l in lines[:main_case]:
        # только литералы-пункты меню: "  3) текст" как аргумент lines+=(
        for x in re.findall(r'(?:lines\+=\(|,\s*)"\s*(\d+)\)\s+\S', l):
            items.add(x)
    if not items:
        continue
    # ветки главного case до его esac
    br = set()
    star = False
    inner = 0   # глубина вложенных case — их ветки не считаем
    for l in lines[main_case:]:
        if re.match(r'^    esac', l): break
        if re.match(r'^\s+case ', l) and not re.match(r'^    case ', l):
            inner += 1
        if inner and re.match(r'^\s+esac', l):
            inner -= 1
            continue
        if inner: continue
        # ветка: отступ на 2 больше главного case, вариант может быть "", 0, a|A
        # ветка может быть в той же строке: case "$a" in 0) return 0 ;;
        inline = re.search(r'case [^i]*in\s+([0-9a-zA-Z|"]+)\)', l)
        if inline:
            for x in inline.group(1).split('|'):
                x = x.strip('"')
                if x: br.add(x)
        mm = re.match(r'^\s{6}([0-9a-zA-Z|"]*)\)', l)
        if mm:
            for x in mm.group(1).split('|'):
                x = x.strip('"')
                if x: br.add(x)
        if re.match(r'^\s{6}\*\)', l):
            star = True
    missing = sorted(items - br, key=int)
    if missing and not star:
        print(f'  ✗ {fn}: нет обработчика для пунктов {", ".join(missing)}')
        bad += 1
if bad == 0:
    print('  ✓ у всех пунктов есть обработчики')
sys.exit(1 if bad else 0)
PYAUDIT
(( $? != 0 )) && bad=$((bad+1))

echo "=== 7. Дубликаты веток case ==="
# в одном case не должно быть двух одинаковых веток: bash берёт первую
python3 - <<'PYDUP'
import re, sys, glob

bad = 0
for f in sorted(glob.glob('install/ui/*.sh') + glob.glob('lib/*.sh')):
    lines = open(f).read().splitlines()
    i = 0
    while i < len(lines):
        # однострочный case ... esac пропускаем — в нём не бывает дублей веток
        if re.match(r'^\s*case ', lines[i]) and 'esac' not in lines[i]:
            depth = 1
            seen = {}
            j = i + 1
            while j < len(lines) and depth > 0:
                l = lines[j]
                if re.match(r'^\s*case ', l): depth += 1
                if re.match(r'^\s*esac', l):
                    depth -= 1
                    if depth == 0: break
                if depth == 1:
                    mm = re.match(r'^\s+([0-9]+)\s*\)', l)
                    if mm:
                        k = mm.group(1)
                        if k in seen:
                            print(f'  ✗ {f}: ветка {k}) повторяется (строки {seen[k]+1} и {j+1})')
                            bad += 1
                        else:
                            seen[k] = j
                j += 1
            i = j
        i += 1
if bad == 0:
    print('  ✓ дубликатов веток нет')
sys.exit(1 if bad else 0)
PYDUP
(( $? != 0 )) && bad=$((bad+1))

echo "=== 8. Файлы данных ==="
for f in /etc/aistack/profile.yaml /etc/aistack/providers.yaml /etc/aistack/web.yaml; do
  [[ -f "$f" ]] && ok "$(basename "$f")" || printf '  ○ %s (нет)\n' "$(basename "$f")"
done

echo
if (( bad == 0 )); then echo "ИТОГ: проблем нет"; exit 0; fi
echo "ИТОГ: проблем — $bad"; exit 1
