# doctor — единая диагностика

## 0. Идея

Все проверки, которые сейчас разбросаны по десяткам флагов,
сводятся в один экран с группами. Пользователь видит, **что с сервером**,
а не дерево функций.

```bash
aistack doctor              # таблица
aistack doctor --fix        # что можно — исправить
aistack doctor --notify     # итог в Telegram
aistack doctor --group vpn  # только одна группа
aistack doctor --json
```

## 1. Группы

```
HOST            — ОС и железо
EDGE & COVER    — Caddy, домены, сертификаты, cover
VPN             — режим, WPP, entry, exit, каскад, routing, zapret
OPENCLAW
  ├ CORE        — gateway, каналы, конфиг, секреты
  ├ MODELS      — роли, провайдеры, probe, fallback
  ├ MEMORY      — индекс, embeddings, cosine, Ollama
  └ MCP         — серверы
DATA            — таргеты бэкапа, свежесть, проверка restore
```

OpenClaw-специфичные проверки живут **внутри подменю OpenClaw**,
потому что пока именно он — основной потребитель и основной риск.

## 2. Проверки по группам

### HOST

| Проверка | Что смотрит |
|---|---|
| Диск | свободно на `/` |
| RAM | свободно |
| UFW | active, нужные порты |
| fail2ban | active, число банов |
| TimeSync | расхождение с NTP |
| Пакеты | обязательные установлены |
| Таймзона | системная и cron |

### EDGE & COVER

| Проверка | Что смотрит |
|---|---|
| Caddy | active |
| Домены | резолвятся в этот IP |
| Сертификаты | срок действия > 14 дней |
| Cover-сервис | `health` из реестра |
| Маршруты | все сервисы из реестра отвечают |

### VPN

| Проверка | Что смотрит |
|---|---|
| Режим | `single` / `cascade` / `hybrid` |
| WPP | active |
| XHTTP | порт слушает |
| Entry IP | доступен (когда появится чекер) |
| Exit IP | совпадает с ожидаемым |
| Каскад | тоннель entry→exit живой |
| `reject geoip:ru` | применён (только cascade) |
| Split routing | правила на месте |
| zapret | active, только на RU-entry |
| Пользователи | кто не подключался давно |
| hybrid + 1 IP | предупреждение |

### OPENCLAW › CORE

| Проверка | Что смотрит |
|---|---|
| Gateway | active, health |
| Каналы | Telegram connected |
| CLI | авторизация без env-токена |
| Конфиг | все `${VAR}` резолвятся |
| Секреты | plaintext в env = 0 |
| Версия | соответствует политике |

### OPENCLAW › MODELS

| Проверка | Что смотрит |
|---|---|
| Роли | заполнены |
| Провайдеры | reachable |
| Ключи | SecretRef резолвится |
| Probe | OneTokenProbe на primary и fallback |
| Fallback | минимум один у другого провайдера |
| Концентрация | ≤ 70% на одного провайдера |
| Embedding | dims + cosine ≥ 0.999 |
| Rerank | помечен degraded |
| Модель роли объявлена у провайдера | иначе роль молча не работает |
| Vision объявляет `input: image` | иначе OpenClaw уйдёт в fallback |
| `modelPolicy.allow` | все роли должны проходить allowlist |
| `supportsUsageInStreaming` | иначе расход не виден |

### OPENCLAW › MEMORY

| Проверка | Что смотрит |
|---|---|
| Индекс | not stale |
| Dims | совпадают с моделью |
| Probe | поиск возвращает результаты |
| Rerank | зарегистрирован |
| Ollama | active, модель F16, лимиты соответствуют железу |

### OPENCLAW › MCP

| Проверка | Что смотрит |
|---|---|
| Каждый сервер | отвечает на `initialize` |
| GhostDesk | web + MCP + токен совпадает с контейнером |
| Токены | не рассинхронизированы |

### DATA

| Проверка | Что смотрит |
|---|---|
| Таргеты | сколько включено, ≤ 2 |
| Свежесть | последний run моложе N часов |
| Полнота | home-secrets присутствует |
| Per-service | какие сервисы не бэкапятся |
| Restore | когда последний раз проверялся |

