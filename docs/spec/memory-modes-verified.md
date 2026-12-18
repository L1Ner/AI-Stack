# Режимы памяти — проверено end-to-end

Дата: 2026-12-13. Проверено не «вручную», а через `tools/test-memory-mode.sh`.

## Как тестируется

```bash
bash tools/test-memory-mode.sh 1 cloud
bash tools/test-memory-mode.sh 2 cloud+local
bash tools/test-memory-mode.sh 3 local
```

Скрипт:
1. Загружает `menu.sh` с `AISTACK_NO_MAIN=1` (без главного цикла)
2. Подменяет `ask_num`, чтобы выбрать нужный пункт
3. Вызывает `embed_mode_menu`
4. Сверяет `profile.yaml` и `openclaw.json`

## Результаты

```text
--- режим 1 (ожидаем cloud) ---
режим 1 → profile=cloud | config: openai-compatible openai/text-embedding-3-small none
  ✓ профиль верный

--- режим 2 (ожидаем cloud+local) ---
режим 2 → profile=cloud+local | config: openai-compatible openai/text-embedding-3-small ollama
  ✓ профиль верный

--- режим 3 (ожидаем local) ---
режим 3 → profile=local | config: ollama nomic-embed-text none
  ✓ профиль верный
```

Переиндексация:

```text
   пересобрать индекс сейчас? (y/n)    ✓ индекс пересобран
Memory index updated (main): 2 files indexed
gateway: active
```

## Баги, которые мешали (все исправлены)

| # | Баг | Почему не видно было раньше |
|---|---|---|
| 1 | `HERE=$(dirname "$0")` ломался при `source` | при запуске скрипта работает, при source — нет; libs не подгружались |
| 2 | `oc()` без токена | config.patch не работал без `OPENCLAW_GATEWAY_TOKEN` |
| 3 | `memory index` при живом gateway | «offline only» — нужна остановка |
| 4 | `memory.search.model` с префиксом провайдера | HTTP 404 от Timeweb |
| 5 | захардкожен `TIMEWEB_AI_KEY` | у другого провайдера другой ключ |
| 6 | слот эмбеддингов принимал чат-модели | не проверялось имя модели |

## Что теперь есть

```text
3 режима памяти, каждый пишет правильный memory.search:
  1) только облако       → provider=openai-compatible, fallback=none
  2) облако + резерв     → provider=openai-compatible, fallback=ollama
  3) только локально     → provider=ollama, model=nomic-embed-text

+ проверка, что модель — эмбеддинг (bge/embed/e5/gte/nomic)
+ endpoint и ключ берутся по id провайдера, не хардкод
+ переиндексация через offline-обёртку (стоп → index → старт)
```

## Инструменты тестирования

| Файл | Назначение |
|---|---|
| `tools/selftest.sh` | 29 проверок живого сервера |
| `tools/test-memory-mode.sh` | три режима памяти |
| `tools/menu_drive.py` | драйвер меню по приглашениям (для будущих тестов) |
| `AISTACK_NO_MAIN=1` | загрузка меню без главного цикла |
