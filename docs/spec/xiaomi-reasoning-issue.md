# Xiaomi MiMo на RouterAI: почему утекали английские размышления

Дата: 2026-12-15. Прод srv-prod.

## Проблема

Агент отвечал так:

```text
Same message repeated. Just answer briefly again (maybe he didn't see it).Нормально, всё под контролем...
```

Английский текст размышлений **приклеен к началу ответа**.

На Timeweb той же моделью проблема не наблюдалась.

## Причина

RouterAI — это **агрегатор** (OpenRouter-совместимый), а не нативный
провайдер Qwen/Xiaomi. У него другой способ отключения thinking.

### Проверка через API

| Способ | Результат |
|---|---|
| без параметров | `reasoning: "The user is greeting me in Russian..."` |
| `enable_thinking: false` (верхний уровень) | **reasoning всё равно есть** |
| `reasoning: {enabled: false}` | reasoning пуст |
| **`chat_template_kwargs: {enable_thinking: false}`** | **reasoning пуст, чистый ответ** |

То есть RouterAI понимает **только** `chat_template_kwargs.enable_thinking`,
а верхнеуровневый `enable_thinking` (который использует нативный Qwen-провайдер)
**молча игнорирует**.

### Почему на Timeweb работало

Timeweb AI проксирует Qwen-совместимый API и понимает верхнеуровневый
`enable_thinking: false`. RouterAI — нет, у него OpenAI-совместимый шлюз
с другим маппингом параметров.

## Что не сработало

| Попытка | Результат |
|---|---|
| `thinkingDefault: off` | лог показывает `thinking=off`, но утечка осталась |
| `compat.thinkingFormat: "qwen-chat-template"` | не помогло — OpenClaw не передаёт `chat_template_kwargs` |
| `sessions compact --max-lines 200` | история обрезана 40742 → 6350, утечка осталась |
| смена основной модели на `deepseek-v4-flash` | чисто — но это обход, а не фикс |

## Что сработало

```json
{
  "id": "xiaomi/mimo-v2.6-flash",
  "reasoning": true,
  "params": {
    "chat_template_kwargs": { "enable_thinking": false }
  }
}
```

`params` — это «сырые» параметры, которые OpenClaw передаёт провайдеру как есть,
без интерпретации. Проверено: **3 из 3 ответов чисто**.

## Побочная находка: память была сломана

Индекс эмбеддингов был построен моделью **`timeweb/bge-m3`** (3818 чанков),
а конфиг указывал **`baai/bge-m3`**. Поиск по памяти не работал —
несовпадение модели индекса.

Пересобран: `openclaw memory index --agent main` → 106 файлов, модель `baai/bge-m3`.

**Причина:** `models remove timeweb` удалил провайдера, но индекс
остался с его моделью. Пересборка требуется вручную.

## Рекомендации для AI-Stack

1. При `models remove` — предупреждать, что индекс памяти нужно пересобрать
2. При смене `memory.search.model` — автоматически пересобирать индекс
3. Для моделей через агрегаторы (RouterAI, OpenRouter) — ставить
   `params.chat_template_kwargs.enable_thinking=false` по умолчанию

## Как проверить самостоятельно

```bash
KEY=...
curl -s -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
  -d '{"model":"xiaomi/mimo-v2.6-flash","max_tokens":60,
       "chat_template_kwargs":{"enable_thinking":false},
       "messages":[{"role":"user","content":"Привет"}]}' \
  https://routerai.ru/api/v1/chat/completions | jq '.choices[0].message'
```

Если `reasoning` пуст — параметр работает.
