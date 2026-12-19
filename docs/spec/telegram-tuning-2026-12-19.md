# Тонкая настройка Telegram-канала (2026-12-19)

**Сервер:** прод. Применено через `openclaw config set --batch-file` (15 путей).
Hot reload: Telegram-канал перезапущен, polling активен, ошибок нет.

## Что изменено

| # | Ключ | Было | Стало |
|---|---|---|---|
| 1 | `channels.telegram.widgets` | не задано (off) | `true` |
| 2 | `channels.telegram.streaming.mode` | `off` | `progress` |
| 3 | `channels.telegram.ackReaction` | не задано | `👀` |
| 4 | `messages.ackReactionScope` | не задано (`group-mentions`) | `direct` |
| 5 | `messages.statusReactions.enabled` | не задано | `true` |
| 6 | `channels.telegram.reactionLevel` | не задано (`minimal`) | `minimal` (явно) |
| 7 | `channels.telegram.reactionNotifications` | не задано (`own`) | `own` (явно) |
| 8 | `channels.telegram.actions.reactions` | не задано (true) | `true` |
| 9 | `channels.telegram.actions.sendMessage` | не задано (true) | `true` |
| 10 | `channels.telegram.actions.poll` | не задано (true) | `true` |
| 11 | `channels.telegram.actions.deleteMessage` | не задано (true) | `true` |
| 12 | `channels.telegram.actions.editMessage` | не задано (true) | `true` |
| 13 | `channels.telegram.actions.sticker` | не задано (true) | `true` |
| 14 | `channels.telegram.actions.createForumTopic` | не задано (true) | `true` |
| 15 | `channels.telegram.actions.editForumTopic` | не задано (true) | `true` |

Не трогали: `commands.native: false`, `richMessages: true`, `dmPolicy: allowlist`,
`allowFrom`, `groups`, `textChunkLimit: 3500`, `network.autoSelectFamily: false`.

Бэкап: `/root/aistack-backups/openclaw.json.pre-telegram-tuning-20261218-223205`

## Важные находки при разборе

### 1. Эмодзи агента не подходит для реакций Telegram

`agents.entries.main.identity.emoji` = `👨‍💼` — его **нет** в списке
`TELEGRAM_SUPPORTED_REACTION_EMOJIS` (70 эмодзи: ❤ 👍 👎 🔥 🥰 👏 😁 🤔 🤯 😱
🤬 😢 🎉 🤩 🤮 💩 🙏 👌 🕊 🤡 🥱 🥴 😍 🐳 ❤‍🔥 🌚 🌭 💯 🤣 ⚡ 🍌 🏆 💔 🤨 😐 🍓 🍾 💋
🖕 😈 😴 😭 🤓 👻 👨‍💻 👀 🎃 🙈 😇 😨 🤝 ✍ 🤗 🫡 🎅 🎄 ☃ 💅 🤪 🗿 🆒 💘 🙉 🦄 😘 💊 🙊 😎 👾
🤷‍♂ 🤷 🤷‍♀ 😡).

`resolveTelegramReactionEmoji()` вернул бы `undefined` → ack-реакция молча
не отправилась бы. Поэтому задан явный `channels.telegram.ackReaction: "👀"`.

### 2. ack-реакция в личке требует `messages.ackReactionScope`

Дефолт `group-mentions` — **в личке ack не ставится**. Для DM нужен
`direct` или `all`. Поставлено `direct`.

### 3. `reactionLevel` и ack — разные вещи

- `reactionLevel: minimal` (дефолт) → `agentReactionsEnabled: true`
  (агент может ставить реакции через tool `react`), `ackEnabled: false`
- `reactionLevel: ack` → `agentReactionsEnabled: false` (агент НЕ может),
  `ackEnabled: true`
- `reactionLevel: off` → ничего

То есть `ack`-реакция управляется `ackReaction` + `ackReactionScope`, а не
`reactionLevel`. `reactionLevel` оставлен `minimal` — агент может ставить
реакции сам.

### 4. `actions.*` по умолчанию = true

`createAccountActionGate` возвращает `accountActions?.[t] ?? baseActions?.[t] ?? true`.
То есть все действия были разрешены и без явных ключей. Явные `true` —
фиксация намерения, чтобы не зависеть от дефолтов.

### 5. `statusReactions` требует ack

`statusReactions.enabled: true` работает только если ack-реакция реально
отправляется (`be === true`). То есть связка:
`ackReaction` + `messages.ackReactionScope: direct` + `statusReactions.enabled: true`.

## Что теперь видно в чате

- **Стриминг `progress`**: один редактируемый статус-черновик, пока агент
  думает; финальный ответ — отдельным сообщением
- **Ack-реакция 👀** на входящее сообщение в личке
- **Lifecycle-реакции**: 👀 → 🤔 → 🔥/⚡ → 👍 / 😱
- **Виджеты** (`show_widget`) — интерактивные карточки в личке
- **Агент может**: ставить реакции, создавать опросы, редактировать и удалять
  сообщения, отправлять стикеры, создавать/править темы

