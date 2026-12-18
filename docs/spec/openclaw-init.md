# Критическая инициализация OpenClaw (найдено на чистом сервере)

Проверено 2026-12-13 на чистом Debian 13.

## Проблема

На чистом сервере после установки OpenClaw **провайдеры не записываются**:

```text
Dry run failed: 1 SecretRef assignment(s) could not be resolved.
- store:store:LLM_TW_KEY -> Secret provider "store" is not configured
```

`oc secrets store set` падает:

```text
secrets.store.set requires credentials before opening a websocket
Fix: configure gateway.auth token/password
```

## Две обязательные инициализации

### 1. `gateway.auth.mode = token`

По умолчанию OpenClaw ставит `mode: local`. При этом CLI **не может**
писать в secret store и конфиг — нужны credentials.

```json
{"gateway":{"auth":{"mode":"token","token":"<48 hex>"}}}
```

Плюс токен в env-файл gateway:

```text
/home/openclaw/.openclaw/gateway.systemd.env
  OPENCLAW_GATEWAY_TOKEN=<тот же токен>
```

**Важно:** патч применяется только при **остановленном** gateway.

### 2. `secrets.providers.store`

По умолчанию секция `secrets` пустая, и SecretRef вида
`{"source":"store","provider":"store","id":"X"}` не резолвится.

Правильный синтаксис (из схемы):

```json
{"secrets":{"providers":{"store":{"source":"store"}}}}
```

НЕ `{"type":"store"}` — схема отвергает.

## Порядок инициализации

```text
1. Установить OpenClaw
2. gateway install --token
3. Остановить gateway
4. config patch: gateway.auth.mode=token + токен
5. Записать OPENCLAW_GATEWAY_TOKEN в gateway.systemd.env
6. config patch: secrets.providers.store={source:store}
7. Запустить gateway
8. Теперь secrets store set и провайдеры работают
```

## Что это даёт

После этих двух шагов:

```text
✓ oc secrets store set LLM_TW_KEY --kind secret
✓ oc config patch с SecretRef провайдера
✓ models list показывает модели
✓ gateway health OK
```

## Где это в коде

Задача `openclaw` в `install/ui/engine.sh` — блок «критично для секретов
и провайдеров». Проверяет оба условия и инициализирует недостающее.

## Дополнительно: offline-операции

Все операции с секретами и часть конфига — **offline-only**:

| Операция | Нужно остановить gateway |
|---|---|
| `secrets store set/list` | да |
| `config patch` (при отсутствии токена) | да |
| `memory status/index` | да |
| `mcp add` с probe | да |
| `gateway health`, `models list` | нет |
