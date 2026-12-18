# Состояние тестирования AI-Stack

Дата: 2026-12-14 (вечер). Версия 0.12.0. Сервер: прод srv-prod (<прод-IP>).

## Сводка

```text
doctor:          46 проверок · 0 ошибок · 0 предупреждений · 7 пропущено
selftest:        28 ok · 0 ошибок · 2 пропущено
audit-menu:      проблем нет
audit-functions: все функции загружаются
check-tasks:     реестр и TASKS согласованы (20 задач)
check-deps:      зависимости согласованы
```

## Что реально работает на проде

| Компонент | Состояние |
|---|---|
| OpenClaw | 2026.12.10 · gateway active · CLI=gateway=конфиг |
| Провайдеры | routerai (11 моделей) · ollama-fallback · rerank · groq |
| Модели | chat mimo-v2.6-flash · utility qwen3.8-flash · image haiku-5.5 |
| Агенты | 8 из 8 отвечают (main, automator, mailwatch, reminder, researcher, youtube, channels, inbox) |
| GhostDesk | running · healthy · MCP 14 tools · VNC 6080 · https://desk.example.com |
| SearXNG | running · JSON поиск работает |
| Ollama | active · nomic-embed-text |
| Веб-поиск | tavily (основной), searxng (резерв, ручное переключение) |
| TTS | работает в Telegram |
| Бэкап | restic + docker-тома · таймер ежедневно 03:30 |
| Домены | openclaw.example.com (404/health 200) · desk.example.com (401 → 200 с паролем) |

## Баги, найденные 14 декабря (всего 15)

### Критические

| # | Баг | Исправление |
|---|---|---|
| 1 | `selftest`/`audit-menu` искали `/opt/aistack/aistack`, а он в `current/` | пути от `ROOT` |
| 2 | `audit-menu` падал на `set -u` после source | `set +u` + `printf %q` |
| 3 | `$1` внутри `bash -c "…"` не раскрывался → реестр пуст | `local cmd="$1"` |
| 4 | **`/root/.openclaw` — следы root-установки** | удалён, бэкап сохранён |
| 5 | **`/usr/local/bin/openclaw` → старая 2026.12.7** | обёртка на актуальную |
| 6 | **`gateway.auth.token` — SecretRef**, подставлялся в `env` как объект | берём только строку |
| 7 | **`caddy_sync` терял блок `desk.example.com`** → SSL error | добавлен ghostdesk с TLS/basic_auth |
| 8 | **GhostDesk: том `/home/agent` был `:ro`** → рестарт-луп | убрано `:ro` |
| 9 | **MCP ghostdesk: TLS с самоподписанным сертом** → `DEPTH_ZERO_SELF_SIGNED_CERT` | внутри http, HTTPS даёт Caddy |
| 10 | **`header_up` вне блока `reverse_proxy`** → Caddyfile невалиден | перенесён внутрь |
| 11 | **дубли `GHOSTDESK_MCP_TOKEN`** в env → 401 | синхронизация без дублей |
| 12 | **`config set null` не удалял провайдера** | fallback на `config patch` |
| 13 | **Timeweb удалён не полностью**: 9 cron-заданий, `agents.defaults.models`, `imageModel.fallbacks` | `models remove` теперь чистит cron первым |
| 14 | **защита OpenClaw от size-drop** не давала удалить 130 моделей | постепенное сокращение 130→65→32→16→8→4 |
| 15 | **ложное предупреждение Tavily** — искались старые логи | проверка по текущему провайдеру |

### Мелкие

| # | Баг |
|---|---|
| 16 | `diag_caddy`, `diag_net`, `diag_time` определены дважды/трижды |
| 17 | `svc_status` падал без аргумента |
| 18 | `clear`/`tput` шумели при пустом `TERM` |
| 19 | `self manifest` не создавал каталог |
| 20 | `self verify` падал на отсутствующих файлах |
| 21 | `awk -F': *'` резал URL по `://` → `repo: s3` |
| 22 | `sshd -T \| awk exit` → SIGPIPE 141, doctor обрывался |
| 23 | `core.sh` перезатирал `oc_cli` из `oc.sh` |
| 24 | ложное превышение бюджета контекста (20k на файл vs 60k всего) |
| 25 | `qwen3.8-flash` не объявлен в провайдере |
| 26 | reasoning не отделялся от content → английский в чате |

## Что проверено end-to-end

| Сценарий | Результат |
|---|---|
| Установка базы (packages, harden, edge) | ✅ |
| Установка OpenClaw с нуля | ✅ 2 минуты |
| Идемпотентность (повторный запуск) | ✅ |
| Обрыв SSH во время установки | ✅ продолжилась |
| Удаление сервиса (uninstall) | ✅ |
| Три режима памяти | ✅ |
| Замена провайдера Timeweb → RouterAI | ✅ |
| Проверка 8 агентов | ✅ 8/8 |
| Бэкап + восстановление | ✅ staging, данные целы |
| Бэкап по расписанию | ✅ таймер active, тестовый запуск success |
| Переключение поиска | ✅ tavily ↔ searxng |
| Смена пароля GhostDesk | ✅ 200 до и после |
| TTS в живом Telegram | ✅ |

## Что осталось непроверенным

| # | Что | Почему |
|---|---|---|
| 1 | **Установка с нуля после всех правок** | тестовый сервер сбрасывается |
| 2 | Первый автоматический бэкап (03:30) | ждём ночи |
| 3 | Применение восстановления «поверх» | проверен только staging |
| 4 | N8N на проде | не установлен |
| 5 | OAuth встроенных провайдеров | отложено |

## Ограничения OpenClaw (не наши баги)

| Ограничение | Детали |
|---|---|
| Автозапуск MCP «по обращению» | `localService` есть только для моделей |
| Автоматический fallback поиска | в `tools.web.search` нет поля `fallback` |
| `reasoning off` не экономит токены | модель всё равно думает |
| SecretRef в `mcp.headers` | схема отвергает → только `${VAR}` в env |
