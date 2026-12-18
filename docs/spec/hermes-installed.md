# Hermes Agent: установка на NL

Дата: 2026-12-16. Сервер srv-test.

## Итог

**Работает.** Инференс через RouterAI отвечает.

```text
$ docker exec hermes hermes -z "Ответь одним словом: ок"
ок
```

## Что сделано

| Шаг | Результат |
|---|---|
| Клон репозитория | `/opt/hermes-src`, 509 МБ |
| Сборка образа | 1.3 ГБ, ~15 минут |
| Каталог данных | `/root/.hermes` → `/opt/data` |
| Контейнер | `hermes`, `--network host`, `restart unless-stopped` |
| Версия | v2026.9.24 (Python 3.14.9) |

## Настройка провайдера

Hermes не знает RouterAI, но понимает OpenRouter-совместимый API:

```bash
# /opt/data/.env
OPENROUTER_API_KEY=sk-...
OPENROUTER_BASE_URL=https://routerai.ru/api/v1

# config
hermes config set model.provider openrouter
hermes config set model.base_url https://routerai.ru/api/v1
hermes config set model.default qwen/qwen3.8-flash
```

## Команды Hermes

| Команда | Что |
|---|---|
| `hermes` | интерактивный TUI |
| `hermes -z "промпт"` | **one-shot запрос** (для тестов) |
| `hermes chat` | чат в терминале |
| `hermes model` | выбор провайдера/модели (интерактивно) |
| `hermes config set/get` | настройки |
| `hermes gateway run` | мессенджер-гейтвей (Telegram и др.) |
| `hermes doctor` | диагностика |

## особенности для AI-Stack

1. **`network_mode: host`** — в compose. Для AI-Stack можно оставить,
   порты наружу не публикуются.
2. **Нет готового GHCR-образа** — надо собирать из исходников (~15 мин).
3. **Свой `hermes doctor`** — не дублировать.
4. **Свой `hermes config`** — не лезть в YAML напрямую.
5. **База**: `/opt/data` (Volume). config.yaml + .env + SQLite.

## Состояние doctor

```text
Found 2 issue(s):
  1. Run 'hermes setup' to configure API keys
  2. Run 'hermes setup' to configure missing API keys for full tool access
```

Это про веб-поиск (Exa, Tavily, Firecrawl) и STT/TTS. Для базовой
работы не требуется — провайдер моделей настроен.

## Ресурсы

| Что | Значение |
|---|---|
| Образ | 1.3 ГБ |
| Исходники | 509 МБ |
| Контейнер | running |
| Сеть | host |

## Что дальше

| # | Задача |
|---|---|
| 1 | Проверить Telegram-гейтвей (`hermes gateway`) |
| 2 | Сравнить с OpenClaw по функциям |
| 3 | Добавить в AI-Stack как сервис `hermes` |
| 4 | Решить: собирать из исходников или ждать официальный образ |
