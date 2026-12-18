# Секреты: secret store vs env-файл (проверено)

Проверено 2026-12-13 на OpenClaw 2026.12.10.

## Что умеет `oc secrets store`

```bash
oc secrets store list                          # имена и метаданные
oc secrets store set NAME --kind secret        # значение из stdin
oc secrets store set NAME --kind env           # обычная переменная
oc secrets store get NAME                      # только для kind: env
oc secrets store rm NAME
oc secrets import < file.env
```

**Ключевое:** `secret`-записи **write-only by design**. Прочитать значение
нельзя даже root'ом — только сослаться из конфига через SecretRef.

## Где SecretRef работает

| Путь конфига | SecretRef | Проверено |
|---|---|---|
| `models.providers.*.apiKey` | ✅ | да (Timeweb) |
| `gateway.auth.token` | ✅ | да |
| `tts.providers.*.apiKey` | ✅ (по схеме) | нет ключа |
| `memory.search.*` | ✅ (по схеме) | нет |
| **`mcp.servers.*.headers.*`** | ❌ **НЕ РАБОТАЕТ** | проверено, схема отвергает объект |
| **`mcp.servers.*.env.*`** | ❌ **НЕ РАБОТАЕТ** | проверено, схема отвергает объект |

## Решение для GhostDesk MCP

Единственный рабочий способ передать токен в заголовок:

```json
{
  "mcp": { "servers": { "ghostdesk": {
      "headers": { "Authorization": "Bearer ${GHOSTDESK_MCP_TOKEN}" }
  }}}
}
```

То есть **подстановка переменной окружения** `${VAR}`, а сама переменная
живёт в env-файле gateway:

```text
/home/openclaw/.openclaw/gateway.systemd.env   (0600)
  GHOSTDESK_MCP_TOKEN=<токен>
```

### Доказательство, что подстановка работает

1. С правильной переменной: `mcp probe ghostdesk` → **14 tools**
2. С несуществующей переменной: probe падает
   (`Cannot convert argument to a ByteString`)
3. После добавления переменной в env-файл и рестарта: `gateway health` → OK (8ms)

## Что переносим в secret store

| Секрет | Куда | Почему |
|---|---|---|
| `TIMEWEB_AI_KEY` | ✅ store | уже там, работает |
| `TELEGRAM_BOT_TOKEN` | ✅ store | уже там |
| `OPENCLAW_GATEWAY_TOKEN` | ✅ store | проверено, gateway работает |
| `GHOSTDESK_MCP_TOKEN` | ⚪ **остаётся в env-файле** | store не поддерживает headers |
| `SEARCH_API_KEY` (Tavily) | ✅ store (по схеме) | не проверено |
| `TTS_API_KEY` | ✅ store (по схеме) | не проверено |

## Вывод

```text
Secret store закрывает 80% секретов. Исключение — MCP-заголовки:
там только env-подстановка. Это ограничение OpenClaw, не наше.
```

Держим оба механизма:

1. `oc secrets store` — для ключей провайдеров, токенов, TTS, поиска
2. `gateway.systemd.env` (0600) — только для того, что подставляется
   в MCP-заголовки
