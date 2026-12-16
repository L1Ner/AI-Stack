# Установка одной командой

## Интерактивно (спросит домен, ключ, сервисы)

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/L1Ner/AppStack/main/install.sh)
appstack
```

## Без вопросов (облако, CI, автоматизация)

```bash
APPSTACK_PRESET=ai \
APPSTACK_DOMAIN=example.com \
APPSTACK_EMAIL=admin@example.com \
AI_KEY=sk-... \
bash <(curl -fsSL https://raw.githubusercontent.com/L1Ner/AppStack/main/install.sh)
```

## Профили

| `APPSTACK_PRESET` | Сервисы |
|---|---|
| `minimal` | edge (Caddy + HTTPS) |
| `ai` | + OpenClaw, память, поиск, модели, STT, TTS, GhostDesk |
| `full` | + N8N, SearXNG, Ollama, Hermes, бэкап |
| `custom` | только `APPSTACK_SERVICES` |

## Переменные

| Переменная | Обязательна | Что |
|---|---|---|
| `APPSTACK_PRESET` | нет | minimal / ai / full / custom |
| `APPSTACK_SERVICES` | для custom | список задач через пробел |
| `APPSTACK_DOMAIN` | для edge | домен сервера |
| `APPSTACK_EMAIL` | для edge | email для ACME |
| `AI_KEY` | для models | ключ провайдера моделей |
| `APPSTACK_ANSWERS` | нет | путь к answers-файлу |
| `APPSTACK_REQUIRE_SIGNATURE` | нет | `1` — требовать minisign |

## Проверка после установки

```bash
appstack doctor
appstack services
```

## Пример: Hetzner Cloud

1. Создать сервер, в поле **Cloud-init → User data** вставить
   `contrib/cloud/cloud-init.yaml` (заменив значения).
2. Сервер сам поставит AI-Stack и создаст `/var/lib/ai-stack-installed`.
3. Подключиться: `ssh root@<ip>` → `appstack doctor`.

## Пример: вручную на любом VPS

```bash
ssh root@<ip>
APPSTACK_PRESET=ai APPSTACK_DOMAIN=... AI_KEY=... \
  bash <(curl -fsSL https://raw.githubusercontent.com/L1Ner/AppStack/main/install.sh)
```
