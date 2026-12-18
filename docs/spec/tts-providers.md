# Провайдеры TTS и веб-поиска (сверено со сборкой OpenClaw 2026.12.10)

## 1. TTS — что реально есть в сборке

Проверено `openclaw plugins list`:

| Провайдер | id | Статус | Что даёт |
|---|---|---|---|
| **OpenAI** | `openai` | enabled | speech synthesis, голоса alloy/echo/nova/onyx/shimmer |
| **Azure Speech** | `azure-speech` | enabled | MP3, Ogg/Opus voice notes, PCM realtime |
| **ElevenLabs** | `elevenlabs` | enabled | стриминговый TTS |
| **MiniMax** | `minimax` | enabled | speech (T2A v2) |
| **Inworld** | `inworld` | enabled | стриминговый TTS, MP3/OGG_OPUS/PCM |
| **Volcengine (Doubao)** | `volcengine` | доступен | Seed Speech TTS |
| **Xiaomi MiMo** | `xiaomi` | доступен | speech (TTS) |
| **TTS Local CLI** | `tts-local-cli` | enabled | локальный движок, без внешних ключей |
| Talk Voice | `talk-voice` | enabled | управление голосом для Talk |

### Конфиг

```json
{
  "tts": {
    "enabled": true,
    "provider": "openai",
    "mode": "final",
    "providers": {
      "openai": {
        "voice": "alloy",
        "apiKey": { "source": "store", "provider": "store", "id": "TTS_API_KEY" }
      }
    }
  }
}
```

| Поле | Значение |
|---|---|
| `tts.provider` | id провайдера |
| `tts.mode` | `final` (только финальные ответы) или `all` |
| `tts.providers.<id>.voice` | имя голоса |
| `tts.providers.<id>.apiKey` | ключ (может отличаться от ключа текстовой модели) |
| `tts.personas` | стабильные «личности» голоса, переносимые между провайдерами |

**Важно:** провайдер TTS и провайдер текстовой модели — **разные вещи**
и могут быть разными компаниями.

## 2. Веб-поиск — что поддерживается

Из `openclaw docs`: Brave, DuckDuckGo, Exa, Firecrawl, Gemini, Grok, Kimi,
MiniMax Search, Ollama Web Search, Perplexity, **SearXNG**, **Tavily**.

### Наши два варианта

| Вариант | Ключ | Где работает | Плюсы | Минусы |
|---|---|---|---|---|
| **Tavily** | нужен API-ключ | облако | качество, простой API | платный после лимита |
| **SearXNG** | **не нужен** | собственный Docker-контейнер | бесплатно, приватно | нужно поднять контейнер |

### SearXNG — как ставим

```bash
docker run -d --name searxng --restart unless-stopped \
  -p 127.0.0.1:8888:8080 \
  -v /etc/aistack/searxng:/etc/searxng \
  docker.io/searxng/searxng:latest
```

Настройки (`/etc/aistack/searxng/settings.yml`):

```yaml
use_default_settings: true
server:
  secret_key: "aistack-local"
  limiter: false
server:
  image_proxy: false
search:
  formats:
    - html
    - json          # обязательно: OpenClaw ждёт JSON
```

Проверка:

```bash
curl -s "http://127.0.0.1:8888/search?q=test&format=json" | head -c 100
```

### Конфиг OpenClaw

```json
{
  "tools": { "web": { "search": {
      "provider": "searxng",
      "searxng": { "baseUrl": "http://127.0.0.1:8888" }
  }}}
}
```

```json
{
  "tools": { "web": { "search": {
      "provider": "tavily",
      "tavily": { "apiKey": { "source": "store", "provider": "store", "id": "SEARCH_API_KEY" } }
  }}}
}
```

## 3. Что спрашиваем у пользователя

### TTS

```text
1) Провайдер синтеза речи
   openai · azure · elevenlabs · minimax · inworld · volcengine · xiaomi · локальный CLI
2) Голос              (alloy, en-US-JennyNeural, …)
3) API-ключ синтеза   (если провайдер отличается от текстового)
4) Когда озвучивать   final / all
```

### Веб-поиск

```text
1) Провайдер
   tavily  — по ключу
   searxng — бесплатно, поднимем контейнер
2) API-ключ (только для tavily)
```

## 4. Проверено на живом сервере (2026-12-13)

| # | Что | Результат |
|---|---|---|
| 1 | SearXNG поднимается, JSON отдаёт | ✅ 23 результата на запрос `openclaw` |
| 2 | `tools.web.search` + плагин `@openclaw/searxng-plugin` | ✅ плагин установлен (2026.12.9), конфиг применён |
| 3 | TTS локальный (`espeak-ng`) | ✅ синтез в WAV: 90 КБ, 22050 Гц |
| 4 | TTS внешние провайдеры | ✅ конфиг принимается (`openai`, `azure-speech`, `elevenlabs`, `tts-local-cli`) |
| 5 | Gateway после изменений | ✅ health OK (9 ms) |

### Важные детали, выясненные при проверке

1. **SearXNG требует плагин.** Просто `tools.web.search.provider=searxng`
   недостаточно — нужен `openclaw plugins install @openclaw/searxng-plugin`
   и конфиг `plugins.entries.searxng.config.webSearch.baseUrl`.
2. **SearXNG должен отдавать JSON.** В `settings.yml` обязательна секция
   `search.formats: [html, json]`, иначе OpenClaw не получит ответ.
3. **TTS Local CLI** — не «просто работает»: ему нужна внешняя команда.
   Мы используем `espeak-ng` с аргументами `-v ru -w {output} {text}`.
4. **Провайдер TTS задаётся строкой** `tts.provider`, настройки —
   в `tts.providers.<id>`. Список провайдеров зависит от сборки:
   в 2026.12.10 доступны openai, azure-speech, elevenlabs, minimax,
   inworld, tts-local-cli.
