# aistack

**ПО для личного сервера.** Быстрый подъём и обслуживание собственного
application-сервера: VPN, AI-агент, автоматизация, бэкапы, диагностика —
под одной текстовой панелью.

Сервер остаётся **личным**: это не платформа для компании, не панель
хостинга и не мультитенантный продукт.

---

## Что делает

```text
1. Ставит базу: пакеты, SSH+firewall, Caddy (HTTPS), Docker
2. Ставит выбранные сервисы: VPN, OpenClaw, N8N, GhostDesk, Ollama
3. Настраивает их: домены, провайдеры моделей, ключи, каналы, память
4. Показывает состояние: работает / не настроен / идёт установка
5. Обслуживает: обновления, бэкапы, диагностика, логи
```

Пользователь не обязан знать, что такое Caddy, ACL или эмбеддинги:
на каждом шаге есть пояснение «что это и зачем».

---

## Установка

**Одной командой** на чистом сервере (Debian/Ubuntu, root):

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/L1Ner/AI-Stack/main/install.sh)
aistack            # открыть интерфейс
```

Скрипт скачает подписанный релиз, проверит подпись minisign и SHA-256,
распакует в `/opt/aistack` и создаст команду `aistack`.

### Без вопросов (облако, CI, автоматизация)

```bash
AISTACK_PRESET=ai \
AISTACK_PROVIDER=routerai \
AISTACK_DOMAIN=example.com \
AISTACK_EMAIL=admin@example.com \
AI_KEY=sk-... \
  bash <(curl -fsSL https://raw.githubusercontent.com/L1Ner/AI-Stack/main/install.sh)
```

| Профиль | Что ставится |
|---|---|
| `minimal` | Caddy + HTTPS (нужны домен и email) |
| `ai` | + OpenClaw, память, поиск, модели, STT, TTS, GhostDesk |
| `full` | + N8N, SearXNG, Ollama, Hermes, бэкап |
| `custom` | ровно `AISTACK_SERVICES` |

**Провайдер моделей обязателен для профилей с `models`:**

```bash
AISTACK_PROVIDER=routerai      # routerai | timeweb | lowrouter | yandex
AI_KEY=sk-...                  # ключ этого провайдера
AISTACK_MODEL=xiaomi/mimo-v2.6-flash        # опционально: основная
AISTACK_FALLBACK=deepseek/deepseek-v4-flash # опционально: резервная
AISTACK_UTILITY=qwen/qwen3.8-flash          # опционально: вспомогательная
AISTACK_VISION=anthropic/claude-haiku-5.5   # опционально: картинки
AISTACK_MODELS="m1 m2 m3"                   # опционально: свой список
```

Если роли не заданы — берутся из `providers.d/<провайдер>.json`.
Готовый cloud-init: [`contrib/cloud/cloud-init.yaml`](contrib/cloud/cloud-init.yaml).

### Через npm

```bash
npm i -g aistack
sudo aistack install     # то же самое
```

### После установки

```bash
aistack            # интерфейс
aistack doctor     # диагностика
aistack services   # состояние сервисов
```

Требования к серверу:

| Параметр | Минимум | Рекомендуется |
|---|---|---|
| ОС | Debian 12/13, Ubuntu 24.04/26.04 | Debian 13 |
| CPU | 2 vCPU | 4 vCPU |
| RAM | 2 ГБ (без GhostDesk/Ollama) | 8 ГБ |
| Диск | 20 ГБ | 60 ГБ SSD |
| Доступ | root по SSH | root по ключу |

---

## Интерфейс

Текстовое меню: номер + Enter. Работает по SSH, не требует графики.

```text
╔══════════════════════════════════════════════════════════╗
║ AI-Stack · srv-test                                     ║
║ AMD EPYC 7763 · x4 · kvm   RAM 2613/7947 · SWAP 4095M · диск 26%
║ :443 занят · caddy: активен · туннели: нет · время: Etc/UTC
║ ○ Не запускалось [░░░░░░░░░░░░░░░░░░░░] 0%
╠══════════════════════════════════════════════════════════╣
║ 1) Сервисы                                               ║
║ 2) База (инфраструктура)                                 ║
║ 3) Диагностика                                           ║
║ 4) Открыть                                               ║
║ 0) Выход                                                 ║
╚══════════════════════════════════════════════════════════╝

 номер + Enter · пустой Enter — обновить
