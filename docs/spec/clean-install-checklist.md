# Чек-лист установки с нуля

Дата: 2026-12-14. Для проверки после сброса тестового сервера.

## Что нужно от владельца

- IP сервера, root-доступ по ключу
- Домен (wildcard `*.nl.example.com` → на этот IP)
- Ключи: Timeweb AI, RouterAI, Tavily (опционально)

## Подготовка (5 минут)

```bash
# 1. доступность
ssh root@<IP> 'hostname; cat /etc/os-release | head -2; nproc; free -m|head -2; df -h /|tail -1'

# 2. залить сборку
scp dist/aistack.tar.gz root@<IP>:/tmp/

# 3. распаковать
ssh root@<IP> 'mkdir -p /opt/aistack && tar xzf /tmp/aistack.tar.gz -C /tmp \
  && cp -r /tmp/aistack/* /opt/aistack/ \
  && chmod +x /opt/aistack/aistack /opt/aistack/install/ui/*.sh /opt/aistack/tools/*.sh \
  && ln -sfn /opt/aistack/aistack /usr/local/bin/aistack'

# 4. проверить
ssh root@<IP> 'aistack version; aistack help'
```

**Ожидается:** `aistack 0.12.0`, справка со всеми командами.

## Сеть до установки

```bash
aistack tools/net-check.sh    # или bash /opt/aistack/tools/net-check.sh
```

**Ожидается:**

```text
✓ api.telegram.org
✓ registry.npmjs.org
✓ github.com
✓ registry-1.docker.io
✓ ollama.com
✓ Timeweb AI · RouterAI · OpenRouter · OpenAI · Anthropic
```

Если что-то недоступно — установка упадёт. Лучше узнать заранее.

## Установка базы и OpenClaw

```text
./aistack menu
  1) Сервисы → 2) OpenClaw → 2) Установить / Обновить
```

**Что должно произойти:**

| Шаг | Ожидаемый результат |
|---|---|
| packages | curl, jq, ufw, fail2ban, chrony |
| apt pinning | `/etc/apt/preferences.d/aistack` |
| chrony | `NTPSynchronized: yes` |
| harden | ufw active, fail2ban active, SSH по ключам |
| edge | Caddy 2.11 active |
| openclaw | OpenClaw 2026.12.x, gateway active |
| **gateway auth** | `gateway.auth.mode=token` + `OPENCLAW_GATEWAY_TOKEN` в env |
| **secrets.providers** | `{"store":{"source":"store"}}` |

Проверка:

```bash
aistack versions        # CLI = gateway = конфиг
aistack doctor          # 0 ошибок
```

**Критично:** если версии расходятся — OpenClaw работает не той версией,
которую видит CLI. Тогда `aistack versions` покажет расхождение.

## Провайдер и модели

```text
1) Сервисы → 2) OpenClaw → 1) Настройки → 6) Провайдеры и ключи
  a) добавить провайдера
  id: tw
  endpoint: https://api.timeweb.ai/v1
  ключ: <Timeweb AI>
```

**Ожидается:** каталог моделей скачан (133 модели), провайдер с `✓ ключ`.

Затем:

```text
7) Модели по назначениям
  1) Основная модель → выбрать рекомендованную
  4) Память/эмбеддинги → bge-m3
```

**Ожидается:** `✓ применено в конфиг OpenClaw`.

Проверка:

```bash
aistack models status
aistack models agents
```

## Память

```text
7) Модели по назначениям → 4) Эмбеддинги → выбрать bge-m3
```

После выбора появится вопрос про режим:

```text
1) Только облако
2) Облако + локальный резерв (Ollama)
3) Только локально (Ollama)
```

**Ожидается:** `✓ индекс пересобран`, `Vector dims: 1024` (bge-m3).

## GhostDesk

```text
1) Сервисы → 3) GhostDesk → 2) Установить
```

**Ожидается:**

