# Управление сервисами, память, расписание бэкапа

Дата: 2026-12-14.

## Память и автозапуск сервисов

### Команды

```bash
aistack services                    # состояние, память, автозапуск
aistack services stop <id>          # остановить (данные сохраняются)
aistack services start <id>         # запустить
aistack services autostart <id> on|off
aistack memory                      # память сервера и по сервисам
```

### В меню

```text
1) Сервисы → m) память и автозапуск
```

Показывает: сервис · состояние · память · автозапуск.
Действия: остановить / запустить / переключить автозапуск.

### Замеры на проде

| Сервис | Память | Данные |
|---|---|---|
| ghostdesk | 67–91 МБ | `/opt/ghostdesk/home` (bind-mount) |
| ollama | 10 МБ (простой) | `/usr/share/ollama` |
| searxng | 96 МБ | `/etc/aistack/searxng` |
| n8n | — | docker volume `n8n_data` |

### Важно: автозапуск «по обращению» невозможен

В OpenClaw есть `localService` для **моделей** (поднимает процесс по требованию),
но **для MCP-серверов такого механизма нет**.

Поэтому честно:

| Вариант | Память | MCP |
|---|---|---|
| держать запущенным | 67–96 МБ | работает |
| остановить вручную | 0 | не работает |

AI-Stack говорит об этом прямо:

```text
→ останавливаю ghostdesk (освободится ~86.26MiB)
  ⚠ MCP ghostdesk недоступен, пока контейнер остановлен
```

### Проверено

```text
stop ghostdesk  → освободилось 86 МБ, данные целы (1659 файлов)
start ghostdesk → running, health 200, данные целы
```

### В doctor

```text
✓ RAM: 5705M свободно из 7935M · ghostdesk 86.51MiB
```

При нехватке:

```text
✗ RAM: 420M свободно · aistack services stop <id> (запущены: ghostdesk searxng)
```

---

## Бэкап по расписанию

### Команды

```bash
aistack backup schedule on          # включить (ежедневно 03:30)
aistack backup schedule off         # выключить
aistack backup schedule             # статус и история
aistack backup schedule on "*-*-* 04:00:00"   # своё расписание
```

### В меню

```text
3) Диагностика → 11) Бэкап по расписанию
```

### Что создаётся

`/etc/systemd/system/aistack-backup.service`:

```ini
[Service]
Type=oneshot
ExecStart=/usr/local/bin/aistack backup
Nice=10
IOSchedulingClass=idle
ExecStartPre=/bin/sh -c 'exec 9>/run/aistack-backup.lock; flock -n 9 || exit 1'
TimeoutStartSec=3h
```

`/etc/systemd/system/aistack-backup.timer`:

```ini
[Timer]
OnCalendar=*-*-* 03:30:00
RandomizedDelaySec=15m
Persistent=true
```

**`Persistent=true`** — если сервер был выключен, бэкап выполнится после загрузки.
**`flock`** — защита от наложения двух запусков.

### Проверено

```text
таймер:     enabled · active
следующий:  Tue 2026-12-15 03:32 UTC
тестовый запуск: Result: success
бэкап завершён: 2e7911b1
```

---

## Веб-поиск: Tavily ↔ SearXNG

### Команды

```bash
aistack search              # состояние
aistack search tavily       # основной
aistack search searxng      # локальный резерв
```

### Ограничение OpenClaw

`tools.web.search` содержит только:

```text
enabled · provider · maxResults · timeoutSeconds · cacheTtlMinutes · openaiCodex
```

**Поля `fallback` нет.** Автоматического резерва не существует — только
переключение вручную. AI-Stack говорит об этом прямо в интерфейсе.

---

## GhostDesk: без TLS внутри контейнера

По решению владельца: шифрование только на внешней границе.

```text
внутри:  http://127.0.0.1:3000/mcp     (MCP)
внутри:  http://127.0.0.1:6080         (noVNC)
снаружи: https://desk.example.com           (Caddy + Let's Encrypt + basic_auth)
```

Почему: Node.js не доверяет самоподписанному сертификату →
`DEPTH_ZERO_SELF_SIGNED_CERT`. На loopback TLS не нужен.

### Доступ

```bash
aistack ghostdesk            # адрес, логин, пароль
aistack ghostdesk --hide     # без пароля
aistack ghostdesk password <новый>
```
