# TTS через RouterAI (проверено)

Проверено 2026-12-13 на srv-test.

## Что нашли

В каталоге RouterAI **625 моделей**, из них **44 голосовых**:

```text
fish-audio/s2-pro                 ✅ работает
fish-audio/s2.1-pro
fish-audio/s1
mistralai/voxtral-mini-tts-3-0
qwen/qwen-audio-3.1-tts-flash     ⚠ ошибка движка cosyvoice
qwen/qwen-audio-3.1-tts-plus
qwen/qwen3-tts-1.7b
google/gemini-2.5-flash-tts       ⚠ timeout
google/gemini-2.5-pro-tts
bytedance-seed/seed-tts-3-0
microsoft/mai-voice-2-flash
speechify/simba-3.5
openai/whisper-large-v3           (это STT, не TTS)
```

## Рабочая модель: `fish-audio/s2-pro`

```bash
curl -s -o out.mp3 -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{"model":"fish-audio/s2-pro","input":"Привет","voice":"alloy","response_format":"mp3"}' \
  https://routerai.ru/api/v1/audio/speech
```

Результат:

```text
HTTP 200
MPEG ADTS, layer III, v1, 128 kbps, 44.1 kHz, Monaural
87 КБ ≈ 5.5 сек
русский текст синтезируется
```

## Важные детали

| Что | Значение |
|---|---|
| Голос | **только `alloy`** — остальные (`nova`, `echo`, `shimmer`, `onyx`) дают `Reference not found` |
| `response_format` | **обязателен**: без него — сырой PCM без заголовка |
| Форматы | `mp3` ✅ · `wav` ❌ 400 · `opus` ❌ 400 |
| baseUrl | `https://routerai.ru/api/v1` |

Без `response_format` приходит сырой PCM (первые байты `1d 00 ec ff…`),
который проигрыватели не понимают.

## Конфиг OpenClaw

```json
{
  "tts": {
    "enabled": true, "provider": "openai", "mode": "final",
    "providers": { "openai": {
        "voice": "alloy",
        "model": "fish-audio/s2-pro",
        "baseUrl": "https://routerai.ru/api/v1",
        "apiKey": {"source":"store","provider":"store","id":"LLM_ROUTERAI_KEY"}
    }}
  }
}
```

Применено, gateway health OK (511ms).

## Сравнение провайдеров TTS

| Провайдер | Модель | Формат | Русский | Ключ |
|---|---|---|---|---|
| **Локально** | `espeak-ng` | WAV | ✅ | не нужен |
| **Timeweb** | `openai/gpt-4o-mini-tts` | MP3 | ✅ | `TIMEWEB_AI_KEY` |
| **RouterAI** | `fish-audio/s2-pro` | MP3 | ✅ | `LLM_ROUTERAI_KEY` |
| OpenAI | `gpt-4o-mini-tts` | MP3 | ✅ | отдельный |
| ElevenLabs | — | MP3 | ✅ | отдельный |

Три варианта работают без отдельного ключа TTS: локальный, Timeweb, RouterAI.

## Использование в интерфейсе

В `services.d/tts.yaml` варианты:

```text
1) локальный CLI          — espeak-ng, без ключей
2) Timeweb (gpt-4o-mini-tts)
3) RouterAI (fish-audio/s2-pro)   ← новое
4) openai / azure-speech / elevenlabs / minimax / inworld
```

Для вариантов 2 и 3 ключ уже есть в store (`TIMEWEB_AI_KEY`, `LLM_ROUTERAI_KEY`) —
пользователю не нужно вводить отдельный TTS-ключ.

---

## Повторная проверка 2026-12-20 (прод, 17 голосов)

Ключ: `LLM_ROUTERAI_KEY` из secret store (35 символов, `sk-…`).
Текст один и тот же: «Привет! Это тест русского голоса через RouterAI.
Проверяем качество синтеза речи.» Эндпоинт: `POST /api/v1/audio/speech`.

**Все 17 — HTTP 200.** Таблица:

| Метка | Модель | Голос | КБ | Длит., с | Битрейт |
|---|---|---|---|---|---|
| ms-masha | microsoft/mai-voice-2.1 | ru-RU-Masha:MAI-Voice-2.1 | 168 | 8.62 | 160k |
| ms-lev | microsoft/mai-voice-2.1 | ru-RU-Lev:MAI-Voice-2.1 | 132 | 6.77 | 160k |
| ms-grant | microsoft/mai-voice-2.1 | ru-RU-Grant:MAI-Voice-2.1 | 133 | — | 160k |
| ms-harper | microsoft/mai-voice-2.1 | ru-RU-Harper:MAI-Voice-2.1 | 140 | — | 160k |
| ms-flash | microsoft/mai-voice-2.1-flash | ru-RU-Masha:MAI-Voice-2.1-Flash | 138 | — | 160k |
| flux-natalia | deepgram/flux-tts | flux-natalia-ru | 40 | 6.94 | 48k |
| flux-polina | deepgram/flux-tts | flux-polina-ru | 35 | — | 48k |
| flux-andrei | deepgram/flux-tts | flux-andrei-ru | 36 | — | 48k |
| qwen3-tts | qwen/qwen3-tts-1.7b | vivian | 44 | 6.00 | 60.8k |
| grok-eve | x-ai/grok-voice-tts-1.0 | eve | 90 | 5.81 | 128k |
| grok-rex | x-ai/grok-voice-tts-1.0 | rex | 90 | 5.81 | 128k |
| gemini-flash | google/gemini-3.8-flash-tts | Kore | 287 | 5.98 | 394k |
| gemini-31 | google/gemini-3.1-flash-tts-preview | Kore | 348 | — | — |
| eleven-v4 | elevenlabs/eleven-v4 | alice | 96 | 6.19 | 128k |
| eleven-v3 | elevenlabs/eleven-v3 | alice | 95 | 6.11 | 128k |
| fish-s3 | fish-audio/s3-pro | — | 97 | 6.22 | 128k |
| minimax-hd | minimax/speech-2.8-hd | English_expressive_narrator | 115 | 7.21 | 131k |

Отправлены владельцу в Telegram (15 файлов) для прослушивания.

### Русские голоса в каталоге

- **microsoft/mai-voice-2.1** (и `-flash`): `ru-RU-Grant`, `ru-RU-Harper`,
  `ru-RU-Lev`, `ru-RU-Masha` — 4 голоса, 23 языка.
- **deepgram/flux-tts**: 9 русских (`flux-andrei-ru`, `flux-kirill-ru`,
  `flux-maxim-ru`, `flux-mikhail-ru`, `flux-natalia-ru`, `flux-nikolai-ru`,
  `flux-olga-ru`, `flux-polina-ru`, `flux-vladimir-ru`) — всего 239 голосов.
- **qwen/qwen3-tts-1.7b**: 9 голосов, русский в списке 10 языков.

### Как подключить в OpenClaw (провайдер `openrouter`)

Провайдер `openrouter` — OpenAI-совместимый, `baseUrl` разрешено
переопределять (`allowCustom: true`), шлёт `POST {baseUrl}/audio/speech`
с телом `{model, input, voice, response_format, speed, provider}`.

```json5
{
  tts: {
    provider: "openrouter",
    providers: {
      openrouter: {
        baseUrl: "https://routerai.ru/api/v1",
        apiKey: { source: "store", provider: "store", id: "LLM_ROUTERAI_KEY" },
        model: "microsoft/mai-voice-2.1",
        speakerVoice: "ru-RU-Masha:MAI-Voice-2.1",
        responseFormat: "mp3"
      }
    }
  }
}
```

**Не применялось** — ждёт выбора голоса владельцем.
