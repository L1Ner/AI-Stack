# Тестирование на NL-сервере (<NL-IP>)

Дата: 2026-12-15. Версия 0.12.0.

## Что протестировано

| # | Функция | Результат |
|---|---|---|
| 1 | `aistack models remove tw` | ✅ конфиг чист, 0 упоминаний, агент работает |
| 2 | Удаление сервиса (SearXNG) | ✅ контейнер, web.yaml, Caddyfile |
| 3 | MCP GhostDesk | ✅ 14 tools, токен через env |
| 4 | Установка GhostDesk с нуля | ✅ healthy, без ручных действий |

## Найденные баги (3)

| # | Баг | Симптом | Исправление |
|---|---|---|---|
| 1 | **Удаление сервиса не обновляло Caddyfile** | `search.example.com` → 502 после удаления | добавлен `caddy_sync` после удаления |
| 2 | **mcp-ghostdesk искал токен только в secrets.yaml** | «нет GHOSTDESK_TOKEN», MCP не регистрировался | читаем из `/opt/ghostdesk/ghostdesk.env` |
| 3 | GhostDesk не создавал XDG-каталоги | рестарт-луп `.config/sway/config` | создаём `.config/{sway,wayvnc,mako,swaybar}` |

## Детали по bug #1

До:
```text
удаляю searxng…
✓ searxng удалён
```
Но в Caddyfile оставалось:
```caddyfile
search.example.com {
    reverse_proxy 127.0.0.1:8888    ← 502
}
```

После фикса:
```text
✓ Caddyfile обновлён (домен убран)
✓ searxng удалён
```

## Детали по bug #2

До:
```text
⚠ нет GHOSTDESK_TOKEN — сначала установите GhostDesk
✓ MCP GhostDesk в OpenClaw — готово   ← ложный успех
```

Токен лежал в `GHOSTDESK_AUTH__TOKEN` внутри `ghostdesk.env`, а задача искала
`GHOSTDESK_TOKEN` в `secrets.yaml`.

После фикса:
```text
✓ MCP ghostdesk зарегистрирован (streamable-http, токен через env)
probe: 14 tools
```

## Осталось протестировать

| # | Функция |
|---|---|
| 1 | Восстановление «поверх» (применение staging) |
| 2 | Смена реализации (`variant_of`) — WPP не установлен |
| 3 | Повторить упавшую задачу |
| 4 | Обновление AI-Stack из меню (п.10) |
| 5 | `doctor --json` / `--notify` |
| 6 | `self rollback` |
| 7 | Настройка памяти через меню (облачная) |
| 8 | TTS через меню |
