# Публичный релиз AI-Stack 0.12.0

Дата: 2026-12-16.

## Репозиторий

```text
https://github.com/L1Ner/AI-Stack   (public, AGPL-3.0)
```

## Что сделано перед публикацией

### 1. История переписана

`git-filter-repo` заменил во **всей истории** (593 коммита):

| Было | Стало |
|---|---|
| личный домен | `*.example.com` |
| домашний путь | `/home/user` |
| IP серверов | RFC 5737 (`203.0.113.*`) |
| чужие IP старой платформы | `198.51.100.*` |
| имена серверов | `srv-test`, `srv-prod`, `srv-jump` |
| личный email | `admin@` |

Размер `.git`: **21 МБ → 5.5 МБ**.

### 2. Удалён `docs/archive`

496 КБ старых документов и монолитный `application-stack.sh`
(400 КБ) — удалены из **всей истории** (`git filter-repo --invert-paths`).

### 3. Удалены ветки Dependabot

Они указывали на старую (непереписанную) историю и держали её доступной.

### 4. Force-push

```text
+dae7abc...aa79f47 main -> main (forced update)
```

## Проверка свежим клоном с GitHub

```text
коммитов: 591
ветки:    origin/main
размер:   7.1 МБ

личный домен        0
домашний путь       0
IP серверов         0
имена серверов      0

sk-*                0
AQVN*               0
Telegram-токены     0
```

## Первый релиз v0.12.0

Тег → GitHub Actions → подписанный релиз.

### Файлы релиза

```text
aistack.tar.gz        подписанный архив
SHA256SUMS            контрольная сумма
SHA256SUMS.minisig    подпись Ed25519 (legacy, для minisign 0.12)
```

Проверка подписи вручную:

```text
Signature and comment signature verified
Trusted comment: timestamp:1797455469file:SHA256SUMShashed
```

### Ошибка CI, которую нашли и исправили

Первый прогон упал на шаге «Сборка и подпись» с **exit code 2**.

**Причина:** `minisign -S` возвращает 2, если ключ не распознан.
Секрет `MINISIGN_SECRET_KEY` мог быть вставлен:
- одной base64-строкой без `untrusted comment:` → rc=2
- публичным ключом вместо приватного → rc=2
- с CRLF → иногда rc=2

**Исправление** в `.github/workflows/release.yml`:
- разбор трёх форматов (2 строки / base64 / CRLF)
- **ранняя проверка** ключа на шаге «Подготовить ключ подписи»
  с понятным сообщением `::error::` вместо падения на сборке

## E2E: установка по публичному URL на чистом Debian 13

```text
источник: https://github.com/L1Ner/AI-Stack/releases/latest/download
  загрузка SHA256SUMS... ok
  загрузка aistack.tar.gz... ok
  загрузка SHA256SUMS.minisig... ok
== проверка подписи ==
  ⚠ minisign не установлен — ставлю
  ✓ minisign установлен, подпись верна
== проверка контрольной суммы ==
  ✓ сумма совпадает
== установка ==
  ✓ дерево релиза цело

установлено: 0.12.0
  /opt/aistack/current → /opt/aistack/releases/0.12.0
  /usr/local/bin/aistack → /opt/aistack/current/aistack

aistack 0.12.0
```

## Что осталось сделать вручную

1. **Удалить старый приватный `L1Ner/AppStack`** — в нём осталась
   непереписанная история. Только через веб GitHub.
2. `npm login && npm publish` — пакет `aistack` готов (`package.json`, `bin/`).

## Резервные копии до переписывания

```text
/tmp/aistack-backup.git             зеркало (593 коммита)
/tmp/aistack-worker-backup.tar.gz   рабочее дерево
```
