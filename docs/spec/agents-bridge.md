# Мост между OpenClaw и Hermes

Дата: 2026-12-16. Проверено на NL.

## Что выяснилось: у Hermes НЕТ MCP-сервера

`hermes mcp` — это **клиент** MCP (подключается к другим серверам),
а не сервер. Команды `hermes mcp serve` не существует.

Что есть:
- `hermes serve` — JSON-RPC/WebSocket backend (порт 9119) для своего
  веб-интерфейса, не MCP
- `hermes dashboard` — веб-UI
- `hermes mcp` — клиент

**Значит: подключить Hermes к OpenClaw как MCP-сервер нельзя.**

## Рабочий способ: CLI-мост через sudo

### Схема

```text
OpenClaw (user openclaw) → sudo hermes-ask → docker exec hermes → hermes -z → ответ
```

### Реализация

`/usr/local/bin/hermes-ask`:

```bash
#!/usr/bin/env bash
set -euo pipefail
[[ $# -ge 1 ]] || { echo "использование: hermes-ask \"промпт\"" >&2; exit 1; }
exec docker exec hermes hermes -z "$*"
```

`/etc/sudoers.d/hermes-ask`:

```text
openclaw ALL=(root) NOPASSWD: /usr/local/bin/hermes-ask
```

**Почему sudo:** пользователь `openclaw` не в группе `docker`.
Давать доступ к docker.nрайне опасно (это root-эквивалент), поэтому
разрешён ровно один скрипт.

### Проверено

```text
$ runuser -u openclaw -- sudo -n /usr/local/bin/hermes-ask "Скажи одним словом: привет"
Привет
```

Через агента OpenClaw:

```text
Запрос: «Выполни: sudo -n /usr/local/bin/hermes-ask 'Сколько будет 12*12?' и верни результат»
Ответ: «Результат: 144.»
```

## Ограничения этого моста

| Ограничение | Почему |
|---|---|
| Односторонний | OpenClaw → Hermes. Обратно — только через файлы/Telegram |
| Без стриминга | `hermes -z` возвращает только финальный ответ |
| Без контекста | каждый вызов — новая сессия Hermes |
| Нет инструментов Hermes как MCP | OpenClaw не видит computer_use напрямую |

## Что можно улучшить

| Способ | Как |
|---|---|
| **Общая папка** | `/opt/shared/` — оба агента читают/пишут |
| **Сессия Hermes** | `hermes --continue <session>` для сохранения контекста |
| **HTTP API** | `hermes serve` + тикеты — стриминг и сессии |
| **Cron-мост** | OpenClaw cron → `hermes-ask` |

## Другие способы связи (не проверены)

1. **HTTP API serve** — порт 9119, `/api/health` работает, но нужна
   авторизация (тикеты через `hermes gateway tickets`)
2. **Общая папка** — просто, без API
3. **Telegram** — два бота, человек видит оба

## Итог

**Мост работает и решает задачу:** OpenClaw может поручить Hermes
задачу и получить ответ. Для следующего этапа (двусторонняя связь,
общий контекст) нужен HTTP API или общая папка.