## 3. Перекрёстные проверки

Это то, что нельзя получить, глядя на отдельные сервисы.

| Комбинация | Диагноз |
|---|---|
| web ✓, MCP ✗ | токен рассинхронизирован с контейнером |
| контейнер running, web ✗ | проблема внутри приложения |
| Caddy ✓, домен ✗ | DNS не указывает на этот IP |
| gateway ✓, каналы ✗ | проблема с токеном канала, не с сервисом |
| бэкап свежий, restore не проверялся | копия есть, но не доказано, что читается |
| hybrid + 1 IP | прямое подключение светит entry |

## 4. Пример вывода

```
HOST
  ✓ диск 24G free          ✓ RAM 3.1G free
  ✓ ufw active             ✓ fail2ban 3 bans
  ⚠ TimeSync: +2.4s        → aistack doctor --fix timesync

EDGE & COVER
  ✓ Caddy active           ✓ сертификат 67 дней
  ✓ cover (n8n) active     ⚠ n8n: 3 рестарта за сутки

VPN
  ✓ WPP active             ✓ XHTTP :443 слушает
  ✓ entry IP-A доступен    ✓ exit IP-B = 5.6.7.8
  ✓ каскад: entry → exit   ✓ reject geoip:ru
  ✓ zapret active          ⚠ пир «phone» не подключался 14 дней

OPENCLAW › CORE
  ✓ gateway active         ✓ health ok
  ✓ Telegram connected     ✓ CLI без env-токена
  ✓ secrets audit clean

OPENCLAW › MODELS
  chat        timeweb/xiaomi-mimo  → routerai/gpt-6.1      ✓
  vision      timeweb/gemini-lite  → routerai/gemini-lite  ✓
  utility     timeweb/gemini-lite  → lowrouter/gemini-lite ✓
  embedding   timeweb/bge-m3       → routerai/bge-m3       ✓ cos 0.999998
                                   → ollama/bge-m3         ✓ cos 0.999999
  rerank      timeweb/bge-reranker → routerai/rerank-2.5   ✓ [degraded]
  audio       groq/whisper-turbo   → timeweb/whisper-v3    ✓
                                  → routerai/whisper-turbo ✓
  ⚠ концентрация: 6/8 ролей на Timeweb (подавлено: default_provider)

OPENCLAW › MEMORY
  ✓ индекс not stale        ✓ 1024 dims
  ✓ probe ok                ✓ Ollama: parallel=3, 250%, 4G

OPENCLAW › MCP
  ✓ ghostdesk 200   ✓ google-workspace   ✓ ozon   ✓ vkusvill 405

DATA
  ✓ timeweb  19ч назад      home-secrets ✓
  ⚠ wpp      не бэкапится   ← БД пользователей не защищена
  ○ restore  не проверялся с 06.12

────────────────────────────────────────────────────
  34 проверки · 1 ошибка · 6 предупреждений

  Исправить:  aistack doctor --fix timesync
  Проверить:  aistack backup verify srv-...-081216
```

## 5. `--fix`

Исправляет только то, что безопасно исправить автоматически.

| Можно | Нельзя |
|---|---|
| перезапустить упавший сервис | перевыпустить ключ провайдера |
| синхронизировать время | купить новый IP |
| применить лимиты Ollama | изменить DNS у регистратора |
| включить zapret | восстановить бэкап без подтверждения |
| создать недостающий каталог | удалить данные |

Каждый `--fix` идемпотентен: повторный запуск ничего не ломает.

## 6. `--notify`

Отправка итога в Telegram. Формат сжатый — только проблемы.

```
aistack doctor --notify
aistack doctor --notify --always   # даже если всё хорошо
```

Расписание — через cron или systemd timer, отдельно от основного бэкапа.

## 7. Коды возврата

| Код | Значение |
|---|---|
| 0 | всё в порядке |
| 1 | есть ошибки |
| 2 | только предупреждения |

Это позволяет использовать `doctor` в мониторинге и в cron.
