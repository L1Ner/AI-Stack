# Реестр провайдеров моделей

Один файл — один провайдер: `providers.d/<id>.json`.

## Правила

1. **Никаких API-ключей.** В реестре только имя переменной/секрета
   (`key.secretName`), но не значение. Реестр может быть публичным.
2. **Никаких секретов и токенов** любого рода.
3. `baseUrl` обязателен: по нему тянется каталог моделей.
4. `recommended` — до 20 моделей, которые попдут в конфиг вместе с
   выбранными. Больше не нужно: конфиг разрастается, UI засоряется.
5. Файлы только JSON: `jq` есть на любом целевом хосте, YAML-парсер — нет.

## Схема

```json
{
  "id": "timeweb",
  "name": "Timeweb AI",
  "kind": "openai-compatible",
  "baseUrl": "https://api.timeweb.ai/v1",
  "api": "openai-completions",
  "catalog": {
    "path": "/models",
    "requiresKey": false,
    "ttlHours": 24
  },
  "key": {
    "secretName": "TIMEWEB_AI_KEY",
    "delivery": "store"
  },
  "roles": {
    "chat": "deepseek/deepseek-flash",
    "utility": "dashscope/qwen3.5-flash",
    "vision": "anthropic/claude-haiku-5-5",
    "embedding": "bge-m3"
  },
  "recommended": ["..."],
  "limits": { "maxModelsInConfig": 20 }
}
```

## Поля

| Поле | Назначение |
|---|---|
| `id` | совпадает с именем файла |
| `kind` | `openai-compatible` (пока единственный) |
| `catalog.path` | путь к каталогу относительно `baseUrl` |
| `catalog.requiresKey` | нужен ли ключ, чтобы получить каталог |
| `catalog.ttlHours` | сколько держать кэш |
| `key.delivery` | `store` (SecretRef) или `env` (только для плагинов) |
| `roles` | модели по умолчанию для ролей |
| `recommended` | что дописать в конфиг сверх выбранного |

## Кэш каталога

```
/var/cache/appstack/models/<id>.json
```

Логика: свежий кэш → сеть → просроченный кэш → `recommended` из реестра.
Установка не должна падать, если провайдер недоступен.

## Обновление реестра

```bash
appstack providers update     # git pull providers.d/ из репозитория
appstack providers list
appstack providers show <id>
```
