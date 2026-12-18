# Unattended: выбор провайдера моделей

Дата: 2026-12-17.

## Проблема

Раньше `AI_KEY` был просто переменной без указания, **какому
провайдеру** он принадлежит. Задача `models` в движке была
захардкожена под Timeweb (`TIMEWEB_AI_KEY`, `models.providers.timeweb`).

## Решение

```bash
AISTACK_PROVIDER=routerai      # routerai | timeweb | lowrouter | yandex
AI_KEY=sk-...                  # ключ этого провайдера
```

Провайдер берётся из `providers.d/<id>.json`.

### Переменные

| Переменная | Обязательна | Что |
|---|---|---|
| `AISTACK_PROVIDER` | для `models` | id провайдера из `providers.d/` |
| `AI_KEY` (или `AISTACK_KEY`) | для `models` | ключ провайдера |
| `AISTACK_MODEL` | нет | основная модель |
| `AISTACK_FALLBACK` | нет | резервная |
| `AISTACK_UTILITY` | нет | вспомогательная |
| `AISTACK_VISION` | нет | картинки |
| `AISTACK_MODELS` | нет | свой список моделей |

Если роли не заданы — берутся из `roles` провайдера.

## Что делает `ua_apply_provider`

1. Находит `providers.d/<id>.json` → `key.secretName`, `baseUrl`
2. Кладёт ключ в `secrets store` (штатно, через `oc secrets store set`)
3. Запрашивает каталог провайдера (`/models`) — до 200 моделей
4. Берёт список моделей из `AISTACK_MODELS`, `recommended` или каталога
5. Обогащает каждую модель из каталога: `contextWindow`, `input` (vision)
6. Объявляет провайдера: `config set models.providers.<id> --strict-json`
7. Назначает роли: `models set`, `fallbacks add`, `utilityModel`, `set-image`

## Проверено (мок oc_cli, чистый Debian 13)

```text
[21:26:39] провайдер: routerai · https://routerai.ru/api/v1 · секрет ROUTERAI_API_KEY
[21:26:40] каталог: 200 моделей
[21:26:40] роли: chat=xiaomi/mimo-v2.6-flash utility=qwen/qwen3.8-flash vision=anthropic/claude-haiku-5.5
[21:26:40] ✓ провайдер routerai объявлен (5 моделей)
[21:26:40] ✓ основная: routerai/xiaomi/mimo-v2.6-flash
[21:26:40] ✓ utility: routerai/qwen/qwen3.8-flash
[21:26:40] ✓ картинки: routerai/anthropic/claude-haiku-5.5

моделей: 5
  xiaomi/mimo-v2.6-flash      input=['text', 'image'] ctx=1048576
  deepseek/deepseek-v4-flash  input=['text']           ctx=1048576
  qwen/qwen3.8-flash          input=['text', 'image'] ctx=1000000
  anthropic/claude-haiku-5.5  input=['text', 'image'] ctx=1000000
  baai/bge-m3                 input=['text']           ctx=8194
```

## Баг, найденный при проверке

`models_json=$(python3 - "$want" ...)` передавал только первый элемент
массива. Исправлено: `"${want[@]}"`.

## Изменённые файлы

- `lib/unattended.sh` — `ua_apply_provider`, `ua_providers_list`, требования
- `install/ui/engine.sh` — задача `models` делегирует в `unattended-apply`
- `aistack` — команда `models unattended-apply`
- `providers.d/routerai.json` — `recommended` + `roles`
- `README.md`, `contrib/cloud/*` — примеры с `AISTACK_PROVIDER`
