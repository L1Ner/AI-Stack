# Hermes Agent на проде (srv-prod)

Дата: 2026-12-16. Домен: `hermes.example.com`.

## Итог

```text
hermes.example.com  → 302 (редирект на логин)
после входа     → 200, "Hermes Agent - Dashboard"
агент           → hermes -z "скажи ок" → ок
образ           → nousresearch/hermes-agent:stable-desktop (v1.0.5)
```

## Установка через AI-Stack — без ошибок

```text
done:   packages edge harden docker hermes
errors: (пусто)

✓ Hermes Agent запущен (образ stable-desktop, данные: /root/.hermes)
✓ cua-driver ready: 0.52.0
✓ Hermes desktop: Xvnc :1 + cua-driver
✓ Hermes dashboard на 127.0.0.1:9119
✓ Hermes Agent (второй агент) — готово
```

## Три открытия, которые стоили времени

### 1. `hermes serve` — это HEADLESS, БЕЗ UI

Из кода (`web_server.py:1514`):

```text
``headless`` is the ``serve`` path: JSON-RPC/WS backend, no UI build,
no SPA mount (``HERMES_SERVE_HEADLESS``).
```

**Правильно:** `hermes dashboard --host 127.0.0.1 --port 9119 --no-open`

### 2. Публичный домен требует пароль

Hermes отказывается запускаться с `dashboard.public_url`, если нет
auth-провайдера:

```text
Refusing to bind dashboard to 127.0.0.1 — dashboard.public_url is set to
https://hermes.example.com — an operator-declared external URL engages the auth
gate even on a loopback bind, but no auth providers are registered.
```

**Решение:** `hermes webapp password --username admin --password-stdin`

Пароль хранится в `/etc/aistack/secrets.yaml` → `HERMES_WEB_PASSWORD`.

### 3. Эндпоинт логина — `/auth/password-login` (не `/api/auth/`)

Форма входа использует JS:

```javascript
fetch(prefix + '/auth/password-login', {
  method: 'POST',
  headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify({ provider: 'basic', username, password, next }),
  credentials: 'same-origin'
})
```

**Правильный запрос:**

```bash
curl -X POST https://hermes.example.com/auth/password-login \
  -H "Content-Type: application/json" \
  -H "Origin: https://hermes.example.com" \
  -d '{"provider":"basic","username":"admin","password":"...","next":"/"}'
```

Обязательные поля: **`provider: "basic"`**, иначе 422.

## Что в AI-Stack

| Файл | Что |
|---|---|
| `services.d/hermes.yaml` | сервис + вопрос `hermes_edition` |
| `install/ui/engine.sh` | задача `hermes`: образ, контейнер, dashboard, пароль |
| `install/ui/menu.sh` | `hermes_setup` — выбор образа |
| `caddy_sync` | `hermes) port=9119` |

## Параметры прода

```text
образ:      nousresearch/hermes-agent:stable-desktop
данные:     /root/.hermes
сеть:       host
порт:       9119 (dashboard)
домен:      hermes.example.com (Caddy → 127.0.0.1:9119)
пароль:     /etc/aistack/secrets.yaml → HERMES_WEB_PASSWORD
провайдер:  openrouter → RouterAI, qwen/qwen3.8-flash
```

## Что осталось

| # | Задача |
|---|---|
| 1 | Telegram — нужен отдельный бот от @BotFather |
| 2 | computer-use на проде (Xvnc поднят, cua-driver установлен) |
| 3 | Мост OpenClaw → Hermes (CLI-обёртка, проверена на NL) |
