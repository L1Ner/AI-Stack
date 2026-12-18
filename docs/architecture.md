# Архитектура (актуальная)

Обновлено 2026-12-12 под фактическое состояние кода.

## 1. Три слоя

```text
Адаптеры (интерфейсы)     install/ui/menu.sh        текстовая TUI
                          (позже) Telegram-бот       поверх той же логики
        ↓ вызывает
Ядро (логика)             install/ui/engine.sh      задачи, зависимости, state
                          services.d/*.yaml         реестр сервисов
                          roles.d/*.yaml            роли сервера
                          providers.d/*.json        провайдеры моделей
                          presets/*.yaml            рекомендации
        ↓ использует
Движок (исполнение)       OpenClaw CLI (oc …)       официальные команды
                          apt / systemctl / docker / restic / ollama
```

Принцип: **интерфейс не содержит бизнес-логики**. Он читает YAML,
пишет `profile.yaml` / `secrets.yaml`, вызывает `engine.sh` и читает state.

## 2. Структура репозитория (факт)

```text
aistack/
├── install/ui/             ← рабочий интерфейс и движок
│   ├── menu.sh             меню (сервис-центричное)
│   ├── engine.sh           задачи установки
│   ├── registry.sh         чтение services.d
│   ├── providers.sh        чтение providers.d
│   ├── profile_save.sh     запись profile.yaml
│   ├── keys.sh             secrets.yaml
│   ├── wizard.sh           whiptail-вариант (не основной)
│   ├── frame.sh            полноэкранный TUI (заморожен)
│   ├── gum_ui.sh           gum-вариант (линейный)
│   └── boot.sh, prototype.sh, profile.sh
├── services.d/             19 записей реестра
├── roles.d/                4 роли (VPN, агент, служебные, доп.)
├── providers.d/            7 провайдеров
├── presets/                рекомендованные модели
├── i18n/                   ru.yaml, en.yaml
├── tools/                  embed-check, net-check, os-report
├── docs/                   документация
│   └── archive/            устаревшие документы
├── lib/                    core.sh, doctor.sh, self.sh  ← будущее ядро CLI
├── modules.d/              ПУСТ — запланированная архитектура модулей
├── aistack                точка входа CLI (100 строк, пока не задействована)
├── install.sh              bootstrap с проверкой minisign
└── scripts/                release, подпись
```

## 3. Реестр сервисов — ключевая абстракция

Код не содержит `if service == ghostdesk`. Всё описывается YAML.

```yaml
# services.d/n8n.yaml
id: n8n
kind: service              # base | service | config | action
name: N8N (автоматизация)
group: ai                  # vpn | ai | other
deps: [docker, compose]
ports: [5678]
minutes: 5
check: "docker ps --format '{{.Names}}' | grep -q n8n"
```

Поля, которые используются интерфейсом:

| Поле | Назначение |
|---|---|
| `kind` | `base` — фундамент, `service` — выбор пользователя, `config` — настройка родителя, `action` — действие |
| `group` | категория в списке: VPN / AI / Дополнительные |
| `parent` | привязка config-сервиса к сервису |
| `deps` | порядок установки |
| `requires` | обязательный параметр: без него задача ждёт |
| `needs` | работает без параметра, но не отвечает |
| `ports` | проверка занятости |
| `check` | команда проверки «работает / нет» |
| `questions` | вопросы настройки |
| `relations` | связи: `mcp`, `depends`, `uses`, `exclusive` |
| `variant_of` / `variant_name` | варианты реализации (VPN) |
| `sandbox` | для OpenClaw: инструменты в Docker |
| `web` | публикация: `mode: subdomain`, `host` |

## 4. Задачи движка (18)

```text
base:     packages, upgrade, harden, edge, docker, compose
services: openclaw, wpp, ollama, ghostdesk, n8n
config:   models, memory, channels, mcp-ghostdesk, backup
actions:  restore, verify
```

Фундамент ставится всегда. Остальное — по выбору пользователя.

## 5. State и файлы

```text
/etc/aistack/profile.yaml      выбранные сервисы, домены, модели
/etc/aistack/secrets.yaml      ключи (0600)
/etc/aistack/providers.yaml    свои провайдеры
/etc/aistack/web.yaml          карта «сервис → домен»
/etc/aistack/manifests/        опись пакетов
/tmp/aistack-engine/           selected, queue, progress, status, engine.log
```

## 6. Запуск установки

```bash
setsid bash engine.sh > engine.log 2>&1 < /dev/null &
```

Не зависит от SSH-сессии. Защита от второго запуска — `flock`.

## 7. Планы (не реализовано)

| Что | Статус |
|---|---|
| `aistack` как CLI-точка входа | есть файл, UI не использует |
| `lib/*.sh` как ядро | есть `core/doctor/self`, не связаны с UI |
| `modules.d/` | пуст, архитектура в планах |
| Telegram-бот | после стабилизации текстового меню |
