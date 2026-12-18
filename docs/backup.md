# Резервное копирование

## 0. Принципы

1. **Бэкап без проверенного restore — не бэкап.** Каждый новый таргет
   проходит тест записи, каждый новый run — проверку восстановления.
2. **Шифрование по умолчанию.** Архивы шифруются парольной фразой.
3. **Охват по сервисам.** Каждый сервис сам объявляет, что у него
   бэкапить в реестре.
4. **Не больше двух таргетов.** Две копии — уже резерв. Больше — сложность.

## 1. Таргеты

### Типы

| Тип | Backend rclone | Аутентификация |
|---|---|---|
| `s3` | `s3` | access key + secret |
| `webdav` | `webdav` | логин + app-password |
| `drive` | `drive` | OAuth refresh-token |

### Провайдеры

| Провайдер | Тип | Статус |
|---|---|---|
| Timeweb S3 | s3 | ✅ работает |
| другой S3 | s3 | ✅ по мере надобности |
| Яндекс.Диск | webdav | ✅ app-password, позже OAuth-опция |
| Mail.ru Cloud | webdav | ✅ app-password |
| Google Drive | drive | ✅ OAuth |

### Ограничение

Максимум **2 активных таргета**.

## 2. rclone как единственный адаптер

Вся специфика провайдера живёт в конфиге таргета.
Скрипт бэкапа получает готовый `rclone remote` и не знает,
S3 это или WebDAV.

```yaml
# /etc/aistack/backup.d/timeweb.yaml
name: timeweb
kind: s3
enabled: true
endpoint: https://s3.twcstorage.ru
region: ru-1
bucket: d46453c1-ba28-415c-ac13-e78e66eb4de5
prefix: openclaw/backups
rclone_region: auto          # auto = не передавать регион
access_key_ref: file:/etc/aistack/secrets/timeweb-s3.env
secret_key_ref: file:/etc/aistack/secrets/timeweb-s3.env
chunk_size: 524288000        # 500 MB
```

```yaml
# /etc/aistack/backup.d/yandex.yaml
name: yandex
kind: webdav
enabled: false
url: https://webdav.yandex.ru
path: /aistack-backups
auth:
  type: password
  user_ref: file:/etc/aistack/secrets/yandex.env
  password_ref: file:/etc/aistack/secrets/yandex.env
chunk_size: 209715200        # 200 MB — WebDAV хуже держит большие файлы
```

```yaml
# /etc/aistack/backup.d/gdrive.yaml
name: gdrive
kind: drive
enabled: false
path: /aistack-backups
auth:
  type: oauth
  token_ref: file:/etc/aistack/secrets/gdrive.env
chunk_size: 209715200
```

### Почему `rclone.conf` не хранится на диске

```
/etc/aistack/secrets/*.env   ← секреты, 0600 root
/run/aistack/rclone.conf     ← генерируется при запуске, tmpfs, 0600
```

Конфиг собирается из секретов на время бэкапа и живёт только в памяти.
Секреты не оседают в файле конфигурации.

## 3. Охват по сервисам

### Что бэкапим

| Сервис | Что | Формат |
|---|---|---|
| **openclaw** | `~/.openclaw`, `~/.secrets` | SQLite snapshot + tar |
| **ghostdesk** | `/opt/ghostdesk/home`, `ghostdesk.env`, `meta.json` | tar |
| **wpp** | БД пользователей, конфиги, сертификаты | dump + tar |
| **n8n** | БД, workflows | dump + export |
| **caddy** | сертификаты и storage | tar |
| **tailscale** | не бэкапим | восстанавливается `tailscale up` |

### GhostDesk: бэкап как контейнер

Три способа и почему выбран третий:

| Способ | Размер | Проблема |
|---|---|---|
| `docker commit` + `save` | 2–4 GB | снимок рабочего контейнера неконсистентен; образ публичный |
| `docker export` | 1–2 GB | теряются env, ports, volumes |
| **volume + env + meta.json** | по размеру данных | нужен доступ к реестру при restore |

Структура:

```
<run_id>/services/ghostdesk/
├── home.tar.gz.enc        # /opt/ghostdesk/home
├── env.tar.gz.enc         # ghostdesk.env
└── meta.json              # image + digest + ports + volumes
```

`meta.json`:

