# Провайдеры OpenClaw: встроенные и кастомные, способы авторизации

## Что есть в конфиге

`models.providers.<id>` — поля провайдера:

```text
name, icon, baseUrl, apiKey, auth, api, maxTokens, timeoutSeconds,
region, injectNumCtxForOpenAICompat, params, agentRuntime,
localService, remote, headers, authHeader, request, models
```

Ключевое для нас поле — **`auth`**. Допустимые значения (из схемы):

| auth | Что значит | Как получаем доступ |
|---|---|---|
| `api-key` | обычный ключ | спрашиваем ключ, пишем в SecretRef |
| `oauth` | OAuth-вход | интерактивный `openclaw models auth login` |
| `aws-sdk` | AWS-подпись | переменные AWS |
| `token` | готовый токен | вставляем строкой |
| (другие) | см. схему | по обстоятельствам |

## Команды авторизации

```bash
openclaw models auth login       # вход (OAuth или API key), нужен TTY
openclaw models auth add         # интерактивный помощник: провайдер или токен
openclaw models auth list        # сохранённые профили входа
openclaw models auth activate    # применить профиль к агенту
openclaw models accounts login   # личный аккаунт через методы Gateway
openclaw models accounts list    # список аккаунтов
openclaw login-github-copilot    # вход через GitHub device flow (TTY)
```

То есть встроенные провайдеры **не всегда требуют API-ключ** — часть входит по OAuth
или по device flow, и это интерактивный процесс.

## Что это значит для нашего интерфейса

Экран «Провайдеры» делится на две группы:

```text
1) Свои (custom)     — endpoint + ключ, auth: api-key
2) Встроенные        — в зависимости от auth:
      api-key  → спросить ключ
      oauth    → запустить openclaw models auth login <provider>
      token    → вставить токен
      aws-sdk  → переменные AWS
```

Для OAuth: наш TUI работает в настоящем терминале, поэтому можно
запустить `oc models auth login` как дочерний процесс — пользователь
пройдёт вход в браузере или по коду.

## Рекомендации моделей

`presets/recommended-models.yaml` — это **подсказки**, но показывать
надо только те, чей провайдер реально доступен (настроен и авторизован).
Иначе пользователь увидит модель, которую нельзя назначить.

## Итоговая логика

```text
1. Провайдеры: добавить свои (endpoint+key) и/или включить встроенные (auth)
2. Каталог моделей: скачать у каждого доступного провайдера
3. Назначения: для каждого слота выбрать model-ref вида provider/model
4. Выгрузка в OpenClaw: только выбранные или все модели
```


## Два списка провайдеров и жизненный цикл

Есть **два разных состояния** провайдера, и их важно не путать:

| Где | Что лежит | Когда появляется |
|---|---|---|
| `/etc/aistack/providers.yaml` | рабочий список: что пользователь добавил | сразу при добавлении |
| `~/.openclaw/openclaw.json` → `models.providers.<id>` | провайдер, известный OpenClaw | только когда он **реально нужен** |

### Жизненный цикл

```text
1. «Добавить провайдера»  → только providers.yaml (черновик, без ключа)
2. Ввод ключа              → secrets.yaml: LLM_<ID>_KEY
                           + СРАЗУ пишем models.providers.<id> в конфиг OpenClaw
                             (baseUrl + apiKey SecretRef + models)
3. Каталог/модели          → обновляем список models у провайдера в конфиге
4. Удаление                → убираем из providers.yaml и из конфига OpenClaw
```

Состояний всего два:

| Состояние | Признак |
|---|---|
| черновик | есть в `providers.yaml`, ключа нет |
| в конфиге | есть ключ → провайдер записан в `openclaw.json` |

### Почему так

- Пользователь может «примерить» провайдера, посмотреть каталог и не засорять
  конфиг OpenClaw.
- Встроенные (bundled) провайдеры в конфиге **уже есть** — их не добавляем,
  только логинимся или вводим ключ.

### Ключи

Один SecretRef на провайдера:

```yaml
# secrets.yaml
LLM_TW_KEY: sk-...        # Timeweb
LLM_OR_KEY: sk-or-...     # OpenRouter
LLM_GROQ_KEY: gsk-...     # Groq
```

В конфиге OpenClaw ссылка:

```json
"apiKey": { "source": "store", "provider": "store", "id": "LLM_TW_KEY" }
```

## Встроенные провайдеры: пояснение пользователю

Показываем прямо в экране:

```text
ⓘ Встроенные провайдеры можно подключить двумя способами:
  · здесь — по API-ключу
  · в интерфейсе OpenClaw — входом через аккаунт (OAuth)

Выберите способ:
  1) API-ключ
  2) Войти через OpenClaw (OAuth / device flow)
```

Для OAuth запускаем `openclaw models auth login <provider>` — процесс
интерактивный, но терминал у нас настоящий, поэтому вход пройдёт.
