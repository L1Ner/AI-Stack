# Проверка доступности хостов перед установкой (R7)

**Дата:** 2026-12-19
**Статус:** реализовано в v0.12.11 (2026-12-19)
**Пункт карты:** R7 (`003-roadmap-next`)

## Проблема

Установка падает на середине, если с сервера недоступен нужный хост:
API провайдера моделей, репозитории пакетов, S3 для бэкапа, Telegram.
Пользователь узнаёт об этом после 10 минут установки.

Сейчас есть только точечные проверки:
- `s3_probe` в меню (TCP 443 до endpoint) — при вводе S3
- `diag_net` в диагностике — 3 хоста (npm, telegram, github)
- `curl` к каталогу моделей провайдера в `ua_apply_provider`

Нет единой проверки **критичного минимума** до старта установки.

## Что делаем

### 1. `aistack preflight` — проверка хостов

```bash
aistack preflight                 # проверить всё, что нужно для текущей конфигурации
aistack preflight --profile ai    # проверить хосты для профиля ai
aistack preflight --provider routerai
aistack preflight --s3 https://s3.twcstorage.ru
aistack preflight --json
```

Проверяет **критичный минимум** (не все хосты):

| Что | Хост | Зачем | Обязателен |
|---|---|---|---|
| Репозитории пакетов | `deb.debian.org` / `archive.ubuntu.com` | apt install | если ставим пакеты |
| GitHub | `github.com`, `raw.githubusercontent.com` | install.sh, релизы | всегда |
| Провайдер моделей | `api.routerai.ru` / `api.timeweb.ai` / … | LLM | если `models` |
| Telegram | `api.telegram.org` | канал | если `channels` |
| S3 | endpoint из конфига | бэкап | если `backup` |
| Docker Hub | `registry-1.docker.io` | docker pull | если `docker` |

### 2. Метод проверки

- DNS: `getent hosts <host>` (или python socket)
- TCP 443: `timeout 8 bash -c "cat < /dev/null > /dev/tcp/<host>/443"`
- Для провайдера — HTTP `GET /models` с кодом 200/401/403 (401 = хост жив)
- Таймаут на каждый хост — 8 сек, параллельно не обязательно

### 3. Где встраивается

- F1. `aistack preflight` — отдельная команда
- F2. **Перед запуском установки** из меню (`menu_service` → install):
  быстрая проверка критичных хостов, при провале — предупреждение
  с вопросом «всё равно продолжить?»
- F3. **В `install.sh`** после распаковки, перед unattended:
  проверка GitHub/apt; при провале — понятная ошибка
- F4. **В `unattended`**: перед `ua_run` — проверка хостов по
  `AISTACK_SERVICES`/`AISTACK_PROVIDER`
- F5. `aistack preflight --json` — машиночитаемо (для скриптов)

### 4. Поведение

- Все хосты доступны → `✓` и код 0
- Часть недоступна → `✗` с подсказкой, код 1
- Предупреждение не блокирует установку, если пользователь подтвердил
  (кроме `install.sh`: там при недоступности GitHub установка невозможна)

## Критерии приёмки

- [x] `aistack preflight` проверяет хосты и печатает таблицу
- [x] `aistack preflight --json` — валидный JSON
- [x] `aistack preflight --provider routerai` — проверяет API провайдера
- [x] `aistack preflight --s3 <endpoint>` — проверяет S3
- [x] Проверка встроена перед установкой из меню
- [x] Проверка встроена в unattended
- [x] Проверено на NL: таблица с реальными результатами
