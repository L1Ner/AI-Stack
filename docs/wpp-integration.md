# Интеграция WPP в aistack

## Что делаем

Ставим WPP на сервер, передаём домен и email, проверяем пять служб.

## Входные данные

| Переменная | Источник | Пример |
|---|---|---|
| `WEB_PANEL_PROXY_DOMAIN` | профиль, `panel_domain` | `vpn.example.com` |
| `WEB_PANEL_PROXY_ACME_EMAIL` | профиль, `acme_email` | `test@example.com` |
| `WEB_PANEL_PROXY_PACKAGE_VERSION` | последняя по умолчанию | — |

## Требования

| Пакет | Зачем |
|---|---|
| `nftables` | firewall-таблицы WPP |
| `curl`, `tar`, `unzip` | распаковка компонентов |
| `flock` (util-linux) | блокировка установки |
| `git`, `ca-certificates` | загрузка репозитория |

Без них `install-webproxy-core.sh` падает, а прогресс-бар всё равно
печатает 100% из-за `trap` на выходе.

## Что ставится

```text
caddy.service
mtproxy.service
tproxy-server.service
tproxy-panel.service
web-proxy-panel-firewall.service
/opt/web-panel-proxy/xray/xray
/usr/local/sbin/WPP
```

## Проверка после установки

Проверять каждую службу отдельно и показывать, какая не поднялась:

```bash
for u in caddy mtproxy tproxy-server tproxy-panel web-proxy-panel-firewall; do
  systemctl is-active --quiet "$u" || echo "не поднялась: $u"
done
```

## Перезапуск после неудачи

```bash
pkill -f '/tmp/wpp.sh'
pkill -f 'install-final.sh'
rm -f /run/lock/web-panel-proxy.lock
rm -rf /var/tmp/web-panel-proxy-install.*
rm -rf /etc/web-proxy-panel          # снять resume-маркер
```

Без удаления `/etc/web-proxy-panel` установщик включает resume-режим
и ничего не создаёт.

## Caddy и наши блоки

WPP перезаписывает свой Caddy-блок при обновлении.
Наши блоки храним отдельно:

```caddyfile
import /etc/caddy/aistack/*.caddy
```

и не трогаем зону ответственности WPP.

## Домены

| Домен | Назначение |
|---|---|
| `panel_domain` | панель + прикрытие |
| `vpn_domain` | SNI для протоколов |

Разные имена обязательны: Caddy различает только по SNI.
