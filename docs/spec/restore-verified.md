# Восстановление из бэкапа — проверено

Дата: 2026-12-14.

## Что было сломано

| # | Проблема | Последствие |
|---|---|---|
| 1 | **`restore` не был в списке `TASKS` движка** | задача молча не запускалась |
| 2 | Креды не читались из `secrets.yaml` | `RESTIC_REPOSITORY` пустой → выход |
| 3 | Нет отчёта о том, что восстановлено | непонятно, сработало ли |

Проблема №1 — системная: реестр `services.d/` и список `TASKS` в движке
могут расходиться. Добавил проверку (см. ниже).

## Проверка теперь

```bash
bash tools/check-tasks.sh
✓ реестр и TASKS согласованы
```

## Результат восстановления

```text
done: packages edge harden backup restore
errors: (пусто)

restoring snapshot 09a5ec5d
Summary: Restored 296 files/dirs (21.646 MiB) in 0:00

восстановлено в staging: /var/restore/20261214-010747
целостность БД: ok
восстановлено: 223 файлов, 23M
  том: n8n_data (500K)
staging: /var/restore/20261214-010747 — проверьте и только потом применяйте
```

## Что восстановилось

### Конфигурация

```text
etc/aistack/profile.yaml        ✓ 4.0K
etc/aistack/secrets.yaml        ✓ 4.0K
etc/aistack/web.yaml            ✓ 4.0K
home/openclaw/.openclaw/openclaw.json ✓ 4.0K
```

### Базы SQLite OpenClaw

```text
agents/main/agent/openclaw-agent.sqlite  → integrity_check: ok
client/credentials.sqlite                → integrity_check: ok
control/services.sqlite                  → integrity_check: ok
```

### Docker-том n8n

```text
n8n_data.tar.gz  ✓ 500K
распаковка в тестовый том:
  7.4M /data
  database.sqlite  3.3M
  права 1000:1000 сохранены
  PRAGMA integrity_check → ok
  таблицы: workflow, user, credential, agent_workflow_dependency …
```

## Важно: восстановление в staging, не поверх

Задача `restore` **не подменяет** рабочие каталоги. Она раскладывает
снимок в `/var/restore/<timestamp>/`. Это правильно:

```text
1. восстановить в staging
2. проверить глазами
3. применить вручную (или отдельной командой)
```

Причина: слепое восстановление поверх рабочего сервера может уничтожить
свежие данные.

## Как применить восстановленное

### Конфигурация

```bash
cp /var/restore/<ts>/etc/aistack/*.yaml /etc/aistack/
chown openclaw:openclaw /home/openclaw/.openclaw -R
cp -a /var/restore/<ts>/home/openclaw/.openclaw/. /home/openclaw/.openclaw/
```

### Docker-том

```bash
docker stop n8n
docker run --rm -v n8n_data:/data \
  -v /var/restore/<ts>/var/backups/aistack:/in:ro \
  alpine sh -c "rm -rf /data/* && tar xzf /in/n8n_data.tar.gz -C /data"
docker start n8n
```

## Следующие шаги

| # | Задача |
|---|---|
| 1 | `tools/check-tasks.sh` — в selftest, чтобы расхождение ловилось |
| 2 | Команда «применить восстановление» в меню |
| 3 | Автоматическая проверка после restore (как сейчас, но в отчёт) |
| 4 | Расписание бэкапа (systemd timer) |
