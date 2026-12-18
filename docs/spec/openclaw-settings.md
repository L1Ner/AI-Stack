# ТЗ: настройки OpenClaw (внутреннее наполнение)

Это то, что сейчас описано слабее всего. Документ фиксирует состав
настроек OpenClaw в первой версии.

## 0. Модель данных

```text
services.d/openclaw.yaml          — сам сервис
services.d/models.yaml            — провайдеры + модели по назначениям
services.d/channels.yaml          — каналы (Telegram)
services.d/memory.yaml            — память и эмбеддинги
services.d/mcp-ghostdesk.yaml     — регистрация GhostDesk как MCP
services.d/backup.yaml            — бэкап данных агента
```

Все `config`-сервисы имеют `parent: openclaw` и появляются в карточке
OpenClaw как пункт «Настройки».

## 1. Провайдеры и ключи

### Экран списка

```text
СВОИ
  1) tw  https://api.timeweb.ai/v1   ✓ ключ · в конфиге
  2) or  https://openrouter.ai/api/v1 ○ черновик
ВСТРОЕННЫЕ (OpenClaw)
  Groq · Anthropic · OpenAI · Google · OpenRouter · GitHub Copilot
a) добавить свой   b) подключить встроенный
d) удалить         c) каталог моделей провайдера
0) Назад
```

### Добавление своего провайдера (4 шага)

| Шаг | Что | Проверка |
|---|---|---|
| 1 | endpoint (`https://…/v1`) | `GET /models` → любой ответ = хост жив |
| 2 | API-ключ (скрытый ввод) | `GET /models` с ключом → 200 |
| 3 | каталог моделей | сохраняется в `/etc/aistack/model-catalogs/<sha1(endpoint)>.json` |
| 4 | основная модель | поиск по каталогу, `0` — ввести вручную |

Если провайдер не отдаёт `/models` — шаг 4 переходит в ручной ввод имени модели.

### Встроенный провайдер

| Способ | Что происходит |
|---|---|
| API-ключ | ключ сохраняется в `secrets.yaml`, провайдер доступен |
| OAuth | `oc models auth login <provider>` |

### Где хранится

```text
/etc/aistack/providers.yaml     id, endpoint, ссылка на секрет
/etc/aistack/secrets.yaml       LLM_<ID>_KEY
~/.openclaw/openclaw.json        models.providers.<id> (baseUrl + apiKey SecretRef)
/etc/aistack/model-catalogs/    каталоги, привязанные к endpoint
```

## 2. Модели по назначениям

Девять слотов, сверено со схемой OpenClaw 2026.12:

| # | Слот | Поле конфига | Обязателен |
|---|---|---|---|
| 1 | Основная | `agents.defaults.model.primary` | **да** |
| 2 | Распознавание картинок | `agents.defaults.imageModel` | нет |
| 3 | Голос (STT) | `agents.defaults.voiceModel` | нет |
| 4 | Память / эмбеддинги | `memory.*` + `memory index` | нет |
| 5 | Резервные | `agents.defaults.model.fallbacks[]` | нет |
| 6 | Вспомогательная | `agents.defaults.utilityModel` | нет |
| 7 | Решения | `agents.defaults.decisionModel` | нет |
| 8 | Генерация картинок | `agents.defaults.mediaModels.image` | нет |
| 9 | PDF | `agents.defaults.pdfModel` | нет |

Правила:

- Основная моделей — обязательна, иначе агент не отвечает.
- Пустой слот = OpenClaw использует основную (для PDF — imageModel).
- Резервные — список, добавляется, а не заменяется.
- При смене модели эмбеддингов: сравнение векторов (`tools/embed-check.sh`,
  порог 1%), затем предложение `oc memory index`.

## 3. Каналы Telegram

| Что | Значение |
|---|---|
| Вопрос | «Токен Telegram-бота» (secret) |
| Проверка | `api.telegram.org/bot<token>/getMe` |
| Куда | `secrets.TELEGRAM_BOT_TOKEN` → `oc channels add --channel telegram` |
| Без токена | агент работает, но в Telegram не отвечает |

## 4. Память агента

| Что | Как |
|---|---|
| Модель эмбеддингов | слот №4 в «Модели по назначениям» |
| Локальный резерв | Ollama (`nomic-embed-text`), включается в том же экране |
| Индекс | `oc memory status`, `oc memory index` |
| Смена модели | `embed-check` → предупреждение → переиндексация |

## 5. Песочница (Docker)

| Что | Значение |
|---|---|
| По умолчанию | **включена** |
| Что даёт | инструменты агента выполняются в контейнере, а не на хосте |
| Цена | +300–500 МБ RAM, +1–2 ГБ диска |
| Зависимость | Docker обязателен в базе |
| Выключение | в настройках OpenClaw, с предупреждением о риске |

## 6. Связанные сервисы (MCP)

| Сервис | Тип | Что делает установка |
|---|---|---|
| GhostDesk | `mcp` | `oc mcp add ghostdesk --url http://127.0.0.1:3000/mcp --transport streamable-http --header Authorization=Bearer <token> --no-probe`, затем `oc mcp reload` |
| Ollama | `uses` | локальный провайдер для резерва эмбеддингов |

Проверка: `oc mcp probe ghostdesk` при остановленном gateway → 14 инструментов.

## 7. Домен OpenClaw

| Что | Значение |
|---|---|
| По умолчанию | `openclaw.<базовый домен>` |
| Можно | любой FQDN |
| Куда | `/etc/aistack/web.yaml` → `web.hosts.openclaw` |
| Caddy | site-блок `reverse_proxy 127.0.0.1:18789` |
| Gateway | `gateway.publicOrigin`, `gateway.trustedProxies` (иначе 403) |

## 8. Бэкап

| Что | Значение |
|---|---|
| Что копируется | `~/.openclaw` (снимок SQLite), `/etc/aistack`, опись пакетов |
| Чего нет | Docker-тома, система, данные N8N/GhostDesk |
| Куда | restic → S3 |
| Проверка | `restic check --read-data-subset=5%` |
| История | `/var/lib/aistack/backup-history.log` |

## 9. Что остаётся не описанным (нужно решить)

| # | Тема |
|---|---|
| 1 | Какие именно каналы, кроме Telegram (Discord, Slack, веб)? |
| 2 | Настройка «личности» агента (soul/persona) — нужна в 1.0? |
| 3 | Политика выбора модели (`modelPolicy`, `modelSelectionScope`) — трогаем? |
| 4 | Голос: `voiceModel` и TTS (`tts.*`) — только STT или оба? |
| 5 | Веб-поиск агента (Tavily и др.) — входит в 1.0? |
