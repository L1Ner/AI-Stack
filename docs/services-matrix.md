# Совместимость сервисов: поддомен и подпуть

## 0. Правило

> Подпуть разрешён, только если приложение **само умеет** base path
> (есть нативная настройка). Всё остальное — поддомен.

Поддомен ничего не стоит: тот же IP, тот же Caddy, отдельный сертификат
выпускается автоматически.

## 1. Почему подпуть ломается

Caddy при `handle_path /prefix/*` срезает префикс и отдаёт upstream корень.
Серверная часть работает. Но Caddy **не может переписать то, что
JavaScript приложения говорит браузеру запросить**.

| Что ломается | Пример |
|---|---|
| абсолютные редиректы | `Location: /` уводит в корень сайта |
| абсолютные URL в JS | `/config.js`, `/http-bind`, `/xmpp-websocket` |
| WebSocket по фиксированному пути | `/websockify` |
| cookie с `Path=/` | не приходит на `/prefix/` |
| внутренние ссылки | файловый менеджер, терминал |

## 2. Таблица

| Сервис | Поддомен | Подпуть | Причина | Настройка base path |
|---|---|---|---|---|
| **OpenClaw** | ✅ | ✅ | нативная поддержка | `gateway.controlUi.basePath` |
| **n8n** | ✅ | ✅ | нативная поддержка | `N8N_PATH=/n8n/` |
| **landing** | ✅ | ✅ | статика, относительные пути | — |
| **WPP** | ✅ | ⚠️ | надо проверить | ? |
| **GhostDesk (noVNC)** | ✅ | ❌ | websocket `/websockify`, абсолютные редиректы и cookie | нет |
| **Jitsi Meet** | ✅ | ❌ | жёстко абсолютные `/config.js`, `/http-bind`, `/xmpp-websocket` — официально не поддерживается | нет |
| **Caddy admin** | — | — | только loopback | — |
| **Tailscale** | — | — | не публикуется | — |

## 3. Почему это важно для cover

Cover-сервис должен выглядеть стабильным сайтом. Если он держится
на хрупком rewrite, то при обновлении upstream ломается декорация,
а не VPN. Поэтому для cover предпочтителен поддомен.

Нормальная картина для внешнего наблюдателя:

```
example.com           — статический лендинг (или n8n)
n8n.example.com       — рабочий сервис
vpn.example.com       — панель WPP (или не публикуется)
desk.example.com      — GhostDesk
meet.example.com      — Jitsi
```

Это выглядит как обычная инфраструктура небольшой компании.

## 4. Поля реестра

```yaml
route:
  mode: subdomain          # subdomain | subpath | none
  subpath_supported: false # определяется при добавлении сервиса
  domains: [desk.example.com]
  path: /desk/             # только для mode: subpath
```

`aistack services add` проверяет `subpath_supported` и предупреждает,
если пользователь выбрал подпуть для несовместимого сервиса.

## 5. Как добавить новый сервис

1. Определить, есть ли у приложения нативная настройка base path.
2. Записать в таблицу выше.
3. Создать `services.d/<name>.yaml`:

```yaml
name: <name>
kind: upstream          # upstream | panel | cover | internal
enabled: true

route:
  mode: subdomain
  subpath_supported: <true|false>
  domains: [<domain>]

upstream: http://127.0.0.1:<port>

health:
  web: http://127.0.0.1:<port>/<health-path>

backup:
  enabled: <true|false>
  paths: [...]
```

4. `aistack services add <name>` — проверит yaml, обновит Caddy,
   добавит в doctor.

## 6. Открытые вопросы

| # | Вопрос | Статус |
|---|---|---|
| 1 | WPP: поддерживает ли подпуть | проверить |
| 2 | Jitsi: ставим ли как cover | ждём потребности |
| 3 | n8n: когда появляется как сервис | по мере надобности |
