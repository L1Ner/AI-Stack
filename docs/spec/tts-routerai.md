# TTS через RouterAI — выбор модели и голоса

**Дата:** 2026-12-20 · **Версия:** 0.12.22

## Что работает

`POST https://routerai.ru/api/v1/audio/speech` с ключом `LLM_ROUTERAI_KEY`
(secret store). Подключено в OpenClaw как провайдер `openrouter`
с `baseUrl: https://routerai.ru/api/v1`.

## Фактические цены (замер)

Метод: один и тот же русский текст (~95 символов, ~6 с аудио) →
`x-generation-id` из заголовка → `GET /api/v1/generation?id=...` → `total_cost`.
Единицы — как в биллинге RouterAI (не рубли; сравнивать между моделями).

| Модель | Цена замера | Относительно | Голоса | RU |
|---|---:|---:|---|---|
| `hexgrad/kokoro-82m` | 0.0100 | ×1 | 54 | — (8 языков) |
| `heygen/heygen-voice-1-turbo` | 0.0404 | ×4 | 24 | 39 языков |
| `google/gemini-3.8-flash-lite-tts` | **0.1151** | ×11 | 30 | ✓ (звучит хорошо) |
| `x-ai/grok-voice-tts-1.0` | 0.1513 | ×15 | 5 (eve, ara, rex, sal, leo) | 20+ языков |
| `speechify/simba-3.5` | 0.1513 | ×15 | 20 | 48 языков |
| `microsoft/mai-voice-2.1-flash` | 0.1513 | ×15 | 97 (4 ru: Masha, Lev, Grant, Harper) | ✓ |
| `google/gemini-3.8-flash-tts` | 0.1662 | ×17 | 30 | ✓ |
| `microsoft/mai-voice-2.1` | 0.2219 | ×22 | 97 (4 ru) | ✓ |
| `fish-audio/s3-pro` | 0.2652 | ×27 | — | 80 языков |
| `qwen/qwen3-tts-1.7b` | 0.2825 | ×28 | 9 | ✓ (10 языков) |
| `elevenlabs/eleven-flash-v2.5` | 0.4237 | ×42 | 21 | 32 языка |
| `deepgram/flux-tts` | 0.4540 | ×45 | 239 (9 ru: natalia, polina, olga, …) | ✓ |
| `minimax/speech-2.8-turbo` | 0.6053 | ×61 | 45 | — |
| `elevenlabs/eleven-v4` | 0.8474 | ×85 | 21 | 90 языков |
| `minimax/speech-2.8-hd` | 1.0089 | ×101 | 45 | — |

**Не работают:** `qwen/qwen-audio-3.1-tts-flash` (ошибка движка cosyvoice 411),
`mistralai/voxtral-mini-tts-3-0` (голос `alice` не найден).

### Что выбрано

| Что понравилось владельцу | Цена | Комментарий |
|---|---|---|
| Grok Voice TTS 1.0 | 0.1513 | дёшево, 5 голосов, 20+ языков |
| Gemini 3.8 Flash TTS / Lite | 0.1662 / 0.1151 | **дешевле ElevenLabs в 5–7 раз** |
| Fish Audio S3 Pro | 0.2652 | выразительный |
| Deepgram Flux TTS | 0.4540 | 239 голосов, 9 русских |
| ElevenLabs v4 (стоит сейчас) | 0.8474 | дорогая, самая выразительная |

**Вывод:** самый выгодный — **`google/gemini-3.8-flash-lite-tts`** (×11 от
самой дешёвой, в 7 раз дешевле ElevenLabs) или **`x-ai/grok-voice-tts-1.0`**
(×15). Microsoft MAI-Voice-2.1 Flash (×15) — с явными русскими голосами.

## Управление из AI-Stack

```bash
aistack tts status                 # что стоит сейчас
aistack tts models                 # каталог с ценами
aistack tts voices <модель>        # голоса (для многоязычных — только RU)
aistack tts probe <модель> [голос] # проверить синтез, не применяя
aistack tts set <модель> [голос]   # применить (с проверкой синтеза)
aistack tts menu                   # интерактивный выбор
```

TUI: «Настройки» → «Голос (STT и TTS)» → `R) RouterAI: выбрать модель и голос`.

### Проверено на проде

- `aistack tts status` → `openrouter · elevenlabs/eleven-v4 · alice · auto=inbound`
- `aistack tts voices google/gemini-3.8-flash-tts` → 30 голосов
- `aistack tts voices microsoft/mai-voice-2.1` → только 4 ru-голоса
- `aistack tts voices deepgram/flux-tts` → только 9 ru-голосов
- `aistack tts probe google/gemini-3.8-flash-tts Kore` → `ok 85520 audio/wav`
- Gemini через OpenClaw `tts.convert` → WAV 260 КБ, 5.4 с; отправлен в Telegram
  (Message ID 3670). OpenClaw помечает файл как mp3, но внутри WAV —
  Telegram проигрывает нормально.
