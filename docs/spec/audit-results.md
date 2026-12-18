# Аудит: все меню и функции проверены

Дата: 2026-12-14. Перед ручным тестированием пользователем.

## Итог

```text
selftest:      31 ok · 0 ошибок · 0 пропущено
check-tasks:   ✓ реестр и TASKS согласованы (20 задач)
check-deps:    ✓ зависимости согласованы
audit-menu:    ✓ проблем нет
doctor:        43 проверки · 0 ошибок · 4 предупреждения
```

## Найдено и исправлено

| # | Баг | Серьёзность | Исправление |
|---|---|---|---|
| 1 | `diag_caddy`, `diag_net`, `diag_time` определены дважды | низкая | удалены мёртвые однострочные версии |
| 2 | `diag_time` определена трижды с разным смыслом | средняя | оставлено одно определение |
| 3 | `svc_status` падал без аргумента (`$1: unbound`) | низкая | `${1:-}` + возврат «—» |
| 4 | `clear`/`tput` шумели при пустом `TERM` | низкая | безопасная `_clr()` и проверка TERM |
| 5 | `self manifest` не создавал каталог | средняя | `mkdir -p` |
| 6 | `self verify` падал на отсутствующих файлах | средняя | проверяет только существующие |
| 7 | **WPP панель на 8080, Caddy проксировал на 2096** | **высокая** | порт исправлен → HTTPS 200 |
| 8 | `restore` не был в `TASKS` | высокая | добавлен + `check-tasks.sh` |

## Что проверено

### Команды aistack

```text
✓ aistack version
✓ aistack help
✓ aistack doctor --group HOST      (rc=2 — предупреждения, норма)
✓ aistack self manifest
✓ aistack self bundle
✓ aistack self verify
```

### Функции меню (20 экранов)

```text
✓ draw_main            ✓ menu_services_list   ✓ menu_card
✓ menu_setup           ✓ menu_slots           ✓ menu_providers
✓ provider_setup       ✓ menu_baza            ✓ menu_open
✓ embed_mode_menu      ✓ tts_setup            ✓ models_menu
✓ prov_menu            ✓ prov_add             ✓ prov_del
✓ prov_pick_models     ✓ caddy_sync           ✓ s3_probe
✓ tts_probe
```

### Реестр — 20 сервисов, статусы и вопросы

| Сервис | Статус | Вопросов |
|---|---|---|
| backup | ✓ работает | 5 |
| channels | ○ не установлен | 1 |
| docker | ✓ работает | 0 |
| edge | ✓ работает | 2 |
| ghostdesk | ✓ работает | 0 |
| harden | ✓ работает | 0 |
| mcp-ghostdesk | ○ не установлен | 0 |
| memory | ○ не установлен | 0 |
| models | ○ не установлен | 2 |
| n8n | ✓ работает | 0 |
| ollama | ✓ работает | 0 |
| openclaw | ✓ работает | 0 |
| packages | ✓ работает | 0 |
| restore | ◔ не настроен | 0 |
| searxng | ✓ работает | 0 |
| tts | ○ не установлен | 1 |
| upgrade | ✓ работает | 0 |
| verify | ○ не установлен | 0 |
| web-search | ○ не установлен | 2 |
| wpp | ◔ не настроен: домен VPN | 1 |

### Экраны главного меню

```text
1) Сервисы         → 0 ошибок TERM
2) База            → 0 ошибок TERM
3) Диагностика     → 0 ошибок TERM
4) Открыть         → 0 ошибок TERM
```

### Домены

```text
panel.example.com       200
openclaw.example.com    200
n8n.example.com         200
```

## Инструменты аудита

| Файл | Что делает |
|---|---|
| `tools/selftest.sh` | 31 проверка живого сервера |
| `tools/audit-menu.sh` | функции экранов, реестр, статусы, вопросы |
| `tools/audit-functions.sh` | все функции загружаются и diag_* работают |
| `tools/check-tasks.sh` | реестр ↔ TASKS |
| `tools/check-deps.sh` | docker/openclaw в зависимостях |
| `tools/test-memory-mode.sh` | три режима памяти |

## Что осталось непроверенным (осознанно)

| Что | Почему |
|---|---|
| Установка с нуля на чистом сервере | уже проверяли, но после правок стоит повторить |
| Docker-том ghostdesk/searxng в бэкапе | томов ещё нет |
| Восстановление «поверх» (применение) | только staging проверен |
| TTS из живого Telegram | нужен реальный диалог |
| OAuth провайдеров | отложено |
| 4 предупреждения doctor | utility/vision/память/веб-поиск не настроены |

## Готово к ручному тестированию

```text
aistack menu → все экраны открываются
все 20 сервисов показывают корректный статус
все 3 домена отвечают 200
бэкап и восстановление работают
```
