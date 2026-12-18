# Один файл конфигурации: «Настройки» → «Сохранить» → cloud-init

**Дата:** 2026-12-17
**Статус:** реализовано в v0.12.6–0.12.7 (2026-12-18)

## Идея

Не мастер-анкета. Два независимых действия:

1. **Сервисы** — выбрать, что ставим
2. **Настройки** — все параметры в одном месте → кнопка **«Сохранить»**

«Сохранить» создаёт **один файл** — `cloud-init.yaml`. В нём:

- все ответы пользователя (сервисы, домен, ключи, модели, поиск, TTS…)
- готовый `runcmd`, который скачивает `install.sh` с GitHub и запускает
  установку с этими ответами

Пользователь копирует файл и вставляет в поле cloud-init у хостинга.

## Почему один файл

`answers.env` не нужен: cloud-init содержит и ответы, и команду
установки. Один файл = одно действие пользователя.

## Как устроен cloud-init

```yaml
#cloud-config
package_update: true
packages: [curl, ca-certificates]

write_files:
  - path: /etc/aistack/answers.env
    permissions: '0600'
    content: |
      AISTACK_SERVICES="packages edge harden docker openclaw ..."
      AISTACK_DOMAIN=example.com
      AISTACK_EMAIL=admin@example.com
      AISTACK_PROVIDER=routerai
      AI_KEY=sk-...
      AISTACK_MODEL=xiaomi/mimo-v2.6-flash
      ...

runcmd:
  - |
    curl -fsSL https://raw.githubusercontent.com/L1Ner/AI-Stack/main/install.sh -o /tmp/i.sh
    AISTACK_ANSWERS=/etc/aistack/answers.env bash /tmp/i.sh
```

`install.sh` уже умеет читать `AISTACK_ANSWERS` — движок unattended
менять почти не нужно, надо только расширить набор переменных.

## Параметры — полный перечень

Проверено по коду и проду. Все они должны попасть в «Настройки» и в экспорт.

### 1. Сервисы

| Параметр | Где | В файле |
|---|---|---|
| Выбранные сервисы | `CHOSEN[]` (сейчас только память) | `AISTACK_SERVICES` |

### 2. Сервер / домены

| Параметр | Где сейчас |
|---|---|
| Домен сервера | `profile.yaml` → `server.domain` |
| Email для ACME | `profile.yaml` → `server.acme_email` |
| Домен VPN | `profile.yaml` → `server.vpn_domain` |
| Часовой пояс | `profile.yaml` → `server.user_tz` |
| Домены сервисов | `web.yaml` (openclaw, ghostdesk, n8n, hermes…) |

### 3. Провайдеры и модели

| Параметр | Где сейчас |
|---|---|
| Провайдер LLM (id) | `providers.yaml` |
| Ключ провайдера | `state/openclaw.sqlite` → `secret_store_entries.LLM_<ID>_KEY` |
| Основная модель | `openclaw.json` → `agents.defaults.model.primary` |
| Резервные | `agents.defaults.model.fallbacks` |
| Вспомогательная | `agents.defaults.utilityModel` |
| Картинки | `agents.defaults.imageModel` |
| Роли моделей (9 слотов) | `openclaw.json` / `providers.d/` |
| Режим размышлений | `reasoning` (off/on/stream) |

### 4. Память

| Параметр | Где сейчас |
|---|---|
| Провайдер эмбеддингов | `openclaw.json` → `memory.search.provider` |
| Модель эмбеддингов | `memory.search.model` (`baai/bge-m3`) |
| Удалённый endpoint | `memory.search.remote.baseUrl` |
| Тип: удалённые / +Ollama / локальные | `profile.yaml` → `ai.embed_mode` |

### 5. Веб-поиск

| Параметр | Где сейчас |
|---|---|
| Провайдер поиска | `openclaw.json` → `tools.web.search.provider` (`tavily`/`searxng`) |
| Ключ Tavily | `state/openclaw.sqlite` → `TAVILY_API_KEY` |
| SearXNG включён | сервис `searxng` |

### 6. Распознавание речи (STT)

| Параметр | Где сейчас |
|---|---|
| Провайдер STT | `groq` / `routerai` |
| Ключ STT | `GROQ_API_KEY` / ключ RouterAI |
| Язык | `openclaw.json` → `tools.media.audio.language` (`ru`) |
| Таймаут | `tools.media.audio.timeoutSeconds` |

### 7. Синтез речи (TTS)

| Параметр | Где сейчас |
|---|---|
| Провайдер | `profile.yaml` → `ai.tts_provider` (espeak-ng / Timeweb / RouterAI / встроенный) |
| Модель | `ai.tts_model` |
| Голос | `ai.tts_voice` |
| Режим: off / inbound / always / tagged | `ai.tts_mode` |

### 8. Каналы

| Параметр | Где сейчас |
|---|---|
| Токен Telegram-бота | `state/openclaw.sqlite` → `TELEGRAM_BOT_TOKEN` |
| Разрешённые пользователи | `TELEGRAM_ALLOWED_USERS` |
| Домашний канал | `TELEGRAM_HOME_CHANNEL` |