## Как применено

```bash
# dry-run (batch валидирует схему, value-режим — нет)
openclaw config set --batch-file /tmp/tg-tuning.json --dry-run
# → Dry run successful: 15 update(s) validated

openclaw config set --batch-file /tmp/tg-tuning.json
# → Updated 15 config paths. Change will apply without restarting the gateway.

# лог: [reload] config change requires channel reload (telegram) —
#      deferring until active turn finished; then restarting telegram channel
```

## Следующее

- Перенести эти настройки в AI-Stack (экран «Telegram-канал: тонкая настройка»)
- Следующая итерация: темы = отдельные агенты (`groups.<id>.topics.<id>.agentId`)

---

## Обновление (2026-12-19, 23:30): переход на `partial` + tool-progress

Раньше стоял `streaming.mode: progress` — живой **статус-черновик**,
финальный ответ приходил отдельным сообщением, а строки инструментов
не показывались (у `progress.toolProgress` default `false`).

Переключено на **`partial`** — текст ответа стримится прямо в правящемся
сообщении (final edit in place), плюс включены строки инструментов:

```json
"streaming": {
  "mode": "partial",
  "preview": { "toolProgress": true, "commandText": "status" }
}
```

| Ключ | Значение | Что даёт |
|---|---|---|
| `streaming.mode` | `partial` | текст ответа в одном редактируемом сообщении |
| `streaming.preview.toolProgress` | `true` | в черновике — строки инструментов с иконками (🔧 📖 …) |
| `streaming.preview.commandText` | `status` | только название инструмента, без самой команды |

Применено через `openclaw config set --batch-file` (3 пути, dry-run ok).
Hot reload: `config source revision 2 accepted (write)`, канал connected.
Бэкап: `/root/aistack-backups/openclaw.json.pre-partial-streaming-20261218-232928`

### Проверка эмодзи

- `ackReaction: 👀` — в списке поддерживаемых реакций Telegram (73 эмодзи) ✓
- все 39 вариантов статус-реакций — в списке ✓
- `agents.entries.main.identity.emoji` = `👨‍💼` — **не входит** в список
  поддерживаемых реакций, но это только fallback для ack (когда `ackReaction`
  не задан). Поскольку задан явный `👀`, fallback не используется.

### В AI-Stack (lib/telegram-tuning.sh)

- добавлены ключи `streaming_preview_tool_progress`, `streaming_preview_command_text`,
  `streaming_progress_narration`
- новый профиль: `aistack telegram profile partial` — `partial` + toolProgress +
  commandText=status + реакции + действия
- профиль `full` теперь стартует с `partial`

---

## Инцидент 2026-12-19 00:30: голосовое из Telegram «отвечало в сессии»

**Симптом:** пользователь прислал голосовое в Telegram (23:58:20 UTC),
а ответ (00:00:54) появился только в Control UI / сессии `agent:main:main`,
в Telegram ничего не пришло.

**Причина:** в OpenClaw `session.dmScope` по умолчанию `main` — все личные
чаты (Telegram и Control UI) сведены в одну сессию `agent:main:main`.
`messages.queue.mode` по умолчанию `steer`: сообщение из Telegram пришло
в момент, когда в этой же сессии шёл ход из Control UI (начат 23:53:27),
и было **вклеено в активный ход** (`injection-outcome: consumed`).
Ответ ушёл по маршруту исходного хода — в Control UI, а не в Telegram.

**Исправление:**

```json
"messages": { "queue": { "byChannel": { "telegram": "followup" } } }
```

Теперь сообщения из Telegram не вклиниваются в чужой активный ход,
а ставятся в очередь отдельным ходом — и ответ приходит в Telegram.
Общая сессия (один контекст между каналами) сохраняется.

Применено: `openclaw config set --batch-file` → `config source revision 11 accepted`.
Бэкап: `/root/aistack-backups/openclaw.json.pre-telegram-followup-20261219-003028`.

---

## 2026-12-19 04:52: `streaming.progress.maxLines` = 16

Параметр `channels.telegram.streaming.progress.maxLines` — сколько строк
«бегущего лога» держать в черновике. Несмотря на имя `progress`, применяется
**и в `partial`** (один и тот же `renderTelegramProgressDraftPreview`).

| | |
|---|---|
| Было | не задан → дефолт **8** |
| Стало | **16** |
| `maxLineChars` | не задан → дефолт 120 |
| Лимит Telegram | 4096 символов на сообщение/правку; `textChunkLimit` 3500 |

Запас: 16 × (120 + 1) ≈ 1936 символов + заголовок/план — далеко до 4096.
Выше 16 не поднимали (решение владельца).

Применено: `openclaw config set --batch-file` → `config source revision 28 accepted`.
Бэкап: `/root/aistack-backups/openclaw.json.pre-maxlines-20261219-045224`.

В каталог `aistack telegram` добавлены ключи `streaming_max_lines` и
`streaming_max_line_chars` (тип `int`).
