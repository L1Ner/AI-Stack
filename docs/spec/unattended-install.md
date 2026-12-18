# Неинтерактивная установка (unattended)

Дата: 2026-12-16. Проверено на чистом Debian 13.

## Одна команда

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/L1Ner/AI-Stack/main/install.sh)
```

Интерактивно: спросит домен, email, ключ, сервисы.

## Без вопросов (облака, CI)

```bash
AISTACK_PRESET=ai \
AISTACK_DOMAIN=example.com \
AISTACK_EMAIL=admin@example.com \
AI_KEY=sk-... \
bash <(curl -fsSL .../install.sh)
```

## Профили

| `AISTACK_PRESET` | Задач | Что |
|---|---|---|
| `minimal` | 1 | edge — только Caddy + HTTPS |
| `ai` | 11 | + OpenClaw, память, поиск, модели, STT, TTS, GhostDesk |
| `full` | 15 | + N8N, SearXNG, Ollama, Hermes, бэкап |
| `custom` | — | ровно `AISTACK_SERVICES` |

## Переменные

| Переменная | Обязательна | Что |
|---|---|---|
| `AISTACK_PRESET` | нет | minimal / ai / full / custom |
| `AISTACK_SERVICES` | для custom | задачи через пробел |
| `AISTACK_DOMAIN` | для edge | домен сервера |
| `AISTACK_EMAIL` | для edge | email для ACME |
| `AI_KEY` | для models | ключ провайдера моделей |
| `TELEGRAM_BOT_TOKEN` | нет | канал Telegram |
| `S3_ACCESS_KEY` / `S3_SECRET_KEY` | для backup | хранилище |
| `RESTIC_PASSWORD` | для backup | пароль restic |
| `AISTACK_ANSWERS` | нет | путь к answers-файлу |
| `AISTACK_REQUIRE_SIGNATURE` | нет | `1` — требовать minisign |

## cloud-init

Готовый шаблон: `contrib/cloud/cloud-init.yaml`.

```yaml
#cloud-config
write_files:
  - path: /etc/ai-stack-answers.env
    permissions: '0600'
    content: |
      AISTACK_PRESET=ai
      AISTACK_DOMAIN=example.com
      AI_KEY=sk-REPLACE_ME
runcmd:
  - AISTACK_ANSWERS=/etc/ai-stack-answers.env bash <(curl -fsSL .../install.sh)
```

## Проверка на чистом сервере

```text
$ AISTACK_PRESET=custom AISTACK_SERVICES=packages \
    AISTACK_DOMAIN=test.example.com ./aistack unattended
[20:35:01] AI-Stack: неинтерактивная установка
[20:35:01] профиль: custom
[20:35:01] сервисы: packages
[20:35:01] домен: test.example.com
[20:35:47] готово: packages harden edge
done:   packages harden edge
errors: (пусто)
```

## Баг, найденный при тестировании

**Симптом:** unattended обрывался после `ua_write_secrets`, `done` пуст.

**Причина:** функция возвращала код последней команды цикла:

```bash
for v in ...; do
  [[ -n "$name" ]] && printf ... >> "$f"   # ← false = rc 1
done
# функция вернула 1 → set -e убил скрипт
```

**Исправлено:** `return 0` в конце функции.

Второй баг: `/tmp/aistack-engine` не создавался до записи `selected`
→ добавлен `mkdir -p` в `ua_run` и в начало `engine.sh`.

## Подпись

Если `MINISIGN_PUBKEY` пуст (репозиторий без релизного ключа),
`install.sh` **не блокирует** установку, но предупреждает:

```text
⚠ релизный ключ не задан — проверяю только SHA256
```

Строгая проверка: `AISTACK_REQUIRE_SIGNATURE=1`.