```

**Сервисы** — список с категориями (VPN → AI-агенты → Дополнительные),
у каждого видно состояние:

| Знак | Значение |
|---|---|
| `○ не установлен` | сервиса нет |
| `◔ не настроен: домен` | не хватает обязательного параметра |
| `⏳ установка` | идёт задача |
| `✓ работает` | проверка проходит |

**Карточка сервиса** — всё про сервис в одном месте:

```text
1) Настройки
2) Установить / Обновить
3) Статус и логи
4) Бэкап и восстановление
5) Связанные сервисы
6) Домен
7) Сменить реализацию (если есть варианты)
8) Удалить сервис
```

Установка идёт **в фоне** — можно закрыть SSH, можно менять настройки
на ходу. Если не хватает обязательного параметра (например, домена VPN),
установка ждёт, а поле ввода предлагается прямо в карточке.

---

## Сервисы первой версии

| Сервис | Что даёт | Статус |
|---|---|---|
| **VPN-сервер** | Web Panel Proxy за общим HTTPS | ✅ |
| **OpenClaw** | AI-агент: провайдеры, модели, память, Telegram | ✅ |
| **GhostDesk** | рабочий стол агента по MCP (14 инструментов) | ✅ |
| **Ollama** | локальные модели, резерв эмбеддингов | ✅ |
| **N8N** | автоматизация в Docker | ✅ |
| **База** | пакеты, SSH+firewall, Caddy, Docker | ✅ |

Поддерживается **несколько провайдеров моделей одновременно** (свои и
встроенные), 9 назначений моделей (основная, резервные, вспомогательная,
решения, распознавание и генерация картинок, голос, PDF, эмбеддинги).

---

## Что проверено на живом сервере

Debian 13, 4 vCPU, 8 ГБ RAM, 60 ГБ SSD:

```text
✓ OpenClaw 2026.12.10, gateway здоров, Telegram настроен
✓ Модели: timeweb/deepseek/deepseek-flash + резервная
✓ GhostDesk в Docker, MCP: 14 инструментов
✓ N8N в Docker, отвечает
✓ Ollama нативно, модель nomic-embed-text
✓ HTTPS на openclaw.example.com и n8n.example.com
✓ Docker 29.10, Compose 5.8
✓ swap 4 ГБ, firewall, fail2ban
```

---

## Документация

| Документ | О чём |
|---|---|
| [docs/spec/README.md](docs/spec/README.md) | **свод: решения и открытые вопросы** |
| [docs/menu-tree.md](docs/menu-tree.md) | дерево меню и все экраны |
| [docs/concept.md](docs/concept.md) | концепция продукта |
| [docs/architecture.md](docs/architecture.md) | архитектура и реестр сервисов |
| [docs/services-registry.md](docs/services-registry.md) | формат `services.d/*.yaml` |
| [docs/models-slots.md](docs/models-slots.md) | слоты моделей, сверено с OpenClaw |
| [docs/providers-auth.md](docs/providers-auth.md) | провайдеры: ключи, OAuth, кастомные |
| [docs/web-routing.md](docs/web-routing.md) | домены: любой FQDN на сервис |
| [docs/roadmap.md](docs/roadmap.md) | план работ |

---

## Что не входит в первую версию

| Что | Почему |
|---|---|
| Telegram-бот как интерфейс | второй фронт, после стабилизации текстового |
| Hermes Agent | ждём документацию |
| Бэкап Docker-томов | ждём доступ к S3 |
| VNC/веб-интерфейс GhostDesk | отдельная задача |
| Пресеты моделей | бэклог, привязка к провайдеру |
| Мультитенантность, биллинг | вне продукта |

---

## Лицензия

Личное использование. См. [LICENSE](LICENSE).
