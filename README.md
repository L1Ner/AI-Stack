# appstack

Инструмент для обслуживания **личного application-сервера**:
развёртывание, VPN, AI-агент, бэкапы, диагностика.

Не промышленная платформа. Один-два сервера, несколько сервисов,
несколько пользователей.

## Состояние

Ранняя разработка. Сейчас в работе: `doctor` — единая диагностика.

## Документация

Вся документация — в [`docs/`](docs/README.md).

| Документ | О чём |
|---|---|
| [architecture.md](docs/architecture.md) | структура, реестр сервисов, поставка |
| [vpn.md](docs/vpn.md) | режимы VPN, топология, маршрутизация, cover |
| [models.md](docs/models.md) | провайдеры, роли, fallback, Ollama |
| [backup.md](docs/backup.md) | таргеты, охват сервисов, шифрование |
| [doctor.md](docs/doctor.md) | группы проверок и `--fix` |
| [services-matrix.md](docs/services-matrix.md) | совместимость сервисов с подпутями |
| [decisions.md](docs/decisions.md) | журнал решений |
| [roadmap.md](docs/roadmap.md) | порядок работ |
| [github-setup.md](docs/github-setup.md) | репозиторий, ключ minisign, релиз, CI |
| [web-search.md](docs/web-search.md) | веб-поиск: провайдеры-плагины, Tavily, несколько провайдеров |
| [install/README.md](docs/../install/README.md) | установщик: правило правок, версия, долги |

## Быстрый старт (после релиза)

```bash
curl -fsSL https://get.appstack.dev | bash
appstack doctor
```

## Ручная установка из репозитория

```bash
sudo install -d -m 0755 /opt/appstack
sudo cp -a . /opt/appstack/current
sudo ln -sfn /opt/appstack/current/appstack /usr/local/bin/appstack
sudo appstack doctor
```

## Принципы

1. **API-first** — каждая функция это CLI-команда, меню лишь надстройка.
2. **Реестр сервисов** — сервисы описываются данными, а не кодом.
3. **Пользователь выбирает** — дефолты разумные, но заменяемые.
4. **Проверяем, а не доверяем** — реальные пробы, а не проверка каталогов.
5. **Безопасная поставка** — подписанные релизы.

## Безопасность

См. [SECURITY.md](SECURITY.md).

## Лицензия

[GNU AGPL-3.0](LICENSE).

Проект можно использовать, изменять и распространять. Если ты
предоставляешь доступ к нему по сети (в том числе как к сервису),
исходный код изменённой версии должен быть доступен пользователям.

Авторство сохраняется за автором; AGPL лишь определяет, что можно
делать с кодом другим.
