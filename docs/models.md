# Провайдеры моделей, роли, fallback

## 0. Принцип

Мы задаём **конфигурацию по умолчанию**, но выбор всегда за пользователем.
Любую primary-модель, любого провайдера, любую цепочку fallback можно
заменить. Примеры в документации — это дефолт, не догма.

## 1. Реестр провайдеров

Все облачные провайдеры — OpenAI-совместимые. Отличаются только
`base_url` и ключом. Это значит один код на всех.

```yaml
# providers.d/timeweb.yaml
name: timeweb
kind: openai-compatible
base_url: https://api.timeweb.ai/v1
api_key_ref: store:TIMEWEB_AI_KEY
enabled: true
```

```yaml
# providers.d/routerai.yaml
name: routerai
kind: openai-compatible
base_url: https://routerai.ru/api/v1
api_key_ref: store:ROUTERAI_API_KEY
```

```yaml
# providers.d/lowrouter.yaml
name: lowrouter
kind: openai-compatible
base_url: https://api.lowrouter.ru/v1
api_key_ref: store:LOWROUTER_API_KEY
```

```yaml
# providers.d/groq.yaml
name: groq
kind: openai-compatible
base_url: https://api.groq.com/openai/v1
api_key_ref: store:GROQ_API_KEY
```

```yaml
# providers.d/ollama.yaml
name: ollama
kind: ollama
base_url: http://127.0.0.1:11434
```

## 2. Возможности провайдеров (проверено)

Каталоги запрошены через `/v1/models`. Данные на момент проверки.

| Возможность | Timeweb (131) | routerai (620) | lowrouter (77) | Groq | Ollama |
|---|---|---|---|---|---|
| chat | ✅ | ✅ | ✅ | ✅ | ✅ |
| vision | ✅ | ✅ | ✅ | — | — |
| embedding | ✅ `timeweb/bge-m3` | ✅ `baai/bge-m3` | ❌ | ❌ | ✅ `bge-m3` |
| rerank | ✅ `timeweb/bge-reranker-v2-m3` | ✅ `voyageai/rerank-2.5` | ❌ | ❌ | ❌ |
| audio STT | ✅ `timeweb/whisper-large-v3` | ✅ `openai/whisper-large-v3-turbo` | ❌ | ✅ | ❌ |
| TTS | ✅ `qwen3-tts-1.7b-custom-voice` | ✅ `qwen-audio-3.1-tts-*` | ❌ | ❌ | ❌ |
| image-gen | ✅ `gemini/gemini-3-pro-image` | ✅ `recraft`, `krea`, `seedream` | ❌ | ❌ | ❌ |

### Выводы

- **lowrouter — только chat и vision.** Не годится для embedding, audio, rerank.
- **`bge-m3` есть у двух облаков** — значит embedding-fallback можно
  построить из двух облачных провайдеров плюс локальной модели.
- **Timeweb — основной** по всем ролям.
- **routerai — универсальный резерв**, но audio дорогой (~$1.30/час
  против ~$0.04/час у Groq).

## 3. Роли

| Роль | Поле в конфиге OpenClaw | Что делает |
|---|---|---|
| `chat` | `agents.defaults.model` | основной диалог |
| `vision` | `agents.defaults.imageModel` | понимание изображений |
| `utility` | `models.utility` | мелкие служебные задачи |
| `embedding` | `memory.search` | векторизация памяти |
| `rerank` | `models.providers.rerank` | переранжирование результатов |
| `audio` | `tools.media.models` | транскрибация |
| `image-gen` | — | генерация изображений (отложено) |
| `web-search` | — | веб-поиск (отдельная история, позже) |

## 4. Цепочки fallback по умолчанию

```yaml
role: chat
primary:  timeweb/xiaomi/mimo-v2.6-flash
fallback:
  - routerai/openai/gpt-6.1-sol
  - lowrouter/claude-fable-5
```

```yaml
role: vision
primary:  timeweb/anthropic/claude-haiku-5-5
fallback:
  - timeweb/gemini/gemini-3.1-flash-lite
  - timeweb/xiaomi/mimo-v2.6-flash
```

```yaml
role: utility
primary:  timeweb/dashscope/qwen3.5-flash
fallback:
  - timeweb/xiaomi/mimo-v2.6-flash
```

```yaml
role: embedding
primary:  timeweb/timeweb/bge-m3
fallback:
  - routerai/baai/bge-m3        # та же модель, другое облако
  - ollama/bge-m3               # F16, локально, последний рубеж
```

