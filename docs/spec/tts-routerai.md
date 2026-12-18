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
