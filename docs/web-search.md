# Веб-поиск

## 1. Как устроено

Встроенный инструмент `web_search` вызывает **один** провайдер из конфига.
Результаты кэшируются по запросу (по умолчанию 15 минут).

```json5
{
  tools: {
    web: {
      search: {
        enabled: true,
        provider: "tavily",
        maxResults: 5,          // 1–10
        timeoutSeconds: 30,
        cacheTtlMinutes: 15
      }
    }
  }
}
```

| Режим | Поведение |
|---|---|
| `provider` задан | используется он и только он |
| `provider` пуст | провайдер выбирается автоматически по найденным ключам |
| `enabled: false` | инструмент не выдаётся агенту |

Кроме `web_search` есть `web_fetch` (всегда локальный) и `x_search`
(посты в X, всегда через xAI).

## 2. Провайдеры — плагины, а не MCP

Провайдер поиска — это **плагин OpenClaw**. MCP нужен только если
провайдера нет в экосистеме вообще.

| Провайдер | id | Доступность |
|---|---|---|
| Brave | `brave` | ставится отдельно |
| ClawRouter | `clawrouter` | в комплекте |
| Codex Hosted | `codex` | ставится отдельно |
| DeepSeek | `deepseek` | ставится отдельно |
| **DuckDuckGo** | `duckduckgo` | ставится отдельно, без ключа |
| Exa | `exa` | ставится отдельно |
| Firecrawl | `firecrawl`, `firecrawl-free` | ставится отдельно |
| Gemini | `gemini` | в комплекте |
| Grok | `grok` | в комплекте |
| Kimi | `kimi` | ставится отдельно |
| MiniMax | `minimax` | в комплекте |
| Ollama | `ollama` | в комплекте |
| Parallel | `parallel`, `parallel-free` | ставится отдельно |
| Perplexity | `perplexity` | ставится отдельно |
| SearXNG | `searxng` | ставится отдельно, без ключа |
| **Tavily** | `tavily` | ставится отдельно |

Проверить, что реально доступно на хосте:

```bash
openclaw infer web providers
```

## 3. Tavily — эталонная настройка

Официальный плагин: `@openclaw/tavily-plugin`, id `tavily`.

### Что даёт

| Инструмент | Назначение |
|---|---|
| `web_search` | общий поиск через Tavily как провайдер |
| `tavily_search` | поиск с параметрами Tavily (глубина, тема, домены, период) |
| `tavily_extract` | извлечение контента из URL, включая JS-страницы |

### Параметры `tavily_search`

| Параметр | Значения | По умолчанию |
|---|---|---|
| `search_depth` | `basic`, `advanced` | `basic` |
| `topic` | `general`, `news`, `finance` | `general` |
| `max_results` | 1–20 | 5 |
| `include_answer` | bool | false |
| `time_range` | `day`, `week`, `month`, `year` | — |
| `include_domains` / `exclude_domains` | массив строк | — |

`advanced` медленнее, но точнее. Для фактчекинга — он.

### Конфиг

```json5
{
  plugins: {
    entries: {
      tavily: {
        enabled: true,
        config: {
          webSearch: {
            // строка, либо SecretRef на secrets store
            apiKey: { source: "store", provider: "store", id: "TAVILY_API_KEY" },
            baseUrl: "https://api.tavily.com"
          }
        }
      }
    }
  },
  tools: {
    web: {
      search: { enabled: true, provider: "tavily", maxResults: 5 }
    }
  }
}
```

### Способы передать ключ

| Способ | Безопасность | Статус на 2026-12-06 |
|---|---|---|
| `apiKey` = SecretRef на store | ✅ ключ вне конфига и env | ⚠️ **gateway не резолвит** |
| env `TAVILY_API_KEY` | ⚠️ ключ в `/etc/openclaw-gateway.env` | ✅ документированный путь |
| `apiKey` строкой | ❌ ключ в `openclaw.json` | не использовать |

### Ловушка SecretRef в plugin config

`config patch --dry-run` показывает `resolvability: true`, и **CLI-поиск
действительно работает** — он резолвит секрет локально. Но gateway
отвечает иначе:

```text
⇄ res ✗ secrets.resolve errorCode=INVALID_REQUEST
  invalid secrets.resolve params:
  unknown target id "plugins.entries.tavily.config.webSearch.apiKey"
```

Следствие в логе:

```text
WARN [WEB_SEARCH_PROVIDER_INVALID_AUTODETECT]
  tools.web.search.provider is "tavily". No provider will be selected.
```

То есть в агентских сессиях `web_search` падает с `provider_error`,
хотя `openclaw infer web search` из шелла отдаёт результаты.

**Вывод:** для плагинов ключ передаётся через env, а не SecretRef.
Проверять надо не `--dry-run`, а живой поиск из агентской сессии.

## 4. Несколько провайдеров

**Нативно нельзя.** У веб-поиска нет цепочки `primary` + `fallbacks`,
как у моделей — только один активный провайдер.

| Вариант | Как | Оценка |
|---|---|---|
| **Auto-режим** | не задавать `provider` — выбор по ключам | ✅ штатно, но неочевидно |
| **Несколько плагинов** | ставятся все, но `web_search` использует один | ⚠️ остальные доступны как отдельные инструменты (`tavily_search`, `firecrawl_search`) |
| **Свой MCP-шлюз с failover** | MCP перебирает провайдеров | ⚠️ писать самому |
| **Community** `openclaw-syncralis` | заявлен load-balanced Tavily + Brave с circuit breaker | ⚠️ сторонний код |

Практика: один хороший провайдер + его же отдельные инструменты
для сложных случаев. Если нужна устойчивость — auto-режим с несколькими
ключами или свой шлюз.

## 5. Бесплатные варианты

| Провайдер | Особенность |
|---|---|
| `duckduckgo` | неофициальная HTML-интеграция, может ломаться |
| `searxng` | свой инстанс, агрегирует Google/Bing/DDG |
| `parallel-free` | бесплатный Search MCP от Parallel |
| `firecrawl-free` | бесплатный тариф Firecrawl |

Для личного сервера `searxng` — самый предсказуемый: свой, без ключей и
лимитов, но требует контейнер.

## 6. Что проверяет `aistack doctor`

```text
SECRETS
  ✓ tavily: ключ через SecretRef, провайдер выбран
```

| Состояние | Вывод |
|---|---|
| плагина нет | ○ подсказка установить |
| плагин есть, провайдер не выбран | ⚠ подсказка выбрать |
| ключ строкой в конфиге | ⚠ «ключ открытым текстом» |
| ключ в env | ✓ «ключ из env» |
| ключ через SecretRef | ✓ «ключ через SecretRef» |
| провайдер выбран, ключа нет | ○ подсказка подключить |

## 7. Статус на сервере

| Шаг | Статус |
|---|---|
| `TAVILY_API_KEY` в secrets store | ✅ |
| Плагин `@openclaw/tavily-plugin` | ✅ установлен |
| Провайдер `tavily` виден | ✅ |
| `tools.web.search.enabled` | ❌ `false` |
| Провайдер выбран | ❌ |
| Ключ привязан | ❌ `configured=false` |
