# Несколько кастомных провайдеров одновременно (проверено)

Проверено 2026-12-13 на srv-test, OpenClaw 2026.12.10.

## Ответ: да, можно

Ограничения на количество **нет**. Схема: `models.providers` —
объект с `additionalProperties: object` и без `maxProperties`.

## Что проверено

| Тест | Результат |
|---|---|
| Добавить второго провайдера | ✅ `routerai` |
| Добавить третьего и четвёртого | ✅ `provider3`, `provider4` |
| Все четыре в конфиге одновременно | ✅ `['timeweb','routerai','provider3','provider4']` |
| Модели видны в `models list` | ✅ |
| Назначить модель второго провайдера основной | ✅ dry-run прошёл |
| Gateway после изменений | ✅ health OK (20ms) |

## Конфиг

```json
{
  "models": {
    "providers": {
      "timeweb": {
        "name": "Timeweb", "baseUrl": "https://api.timeweb.ai/v1",
        "auth": "api-key",
        "apiKey": {"source":"store","provider":"store","id":"TIMEWEB_AI_KEY"},
        "models": [{"id":"deepseek/deepseek-flash","name":"deepseek-flash"}]
      },
      "routerai": {
        "name": "RouterAI", "baseUrl": "https://routerai.ru/api/v1",
        "auth": "api-key",
        "apiKey": {"source":"store","provider":"store","id":"LLM_ROUTERAI_KEY"},
        "models": [{"id":"openai/gpt-4.1-mini","name":"gpt-4.1-mini"}]
      }
    }
  },
  "agents": { "defaults": {
      "model": {
        "primary": "routerai/openai/gpt-4.1-mini",
        "fallbacks": ["timeweb/deepseek/deepseek-flash"]
      }
  }}
}
```

## Правила

| Правило | Детали |
|---|---|
| `id` провайдера уникален | ключ в `models.providers` |
| Ссылка на модель | `<providerId>/<modelId>` |
| Ключ на провайдера | отдельный SecretRef: `LLM_<ID>_KEY` |
| `name` у модели обязателен | иначе схема отвергает |
| Резервные модели могут быть от другого провайдера | проверено в dry-run |
| Каждая роль может смотреть в своего провайдера | основная, картинки, голос, TTS |

## Что это даёт

```text
+ дешёвый провайдер для служебных задач
+ другой провайдер для картинок/голоса
+ резерв от второго провайдера при падении первого
+ российский + зарубежный одновременно
+ разные ключи, разные биллинги
```

## Ограничение в UI (сейчас)

В `providers.yaml` уже поддерживается несколько записей,
но экран «Провайдеры» показывает их списком и позволяет добавить/удалить.
Модели всех провайдеров видны в общем каталоге с префиксом.

## Стоп-фактор, который стоит помнить

```text
Если модель не объявлена у провайдера — dry-run упадёт.
Если ключ провайдера не в store — dry-run упадёт
с «Secret store entry ... was not found».
```

То есть порядок: **сначала ключ в store, потом провайдер в конфиг**.
