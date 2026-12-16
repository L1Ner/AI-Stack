# Установка одной командой

## Интерактивно (спросит домен, ключ, сервисы)

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/L1Ner/AI-Stack/main/install.sh)
aistack
```

## Без вопросов (облако, CI, автоматизация)

```bash
AISTACK_PRESET=ai \
AISTACK_PROVIDER=routerai \
AISTACK_DOMAIN=example.com \
AISTACK_EMAIL=admin@example.com \
AI_KEY=sk-... \
bash <(curl -fsSL https://raw.githubusercontent.com/L1Ner/AI-Stack/main/install.sh)
```

## Профили

| `AISTACK_PRESET` | Сервисы |
|---|---|
| `minimal` | edge (Caddy + HTTPS) |
| `ai` | + OpenClaw, память, поиск, модели, STT, TTS, GhostDesk |
| `full` | + N8N, SearXNG, Ollama, Hermes, бэкап |
| `custom` | только `AISTACK_SERVICES` |

## Переменные

| Переменная | Обязательна | Что |
|---|---|---|
| `AISTACK_PRESET` | нет | minimal / ai / full / custom |
| `AISTACK_SERVICES` | для custom | список задач через пробел |
| `AISTACK_DOMAIN` | для edge | домен сервера |
| `AISTACK_EMAIL` | для edge | email для ACME |
| `AI_KEY` | для models | ключ провайдера моделей |
| `AISTACK_ANSWERS` | нет | путь к answers-файлу |
| `AISTACK_REQUIRE_SIGNATURE` | нет | `1` — требовать minisign |

## Проверка после установки

```bash
aistack doctor
aistack services
```

## Пример: Hetzner Cloud

1. Создать сервер, в поле **Cloud-init → User data** вставить
   `contrib/cloud/cloud-init.yaml` (заменив значения).
2. Сервер сам поставит AI-Stack и создаст `/var/lib/ai-stack-installed`.
3. Подключиться: `ssh root@<ip>` → `aistack doctor`.

## Пример: вручную на любом VPS

```bash
ssh root@<ip>
AISTACK_PRESET=ai AISTACK_DOMAIN=... AI_KEY=... \
  bash <(curl -fsSL https://raw.githubusercontent.com/L1Ner/AI-Stack/main/install.sh)
```
