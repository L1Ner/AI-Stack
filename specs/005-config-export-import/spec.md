# Экспорт и импорт конфигурации (перенос сервера)

**Дата:** 2026-12-19
**Статус:** реализовано в v0.12.8 (2026-12-19)
**Пункты карты:** R2, R3 (`003-roadmap-next`)

## Проблема

Настроить сервер можно только из TUI: кнопка «S) Сохранить» пишет
`/etc/aistack/cloud-init.yaml`. Из командной строки это сделать нельзя,
а перенести конфигурацию на другой сервер — нельзя вообще.

## Что делаем

### 1. `aistack export` — экспорт конфигурации

| Команда | Что пишет |
|---|---|
| `aistack export cloud-init` | готовый YAML cloud-init (все ответы + `runcmd`) в stdout |
| `aistack export answers` | только переменные `KEY=VALUE` (answers.env) |
| `aistack export cloud-init -o FILE` | то же в файл (0600) |

Требования:

- F1. `export` работает **без root** — только читает `/etc/aistack/*`
  и `~/.openclaw`; если данных нет — понятная ошибка, не пустой файл.
- F2. `export cloud-init` использует **тот же генератор**, что TUI
  (`st_write_cloud_init` из `lib/settings.sh`) — один код, один формат.
- F3. `export answers` печатает только `AISTACK_*` и секреты — без
  комментариев и служебных строк.
- F4. В stderr — предупреждение, что в выводе секреты открытым текстом.
- F5. Если ключей/секретов нет — предупреждение, а не молчаливый пропуск.

### 2. `aistack import` — импорт конфигурации

| Команда | Что делает |
|---|---|
| `aistack import <file>` | применить answers-файл: профиль, секреты, выбор сервисов |
| `aistack import cloud-init <file>` | вытащить `answers.env` из cloud-init YAML и применить |
| `aistack import backup` | восстановить данные из restic (обёртка над `restore`) |

Требования:

- F6. `import <file>` принимает формат `KEY=VALUE` (answers.env),
  строки `#` и пустые пропускает, кавычки снимает.
- F7. `import` пишет: `/etc/aistack/profile.yaml` (домен, email),
  `/etc/aistack/secrets.yaml` (ключи, 0600), `/etc/aistack/selected.list`.
- F8. `import` **не запускает установку** — только раскладывает конфиг.
  Установка отдельно: `aistack unattended` или `aistack menu`.
- F9. `import` на рабочем сервере (есть `secrets.yaml`) — спрашивает
  подтверждение; `--yes` — без вопросов.
- F10. `import cloud-init <file>` — YAML разбирается без pyyaml
  (python3 + простое чтение блока `content: |`).
- F11. `import backup` — вызывает существующий `restore_smart`
  (staging на рабочем, авто-применение на пустом).

### 3. Исправить `ua_write_profile`

Найдено при разборе: `ua_write_profile` пишет `email:`, а движок и
`st_profile` читают `acme_email:`. После unattended-установки email
для сертификата терялся.

- F12. `ua_write_profile` пишет `acme_email:`, а не `email:`.
- F13. Профиль не дублирует ключ `server:` (сейчас на NL два блока
  `server:` — второй затирает первый).

## Сценарий переезда (end-to-end)

```bash
# старый сервер
aistack export cloud-init -o ~/aistack-cloud-init.yaml
aistack backup                       # свежий снимок в restic

# новый сервер: cloud-init при создании VPS (или вручную)
aistack import cloud-init ~/aistack-cloud-init.yaml
aistack unattended
aistack import backup                # восстановить данные из restic
```

## Критерии приёмки

- [x] `aistack export cloud-init` печатает валидный YAML (pyyaml)
- [x] `aistack export answers` печатает только `KEY=VALUE`
- [x] `aistack export ... -o FILE` пишет файл с правами 0600
- [x] `aistack import <file>` раскладывает profile/secrets/selected
- [x] `aistack import cloud-init <file>` извлекает answers из YAML
- [x] `aistack import` на рабочем сервере спрашивает подтверждение
- [x] `aistack import backup` вызывает restore
- [x] `ua_write_profile` пишет `acme_email`
- [x] Проверено на NL: export → import → профиль совпал
