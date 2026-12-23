# План работ (актуальный)

Обновлено 2026-12-23 (v0.12.39). Отражает реальное состояние.

## Сделано

### Движок и реестр

- [x] `install/ui/engine.sh` — задачи, зависимости, `flock`, state
- [x] `services.d/` — 23 записи; поля `data:` / `volumes:` для бэкапа по реестру
- [x] `roles.d/`, `providers.d/`, `presets/` — реестры ролей, провайдеров, рекомендаций
- [x] `requires` / `needs` / `deps` / `ports` — проверки перед установкой
- [x] Автопостановка задачи в очередь, проверка занятости портов, авто-swap

### Интерфейс

- [x] Сервис-центричное меню, категории VPN → AI-агенты → Дополнительные
- [x] Состояния: `○` / `◔` / `⏳` / `✓` / `✗`, карточка сервиса, настройки, бэкап, домен
- [x] Пауза с вводом обязательного параметра + автозапуск установки
- [x] Диагностика (HOST, EDGE, VPN, CORE, MODELS, MEMORY, MCP, DATA)
- [x] Экран «Открыть», лог, повтор упавшей задачи, часовой пояс
- [x] macOS-поддержка (bash 3.2, BSD-утилиты) — v0.12.25/0.12.26

### Модели и провайдеры

- [x] Свои провайдеры + ключи (auth-profile / secret store OpenClaw)
- [x] Каталог моделей: кэш `<provider>.json`, TTL 24 ч, `models catalogs refresh`
- [x] 9 слотов назначений, рекомендации ★
- [x] `aistack models roles` — полная процедура смены модели (v0.12.38):
      алиасы `~` → канонический ID, объявление модели, `enable_thinking=false`,
      сброс закреплённых моделей сессий, проверка `infer model run`
- [x] `aistack models verify <prov>/<model>`
- [x] Синхронизация `providers.yaml` из OpenClaw (v0.12.38/0.12.39)
- [x] `aistack desktop` — выбор рабочего окружения агента (4 варианта, vision-проверка,
      конфликт browser ↔ GhostDesk, сохраняется в `browser.env`) — v0.12.39
- [x] `aistack browser builtin|ghostdesk|obscura` — allow-лист плагинов сохраняется

### Диагностика

- [x] `aistack doctor` + `--group`, `--json`, `--notify`, `--fix timesync`
- [x] Проверка зависших `update_runs` (v0.12.37)
- [x] Проверки моделей: объявлена ли роль, vision-input, modelPolicy,
      алиасы `~` в конфиге, закреплённые модели сессий (v0.12.39)
- [x] Doctor по расписанию → Telegram (`aistack doctor-schedule`)

### Бэкап и восстановление

- [x] restic + S3/WebDAV/Drive/local таргеты (`lib/backup-targets.sh`)
- [x] Docker-тома и пути данных — **по реестру services.d** (`data:` / `volumes:`),
      а не жёстким списком (v0.12.39)
- [x] Консистентный снимок SQLite, инвентарь пакетов, `restic check`, retention
- [x] `aistack restore` / `restore apply` (staging + проверка целостности БД)

### Установка и перенос

- [x] `aistack export cloud-init` / `export answers` / `import` (v0.12.8)
- [x] `aistack unattended` / `install` — неинтерактивная установка (env/answers)
- [x] `aistack preflight` — проверка доступности хостов (v0.12.12)
- [x] `aistack update check`, `aistack report` (v0.12.15)
- [x] `aistack self update/rollback/verify/bundle` — подпись и контрольные суммы

### Прочее

- [x] TTS: Grok (primary) → Fish → Microsoft → Piper (локально)
- [x] STT: groq → routerai → whisper.cpp (локально)
- [x] Talk: `stt-tts`, silenceTimeoutMs=1000
- [x] Поиск: Tavily / SearXNG (`aistack search`)
- [x] Telegram-тюнинг, oc-tuning, reasoning/context-тюнинг
- [x] Роли сервисов (v0.12.16), политика моделей

## Проверено на живом сервере (прод, Debian 13)

- [x] OpenClaw 2026.12.17 + gateway + Telegram + несколько агентов
- [x] RouterAI: DeepSeek V4.1 Flash 1214 (primary) + Xiaomi MiMo V2.6 Flash (fallback)
- [x] N8N, GhostDesk (VNC + MCP), Ollama, SearXNG, WPP
- [x] HTTPS (Caddy), backup restic

## Отложено (нужны данные/решение)

| Задача | Чего ждём |
|---|---|
| Hermes Agent как сервис | docker-манифест, порт, способ настройки MCP (частично работает) |
| VNC/веб-интерфейс GhostDesk | отдельная задача |
| Пресеты моделей | привязка к провайдеру — бэклог |
| R5 — Telegram-пульт AI-Stack (отдельный бот) | отложен владельцем; нужен API-слой (см. ниже) |
| R12 — раздел «Сеть» (Tailscale, VPN-клиент, панель) | отложено: рано |
| R11 — заморозка версий | решение владельца: не нужна |

## Бэклог

- [ ] **API-слой для другого интерфейса** (Telegram/Web): вынести логику из
      `menu.sh` в CLI-команды с `--json`, job-API (`aistack job start/status/log`)
      с изоляцией сессий вместо глобального `/tmp/aistack-engine`.
      Оценка готовности: CLI ~60–70 %, меню ~40 %, веб ~25 %.
- [ ] **npm-публикация** `@l1ner/aistack` — реестр отстаёт (0.12.24 vs 0.12.39),
      публикует владелец (2FA).
- [ ] **Chrome-расширение**: включить `browser` в `plugins.allow` на проде,
      загрузить unpacked в Chrome на Mac, вставить pairing-строку
      (`wss://openclaw.l1n.ru/browser/extension?gateway=...#<серверный relay-ключ>`).
- [ ] **Технический долг**: `lib/oc-tuning.sh` и `lib/tts-tuning.sh` содержат
      TUI-вызовы (`box`, `ask_num`) — разделить логику и интерфейс.
- [ ] **i18n**: `i18n/ru.yaml`/`en.yaml` — 29 строк, покрытие минимальное.

### Закрыто (было в бэклоге)

- ~~Полный бэкап сервисов по реестру~~ — v0.12.39 (`data:`/`volumes:` в services.d)
- ~~Выбор рабочего стола агента (спека 002)~~ — v0.12.39
- ~~TTS через RouterAI~~ — настроено (Grok/Fish/Microsoft/Piper)
- ~~Talk `stt-tts`~~ — настроено
- ~~macOS-поддержка~~ — v0.12.25/0.12.26
- ~~`aistack` как точка входа CLI~~, ~~`lib/*.sh` → UI~~, ~~экран «пустой сервер»~~
- ~~Обновление OpenClaw из карточки~~ — `oc update` из карточки сервиса
