# Бюджет контекста: три лимита OpenClaw

Дата: 2026-12-14. Проверено по схеме OpenClaw 2026.12.10.

## Три РАЗНЫХ лимита (легко перепутать)

| Параметр | Дефолт | На что действует |
|---|---|---|
| `agents.defaults.bootstrapMaxChars` | **20 000** | **на КАЖДЫЙ файл** отдельно |
| `agents.defaults.bootstrapTotalMaxChars` | **60 000** | на **все** файлы вместе |
| `USER_BOOTSTRAP_MAX_CHARS` (в коде) | **4 000** | только `USER.md` |

Считаются **символы**, не байты. Кириллица: 1 символ = 2 байта.

## Замер на проде (main)

```text
файл          символов   % от 20000
AGENTS.md        7575       38%   ✓
IDENTITY.md      5375       27%   ✓
MEMORY.md        4593       23%   ✓
SOUL.md          2752       14%   ✓
USER.md          2340       12%   ✓ (58% от своего 4000)
──────────────────────────────────
ИТОГО           22635       38% от 60000   ✓
```

**Превышения нет.** Всё влезает с большим запасом.

## Ошибка, которую я сделал

Изначально я решил, что 20 000 — это лимит на всё, и объявил
«превышение на 2 635 символов». Это было неверно: 20 000 — лимит
**на каждый файл**, а общий — 60 000.

## Про TOOLS.md — почему выносить туда бессмысленно

OpenClaw сам говорит:

> «Workspace TOOLS.md notes must migrate **into** the AGENTS.md Tools section.»

`TOOLS.md` — **устаревший** файл. Его содержимое должно быть в `AGENTS.md`,
а не наоборот. Плюс `TOOLS.md` тоже участвует в bootstrap — перенос
не сокращает бюджет, а только перемещает текст.

## Когда действительно нужны изменения

| Ситуация | Что делать |
|---|---|
| Один файл > 20 000 | разбить содержимое, либо поднять `bootstrapMaxChars` |
| Все файлы > 60 000 | поднять `bootstrapTotalMaxChars` |
| USER.md > 4 000 | сократить `USER.md` |
| Контекст близок к лимиту | помнить, что каждый символ = токены на **каждый** запрос |

## Штатные ручки (если понадобится)

```bash
# на каждый файл
openclaw config set agents.defaults.bootstrapMaxChars 30000

# на всё вместе
openclaw config set agents.defaults.bootstrapTotalMaxChars 80000

# пропустить необязательные файлы в workspace
openclaw config set agents.defaults.skipOptionalBootstrapFiles '["IDENTITY.md"]' --strict-json
```

Цена поднятия лимитов: больше токенов на каждый запрос.

## Проверка

```bash
aistack context status    # все агенты, три лимита
aistack context trim      # размеры разделов AGENTS.md (для справки)
aistack doctor --group CORE   # в т.ч. контекст
```