```yaml
role: rerank
primary:  timeweb/timeweb/bge-reranker-v2-m3
fallback:
  - routerai/voyageai/rerank-2.5
fallback_quality: degraded
```

```yaml
role: audio
primary:  groq/whisper-large-v3-turbo
fallback:
  - timeweb/timeweb/whisper-large-v3
  - routerai/openai/whisper-large-v3-turbo
```

Порядок audio: Groq бесплатный, но с лимитом → Timeweb платный, но свой →
routerai дорогой, последний резерв.

## 5. Правила fallback

### Правило 1. Минимум один fallback у другого провайдера

```
chat: timeweb/mimo
  fallback: timeweb/deepseek      ⚠ тот же провайдер
  fallback: routerai/gpt-6.1      ✓ другой провайдер
```

Если у роли все fallback у того же провайдера — предупреждение в doctor:
падение провайдера оставляет роль без модели.

### Правило 2. Концентрация

Если более **70%** ролей завязаны на одного провайдера — предупреждение.

Исключение: если провайдер явно помечен `default_provider: true`
в конфиге, предупреждение подавляется. Иначе оно будет гореть всегда
и перестанет замечаться.

### Правило 3. Embedding — только совместимые модели

Fallback у другого провайдера допустим **только если там та же модель**
(или модель с тем же векторным пространством). Иначе индекс ломается.

Проверка обязательна (см. §7).

### Правило 4. Rerank — деградация допустима

Другая модель меняет порядок, но не ломает индекс. Помечается
`fallback_quality: degraded`.

## 5a. Цены Timeweb и выбор моделей (замер 2026-12-06)

Стоимость за 1 млн токенов. «Утилита» — типовой вызов 8K вход / 800 выход,
«диалог» — 3K вход / 1.2K выход.

| Модель | вх ₽ | вых ₽ | vision | сек | утилита | диалог |
|---|---|---|---|---|---|---|
| GLM 4.7 FlashX | 9 | 54 | ❌ | **21.9** | 0.115 | 0.092 |
| **Qwen 3.5 Flash** | 14 | 52 | ❌ | ~1.5 | **0.154** | 0.104 |
| **Claude 5.5 Haiku** | 14 | 68 | ✅ | 1.77 | 0.166 | 0.124 |
| GPT-6 Luna | 14 | 68 | ✅ | 1.52 | 0.166 | 0.124 |
| **MiMo V2.6 Flash** | 19 | 38 | ✅ | 2.39 | 0.182 | **0.103** |
| Qwen 3.8 Flash | 20 | 63 | ❌ | 1.56 | 0.210 | 0.136 |
| GLM 5.3 Flash | 20 | 68 | ✅ | 2.47 | 0.214 | 0.142 |
| GPT OSS 120B | 20 | 82 | ❌ | 1.46 | 0.226 | 0.158 |
| GPT-5.6 Luna | 27 | 162 | ✅ | 1.71 | 0.346 | 0.275 |
| GPT 5.4 Nano | 27 | 169 | ✅ | 1.65 | 0.351 | 0.284 |
| Gemini 3.1 Flash Lite | 34 | 203 | ✅ | 1.03 | 0.434 | 0.346 |
| Qwen 3.6 Flash | 34 | 203 | ❌ | 3.15 | 0.434 | 0.346 |

### Выбор ролей

| Роль | Модель | Почему |
|---|---|---|
| **chat** | `xiaomi/mimo-v2.6-flash` | самая дешёвая по выходу (38 ₽) — при болтливом диалоге это решает |
| **utility** | `dashscope/qwen3.5-flash` | 0.154 ₽ за вызов против 0.434 у Gemini — в 2.8 раза дешевле |
| **vision** | `anthropic/claude-haiku-5-5` | точный OCR (сохраняет латиницу), дешевле Gemini по входу в 2.4 раза |
| **vision fallback** | `gemini/gemini-3.1-flash-lite`, `xiaomi/mimo-v2.6-flash` | Gemini — самый быстрый, MiMo — уже объявлена |
| **embedding** | `timeweb/bge-m3` | без изменений |
| **rerank** | `timeweb/bge-reranker-v2-m3` | без изменений |

### Почему не GLM 4.7 FlashX

Формально самый дешёвый (9/54), но замер дал **21.9 секунды** на короткий
ответ — это reasoning-модель с длинным «размышлением». Для фоновых
автоматизаций неприемлемо.

