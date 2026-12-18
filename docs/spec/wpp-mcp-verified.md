# WPP и MCP GhostDesk — проверено

Дата: 2026-12-13.

## MCP GhostDesk

| Шаг | Результат |
|---|---|
| Контейнер | `ghostdesk Up (healthy)` |
| Токен | в `secrets.yaml` + `gateway.systemd.env` |
| Регистрация | `openclaw mcp add … --no-probe` |
| Конфиг | `Bearer ${GHOSTDESK_MCP_TOKEN}` (подстановка, не plaintext) |
| Probe | **14 tools** |
| Gateway | health OK |

## Web Panel Proxy

| Компонент | Статус |
|---|---|
| caddy | active |
| mtproxy | active |
| tproxy-server | active |
| tproxy-panel | active |
| web-proxy-panel-firewall | active |
| Xray | `/opt/web-panel-proxy/xray/xray` (37 МБ) |
| Домен | `panel.example.com` → HTTP 200 |

## Баги, найденные при этом

| # | Баг | Причина | Исправление |
|---|---|---|---|
| 1 | `mcp-ghostdesk` не запускался | `want()` не раскрывал зависимости **транзитивно** | BFS по графу зависимостей |
| 2 | WPP падал без домена | читал `WPP_DOMAIN`, а домен в профиле | берёт `vpn_domain` из `profile.yaml` |
| 3 | `req_ok` не находил значение | `awk -F': *'` оставлял ведущие пробелы в `$1` | `gsub(/^[ \t]+/,"",k1)` |
| 4 | 2 службы WPP не стартовали | установщик не запускает все | явный `systemctl enable --now` для каждой |

## Итоговое состояние

```text
panel.example.com       200
openclaw.example.com    200
n8n.example.com         200
selftest: 30 ok · 0 ошибок
```
