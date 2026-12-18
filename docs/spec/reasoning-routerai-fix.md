# Reasoning RouterAI: что реально работает

Дата: 2026-12-17. Прод srv-prod, OpenClaw 2026.12.12.

## Проблема

Английские рассуждения модели попадали в чат (в поле `content[].text`,
`reasoningTokens: 0`).

## Корень

1. **RouterAI — агрегатор.** Понимает только
   `chat_template_kwargs: {enable_thinking: false}`.
   Проверено прямыми запросами:

   | Параметр | reasoning |
   |---|---|
   | без параметров | ЕСТЬ |
   | `reasoning_effort: "off"` | **400 Invalid option** |
   | `reasoning_effort: "none"` | пусто |
   | `enable_thinking: false` (верхний) | ЕСТЬ (игнорирует) |
   | `chat_template_kwargs: {enable_thinking:false}` | **пусто ✓** |

2. **`compat.thinkingFormat: qwen-chat-template` в OpenClaw работает
   только для провайдера `vllm`.** В коде:
   ```js
   if(normalizeProviderId(e.provider) !== 'vllm') return;
   ```
   У RouterAI провайдер `routerai` → настройка пустышка.

3. **OpenClaw берёт extra-параметры из**
   `agents.defaults.models["<pid>/<mid>"].params`,
   а НЕ из `models.providers.*.models[].params`.
   Функции: `resolveModelExtraParamSources`,
   `createOpenAICompletionsPayloadPolicyWrapper`
   (вклеивает `chat_template_kwargs` и `extra_body`).

## Что сделано на проде

```json
agents.defaults.models["routerai/xiaomi/mimo-v2.6-flash"].params =
  {"chat_template_kwargs": {"enable_thinking": false}}
```

для 5 chat-моделей RouterAI.

- `extra_body: {reasoning_effort:"off"}` — **убрано**: RouterAI отвечает 400.
- cron «Каналы: утренний дайджест» → `--thinking off --no-include-reasoning`
- cron «Каналы: сбор постов (батч)» — `kind: command` (shell), LLM не вызывает
- сессии: `thinkingDefault=off` наследуется, закреплять не нужно

**Проверено:** ответ агента чист, `reasoningTokens: 0`.

## Что исправлено в AI-Stack

| Файл | Что |
|---|---|
| `lib/models.sh` `models_add_provider` | после объявления провайдера пишет `params` в `agents.defaults.models` |
| `lib/models.sh` `models_add_one` | то же для одной модели; исправлен устаревший комментарий |
| `lib/unattended.sh` `ua_apply_provider` | то же для unattended |
| `lib/reasoning.sh` `reasoning_quiet` | ставит `chat_template_kwargs` для всех chat-моделей |

## Upstream issue

Создано: **https://github.com/openclaw/openclaw/issues/227169**

`[Bug]: thinkingFormat "qwen-chat-template" is ignored for non-vllm providers (reasoning leaks into chat)`

Статус на 2026-12-18: OPEN, метка `bug`, комментариев нет.
Черновик: `openclaw-issue-fields.md`.

## Чего НЕ делаем

- не патчим OpenClaw (оригинальный код, npm-глобально — слетит при обновлении)
- upstream issue — отдельно

---

## ⚠️ ПОПРАВКА (2026-12-18): корень НЕ vllm-only

Ревьюер OpenClaw (Codex review, issue #227169) указал, что общий
сериализатор `openai-completions-params` обрабатывает `qwen-chat-template`
без ограничения на `vllm`. Проверено захватом реального запроса
(логирующий прокси перед RouterAI, все `params` убраны):

```
запрос xiaomi (есть compat.thinkingFormat):
  {"chat_template_kwargs": {"enable_thinking": false},
   "thinking": {"type": "disabled"}}

запрос qwen (есть compat.thinkingFormat):
  {"chat_template_kwargs": {"enable_thinking": false, "preserve_thinking": true}}

запрос deepseek (НЕТ compat.thinkingFormat):
  {"thinking": {"type": "disabled"}}
```

**Вывод:** OpenClaw действительно шлёт `chat_template_kwargs` для routerai
из `compat.thinkingFormat` — моя гипотеза «только vllm» опровергнута.

Также выяснено:
- RouterAI понимает и `thinking: {type:"disabled"}`, и
  `chat_template_kwargs.enable_thinking=false` (оба → reasoning пуст).
- В потоковом ответе поля delta: `content`, `reasoning`, `role`, `tool_calls`.
  Непустых `reasoning` в наблюдаемых турах — 0; текст приходил в `content`.
- Утёкший текст — это обычный `text`-блок ПЕРЕД `toolCall`-блоками,
  `stopReason: toolUse`, `reasoningTokens: 0`.

**Причина утечки остаётся неустановленной.** Рабочий обход
(`agents.defaults.models[...].params`) оставлен.

Ответ ревьюеру: `openclaw-issue-227169-reply.md` — **опубликован 2026-12-18**.


См. также: `reasoning-in-chat-main.md` — «мысли вслух» модели в обычном content (не reasoning), правило в SOUL.md.
