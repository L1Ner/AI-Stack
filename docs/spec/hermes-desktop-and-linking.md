# Hermes Agent: desktop-образ и связь с OpenClaw

Дата: 2026-12-16.

## Выбор образа — реализован

```text
Hermes Agent
  1) Обычный           2.2 ГБ  — чат, инструменты, терминал, каналы
  2) С рабочим столом  5.5 ГБ  — + VNC, Chromium, computer-use
```

Выбор хранится в `/etc/aistack/hermes.env` → `HERMES_EDITION=`.
Движок читает и ставит нужный образ.

### Проверено

```text
✓ Hermes Agent запущен (образ stable-desktop, данные: /root/.hermes)
✓ cua-driver ready: 0.52.0
✓ Hermes desktop: Xvnc :1 + cua-driver
```

computer-use работает:

```text
Запрос: «computer_use capture mode=vision, опиши экран»
Ответ: «на экране окно Chromium с сайтом example.com — белая страница
       с заголовком "Example Domain"...»
```

## Что внутри desktop-образа

| Компонент | Назначение |
|---|---|
| Xvnc | VNC-сервер (:1, порт 5901) |
| Chromium | браузер |
| Xfce | окружение |
| cua-driver 0.52.0 | управление (тот же, что в Cua) |
| hermes-sandbox:desktop | песочница 4.4 ГБ (опубликована) |

### Режимы computer_use

| Режим | Что возвращает | Кому |
|---|---|---|
| `som` (default) | скриншот + пронумерованные элементы | vision-модели |
| `vision` | только скриншот | клик по координатам |
| `ax` | только список элементов | текстовые модели |

**Фоновый режим:** действия не двигают курсор пользователя.

## Telegram для Hermes

Токен в OpenClaw хранится как SecretRef в store (write-only) — прочитать
нельзя. Для Hermes нужен **отдельный бот**:

1. `@BotFather` → `/newbot` → токен
2. `hermes gateway setup` (интерактивно) или `.env`:
   ```text
   TELEGRAM_BOT_TOKEN=<токен>
   TELEGRAM_ALLOWED_USERS=<ваш chat_id>
   ```
3. `hermes gateway run` (уже работает в контейнере)

**Важно:** два агента не могут использовать один токен бота —
Telegram отдаёт апдейты только одному получателю.

---

# Как связать OpenClaw и Hermes

## Они дополняют друг друга

| | OpenClaw | Hermes |
|---|---|---|
| Сильные | память, cron, 8 агентов, каналы | computer-use, песочница, skills |
| Слабые | браузер глючил | нет своего планировщика |

## Пять способов связи

### 1. MCP — Hermes как инструмент OpenClaw

Hermes умеет `hermes mcp serve` — отдаёт себя как MCP-сервер.
OpenClaw подключает его как `mcp.servers.hermes`.

```bash
# в Hermes
hermes mcp serve

# в OpenClaw
openclaw mcp add hermes --command "docker exec -i hermes hermes mcp serve" \
  --transport stdio
```

**Что даёт:** OpenClaw вызывает Hermes как инструмент — «сделай это на рабочем столе».

### 2. HTTP API — OpenClaw дёргает Hermes

У Hermes есть API-сервер (`gateway.api_port`). Можно включить:

```text
API_SERVER_HOST=127.0.0.1
API_SERVER_KEY=<ключ>
```

**Что даёт:** OpenClaw делает HTTP-запрос → Hermes выполняет → возвращает.

### 3. Общая память — через файлы

Оба агента могут читать одну папку:

```text
/opt/shared/
  memory/     ← заметки, общие для обоих
  workspace/  ← файлы проектов
```

**Что даёт:** OpenClaw пишет в `memory/`, Hermes читает. Без API.

### 4. Telegram — пересылка сообщений

OpenClaw получает задачу → пересылает Hermes через его бота → ответ возвращается.

**Минус:** нужны два бота, человек видит оба.

### 5. Cron — OpenClaw планирует, Hermes исполняет

OpenClaw cron → `docker exec hermes hermes -z "задача"` → результат в Telegram.

**Что даёт:** планировщик OpenClaw + руки Hermes.

## Что рекомендую

| Приоритет | Способ | Почему |
|---|---|---|
| **1** | **MCP (Hermes как инструмент)** | стандарт, официальная команда `hermes mcp serve` |
| **2** | **Общая папка** | просто, без API |
| **3** | Cron-мост | уже есть планировщик |
| 4 | HTTP API | когда нужен стриминг |
| 5 | Telegram | в последнюю очередь |

## Проверить

```bash
# на NL
docker exec hermes hermes mcp serve --help
```