### Замер качества vision

Тест: картинка с текстом «Код заказа: A-7742», «Сумма: 12 480 руб.»,
«Дата: 06.12.2026» и красный прямоугольник.

| Модель | Результат | Оценка |
|---|---|---|
| Claude 5.5 Haiku | `A-7742` латиницей | ✅ точно |
| GLM 5.3 Flash | `A-7742` латиницей | ✅ точно, но 3.9 с |
| MiMo V2.6 Flash | верно, но 10.8 с | ⚠️ reasoning съедает время |
| Gemini 3.1 Flash Lite | `А-7742` **кириллицей** | ⚠️ подмена символа |

## 6. Проба моделей: probe вместо каталога

Каталог не показатель: модель может быть рабочей, но отсутствовать
в `/v1/models`, и наоборот.

### Что проверяет doctor

```
для каждой роли:
  1. primary:
     - провайдер reachable
     - ключ резолвится через SecretRef
     - OneTokenProbe → 200
  2. каждый fallback:
     - то же самое
  3. embedding:
     - dims primary == dims fallback
     - cosine(эталон) ≥ 0.999
  4. rerank:
     - probe + пометка degraded
```

### OneTokenProbe по ролям

| Роль | Запрос | Лимит |
|---|---|---|
| chat | 1 сообщение «ok» | `max_tokens=1` |
| vision | 1×1 PNG + «ok» | `max_tokens=1` |
| utility | как chat | `max_tokens=1` |
| embedding | одна строка | — |
| rerank | 2 документа | — |
| audio | пропустить, только `/models` | — |

Стоимость проб — доли копейки. Флаг `--no-probe` для отключения.

## 7. Проверка совместимости embedding

`timeweb/timeweb/bge-m3` и `routerai/baai/bge-m3` — одна модель,
но хостинги могут использовать разную точность и нормализацию.

Обязательная проверка при настройке fallback:

```
1. эталонный текст → primary   → vector_a
2. тот же текст    → fallback  → vector_b
3. dims(a) == dims(b) ?
4. cosine(a, b) ≥ 0.999 ?
```

Если не проходит — fallback **отключается**:

```
✗ embedding fallback routerai/baai/bge-m3
  cosine 0.9812 < 0.999 — другое векторное пространство
  Индекс при переключении будет деградировать.
  Оставить только ollama/bge-m3 (проверен, 0.999999)
```

Эталон: облако Timeweb ↔ локальная Ollama = **0.999999**.

## 8. Локальная модель Ollama

### Что стоит сейчас

| Параметр | Значение |
|---|---|
| Модель | `bge-m3:latest` |
| Точность | **F16** (полноценная, не квантованная) |
| Размер | ~1.2 GB |
| Dims | 1024 |
| Alias | `timeweb/bge-m3` (через `POST /api/copy`) |
| Cosine к Timeweb | 0.999999 |

F16 — правильный выбор. Квантование (Q8/Q4) здесь не нужно: RAM хватает,
а качество векторов важнее скорости.

### Калькулятор лимитов

```bash
aistack openclaw models tune-ollama [--apply]
```

**Входные параметры:**

```
cores            = nproc
ram              = MemTotal
gateway_reserve  = 3 GB
ram_headroom     = 25%      # не занимать больше 75%
cpu_cap          = 250%     # жёсткий потолок
```

**Замер:**

```
корпус: 24 текста (8×100, 8×300, 8×600 токенов)
если доступны реальные чанки памяти — брать из них

для parallel in 1 2 3 4:
    OLLAMA_NUM_PARALLEL=parallel
    прогнать 2 раза (первый — прогрев)
    зафиксировать: текстов/сек, RSS пик, CPU пик
```

**Расчёт:**

```
budget_ram = min(ram * 0.75 - gateway_reserve,
                 model_size * parallel * 1.4 + 512MB)
parallel   = max p, при котором RSS(p) ≤ budget_ram
cpu_quota  = min(cpu_cap, (cores - 1) * 100)
```

**Вывод:**

```
┌──────────┬────────┬────────┬────────┬────────┐
│ parallel │ 1      │ 2      │ 3      │ 4      │
├──────────┼────────┼────────┼────────┼────────┤
│ текстов/с│ 2.1    │ 3.9    │ 5.2    │ 6.0    │
│ RSS пик  │ 1.4 GB │ 2.6 GB │ 3.9 GB │ 5.1 GB │
│ CPU пик  │ 190%   │ 240%   │ 250%   │ 250%   │
│ в бюджет │ ✅     │ ✅     │ ✅     │ ❌     │
└──────────┴────────┴────────┴────────┴────────┘

Рекомендация: parallel=3, CPUQuota=250%, MemoryMax=4G
```

