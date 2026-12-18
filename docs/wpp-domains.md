# Домены и Telegram-прокси

## Минимум два домена

| Назначение | Пример | Что отдаёт |
|---|---|---|
| **Панель WPP** | `vpn.example.com` | веб-панель + сайт-прикрытие |
| **VPN-узел** | `node.example.com` | протоколы: Xray/Naive/Mieru/AmneziaWG |

Могут быть поддоменами одного базового домена — Caddy различает их по SNI.

## SNI-роутинг в Caddy

```caddyfile
vpn.example.com {
    reverse_proxy 127.0.0.1:8080
}
node.example.com {
    reverse_proxy 127.0.0.1:8443
}
```

Caddy смотрит на имя в TLS-хендшейке и направляет к нужному бэкенду.
Поэтому один IP и один порт 443 обслуживают и панель, и VPN.

## Важный нюанс: WPP ставит MTProto, а не Telegram Web Proxy

| Что | Для чего | Кто даёт |
|---|---|---|
| **MTProto proxy** (`mtproxy.service`) | прокси для клиентов Telegram | WPP |
| **Telegram Web Proxy** | HTTPS-прокси, новая функция Telegram | отдельный сервис |

Это разные вещи:

- MTProto — пользователь вставляет ссылку `tg://proxy?...` в клиент;
- Web Proxy — пользователь вводит URL в настройках Telegram.

Для задачи «сервер сам должен достучаться до `api.telegram.org`»
ни то, ни другое напрямую не годится: нужен исходящий прокси
(WARP, свой релей) — см. `docs/telegram-egress.md`.

## Что передаём установщику WPP

```bash
WEB_PANEL_PROXY_DOMAIN=vpn.example.com
WEB_PANEL_PROXY_ACME_EMAIL=test@example.com
WEB_PANEL_PROXY_PACKAGE_VERSION=<последняя>
```

## Зависимости перед установкой

`nftables`, `curl`, `unzip`, `tar`, `flock` (util-linux) — без них
`install-webproxy-core.sh` падает, а прогресс-бар всё равно печатает 100%.

## Проверка после установки

```text
caddy.service
mtproxy.service
tproxy-server.service
tproxy-panel.service
web-proxy-panel-firewall.service
```

Показывать, какая именно не поднялась.
