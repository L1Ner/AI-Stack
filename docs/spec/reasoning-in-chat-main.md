# «Рассуждения» в чате main — что это и что сделано

**Дата:** 2026-12-18
**Сервер:** прод (личный), агент `main`

## Что это на самом деле

Это **не reasoning** и не утечка thinking-поля. Модель пишет «мысли вслух»
в обычный `content` ответа.

Доказательства (проверено на проде):

| Проверка | Результат |
|---|---|
| `usage.reasoningTokens` в утёкших сообщениях | **0** |
| `delta.reasoning` в потоке RouterAI | пусто |
| что уходит в запросе | `thinking: {type:"disabled"}` + `chat_template_kwargs: {enable_thinking:false}` |
| прямой тест RouterAI (thinking off) | `reasoning` пуст — контроль работает |
| прямой тест RouterAI (thinking on) | рассуждение в `reasoning`, `content` чист |

Когда thinking включён — RouterAI кладёт рассуждения в отдельное поле.
Когда выключен — поле пустое, но модель **всё равно** пишет монолог в
обычный текст ответа. Для OpenClaw это неотличимо от ответа.

## Два вида

1. **Текст перед вызовом инструмента** (`stopReason: toolUse`) — 31 из 120
   последних сообщений main. Примеры: «Запущу скрипт.», «Продолжаю чтение —
   последние 712 строк.», «Задача: транскрипт вебинара… Подход: прочитать…».
   При `channels.telegram.streaming.mode: "off"` (стоит на проде) Telegram
   final-only — преамбулы в чат не доставляются.

2. **Монолог внутри финального ответа** (`stopReason: stop`) — 3 из 148
   финальных (2%), все на `xiaomi/mimo-v2.6-flash`. Это уходит в чат:
   > «…Но он уже получил мой запрос про данные; лишний шум не нужен...
   > Однако правило: «Report requested results not yet delivered…» —
   > установка = meaningful. Одна строка уместна.Instagrapi установлен…»

   Фраза в кавычках — цитата системной инструкции OpenClaw для продолжения
   после exec completion (`[OpenClaw exec completion]`).

## Что можно и нельзя выключить

| Способ | Работает? |
|---|---|
| настройка OpenClaw (reasoning/thinking/streaming) | **нет** — это `content`, не reasoning; всё уже выключено |
| `streaming.mode: off` | уже стоит; пре-тул преамбулы в Telegram не идут |
| инструкция агенту (SOUL.md) | **да** — так и сделано |
| сменить модель main | `deepseek/deepseek-v4-flash`: 15 финальных, 0 монологов |

## Что сделано

В `/home/openclaw/.openclaw/workspace/SOUL.md` (main, «Вера»), раздел
«Поведение в работе», добавлено:

```
- Мысли вслух — максимум одной короткой фразой, в одну строку (например
  «Проверю логи»). Не расписывать в ответе план, варианты, рассуждения
  и черновики: финальный ответ — только результат для владельца, без
  внутреннего монолога и цитат системных инструкций.
```

Бэкап: `/root/aistack-backups/SOUL.md.bak-20261218-211155`
(из workspace убран, чтобы не попадал в промпт).

**Проверено:** новая сессия main цитирует правило дословно
(`openclaw agent --agent main --session-key soul-rule-test-…`).
SOUL.md загружается в каждой сессии; правка подхватывается автоматически
(OpenClaw доставляет изменённые секции как instruction message).

**Решение пользователя:** рассуждения совсем не убирать — только сделать
максимально краткими. Наблюдает за работой агента.

## Не трогали

- `params` с `chat_template_kwargs` в `agents.defaults.models` — на месте
- `channels.telegram.streaming.mode: "off"` — на месте
- модели, cron, остальные агенты — без изменений

## Остальные агенты

Свои SOUL.md есть у: automator, researcher, channels, youtube, inbox,
mailwatch, reminder. Правило добавлено только main — по запросу.

---

## Расширение на всех агентов (2026-12-19)

Проверка транскриптов показала реальные утечки «мыслей вслух» не только у main:

| Агент | Финальных | Утечек | Пример |
|---|---|---|---|
| inbox | 54 | 5 (9.3%) | `Done. Now reply concisely. Key facts: …` |
| automator | 4 | 1 (25%) | `The openclaw automations tool isn't directly available…` |
| main | 158 | 1 (0.6%) | — (правило уже было) |
| остальные | — | 0 | — |

### Что сделано

**Вариант B — правило в SOUL.md всех 8 агентов** (одинаковый короткий текст):

```
- Мысли вслух — максимум одна короткая фраза. Финал — только результат: без монолога, плана и цитат инструкций.
```

Файлы: `workspace/SOUL.md` (main) + `workspace-{automator,channels,inbox,mailwatch,reminder,researcher,youtube}/SOUL.md`.
Бэкапы: `/root/aistack-backups/soul-pre-rule-20261219-013454/`.

**Вариант C — страховка на уровне конфига**:

```json
"agents": { "defaults": { "params": { "chat_template_kwargs": { "enable_thinking": false } } } }
```

Применено через `openclaw config set --batch-file` → hot reload
(`config source revision 17 accepted`). Бэкап: `openclaw.json.pre-params-20261219-013454`.

Теперь `enable_thinking: false` уходит в запрос для **любой** модели любого агента
(включая будущие), а не только для 5 перечисленных в `agents.defaults.models`.
