# Восстановление: подводные камни (проверено на NL)

Дата: 2026-12-15. Снимок прода `79f05c5b`, OpenClaw 2026.12.12.

## Полный сценарий восстановления на другой сервер

```text
1. Перенести креды S3 + restic-password
2. restic snapshots                    → снимки видны
3. restic restore <id> --target /var/restore/…
4. Проверить БД (integrity_check)
5. Применить файлы
6. Восстановить секреты в store        ← ЧАСТО ЗАБЫВАЮТ
7. Пересоздать auth-профили            ← ЧАСТО ЗАБЫВАЮТ
8. Перезапустить gateway
```

## Что ломается и почему

| # | Проблема | Причина | Решение |
|---|---|---|---|
| 1 | gateway не стартует (rc=78) | конфиг новее бинарника | обновить OpenClaw |
| 2 | `OPENCLAW_GATEWAY_TOKEN` не резолвится | токен в конфиге — SecretRef, а в store его нет | `secrets store set OPENCLAW_GATEWAY_TOKEN` |
| 3 | Модели дают 401 | auth-профиль хранится в БД агента, а не в `openclaw.json` | `models auth paste-api-key --provider X --agent main` |
| 4 | Провайдер не работает | ключ провайдера в store, а не в конфиге | `secrets store set LLM_<PROV>_KEY` |

## Ключевое: что НЕ восстанавливается из openclaw.json

Конфиг `openclaw.json` содержит **ссылки** (SecretRef), а не значения.
Реальные секреты лежат в **state store** — отдельной SQLite-базе.

```text
openclaw.json           →  gateway.auth.token = {source:store, id:OPENCLAW_GATEWAY_TOKEN}
                                  ↓ ссылка
state/openclaw.sqlite   →  сам токен (write-only, не читается)
```

Аналогично auth-профили провайдеров лежат в
`agents/<id>/agent/openclaw-agent.sqlite`, а не в конфиге.

**Вывод:** восстановление `openclaw.json` без state-баз даёт нерабочий gateway.

## Retention: найден критический баг

```text
restic forget --keep-daily 7 ...   без --group-by
→ group by paths
→ путь /tmp/aistack-snap-<PID>.db уникален для каждого запуска
→ каждый снимок = отдельная группа
→ «keep 7 daily» применяется К КАЖДОЙ группе = по 1 снимку
→ удаляется почти всё
```

Проверено dry-run: из 6 снимков остался бы **1**.

**Исправлено двумя способами:**
1. `--group-by host,tags` — группировка по хосту и тегу
2. стабильное имя `/tmp/aistack-main.sqlite` (без PID)

После фикса retention сохраняет 3 снимка из 6 (по одному в день: 10, 14, 15 декабря).

## Что добавлено в AI-Stack

- `restore` предупреждает, если конфиг новее бинарника
- `backup` пишет ID снимка из вывода `restic backup`
- `backup` проверяет, что снимок реально в репозитории и свежий
- `doctor` проверяет доступность S3 (`UserSuspended` и т.п.)
- retention с `--group-by host,tags`
