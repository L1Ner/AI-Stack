# Реестр провайдеров моделей

Один файл — один провайдер: `providers.d/<id>.json`.

## Правила

1. **Никаких API-ключей.** Только имя секрета (`key.secretName`).
2. `baseUrl` обязателен.
3. `recommended` — до 20 моделей. По этому списку пользователь выбирает
   роли при установке, он же попадает в конфиг сверх выбранного.
4. Кэша и снимка каталога нет: у Timeweb `GET /v1/models` отдаёт **401**
   без ключа, поэтому список моделей берётся из `recommended`.
5. Живой каталог запрашивается **после** ввода ключа — для проверки, что
   выбранные модели реально существуют.
6. Файлы только JSON: `jq` есть на любом целевом хосте.

## Схема

```json
{
  "id": "timeweb",
  "name": "Timeweb AI",
  "kind": "openai-compatible",
  "baseUrl": "https://api.timeweb.ai/v1",
  "api": "openai-completions",
  "catalog": { "path": "/models", "requiresKey": true },
  "key": { "secretName": "TIMEWEB_AI_KEY", "delivery": "store" },
  "roles": {
    "chat": "deepseek/deepseek-flash",
    "utility": "dashscope/qwen3.5-flash",
    "vision": "anthropic/claude-haiku-5-5",
    "embedding": "bge-m3",
    "rerank": "bge-reranker-v2-m3"
  },
  "recommended": ["..."],
  "limits": { "maxModelsInConfig": 20 }
}
```

## Порядок в wizard

```text
1. выбрать провайдера
2. выбрать роли из recommended (ключ ещё не нужен)
3. ввести ключ
4. живой GET /models → проверить, что выбранные модели существуют
5. записать: выбранные роли + recommended, но не больше maxModelsInConfig
```

## Проверка моделей

```bash
providers_catalog_live timeweb "$KEY"          # список id
providers_verify_model timeweb "bge-m3" "$KEY" # есть ли модель
providers_verify_roles timeweb "$KEY"          # все роли сразу
```

## Примечание про резервные модели

Fallback настраивается на уровне OpenClaw: `agents.defaults.model.fallbacks`
и `agents.defaults.imageModel.fallbacks`. Можно указать модель другого
провайдера — OpenClaw сам переключится.

Дополнительно у Timeweb есть **свои** резервные модели: они настраиваются
в панели на конкретный API-ключ (до двух моделей) и срабатывают на ошибки
и таймауты до того, как запрос дойдёт до OpenClaw. Это опция пользователя,
установщик её не трогает. Двойная защита не мешает: провайдерский уровень
отрабатывает раньше, OpenClaw-уровень — если провайдер недоступен целиком.

## Встроенные провайдеры OpenClaw — файлов НЕ нужно

OpenClaw знает ~88 провайдеров из коробки (`docs/providers/*.md`):
`anthropic, openai, google, groq, deepseek, openrouter, xiaomi, qwen,
mistral, xai, moonshot, zai, minimax, ollama, vllm, lmstudio…`

Для них **не нужен** файл в `providers.d/` — OpenClaw сам знает baseUrl,
способ авторизации и формат запросов.

Файл нужен только если провайдер **не встроенный** и мы знаем о нём то,
чего OpenClaw не знает:

| Поле | Пример | Зачем |
|---|---|---|
| `aggregator: true` | routerai, openrouter | нужен `chat_template_kwargs` |
| `recommended` | timeweb (20 моделей) | каталог без ключа отдаёт 401 |
| `tags: [ru]` | timeweb | группировка в меню |

Проверка: `ls <openclaw>/docs/providers/<id>.md`. Если файл есть —
в `providers.d/` он не нужен.

## Текущий реестр

| Файл | Почему нужен |
|---|---|
| `routerai.json` | агрегатор (chat_template_kwargs), 11 моделей в каталоге |
| `lowrouter.json` | российский агрегатор, 80 моделей |
| `timeweb.json` | каталог без ключа отдаёт 401 → нужен `recommended` |

Остальные (openai, anthropic, google, groq, deepseek, openrouter, xai,
moonshot, zai, ollama…) — **встроены в OpenClaw**, файлов не требуют.