```json
{
  "image": "ghcr.io/yv17labs/ghostdesk:latest",
  "digest": "sha256:052eb2ca...",
  "created": "2026-12-06T06:58:00Z",
  "ports": ["127.0.0.1:3000:3000", "127.0.0.1:6080:6080"],
  "volumes": [
    "/opt/ghostdesk/home:/home/agent",
    "/opt/ghostdesk/tls/server.crt:/etc/ghostdesk/tls/server.crt:ro",
    "/opt/ghostdesk/tls/server.key:/etc/ghostdesk/tls/server.key:ro"
  ],
  "env_file": "/opt/ghostdesk/ghostdesk.env"
}
```

Restore:
1. `docker pull <image>@<digest>` — по digest, чтобы версия не уехала;
2. распаковать `home` в `/opt/ghostdesk/home`;
3. распаковать `env`;
4. `docker run` с параметрами из `meta.json`.

Опция полного offline-бэкапа:

```bash
aistack backup service ghostdesk --with-image
```

Добавляет `image.tar.zst.enc`. По умолчанию выключено — 3 GB на копию.

### Что не бэкапим

| Что | Почему |
|---|---|
| Код панели WPP | восстанавливается установкой |
| Образы Docker | публичные реестры |
| `node_modules`, кэши, логи | регенерируются |

## 4. Шифрование

| Параметр | Значение |
|---|---|
| Шифр | `aes-256-cbc` |
| KDF | PBKDF2 |
| Отпечаток пароля | `PBKDF2-HMAC-SHA256(pass, salt, 200000, 16)` |
| Режимы | `aes` (по умолчанию) или `none` |

Отпечаток пишется в manifest:

```json
"encryption": {
  "mode": "aes",
  "cipher": "aes-256-cbc",
  "pbkdf2": true,
  "passphrase_fingerprint": "ab12cd34...",
  "fingerprint_kdf": "pbkdf2-hmac-sha256/200000/16"
}
```

При restore отпечаток сверяется **до** скачивания чанков —
это экономит гигабайты трафика при неверной фразе.

Пароль хранится в `/etc/openclaw-s3-backup.env` и
`/etc/openclaw-s3-restore.env`, оба `0600 root`.

## 5. Чанки

| Таргет | Размер чанка |
|---|---|
| S3 | 500 MB |
| WebDAV | 200 MB |
| Drive | 200 MB |

Причина: WebDAV-реализации хуже держат длинные потоковые загрузки.

## 6. Обязательный тест таргета

Перед первым бэкапом в новый таргет:

```bash
aistack backup target test <name>
```

Проверяет:
1. соединение и аутентификацию;
2. запись пробного объекта;
3. чтение его обратно;
4. удаление.

Без успешного теста бэкап в таргет не запускается.

## 7. Ретенция

```bash
aistack backup prune --keep N [--dry-run] [--yes]
```

Правила:
- минимум 1 копия всегда остаётся;
- сортировка по встроенному timestamp в имени run_id
  (а не по всему имени — иначе `openclaw-…` и `srv-…` сортируются неверно);
- сначала всегда показывается dry-run.

## 8. Режимы восстановления

| Режим | Что восстанавливает | Меняет live |
|---|---|---|
| `staging` | всё в отдельный каталог | ❌ |
| `full` | всё | ✅ |
| `data` | данные без конфигов | ✅ |
| `config` | только конфиги | ✅ |
| `sqlite` | только БД | ✅ |
| `secrets` | только секреты | ✅ |

`staging` не требует установленного сервиса — работает на чистой машине.
Пишет маркер `/var/lib/openclaw-restore/LAST_STAGING`.

## 9. Текущее состояние реализации

Работает (`openclaw-s3-backup.sh`):

- ✅ S3 (Timeweb), шифрование, чанки, manifest, отпечаток;
- ✅ SQLite snapshot с `integrity_check`;
- ✅ `~/.secrets` в отдельном архиве;
- ✅ preflight перед остановкой Gateway;
- ✅ graceful stop/start через `systemctl --user`;
- ✅ prune, list, delete;
- ✅ staging-restore и инспекция.

Не реализовано:

- ❌ WebDAV и Drive таргеты;
- ❌ per-service охват (ghostdesk, wpp, n8n, caddy);
- ❌ `backup target test`;
- ❌ несколько таргетов одновременно.

## 10. Команды

```bash
aistack backup now [--service X|--all] [--target all|name]
aistack backup list [--service X]
aistack backup prune --keep N [--dry-run] [--yes]
aistack backup verify <run_id>
aistack backup restore <run_id> --mode staging|full|...
aistack backup target add <name> --kind s3|webdav|drive
aistack backup target test <name>
aistack backup target list
```
