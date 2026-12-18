# Память агента: три режима (проверено)

Проверено 2026-12-13 на srv-test, OpenClaw 2026.12.10.

## Режимы

| # | Режим | Что | Кому |
|---|---|---|---|
| 1 | **Только облако** | эмбеддинги у провайдера | дешевле, но при сбое падает память |
| 2 | **Облако + локальный резерв** | основной облачный, fallback Ollama | надёжно |
| 3 | **Только локально** | Ollama, без интернета | приватно, +RAM |

## Конфиг по режимам

### 1. Только облако

```json
{"memory":{"search":{
  "enabled": true,
  "provider": "openai-compatible",
  "model": "timeweb/bge-m3",
  "fallback": "none",
  "remote": {
    "baseUrl": "https://api.timeweb.ai/v1",
    "apiKey": {"source":"store","provider":"store","id":"TIMEWEB_AI_KEY"}
  }
}}}
```

### 2. Облако + локальный резерв

```json
{"memory":{"search":{
  "enabled": true,
  "provider": "openai-compatible",
  "model": "timeweb/bge-m3",
  "fallback": "ollama",
  "remote": {
    "baseUrl": "https://api.timeweb.ai/v1",
    "apiKey": {"source":"store","provider":"store","id":"TIMEWEB_AI_KEY"}
  }
}}}
```
Плюс объявление Ollama как провайдера:
```json
{"models":{"providers":{"ollama":{
  "name":"Ollama","baseUrl":"http://127.0.0.1:11434/v1",
  "auth":"api-key","apiKey":"ollama",
  "models":[{"id":"nomic-embed-text","name":"nomic-embed-text"}]
}}}}
```

### 3. Только локально

```json
{"memory":{"search":{
  "enabled": true,
  "provider": "ollama",
  "model": "nomic-embed-text",
  "fallback": "none",
  "remote": {"baseUrl": "http://127.0.0.1:11434/v1"}
}}}
```

## Результаты проверки

| Режим | Индекс | Векторы | Примечание |
|---|---|---|---|
| 1. Облако (bge-m3) | ✅ 3 файла | **1024** | нужен `remote.baseUrl` |
| 2. Облако + резерв | ✅ 3 файла | **1024** | + объявление Ollama |
| 3. Локально (nomic) | ✅ 3 файла | **768** | нужен `remote.baseUrl` тоже! |

## Критично: `remote.baseUrl` обязателен во ВСЕХ режимах

Без него:
- режим 1 и 2 → `openai-compatible embeddings: missing remote.baseUrl`
- режим 3 → `Ollama embed HTTP 404` (стучится не туда, попадает в nginx)

| Режим | baseUrl |
|---|---|
| 1, 2 | `https://api.timeweb.ai/v1` |
| 3 | `http://127.0.0.1:11434/v1` |

## Размерности векторов

```text
timeweb/bge-m3       → 1024
ollama/nomic-embed-text → 768
```

**Разная размерность = несовместимые индексы.** При переходе между
режимами переиндексация обязательна. Проверять через `tools/embed-check.sh`.

## Правило переключения

```text
1. Сменить memory.search
2. Остановить gateway (memory index — offline-only)
3. oc memory index
4. Запустить gateway
5. Проверить: oc memory status
```
