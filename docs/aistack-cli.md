# aistack — точка входа

`aistack` — единственная точка входа во всю программу.
Текстовый интерфейс (TUI) — это одна из команд, а не отдельный скрипт.

## Команды

```bash
aistack              # в терминале открывает TUI, иначе показывает справку
aistack menu         # текстовый интерфейс управления (TUI)
aistack doctor       # диагностика сервера (HOST, EDGE, VPN, CORE, MODELS, MEMORY, MCP, DATA)
aistack doctor --fix timesync
aistack doctor --group EDGE
aistack doctor --json
aistack doctor --notify
aistack self update  # обновление AI-Stack с проверкой подписи
aistack self rollback
aistack self verify
aistack version
aistack help
```

## Как устроено

```text
aistack (bash)
├── lib/core.sh      — утилиты: json, http, oc_*, human_bytes, timesync
├── lib/doctor.sh    — 10 проверок + безопасные исправления
├── lib/self.sh      — bundle/verify/manifest/update/rollback/list
└── install/ui/menu.sh — TUI (вызывается как `aistack menu`)
```

`aistack_ui_dir()` ищет `menu.sh` в:

```text
${AISTACK_ROOT}/install/ui
/root/ui
/opt/aistack/install/ui
```

## Что уже связано

| Слой | Функции | Используется |
|---|---|---|
| `lib/core.sh` | `oc_cli`, `oc_user`, `http_probe`, `human_bytes`, `timesync_offset` | `doctor`, частично движок |
| `lib/doctor.sh` | 10 групп проверок + `doctor_fix` | `aistack doctor` |
| `lib/self.sh` | `self_update`, `self_verify`, `self_rollback` | `aistack self` |
| `install/ui/menu.sh` | все экраны TUI | `aistack menu` |

## Что предстоит связать

| # | Задача |
|---|---|
| 1 | `aistack doctor` → пункт «Диагностика» в TUI (сейчас там своя проверка) |
| 2 | `lib/core.sh oc_*` → заменить дублирующие `oc()` в `engine.sh` и `menu.sh` |
| 3 | `aistack self update` → пункт «Обновить AI-Stack» в диагностике |
| 4 | Мёртвые функции меню (`menu_roles` и др.) — использовать или удалить |
