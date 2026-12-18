# Кандидаты ПО: VPN-панели и рабочие столы агента

Дата: 2026-12-16. Изучены 6 репозиториев.

## 1. VPN-панель: LucX-UI

`github.com/AlexeyLCP/lucx-ui` — форк 3x-ui (Xray), синхронизирован с upstream v3.8.5.

| Параметр | Значение |
|---|---|
| Лицензия | **PolyForm Noncommercial 1.0.0** — только личное/некоммерческое |
| Установка | `bash <(curl ...install.sh)` или Docker |
| Порт по умолчанию | **2053** |
| База | SQLite или PostgreSQL |
| Фронтенд | React 19 + Ant Design 6 |

### Что даёт сверх 3x-ui

| Возможность | Зачем нам |
|---|---|
| **AmneziaWG** (kernel + родной, до AWG 3.1) | обфускация под WireGuard |
| **Импорт существующего AWG** | не терять конфиги при миграции |
| **TrustTunnel** (AdGuard VPN) | трафик неотличим от HTTPS |
| **AnyTLS** | прячет TLS-in-TLS фингерпринт |
| **olcRTC** | TCP-over-WebRTC через легальную видеокомнату, **порты наружу не нужны** |
| Расширенные подписки | Clash Meta, Amnezia `vpn://`, Happ |
| RoscomVPN geo | geodata для маршрутизации |

### Что важно для AI-Stack

1. **Лицензия некоммерческая** — для личного сервера подходит, для продажи нет.
2. **Docker-вариант есть** — вписывается в нашу модель.
3. **Порт 2053** — можно отдать поддоменом через Caddy.
4. **olcRTC и TrustTunnel** — прямо решают задачу «сервер не выглядит как VPN».

**Вердикт:** подходит как одна из реализаций VPN. Особенно из-за
TrustTunnel/AnyTLS/olcRTC — маскировка под обычный HTTPS.

---

## 2-5. Рабочие столы агента

### 2. Cua (trycua/cua)

`github.com/trycua/cua` — песочницы и VM для computer-use агентов.

| Что | Детали |
|---|---|
| Компоненты | Cua Driver, Lume (VM), CUA-S1 (модели), Cua Bench |
| Платформы VM | macOS (Apple Silicon), Linux, Omarchy |
| Где работает | локально, свой cloud (AWS/GCP/Modal) |
| Установка | `cua` CLI + SDK |

**Для AI-Stack:** тяжёлый, заточен под macOS VM. На Linux-сервере
интересна только Linux-часть. **Проверить:** можно ли поднять
Linux-песочницу в Docker на нашем сервере.

### 3. agent-browser (vercel-labs)

`github.com/vercel-labs/agent-browser` — Rust-CLI для браузера агентом.

| Что | Детали |
|---|---|
| Лицензия | Apache-2.0 |
| Установка | `npm i -g agent-browser` + `agent-browser install` |
| Принцип | `snapshot` → дерево доступности с ref `@e1` → действие → снова snapshot |
| Браузер | Chrome for Testing (скачивается) |
| Linux | `agent-browser install --with-deps` |

**Для AI-Stack:** **самый простой вариант.** Один npm-пакет, ставится
как плагин к агенту. Не нужен контейнер, не нужен VNC. Агент управляет
браузером через shell-команды.

**Это прямой конкурент встроенному плагину `browser` в OpenClaw.**

### 4. Obscura (h4ckf0r0day/obscura)

`github.com/h4ckf0r0day/obscura` — headless-браузер на Rust без Chromium.

| Что | Детали |
|---|---|
| Подход | **нативный рендеринг без процесса Chromium** |
| Совместимость | протокол для Puppeteer и Playwright |
| Прокси | SOCKS5 и HTTP(S) |
| Возможности | скриншоты, screencast, PDF |
| Stealth | заявлена |

**Для AI-Stack:** лёгкий (нет Chromium = меньше памяти). Но
совместимость «варьируется» — надо тестировать с нашим агентом.

### 5. Steel Browser (steel-dev/steel-browser)

`github.com/steel-dev/steel-browser` — browser API для агентов.

| Что | Детали |
|---|---|
| Лицензия | Apache-2.0 |
| Docker | **есть готовый образ** (API + UI) |
| Порт | **3000** |
| API | Swagger на `/documentation` |
| Возможности | прокси-цепочки, расширения Chrome, markdown/скриншоты/PDF |

**Для AI-Stack:** **лучший баланс.** Готовый Docker-образ, REST API,
порт 3000 — как GhostDesk. Агент ходит по HTTP API вместо VNC.
Публичный beta, но архитектурно идеально вписывается.

---

## 6. OpenJarvis (open-jarvis/OpenJarvis)

`github.com/open-jarvis/OpenJarvis` — Stanford, «Personal AI, On Personal Devices».

| Что | Детали |
|---|---|
| Лицензия | Apache-2.0 |
| Python | ≥3.11 |
| Установка | installer + `jarvis` |
| Интерфейс | CLI + `jarvis gui` (Node 22+, локальный API + браузер) |
| Пресеты | morning-digest, deep-research, code-assistant, scheduled-monitor, chat-simple |
| OAuth | `jarvis connect gdrive` — один OAuth на Gmail/Calendar/Tasks |
| Свой doctor | `jarvis doctor` |

### Что важно

1. **Ставится нативно** (Python), не Docker — как OpenClaw.
2. **Есть `jarvis doctor`** — не дублировать.
3. **Пресеты** — готовые сценарии, можно показывать в меню.
4. **`jarvis gui`** — свой веб-интерфейс на Node 22+.

**Для AI-Stack:** это **полноценный второй агент**, как OpenClaw.
Не рабочий стол, а именно агент. Ставится рядом, настройки свои.

---

## Сводка: что куда

| Продукт | Категория | Как встраивается |
|---|---|---|
| **LucX-UI** | VPN-панель | Docker, порт 2053, поддомен |
| **Steel Browser** | рабочий стол | Docker, порт 3000, REST API |
| **agent-browser** | рабочий стол | npm-пакет, без контейнера |
| **Obscura** | рабочий стол | бинарник, лёгкий |
| **Cua** | рабочий стол | тяжёлый, нужен тест |
| **OpenJarvis** | агент | нативно, Python |

## Рекомендация по вариантам

### VPN — три варианта на выбор

| Вариант | Для кого |
|---|---|
| **Tailscale** | просто доступ к серверу, ноль настройки |
| **LucX-UI** | полноценный VPN с маскировкой (TrustTunnel, AnyTLS, olcRTC) |
| **WireGuard вручную** | минимум, без панели |

### Рабочий стол — четыре варианта

| Вариант | Вес | API |
|---|---|---|
| **agent-browser** | лёгкий | CLI |
| **Obscura** | лёгкий | Puppeteer/Playwright |
| **Steel Browser** | средний | REST + Docker |
| **GhostDesk** | тяжёлый | VNC + MCP |

### Агенты — три варианта

| Агент | Установка |
|---|---|
| **OpenClaw** | нативно, ✅ работает |
| **Hermes Agent** | Docker, compose готов |
| **OpenJarvis** | нативно, Python |

## Что проверить на сервере

| # | Что |
|---|---|
| 1 | Steel Browser: контейнер, порт 3000, API отвечает |
| 2 | agent-browser: npm + Chrome, snapshot работает |
| 3 | LucX-UI: Docker, порт 2053, поддомен через Caddy |
| 4 | OpenJarvis: установка, `jarvis doctor` |
| 5 | Obscura: совместимость с Playwright |
| 6 | Cua: Linux-песочница в Docker |
