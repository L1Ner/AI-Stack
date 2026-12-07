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

### 6. Частично установленный шаг считался выполненным

`detect_done` проверял **наличие артефакта**, а не результат. После падения
WPP на `[4.5/6]` unit-файл `tproxy-panel.service` уже существовал, поэтому:

```text
[WARN] Шаг 2 уже выполнен — пропускаю.
```

и повторный запуск ничего не чинил. Приходилось вручную обходить через
`FORCE_STEPS=1`.

Теперь проверяется результат:

| Шаг | Было | Стало |
|---|---|---|
| 2 | есть unit-файл | сервис active **и** `data.json` непустой |
| 3 | есть CLI и конфиг | конфиг непустой |
| 4 | есть unit-файл | unit **и** сервис активен |
| 6 | есть маркер в Caddyfile | маркер **и** `caddy validate` проходит |

Плюс при провале шага отметка снимается (`state_forget`), а не остаётся.

### 7. Onboarding падал при работающем gateway

```text
Config: /home/openclaw/.openclaw/openclaw.json. No local mutation was attempted.
[FATAL] openclaw setup --baseline завершился ошибкой.
```

Onboarding пишет конфиг офлайн. Теперь gateway останавливается перед
onboarding и поднимается обратно после, с сохранением исходного состояния.

### 8. `gateway token mismatch` при мутации конфига

Шаг 16 не мог записать `memory.search.provider`: CLI не проходил
авторизацию на gateway, хотя тот же токен лежал в `/etc/openclaw-gateway.env`.

Добавлена `oc_config_mutate()`: при ошибке `token mismatch` / `unauthorized` /
`No local mutation` она останавливает gateway, пишет конфиг офлайн и
поднимает сервис обратно. Шаг 16 теперь завершается успешно:

```text
[WARN] Gateway не принял мутацию конфига — повторяю офлайн.
Updated memory.search.model. Restart the gateway to apply.
[ OK ] memory.search: provider=ollama, model=bge-m3, fallback=none.
```

### 9. Не создавался swap

На машинах с малой RAM Ollama и индексация памяти упираются в OOM.
Добавлена `ensure_swap()`: 2×RAM, в пределах 2–8 GB, идемпотентно,
с записью в `/etc/fstab`. Вызывается в Шаге 1.


### 10. Мутации gateway.* падали при остановленном gateway

В Шаге 6 запись `gateway.trustedProxies`, `gateway.publicOrigin` и
`gateway.controlUi.allowedOrigins` шла через `openclaw_cli` напрямую:

```text
Cannot admit config set for gateway.controlUi.allowedOrigins:
The state owner has no Gateway listener.
```

Переведены на `oc_config_mutate` — офлайн-фолбэк пишет значения корректно.

### 11. Слишком короткое ожидание health-check

`wait_health` ждал 40 секунд (20×2). На одном ядре gateway стартует
60–90 секунд, из-за чего установка сообщала `HTTPS пока не отвечает (HTTP 502)`,
хотя сервис поднимался позже.

Теперь при `nproc <= 2` ожидание увеличивается до 150 секунд.

## Известные дефекты, не исправленные

| # | Дефект | Последствие |
|---|---|---|
| 1 | `memory.search.fallback` не принимается схемой | предупреждение, на работу не влияет |
| 2 | Скрипт не проверяет, что answers-файл безопасен для `source` | значение с пробелом без кавычек выполнится как команда |

## Замечания по окружению

- `rclone` 1.60 и `awscli` из Ubuntu 26.04 не работают с Timeweb S3
  (`directory not found`, `NoneType is not iterable`). Рабочий путь — `boto3`.
- Edge TTS на новом IP датацентра может отдавать `429` при первом
  обращении; после нескольких попыток работает штатно.
