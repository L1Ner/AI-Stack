# Переименование: appstack → AI-Stack

Дата: 2026-12-16. Версия 0.12.0. Пользователей нет — переименование безболезненно.

## Что изменилось

| Было | Стало |
|---|---|
| проект `appstack` | **AI-Stack** |
| команда `appstack` | **`aistack`** |
| `/opt/appstack` | `/opt/aistack` |
| `/etc/appstack` | `/etc/aistack` |
| `/usr/local/bin/appstack` | `/usr/local/bin/aistack` |
| переменные `APPSTACK_*` | `AISTACK_*` |
| npm-пакет | `aistack` (свободен) |
| архив релиза | `aistack.tar.gz` |

## Масштаб

```text
123 файла изменено
955 вставок · 919 удалений
106 файлов содержали «appstack»
```

## npm-пакет

`npm/aistack` — **свободен** (404).

Сделан тонкий пакет-обёртка:

```bash
npm i -g aistack     # ставит команду aistack
npx aistack install  # скачивает и запускает install.sh
```

Структура:

```json
{
  "name": "aistack",
  "bin": { "aistack": "bin/aistack.js" },
  "license": "AGPL-3.0-or-later"
}
```

**Почему обёртка, а не полный пакет:** AI-Stack — bash-скрипты для сервера,
не JS-библиотека. npm-пакет только доставляет команду.

## Проверено после переименования

### Чистый Debian 13 (контейнер)

```text
version: aistack 0.12.0
audit:   ИТОГ: 10 принципов проверено · нарушений нет
tasks:   ✓ реестр и TASKS согласованы (23 задач)

unattended: rc=0
done: packages harden edge
```

### NL (srv-test)

```text
aistack version → aistack 0.12.0
services        → 5 работают
audit           → нарушений нет
данные          → /etc/appstack перенесён в /etc/aistack
```

### Прод (srv-prod)

```text
aistack version → aistack 0.12.0
services        → 4 работают
doctor          → 44 проверки
```

## Миграция данных

Старые каталоги **не удалены** — оставлены для отката:

```text
/opt/appstack   (старый релиз)
/etc/appstack   (старые данные, скопированы в /etc/aistack)
/usr/local/bin/appstack (старый симлинк)
```

Удалить после проверки:

```bash
rm -rf /opt/appstack /etc/appstack /usr/local/bin/appstack
```

## Что осталось

| # | Задача |
|---|---|
| 1 | Создать репозиторий `github.com/L1Ner/AI-Stack` |
| 2 | `npm publish` (нужен аккаунт npm) |
| 3 | Удалить старые каталоги на серверах |
| 4 | Проверить `install.sh` с реального GitHub URL |
