# One-click установка AI-Stack

Дата: 2026-12-17. Версия 0.12.1.

## Команда

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/L1Ner/AI-Stack/main/install.sh)
```

Что делает: скачивает подписанный релиз с GitHub, проверяет подпись
minisign (сам ставит minisign, если нет) и SHA-256, распаковывает в
`/opt/aistack`, создаёт команду `aistack`.

## Без вопросов (облако, CI)

```bash
AISTACK_PRESET=ai \
AISTACK_DOMAIN=example.com \
AISTACK_EMAIL=admin@example.com \
AI_KEY=sk-... \
  bash <(curl -fsSL https://raw.githubusercontent.com/L1Ner/AI-Stack/main/install.sh)
```

### Профили

| Профиль | Сервисы | Что обязательно |
|---|---|---|
| `minimal` | `edge` | домен, email |
| `ai` | 11 задач | + `AI_KEY` |
| `full` | 15 задач | + S3-ключи, restic-пароль |
| `custom` | `AISTACK_SERVICES` | по фактическому набору |

**Исправлено в 0.12.1:** требования проверяются по фактическому набору
сервисов, а не по имени профиля. Раньше `minimal` требовал `AI_KEY`,
хотя Caddy он не нужен.

## npm

```bash
npm i -g aistack
sudo aistack install
```

Пакет `aistack@0.12.1` готов: `package.json`, `bin/aistack.js`
(4 файла, 16 КБ). Опубликовать:

```bash
cd ~/Documents/Projects/aistack
npm login
npm publish
```

## Проверено E2E (v0.12.1, чистый Debian 13)

```text
rc=0
  ✓ minisign установлен, подпись верна
  ✓ сумма совпадает
установлено: 0.12.1
[21:19:16] готово: packages harden edge

version: aistack 0.12.1

minimal без AI_KEY:  ✓ edge
ai без AI_KEY:       ✗ для models нужен AI_KEY
```
