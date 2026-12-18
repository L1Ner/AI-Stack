# Самопроверка на живом сервере

`tools/selftest.sh` — 29 проверок в 6 блоках. Не «как должно быть», а «что реально работает».

```bash
bash tools/selftest.sh
итог: 29 ok · 0 ошибок · 0 пропущено
```

## Что проверяется

| Блок | Что |
|---|---|
| 1. Точка входа | `aistack`, `version`, `help` |
| 2. База | Caddy, Docker, chrony, NTP, apt pinning, swap |
| 3. OpenClaw | пользователь, конфиг, валидность, gateway, health, провайдеры, модель |
| 4. Сервисы | контейнеры + HTTP каждого локально |
| 5. HTTPS | каждый домен из `web.yaml` |
| 6. Механизмы | согласованность deps, uninstall, secrets.providers |

## Что нашёл при первом запуске

| # | Проблема | Исправление |
|---|---|---|
| 1 | n8n не опубликован в Caddy | `edge` синхронизирует Caddyfile из `web.yaml` |
| 2 | Caddyfile не читался (permission denied) | `chown root:caddy`, `chmod 640` |
| 3 | Caddy парсил временный файл как JSON | `mktemp --suffix=.caddyfile` + `--adapter caddyfile` |
| 4 | Пустой email ломал конфиг | строка email только если значение есть |

## Итог

```text
openclaw.example.com   200
n8n.example.com        200
29 ok · 0 ошибок
```