### 9. Рабочее окружение агента

| Параметр | Где сейчас |
|---|---|
| Вариант: builtin / obscura / ghostdesk | `browser.env` → `DESKTOP_MODE` |
| Редакция Hermes | `hermes.env` → `HERMES_EDITION` |
| Пароль GhostDesk VNC | `secrets.yaml` → `GHOSTDESK_VNC_PASSWORD` |
| Пароль Hermes web | `secrets.yaml` → `HERMES_WEB_PASSWORD` |

### 10. Бэкап

| Параметр | Где сейчас |
|---|---|
| Канал (S3 / Яндекс.Диск / Google Drive / локальный) | `secrets.yaml` → `RESTIC_REPOSITORY` |
| S3 bucket / endpoint / ключи | `secrets.yaml` |
| Пароль restic | `secrets.yaml` → `RESTIC_PASSWORD` |
| Расписание | systemd timer `03:30` |

### 11. Прочее

| Параметр | Где сейчас |
|---|---|
| Язык интерфейса | сессия `AISTACK_LANG` |
| Автозапуск сервисов | systemd / docker restart policy |

## Экран «Настройки»

Не плоский список из 30 строк, а **разделы**:

```text
╔══════════════════════════════════════════════════════╗
║ Настройки                                            ║
╠══════════════════════════════════════════════════════╣
║  1) Сервер и домены          3 параметра  ⚠ не хватает email
║  2) Провайдер и модели       8 параметров  ✓
║  3) Память                   4 параметра   ✓
║  4) Веб-поиск                2 параметра   ✓
║  5) Голос (STT и TTS)        7 параметров  ○
║  6) Каналы (Telegram)        3 параметра   ✓
║  7) Рабочее окружение        3 параметра   ✓
║  8) Бэкап                    5 параметров  ○
║                                              ║
║  S) Сохранить — cloud-init.yaml              ║
║  0) Назад                                    ║
╚══════════════════════════════════════════════════════╝
```

Внутри раздела — те же вопросы, что уже есть в карточках сервисов
(переиспользуем `ask_question`).

## Поведение «Сохранить»

```text
✓ Сохранено: /etc/aistack/cloud-init.yaml (0600)

  Заполнено: 24 из 30
  Не хватает: email (сервер), ключ Tavily (поиск)

  ⚠ с такими настройками unattended-установка не пройдёт:
    AISTACK_EMAIL не задан

  1) Показать cloud-init
  2) Копировать путь к файлу
  3) Установить сейчас
  0) Назад
```

**Сохраняем даже неполное** — как черновик. Но честно говорим, чего не
хватает и что установка не пройдёт.

## Требования

| # | Требование |
|---|---|
| F1 | Пункт главного меню «Настройки» — разделы, а не плоский список |
| F2 | Кнопка «Сохранить» → один файл `/etc/aistack/cloud-init.yaml` (0600) |
| F3 | Файл содержит: все ответы + `runcmd` с установкой с GitHub |
| F4 | Выбор сервисов сохраняется на диск (`/etc/aistack/selected.list`) |
| F5 | Показ «заполнено N из M» и списка недостающих |
| F6 | Предупреждение, если обязательные не заполнены |
| F7 | «Показать cloud-init» — постранично |
| F8 | «Установить сейчас» — запуск unattended с этим конфигом |
| F9 | Ключи провайдера — из `state/openclaw.sqlite`; если не вышло — спросить заново |

## Решения по открытым вопросам

| # | Вопрос | Решение |
|---|---|---|
| Q1 | Имя файла | `cloud-init.yaml` |
| Q2 | `answers.env` отдельно | Внутренняя деталь: cloud-init пишет его на сервере при установке; отдельно для пользователя не нужен |
| Q3 | «Действия» (TTS, провайдер моделей) | Включаются в «Сохранить» как простой выбор варианта — без проверок при сохранении |

## Критерии приёмки

- [x] Главное меню: пункт «Настройки» рядом с «Сервисы»
- [x] Экран «Настройки» — разделы с числом параметров и статусом
- [x] Внутри раздела — вопросы из реестра (переиспользуем `ask_question`)
- [x] «S) Сохранить» → `/etc/aistack/cloud-init.yaml` (0600)
- [x] Файл: `write_files` с `answers.env` + `runcmd` с install.sh с GitHub
- [x] Показ «Заполнено N из M», список недостающих
- [x] Предупреждение, если обязательные не заполнены
- [x] «Показать cloud-init» — постранично
- [x] «Установить сейчас» — запуск unattended
- [x] Выбор сервисов сохраняется в `/etc/aistack/selected.list`
- [~] Проверено на NL: cloud-init валиден (pyyaml), `answers.env` извлечён,
      `ua_apply_preset` принял (11 сервисов). Полная установка с нуля по cloud-init
      не прогонялась — NL рабочий.