```text
env-файл GhostDesk (токен + VNC-пароль)
✓ GhostDesk готов: 127.0.0.1:3000/mcp (http) · VNC 127.0.0.1:6080
```

Проверка:

```bash
aistack ghostdesk       # адрес, логин, пароль
```

**Важно:** если есть `/opt/ghostdesk/tls/` — AI-Stack НЕ монтирует TLS
внутрь (MCP по http на loopback), HTTPS даёт Caddy.

## SearXNG

```text
1) Сервисы → 6) SearXNG → 2) Установить
```

**Ожидается:** `✓ SearXNG: 127.0.0.1:8888 (JSON включён, только localhost)`

## Веб-поиск

```text
1) Сервисы → 2) OpenClaw → 1) Настройки → Веб-поиск агента
  1) Tavily — основной
  2) SearXNG — локальный резерв
```

**Ожидается:** `✓ провайдер: tavily` (или searxng).

Проверка:

```bash
aistack search
```

## Домен и HTTPS

```text
1) Сервисы → 2) OpenClaw → 6) Домен → openclaw.<домен>
1) Сервисы → 3) GhostDesk → 6) Домен → desk.<домен>
1) Сервисы → 6) SearXNG → 6) Домен → search.<домен> (опционально)
```

**Ожидается:** Caddyfile синхронизирован, сертификаты выпущены.

Проверка:

```bash
for h in openclaw.<домен> desk.<домен>; do
  curl -s -o /dev/null -w "$h → %{http_code}\n" https://$h
done
```

**Ожидается:** `openclaw → 404` (API), `desk → 401` (basic_auth).

## Бэкап

```text
1) Сервисы → 2) OpenClaw → 1) Настройки → Резервное копирование
  S3 bucket, endpoint, access key, secret key, пароль restic
```

Затем включить расписание:

```bash
aistack backup schedule on
aistack backup                 # тестовый запуск
```

**Ожидается:**

```text
✓ бэкап по расписанию: *-*-* 03:30:00
бэкап завершён: <snapshot_id>
```

## Агенты

```bash
bash tools/test-agents.sh
```

**Ожидается:** все агенты отвечают «ok», 0 ошибок.

**Важно:** тест использует **свежую сессию** (`--session-key`), иначе старая
сессия может держать прежнюю модель.

## Финальная проверка

```bash
aistack doctor                 # 0 ошибок, 0 предупреждений
aistack versions               # версии совпадают
aistack services               # память по сервисам
aistack search                 # провайдер поиска
aistack ghostdesk              # доступ к рабочему столу
bash tools/selftest.sh          # все проверки зелёные
bash tools/audit-menu.sh        # проблем нет
```

---

## Что может пойти не так

| Симптом | Причина | Решение |
|---|---|---|
| `svc_dir` не находит services.d | пути | исправлено в 0.12.0 |
| `HERE: unbound` | переменная не определена | исправлено |
| Провайдер не записывается | `gateway.auth.mode=local` | задача `openclaw` ставит `token` |
| SecretRef не резолвится | нет `secrets.providers.store` | задача `openclaw` добавляет |
| Модель выбрана не та | показ/выбор разными массивами | исправлено (`_ordered`) |
| Английские размышления в чате | нет флага `reasoning: true` | `aistack models reasoning` |
| GhostDesk в рестарт-лупе | том `:ro` | убрано |
| MCP ghostdesk 401 | дубли токена в env | синхронизация без дублей |
| SSL error на desk | `caddy_sync` терял блок | добавлен ghostdesk |
| `repo: s3` вместо URL | `awk -F': *'` резал `://` | `yaml_val()` |
| doctor обрывается | SIGPIPE 141 | убран `exit` в awk |

---

## После проверки

Если всё прошло — AI-Stack готов к версии 1.0.

Если что-то упало — пришлите:

```bash
aistack doctor 2>&1 | tail -30
tail -50 /tmp/aistack-engine/engine.log
```
