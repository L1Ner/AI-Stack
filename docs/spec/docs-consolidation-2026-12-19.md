# Спеки и документация — сведены в репо (2026-12-19)

**Решение владельца:** вариант 3 — `docs/` в публичном репо; приватное вынесено.
**Переименование:** AppStack → AI-Stack везде.

## Было: три места

| Место | Что | В git |
|---|---|---|
| `appstack/docs/spec/` | 45 файлов | ❌ `docs/` в `.gitignore` |
| `aistack-docs/` (вне репо) | те же 45 + 9 новых | ❌ |
| `appstack-spec/` (Spec Kit) | 5 спек + `.specify` + `.dsh` | ❌ |

## Стало: одно место — репо

| Путь в репо | Что |
|---|---|
| `docs/` | 93 файла: архитектура, меню, решения, `docs/spec/` (54) |
| `specs/` | 5 спек Spec Kit: 001–005 |
| `.specify/` | конституция + тулинг Spec Kit (21 файл) |
| `.dsh/` | навыки Spec Kit (9 файлов) |

## Приватное — вне репо (`aistack-private/`)

| Что | Файлов |
|---|---|
| `docs-product/` (бизнес-идеи, рынок, стратегия) | 14 |
| `interview-questions.md` | 1 |
| `docs-original/` — исходные копии до санитизации | 108 |
| `backups/`, `interview/`, `aistack-0.12.0.tgz` | — |

`.gitignore`: `docs/product/`, `docs/interview-questions.md` — только локально.
`release.sh`: исключает `docs/`, `specs/`, `.specify/`, `.dsh/` из архива.

## Санитизация перед публикацией

Убрано из `docs/` (6 файлов):

| Файл | Что убрано |
|---|---|
| `docs/spec/incident-2026-12-17.md` | фрагменты токенов, IP, пути, имена серверов |
| `docs/spec/public-release-final.md` | фрагменты токенов, имена серверов, домен |
| `docs/spec/reasoning-in-chat-main.md` | IP, имя сервера, имя владельца |
| `docs/spec/s3-blocked.md` | IP прода |
| `docs/ui-3xui-analysis.md` | IP сервера |
| `.specify/memory/constitution.md` | имена серверов |

Проверка свежего клона с GitHub: 0 совпадений по IP, токенам, chat-id,
локальным путям, личному домену и имени.

## Переименование AppStack → AI-Stack

- `.specify/memory/constitution.md` — название и 5 упоминаний
- `specs/001-aistack-revision/` — папка + `plan.md`, `spec.md`
- `specs/002-desktop-choice/spec.md`, `specs/003-roadmap-next/spec.md`
- `site/index.html`
- `docs/spec/reasoning-routerai-fix.md`, `one-click-install.md`
- `aistack-spec/` → `aistack-spec` удалён, `001-appstack-revision` → `001-aistack-revision`

Исторические упоминания оставлены осознанно: `docs/spec/rename-appstack-to-aistack.md`
(описание самого переименования) и `public-release.md` (старый приватный репо).

## Проверено

```text
audit-constitution.sh   → 10 принципов, нарушений нет
check-tasks.sh          → реестр и TASKS согласованы (23)
bash -n                 → все скрипты
свежий клон с GitHub    → docs/ 93, specs/ 5, .specify/ 21, .dsh/ 9
```
