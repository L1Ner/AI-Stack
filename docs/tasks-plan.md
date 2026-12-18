# План оставшихся задач

Все задачи строятся по одной схеме: **снять схему → проверить ветки → применить → проверить результат**.

## memory — эмбеддинги

Схема: `memory` → `['citations', 'search']`.

```bash
openclaw config schema | jq '.properties.memory.properties.search'
```

Шаги:
1. Определить формат провайдера эмбеддингов.
2. Записать модель `bge-m3` (или Ollama).
3. Проверить: `openclaw memory status`.

## channels.telegram

Схема: `channels.telegram` → `botToken`, `apiRoot`, `accounts`, `allowFrom`, `commands`.

Шаги:
1. `channels.telegram.botToken` → SecretRef в store.
2. При RU: `channels.telegram.apiRoot` → прокси-URL.
3. Проверить: бот отвечает на `/start`.

## tgproxy — Telegram Web Proxy за Caddy (НЕ РЕАЛИЗОВАНО, удалено из реестра)

Шаги:
1. Поднять web proxy на `127.0.0.1:<порт>`.
2. Caddy-блок `tg.<домен>` → reverse_proxy.
3. Проверить: `curl -x http://127.0.0.1:<порт> https://api.telegram.org`.

## compose — Docker-сервисы

Шаги:
1. Сгенерировать compose из выбранных узлов дерева.
2. `docker compose up -d`.
3. Проверить: контейнеры `running`, healthcheck.

## backup — restic

Шаги:
1. Ключи S3 в store.
2. `restic init` (если репозитория нет).
3. Расписание через systemd-таймер.
4. Проверить: `restic snapshots`.

## verify — health-check

Шаги:
1. `systemctl is-active` для всех служб.
2. HTTP-проверки доменов.
3. `openclaw doctor`.
4. Сводка: сколько прошло, что упало.

## Общее правило

Формат конфига берём **только из живой схемы**:

```bash
openclaw config schema > /etc/aistack/schema/openclaw-<версия>.json
```

Снимок хранится по версиям — при обновлении видно, что изменилось.
