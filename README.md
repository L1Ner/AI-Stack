# AI-Stack

**ПО для полной настройки личного сервера.** Одна команда — и на чистом
VPS появляется AI-агент, рабочий стол, веб-сервисы, HTTPS, бэкапы и
диагностика. Управление — текстовое меню, работает по SSH, без графики.

[![License: AGPL v3](https://img.shields.io/badge/license-AGPL--3.0-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/L1Ner/AI-Stack)](https://github.com/L1Ner/AI-Stack/releases/latest)
[![npm](https://img.shields.io/npm/v/@l1ner/aistack)](https://www.npmjs.com/package/@l1ner/aistack)

**[Сайт проекта](https://l1ner.github.io/AI-Stack/)**

Сервер остаётся **личным**: это не платформа для компании, не панель
хостинга и не мультитенантный продукт.

---

## Установка

**Одной командой** на чистом сервере (Debian 12/13 или Ubuntu 24.04+, root):

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/L1Ner/AI-Stack/main/install.sh)
aistack            # открыть интерфейс
```

Скрипт скачает подписанный релиз с GitHub, проверит подпись minisign
и SHA-256, распакует в `/opt/aistack` и создаст команду `aistack`.

### Без вопросов — облако, CI, автоматизация

```bash
AISTACK_PRESET=ai \
AISTACK_PROVIDER=routerai \
AI_KEY=sk-... \
AISTACK_DOMAIN=example.com \
AISTACK_EMAIL=admin@example.com \
  bash <(curl -fsSL https://raw.githubusercontent.com/L1Ner/AI-Stack/main/install.sh)
```

| Профиль | Что ставится | Обязательно |
|---|---|---|
| `minimal` | Caddy + HTTPS | `AISTACK_DOMAIN`, `AISTACK_EMAIL` |
| `ai` | + OpenClaw, память, поиск, модели, STT, TTS, GhostDesk | + `AISTACK_PROVIDER`, `AI_KEY` |
| `full` | + N8N, SearXNG, Ollama, Hermes, бэкап | + ключи S3, `RESTIC_PASSWORD` |
| `custom` | ровно `AISTACK_SERVICES` | по набору сервисов |

**Провайдер моделей:**

```bash
AISTACK_PROVIDER=routerai      # routerai | timeweb | lowrouter | yandex
AI_KEY=sk-...                  # ключ этого провайдера
AISTACK_MODEL=xiaomi/mimo-v2.6-flash        # опционально
AISTACK_FALLBACK=deepseek/deepseek-v4.1-flash-1214 # опционально
AISTACK_UTILITY=deepseek/deepseek-v4.1-flash-1214 # опционально
AISTACK_VISION=anthropic/claude-haiku-5.5   # опционально
```

Если роли не заданы — берутся из `providers.d/<провайдер>.json`.
Готовый cloud-init: [`contrib/cloud/cloud-init.yaml`](contrib/cloud/cloud-init.yaml).

### Через npm

```bash
npm i -g @l1ner/aistack
sudo aistack install
```

---

## Что делает

```text
1. Ставит базу: пакеты, SSH+firewall, Caddy (HTTPS), Docker
2. Ставит выбранные сервисы: OpenClaw, Hermes, GhostDesk, N8N, Ollama, VPN
3. Настраивает их: домены, провайдеры моделей, ключи, каналы, память
4. Показывает состояние: работает / не настроен / идёт установка
5. Обслуживает: обновления, бэкапы, диагностика, логи
```

Пользователь не обязан знать, что такое Caddy, ACL или эмбеддинги:
на каждом шаге есть пояснение «что это и зачем».

---

## Требования к серверу

| Параметр | Минимум | Рекомендуется |
|---|---|---|
| ОС | Debian 12/13, Ubuntu 24.04/26.04 | Debian 13 |
| CPU | 2 vCPU | 4 vCPU |
| RAM | 2 ГБ (без GhostDesk/Ollama) | 8 ГБ |
| Диск | 20 ГБ | 60 ГБ SSD |
| Доступ | root по SSH | root по ключу |

### macOS

AI-Stack работает и на macOS как **локальный инструмент** (управление
своим `~/.openclaw` или remote-gateway):

| Компонент | Что нужно |
|---|---|
| Shell | `/bin/bash` 3.2 (встроен) или любой новее — код портирован под 3.2 |
| Утилиты | `curl`, `python3`, `jq`, `sqlite3` (BSD-версии подходят) |
| OpenClaw | `brew install openclaw` (или свой) |
| Root | **не нужен** — системные действия (systemd/apt) пропускаются |

```bash
brew install jq
./aistack menu        # меню, настройки OpenClaw, TTS, диагностика
./aistack doctor --json
```

Что работает на macOS: меню и все экраны, `tuning`, `tts`, `telegram`,
`models list`, `reasoning status`, `doctor`, `report`, `preflight`, `self`.
Что пропускается: systemd, apt, ufw, fail2ban, docker-проверки, `/proc/meminfo`.

#### Mac как клиент OpenClaw

Самый частый вариант: OpenClaw живёт на сервере, а Mac — рабочее место.

| Что | Как |
|---|---|
| Конфиг | `gateway.mode: remote` + `gateway.remote.url` (wss://…) |
| Подключение узла | `openclaw connect <setup-code>` или `devices join-code` на сервере |
| GUI | `brew install --cask openclaw` → OpenClaw.app (авто-обновление) |
| CLI | `brew install openclaw-cli` **или** `npm i -g openclaw` (один канал!) |
| Проверка | `aistack versions`, `aistack doctor --group CORE` |

**Важно: один канал установки.** Не смешивайте Homebrew и npm — получите
две-три копии OpenClaw с разными версиями. `openclaw node install` и
`openclaw gateway install` дополнительно создают служебные копии в
`~/.openclaw/npm` и `~/.openclaw/node-runtime`; на Mac-клиенте их ставить
не нужно.

> Совместимость по схеме БД: копия OpenClaw со старой схемой не откроет
> новую БД (`gateway.maintenance_required`). `aistack versions` показывает
> схему каждой копии и схемы БД; `aistack doctor` предупреждает о
> несовместимых копиях.

#### Mac как сервер OpenClaw

Можно: `gateway.mode: local`, Telegram-бот, TTS/STT — всё то же, что на Linux.

| Что работает | Что нет |
|---|---|
| меню AI-Stack, `tuning`, `tts`, `telegram` | systemd-юниты (используется launchd) |
| локальные резервы: Piper (TTS), whisper.cpp (STT) | apt-пакеты (ставится через brew/pip) |
| `doctor`, `report`, `preflight` | ufw/fail2ban (macOS firewall) |

Локальный TTS/STT: `aistack tts local on` (Piper) и `aistack stt local on`
(whisper.cpp — нужен `brew install whisper-cpp`).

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

## Сервисы

| Сервис | Что даёт |
|---|---|
| **OpenClaw** | AI-агент: провайдеры, модели, память, Telegram, cron |
| **Hermes Agent** | второй AI-агент: своя песочница, computer-use, каналы |
| **GhostDesk** | рабочий стол агента: VNC + MCP, 14 инструментов |
| **Obscura** | лёгкий браузер для агента: MCP, 38 инструментов, без Chromium |
| **Ollama** | локальные модели, резерв эмбеддингов |
| **N8N** | автоматизация в Docker |
| **SearXNG** | бесплатный веб-поиск без API-ключа |
| **Web Panel Proxy** | VPN-панель за общим HTTPS |
| **Caddy** | HTTPS для всех доменов автоматически |
| **База** | пакеты, SSH + firewall, Docker, swap |

### Рабочее окружение агента

У агента может быть один из трёх вариантов — выбирается командой
`aistack desktop`:

| Вариант | Что умеет | Нужна vision-модель |
|---|---|---|
| **Встроенный браузер** | DOM страницы, клики по селекторам | иногда |
| **Obscura** | браузер через MCP, 32 МБ RAM, без Chromium | нет |
| **GhostDesk** | полный рабочий стол: окна, клики, приложения, буфер | да |

### Провайдеры моделей

Свои пресеты: **RouterAI**, **Timeweb AI**, **LowRouter**, **Yandex AI
Studio**. Плюс встроенные провайдеры OpenClaw. Можно несколько
одновременно.

Назначения моделей: основная, резервные, вспомогательная, vision,
картинки, голос, PDF, эмбеддинги, реранк.

---

## Что проверено на живом сервере

Debian 13, 4 vCPU, 8 ГБ RAM, 60 ГБ SSD:

```text
✓ Установка одной командой с GitHub: подпись minisign верна, SHA-256 совпал
✓ Unattended: профили minimal / ai / full / custom, провайдер из AISTACK_PROVIDER
✓ OpenClaw: gateway здоров, агент отвечает, модель назначена
✓ Hermes Agent: официальный образ, webapp, computer-use (cua-driver + Xvnc)
✓ GhostDesk: VNC + MCP, 14 инструментов, приложения запускаются
✓ Obscura: MCP, 38 инструментов, 32 МБ RAM
✓ N8N, SearXNG, Ollama — работают
✓ HTTPS на всех доменах через Caddy
✓ Бэкап restic + S3 по расписанию, восстановление проверено
✓ Диагностика: 106 проверок, doctor --json
```

---

## Что не входит

| Что | Почему |
|---|---|
| Мультитенантность, биллинг | вне продукта: сервер личный |
| Веб-интерфейс | текстовое меню работает по SSH, быстрее и надёжнее |
| Готовые пресеты моделей под каждого провайдера | роли берутся из `providers.d/` |

---

## Лицензия

[GNU AGPL v3](LICENSE) — свободное использование, включая коммерческое,
с условием открывать исходники изменённых версий.

---

## Ссылки

- Сайт: [l1ner.github.io/AI-Stack](https://l1ner.github.io/AI-Stack/)
- Релизы: [github.com/L1Ner/AI-Stack/releases](https://github.com/L1Ner/AI-Stack/releases)
- История изменений: [CHANGELOG.md](CHANGELOG.md)
- npm: [@l1ner/aistack](https://www.npmjs.com/package/@l1ner/aistack)
- Безопасность: [SECURITY.md](SECURITY.md)
