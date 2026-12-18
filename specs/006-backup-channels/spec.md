# Каналы бэкапа кроме S3 (R4)

**Дата:** 2026-12-19
**Статус:** реализовано в v0.12.9 (2026-12-19)
**Пункт карты:** R4 (`003-roadmap-next`)

## Проблема

Бэкап умеет только S3 (Timeweb): репозиторий restic собирается из
`S3_BUCKET` + `S3_ENDPOINT` + ключей. Если S3 недоступен или не нужен —
вариантов нет. `docs/backup.md` уже описывает таргеты через rclone
(S3 / WebDAV / Drive), но в коде этого нет: `backup.d/` пуст.

## Что делаем

### 1. Реестр таргетов `/etc/aistack/backup.d/<name>.yaml`

```yaml
name: timeweb
kind: s3            # s3 | webdav | drive | local
enabled: true
endpoint: https://s3.twcstorage.ru
bucket: <bucket>
prefix: aistack/backups
```

```yaml
name: yandex
kind: webdav
enabled: false
url: https://webdav.yandex.ru
path: /aistack-backups
user: <логин>
```

```yaml
name: gdrive
kind: drive
enabled: false
path: /aistack-backups
```

```yaml
name: nas
kind: local
enabled: false
path: /mnt/backup/aistack
```

### 2. `aistack backup target` — управление таргетами

| Команда | Что делает |
|---|---|
| `aistack backup target list` | список таргетов: имя, тип, вкл/выкл |
| `aistack backup target add <name> <kind>` | добавить таргет (s3/webdav/drive/local) |
| `aistack backup target enable\|disable <name>` | включить/выключить |
| `aistack backup target remove <name>` | удалить таргет |
| `aistack backup target test <name>` | проверить доступность таргета |

Требования:

- F1. Таргеты — файлы `/etc/aistack/backup.d/<name>.yaml` (0600).
- F2. `local` — без rclone: restic работает с локальным путём напрямую.
- F3. `s3`/`webdav`/`drive` — через rclone; `rclone.conf` собирается во
  временный файл `/run/aistack/rclone.conf` (0600, tmpfs) и удаляется
  после использования. Секреты на диск не оседают.
- F4. `backup target test` проверяет: доступность + запись + чтение +
  удаление пробного объекта. Без успешного теста бэкап в таргет не идёт.
- F5. Секреты таргета — в `/etc/aistack/secrets.yaml`:
  `BACKUP_<NAME>_KEY` / `BACKUP_<NAME>_SECRET` / `BACKUP_<NAME>_PASS`.
- F6. Максимум **2 активных таргета** (ограничение из `docs/backup.md`).

### 3. Интеграция с бэкапом

- F7. `aistack backup` берёт **первый включённый** таргет (если S3-переменные
  заданы — приоритет у них, обратная совместимость).
- F8. `RESTIC_REPOSITORY` для таргета:
  - `local` → `<path>`
  - `s3` → `s3:https://<endpoint>/<bucket>/<prefix>`
  - `webdav` → `rclone:webdav-<name>:<path>`
  - `drive` → `rclone:drive-<name>:<path>`

## Критерии приёмки

- [x] `aistack backup target list` показывает таргеты
- [x] `backup target add nas local --path /mnt/backup/aistack` создаёт yaml
- [x] `backup target enable/disable` меняет `enabled:`
- [x] `backup target test` для `local` реально пишет/читает/удаляет файл
- [x] `backup target remove` удаляет yaml
- [x] rclone.conf генерируется во временный файл 0600 и удаляется
- [x] Проверено на NL: `local`-таргет → `backup target test` → ok
