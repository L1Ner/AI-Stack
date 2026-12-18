# Бэкап — проверено end-to-end

Дата: 2026-12-14. S3 снова доступен (была фильтрация по IP, снята).

## Что проверено

### 1. Доступ к S3

```text
TCP 443 → открыт
HTTPS https://s3.twcstorage.ru → HTTP 200 за 0.18s
```

### 2. Репозиторий жив

```text
restic snapshots → 4 снапшота (от 10–11 декабря, srv-jump)
restic stats → 322 файла, 37.4 MiB
```

### 3. Новый бэкап с тестового сервера

```text
snapshot c59a9a46 → 7 файлов, 18 KiB
```

### 4. Целостность

```text
restic check → check all packs / snapshots, trees and blobs
[0:00] 100.00% 5/5 snapshots
no errors were found
```

### 5. Восстановление

```text
restic restore latest --target /tmp/restore-test
Summary: Restored 11 files/dirs (17.985 KiB) in 0:00

profile.yaml идентичен оригиналу
```

### 6. Docker-тома

```text
docker stop n8n → docker run alpine tar czf → docker start n8n
том n8n_data → 500K
n8n Up About a minute (после старта)
```

### 7. Полный бэкап через движок

```text
done: packages edge harden backup
Docker-тома:
  том n8n_data → 500K
бэкап завершён: f77a7f60
retention: 7дн / 4нед / 6мес
snapshot 21.5 MiB (etc/aistack + .openclaw + /var/backups/aistack)
```

## Что теперь в бэкапе

| Что | Как | Размер |
|---|---|---|
| `/etc/aistack` | как есть | ~20 КБ |
| `/home/openclaw/.openclaw` | без кэшей | ~11 МБ |
| **Docker-том n8n_data** | stop → tar → start | 500 КБ |
| Docker-том ghostdesk_data | stop → tar → start | если есть |
| Docker-том searxng_data | stop → tar → start | если есть |
| `/opt/aistack` | как есть | ~400 КБ |
| `/var/lib/tproxy-panel` | если есть | — |

Исключено (восстанавливается из сети):
```text
~/.cache, ~/.openclaw/cache, ~/.openclaw/npm
~/.openclaw/backups, /var/cache
/var/lib/docker/overlay2
*.sqlite-wal, *.sqlite-shm
```

## Найденные и исправленные проблемы

| # | Проблема | Исправление |
|---|---|---|
| 1 | `s3:https://` не принимался restic 0.18 | формат работает, но нужны `AWS_*` переменные |
| 2 | Креды S3 потерялись при переустановке | ищем в `secrets.yaml`, файл на DE-сервере |
| 3 | `restic` не был установлен | `apt-get install restic` в задаче |
| 4 | Не было бэкапа Docker-томов | `_dump_volume()` с stop→tar→start |
| 5 | `RESTIC_REPOSITORY` не собирался из bucket+endpoint | собираем автоматически |
| 6 | Пароль restic не сохранялся при вводе | пишется в `/etc/aistack/restic-password.txt` 0600 |

## Важно про формат репозитория

```text
РАБОТАЕТ:
  s3:https://s3.twcstorage.ru/<bucket>/path

НЕ РАБОТАЕТ:
  rest:https://...        → context canceled
  s3:host/bucket          → работает, но лучше с https://
```

## Важно про пароль

**Без пароля restic данные не восстановить.** Файл:
```text
/etc/aistack/restic-password.txt   (0600)
```

Исключён из бэкапа (иначе бессмысленно). Храните копию отдельно.

## Следующие шаги

| # | Что |
|---|---|
| 1 | Расписание: systemd timer (ежедневно) |
| 2 | Восстановление через меню (задача `restore` есть) |
| 3 | Проверить restore Docker-томов |
| 4 | Уведомление в Telegram о результате |
