# Computer-use и браузеры: что проверено на NL

Дата: 2026-12-16.

## Главный вывод

**GhostDesk — полноценный рабочий стол, а не «только браузер».**
Ограничение было не в GhostDesk, а в **модели без vision**.

## GhostDesk: что реально внутри

`app_list` через MCP:

```json
[{"exec":"firefox","name":"Firefox"},
 {"exec":"foot","name":"Foot"},
 {"exec":"footclient","name":"Foot Client"},
 {"exec":"foot","name":"Foot Server"},
 {"exec":"galculator","name":"Galculator"},
 {"exec":"mousepad","name":"Mousepad"}]
```

6 приложений. Проверено вживую:

```text
app_launch galculator → Launched: galculator; window appeared after 637 ms
app_running → [{"app":"galculator","focused":true,"title":"galculator"}]
```

Инструментов — 14: screen_shot, key_press, key_type, mouse_click,
mouse_double_click, mouse_drag, mouse_move, mouse_scroll, app_launch,
app_list, app_running, app_status, clipboard_get, clipboard_set.

## Корень проблемы «только скриншоты»

Модель `deepseek/deepseek-v4-flash` **не принимает изображения**:

```json
{"error":{"message":"unsupported multimodal content: image_url","code":400}}
```

Модель без `input: ["text","image"]` получает от OpenClaw текст без картинки.

**Xiaomi MiMo — принимает:**

```text
ответ: "I see a solid red rectangle... Word: Красный"
```

Поставлена главной на проде + `input: ["text","image"]` в конфиг.

## Obscura — проверена, работает

| Параметр | Значение |
|---|---|
| Версия | 0.2.9 |
| Бинарник | 81 МБ (x86_64-linux), без Chromium |
| RAM | **32 МБ** (против 722 у Steel) |
| MCP | `obscura mcp --http --port 3100` |
| Инструментов | 14 напрямую, **38 через OpenClaw** |

Инструменты: browser_navigate, browser_snapshot, browser_click,
browser_fill, browser_type, browser_press_key, browser_select_option,
browser_evaluate, browser_wait_for_function, browser_wait_for,
browser_network_requests, browser_console_messages, browser_close,
browser_markdown.

**Подключена к OpenClaw как MCP.** Проверено агентом:

```text
Запрос: «открой example.com через browser_navigate, затем browser_markdown»
Ответ: «Всё готово. Заголовок страницы: Example Domain.»
```

## Steel Browser — проверен

| Параметр | Значение |
|---|---|
| Docker | ✅ `ghcr.io/steel-dev/steel-browser` |
| Порт | 3000 (был занят GhostDesk → 3001) |
| RAM | **722 МБ** |
| API | REST: `/v1/scrape`, `/v1/screenshot`, `/v1/sessions` |
| MCP | ❌ нет |
| markdown | ❌ не поддерживается (только html) |

Работает: `/v1/health → 200`, скриншот JPEG 1920×993.

## Сравнение браузеров

| | Obscura | Steel | Встроенный `browser` |
|---|---|---|---|
| RAM | **32 МБ** | 722 МБ | средняя |
| Chromium | **нет** | есть | есть |
| API | MCP + CDP | REST | плагин |
| MCP | **✅ 38 tools** | ❌ | ❌ |
| Vision-модель | не нужна | не нужна | иногда |
| markdown | ✅ | ❌ | ✅ |

**Obscura выигрывает по всем параметрам** для нашего случая.

## E2B — не нужен

Песочница для исполнения AI-кода (`sandbox.commands.run('echo Hello')`).
Не видит экран, не кликает мышью. Не computer-use.

## Cua — VM для агентов

`Cua Spaces`: каждый десктоп = отдельная VM (macOS на Apple Silicon,
Linux, Omarchy). Multiplayer — человек и агент на одном столе.

**Это ближайший аналог «встроенного компьютера ChatGPT».** Но заточен
под macOS/Apple Silicon; на Linux-сервере — только Linux-образы.

## Hermes — второй агент

Ставится как второй агент (Docker). Даёт агенту сменный бэкенд
исполнения: local, Docker, SSH, Modal, Daytona, Vercel Sandbox.
Среда **спит в простое**. Но это терминал, не рабочий стол.

## Решения

| Что | Решение |
|---|---|
| E2B | ❌ не нужен |
| Hermes | ✅ ставим вторым агентом |
| GhostDesk | ✅ оставляем |
| Obscura | ✅ тестируем дальше, выглядит лучшей |
| Xiaomi | ✅ главная модель на проде (vision) |
| Steel | ⏸ оставить на тесте, MCP нет |
