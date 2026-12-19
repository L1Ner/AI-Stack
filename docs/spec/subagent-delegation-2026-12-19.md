# Делегирование субагентам — почему main не отдавал задачи (2026-12-19)

**Сервер:** прод, агент `main` (Вера)

## Диагноз

`sessions_spawn` не вызывался **ни разу** за всю историю (все агенты),
сессий `…subagent…` — 0. При этом инструмент в каталоге есть
(`tools.catalog`, группа 4), `agents.defaults.subagents` настроен
(`runTimeoutSeconds: 3600`, `maxChildrenPerAgent: 8`),
`main.subagents.allowAgents: ["*"]`, `tools.agentToAgent.enabled: true`.

То есть технически всё доступно — не хватало **промпт-подсказки**.

### Причины

1. **`delegationMode` по умолчанию `suggest` вне main-сессии.** В коде:
   `prefer` только для `agent:<id>:main`, иначе `suggest`. А основная работа
   идёт в cron/isolated-сессиях (`agent:main:cron:…` — 9 шт.).
2. **Cron-сессиям нужен особый рецепт:** `sessions_spawn` с `collect=true`
   + `agents_wait`, иначе результат ребёнка не вернётся в этот ход.
   В промпте это есть, но в инструкциях агента — нет.
3. **SOUL.md/AGENTS.md main** говорили про «пересылку запроса тому агенту»,
   но не про «разбить большую задачу и раздать параллельно».
   Плюс в AGENTS.md был мусор: дубль описания Инбокса (кусок SOUL.md
   попал внутрь блока `<!-- office -->`).

## Что сделано (A + B + C)

### A — конфиг

```json
"agents": { "defaults": { "subagents": {
  "delegationMode": "prefer",
  "maxConcurrent": 4
}}}
```

Применено: `openclaw config set --batch-file` → hot reload
(`config source revision 30 accepted`).

### B — SOUL.md main, раздел «Маршрутизация»

Добавлено:

```text
- Большую задачу (3+ независимых шага, долгий поиск, объёмный сбор данных)
  разбивай и отдавай субагентам через `sessions_spawn` параллельно, а не
  делай всё сам последовательно. Мелкое и быстрое — сам.
- В cron-задачах: если нужен результат детей в этом же ходе — `sessions_spawn`
  с `collect=true` + `agents_wait`; иначе fire-and-forget.
```

### C — AGENTS.md main, блок `<!-- office -->` переписан

- убран дубль описания Инбокса (был вставлен кусок SOUL.md с обрывом
  «не разбирай»);
- добавлен раздел «Когда делегировать» и «Ожидание результата»
  (обычный чат vs cron);
- Инбокс описан кратко и по делу.

## Бэкапы

- `/root/aistack-backups/openclaw.json.pre-delegation-20261219-141539`
- `/root/aistack-backups/SOUL.md.pre-delegation-20261219-141539`
- `/root/aistack-backups/AGENTS.md.pre-delegation-20261219-141539`

## Что не делали

- `subagents.model` (дешёвая модель для детей) — отложено владельцем.
