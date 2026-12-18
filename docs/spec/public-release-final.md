# Публичный релиз AI-Stack: финальное состояние

Дата: 2026-12-17.

## Репозиторий

```text
https://github.com/L1Ner/AI-Stack   (public, AGPL-3.0)
```

## Релиз

```text
v0.12.3 — последний, подписанный
v0.12.0, v0.12.1, v0.12.2 — удалены
```

## Что в репозитории

100 файлов, 482 коммита, ~5.7 МБ.

```text
.github/workflows/release.yml   CI: сборка + подпись
LICENSE                         AGPL-3.0
README.md
SECURITY.md
VERSION                         0.12.3
aistack                         CLI
bin/                            npm-обёртка
contrib/cloud/                  cloud-init
install.sh                      установщик
install/, lib/, services.d/     код
package.json                    npm-пакет aistack@0.12.3
presets/, providers.d/, roles.d/
scripts/release.sh
tests/, tools/
```

## Чего НЕТ в публичном репо

| Что | Куда ушло |
|---|---|
| `docs/` (99 файлов) | снова в репо: `docs/`; приватное — в `aistack-private/` |
| `backups/` (бэкап прода) | `~/Documents/Projects/aistack-private/` |
| `interview/` | `~/Documents/Projects/aistack-private/` |
| `*.tgz` | `~/Documents/Projects/aistack-private/` |
| `.minisign/` | только локально, в `.gitignore` |

## Подпись

```text
Публичный ключ: RWTpzYGO9Ixh2CY2/DP6iF5HP5ksPjbOsbi2uxq+R7Cftft2mqONWIAV
Приватный:      .minisign/aistack.key (локально, не в git)
GitHub secret:  MINISIGN_SECRET_KEY (добавлен владельцем)
```

Проверка:

```text
$ minisign -Vm SHA256SUMS -p aistack.pub
Signature and comment signature verified
Trusted comment: timestamp:1797460024 file:SHA256SUMS
```

## E2E: установка с GitHub на чистый Debian 13

```text
$ bash <(curl -fsSL https://raw.githubusercontent.com/L1Ner/AI-Stack/main/install.sh)
rc=0
  ✓ minisign установлен, подпись верна
  ✓ сумма совпадает
  ✓ дерево релиза цело
установлено: 0.12.3
aistack 0.12.3
  audit:   ИТОГ: 10 принципов проверено · нарушений нет
  tasks:   ✓ реестр и TASKS согласованы (23 задач)
```

## Аудит релизного архива

```text
всего файлов: 119
docs/:        0
backups/:     0
interview/:   0
.minisign/:   0
*.tgz:        0
секреты:      чисто
```

## Аудит git-истории (свежий клон с GitHub)

```text
личный домен    0
локальные пути  0
IP серверов     0
имена серверов  0
sk-*            0
ключ (фрагмент) 0
ключ minisign   0
старый токен    0
```

## Инцидент и ротация

Подробно: `incident-2026-12-17.md`.

- `GHOSTDESK_MCP_TOKEN` из бэкапа совпадал с продом → **ротирован**
  (старый → 401, новый работает)
- ключ Timeweb из бэкапа → уже недействителен (403)
- Dependabot PR держали старую историю → `dependabot.yml` удалён,
  репозиторий пересоздан

## Что осталось

| # | Задача | Кто |
|---|---|---|
| 1 | `npm login && npm publish` | владелец (нужен доступ к npmjs.com) |
| 2 | — | — |
