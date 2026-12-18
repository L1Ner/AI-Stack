# Соответствие «экран интерфейса ↔ задача движка»

Обновлено 2026-12-12: 18 задач, сервис-центричное меню.

## Задачи движка

| Задача | kind | Где в интерфейсе | Статус |
|---|---|---|---|
| `packages` | base | База → Базовые пакеты (авто) | ✅ |
| `harden` | base | База → SSH и firewall (авто) | ✅ |
| `edge` | base | База → Caddy (авто) | ✅ |
| `docker` | base | База → Docker (авто) | ✅ |
| `compose` | base | База → Docker Compose (авто) | ✅ |
| `upgrade` | action | Диагностика → Обновить систему | ✅ |
| `verify` | action | Запускается из карточки/диагностики | ✅ |
| `restore` | action | Карточка сервиса → Бэкап → Восстановить | ✅ |
| `openclaw` | service | Сервисы → AI-агенты → OpenClaw | ✅ |
| `wpp` | service | Сервисы → VPN → VPN-сервер | ✅ |
| `ollama` | service | Сервисы → Дополнительные | ✅ |
| `ghostdesk` | service | Сервисы → Дополнительные | ✅ |
| `n8n` | service | Сервисы → Дополнительные | ✅ |
| `models` | config | Карточка OpenClaw → Настройки → Провайдеры/Модели | ✅ |
| `memory` | config | Настройки → Модели → слот «Память/эмбеддинги» | ✅ |
| `channels` | config | Настройки → Каналы Telegram | ✅ |
| `mcp-ghostdesk` | config | Настройки → Связанные сервисы | ✅ |
| `backup` | config | Карточка → Бэкап | ✅ |

## Удалено

| Что | Причина |
|---|---|


## Команды OpenClaw

| Команда | Где используется |
|---|---|
| `oc config patch / set / unset` | провайдеры, модели, gateway (publicOrigin, trustedProxies) |
| `oc models set` / `models status` | назначение основной модели, проверка |
| `oc models auth login` | встроенные провайдеры (OAuth) |
| `oc mcp add / list / status / reload / probe` | регистрация GhostDesk |
| `oc gateway install / status / health` | движок установки OpenClaw |
| `oc memory status / index` | слот эмбеддингов |
| `oc channels` | каналы Telegram |
| `oc update` | Диагностика → Обновить OpenClaw (в карточке) |

## Экраны интерфейса

| Экран | Функция в `menu.sh` |
|---|---|
| Главное меню | `draw_main` |
| Сервисы | `menu_services_list` |
| Карточка сервиса | `menu_card` |
| Настройки сервиса | `menu_setup` |
| Провайдеры | `menu_providers` |
| Настройка провайдера | `provider_setup` |
| Модели по назначениям | `menu_slots` |
| База | `menu_baza` |
| Диагностика | `menu_service` |
| Открыть | `menu_open` |

## Мёртвый код (кандидат на удаление)

| Функция | Почему не используется |
|---|---|
| `menu_roles` | заменена списком сервисов |
| `menu_services` | старый чек-лист |
| `menu_provider` | старый выбор провайдера |
| `menu_confirm_install` | заменена карточкой сервиса |
| `menu_queue` | заменена строкой в шапке |
