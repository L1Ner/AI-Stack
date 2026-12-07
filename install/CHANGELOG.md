# Журнал изменений установщика

## 2026-12-07 — отладка на чистом сервере (Ubuntu 26.04, 1 vCPU, 2 GB)

Первый прогон установки с нуля после обновления WPP до 3.0.3.
Найдено и исправлено шесть дефектов.

### 1. WPP 3.0.3 вместо 2.9.1

`WPP_VERSION="2.9.1"` → `"3.0.3"`.

Причина: upstream выпустил мажорную версию, старый пиннинг ставил
неподдерживаемую ветку.

### 2. Bootstrap WPP игнорировал пиннинг версии

Начиная с 3.0 `install.sh` — это bootstrap: он клонирует тег и запускает
`install-final.sh`. Без аргумента ставится **последний** релиз, даже если
сам скрипт скачан по URL конкретного тега.

Было:

```bash
bash /tmp/wpp-install.sh
```

Стало:

```bash
bash /tmp/wpp-install.sh "v${WPP_VERSION}"
```

### 3. Caddyfile начинался с комментария перед `{`

`wpp_extra_protocols.reserve_hysteria_port()` проверяет
`re.match(r"\s*\{", text)` — регулярное выражение **не пропускает
комментарии**. Маркеры `# APPLICATION STACK EDGE BEGIN` перед глобальным
блоком валили установку:

```text
ValueError: Не найден общий блок настроек Caddy.
[FATAL] Установка WPP не завершена.
```

Исправлено в трёх местах:

- генератор пишет маркеры **внутрь** блока;
- добавлена `caddyfile_normalize_for_wpp()` — миграция уже сломанных
  серверов (переносит ведущие комментарии внутрь `{`);
- `appstack doctor` проверяет, что первый непробельный символ файла — `{`.

### 4. `dpkg-reconfigure` вешал неинтерактивную установку

```bash
dpkg-reconfigure -plow unattended-upgrades
```

Открывал debconf-диалог и ждал stdin. Установка висела 13 минут на Шаге 1
(процесс `perl /usr/sbin/dpkg-reconfigure` в состоянии ожидания).

Стало:

```bash
DEBIAN_FRONTEND=noninteractive dpkg-reconfigure -f noninteractive unattended-upgrades
```

### 5. GhostDesk-блок добавлялся при выключенном GhostDesk

При `ENABLE_GHOSTDESK=no` Шаг 6 всё равно писал site-блок `desk.example.com`
с `tls_trust_pool file /opt/ghostdesk/tls/server.crt`. Файла нет →
`caddy validate` падал → Шаг 6 откатывался и помечался ошибкой.

Добавлены условия: `ENABLE_GHOSTDESK=yes` **и** наличие CA-файла.

## Известные дефекты, не исправленные

| # | Дефект | Последствие |
|---|---|---|
| 1 | Проваленный шаг помечается выполненным в `state.list` | повторный запуск отвечает «уже выполнен — пропускаю» |
| 2 | `openclaw setup --baseline` падает, если gateway запущен | повторная установка требует ручной остановки сервиса |
| 3 | `gateway token mismatch` на Шаге 16 | `/etc/openclaw-admin.env` не содержит `OPENCLAW_GATEWAY_TOKEN` |
| 4 | Скрипт не создаёт swap | на 2 GB Ollama упирается в OOM |
| 5 | `/etc/restic.env` содержит только `RESTIC_AWS_*` | restic читает `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` и не находит креды |

## Замечания по окружению

- `rclone` 1.60 и `awscli` из Ubuntu 26.04 не работают с Timeweb S3
  (`directory not found`, `NoneType is not iterable`). Рабочий путь — `boto3`.
- Edge TTS на новом IP датацентра может отдавать `429` при первом
  обращении; после нескольких попыток работает штатно.