Результат сохраняется в манифест, чтобы doctor мог проверить,
что лимиты соответствуют железу.

## 8a. Подводные камни каталога моделей OpenClaw

Три поля, без которых модели «молча не работают».

### `input: ["text","image"]` — обязателен для vision

OpenClaw выбирает модель для картинок **только если у неё объявлена
image-модальность** в каталоге провайдера:

```json5
{
  id: "anthropic/claude-haiku-5-5",
  input: ["text", "image"]   // без этого — модель пропускается
}
```

Если поля нет, OpenClaw **молча** берёт следующий fallback.
Именно так vision работал через Gemini, хотя в `imageModel.primary`
стояла другая модель, и никто этого не замечал.

`doctor` теперь это ловит:

```text
⚠ vision-модель anthropic/claude-haiku-5-5 не объявляет input: image
  → OpenClaw молча уйдёт в fallback
```

### `compat.supportsUsageInStreaming: true` — учёт токенов

Без флага провайдер не присылает `usage`, и расход не виден:

```text
[openai-transport] timeweb/xiaomi/mimo-v2.6-flash returned no token usage;
context size is estimated and token accounting is unavailable
```

Timeweb поддерживает `stream_options.include_usage` — проверено.

### `compat.maxTokensField: "max_completion_tokens"` — для GPT-6

Модели `openai/gpt-6-*` не принимают `max_tokens`:

```json
{"error":{"message":"Unsupported parameter: 'max_tokens' is not supported
with this model. Use 'max_completion_tokens' instead."}}
```

Лечится полем:

```json5
{ id: "openai/gpt-6-luna", compat: { maxTokensField: "max_completion_tokens" } }
```

### Как править каталог

`openclaw config patch` **заменяет массивы целиком**. У провайдера Timeweb
~130 моделей, поэтому правка одной записи выглядит так:

```bash
jq '.models.providers.timeweb.models
    | map(if .id == "xiaomi/mimo-v2.6-flash"
          then . + {compat: ((.compat // {}) + {supportsUsageInStreaming: true})}
          else . end)' \
   ~/.openclaw/openclaw.json > /tmp/models.json

jq -n --slurpfile m /tmp/models.json \
   '{models:{providers:{timeweb:{models:$m[0]}}}}' > /tmp/patch.json

openclaw config patch --file /tmp/patch.json --dry-run
openclaw config patch --file /tmp/patch.json
```

Всегда `--dry-run` перед применением.

## 9. Кэш каталога моделей

Сейчас каталог запрашивается напрямую у провайдера. Это неудобно:

- 131 модель у Timeweb — пользователь в них тонет;
- каждый `models list` ходит в сеть;
- поиск по каталогу медленный.

**Решение:** кэш каталога с TTL. Реализуется позже, отдельной задачей.

```
/var/lib/aistack/catalog/<provider>.json
TTL: 7 дней
обновление: aistack openclaw models refresh
```

Когда появится GitHub-релиз — кэш можно раздавать вместе с релизом,
чтобы `models list` работал без сети.

## 10. Веб-поиск — отдельная история

Веб-поиск — это провайдер с другими требованиями (SERP API, краулеры).
Не входит в слой моделей. Проектируется отдельно, позже.

## 11. Команды

```bash
aistack openclaw models list                 # роли и цепочки
aistack openclaw models verify [--no-probe]  # полная проверка
aistack openclaw models detect               # география и доступность
aistack openclaw models catalog [--provider X] [--search Q]
aistack openclaw models refresh              # обновить кэш каталога
aistack openclaw models tune-ollama [--apply]
aistack openclaw models set <role> <provider/model>
aistack openclaw models fallback add <role> <provider/model>
```

## 12. Открытые вопросы

| # | Вопрос | Статус |
|---|---|---|
| 1 | Тариф Timeweb на `whisper-large-v3` | уточнить |
| 2 | Кэш каталога | позже |
| 3 | Веб-поиск как провайдер | позже |
| 4 | `image-gen` как отдельная роль | отложено |
| 5 | Локальный vision-fallback | не нужен, только облачный |
| 6 | Локальный utility-fallback | не нужен, два облачных |
