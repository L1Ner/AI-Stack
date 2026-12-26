# История изменений AI-Stack

Формат: [Keep a Changelog](https://keepachangelog.com/ru/1.1.0/),
версии — [SemVer](https://semver.org/lang/ru/).

## [0.12.77] — 2026-12-26

### Безопасность
- Caddy admin API переведён на unix-сокет `/run/caddy/admin.sock`
  (каталог `/run/caddy` 0700, владелец caddy) — пользователь openclaw
  больше не может вызвать `POST /stop` и остановить Caddy.
- systemd drop-in `caddy.service.d/10-admin-socket.conf` с `ExecReload`
  через unix-сокет; `systemctl reload caddy` продолжает работать.
- Генерация Caddyfile в `engine.sh`/`menu.sh` всегда добавляет
  `admin unix//run/caddy/admin.sock` в глобальный блок.

## [0.12.76] — 2026-12-24

### Изменено
- `qwen/qwen3.8-flash` → `deepseek/deepseek-v4.1-flash-1214` в пресетах и
  настройках AI-Stack: `providers.d/routerai.json` (роль utility и recommended),
  `lib/oc-tuning.sh` (TTS summary model), `engine.sh` (модель Hermes),
  пример в меню, README.

## [0.12.75] — 2026-12-24

### Изменено
- `models cache-rank`: новая политика квантования **`no-fp4`** и теперь она
  **по умолчанию** — исключаются 4-битные провайдеры (`fp4`, `mxfp4`, `nvfp4`,
  `int4`), разрешены `fp8`/`bf16`/`fp16`/`fp32` и `unknown`/`none`.
  `prefer` (4-битные только если нет fp8+) и `strict` (только fp8+) остались
  опциональными.

## [0.12.74] — 2026-12-24

### Добавлено
- `aistack versions --fix` и авто-штамп `meta.lastTouchedVersion` после
  `openclaw update` в меню: OpenClaw обновляет поле только при записи конфига
  новым CLI, иначе doctor показывает «версии расходятся» (CLI/gateway новые,
  конфиг — старый). Теперь версия конфига синхронизируется автоматически.

## [0.12.73] — 2026-12-24

### Исправлено
- `aistack services`: в список добавлен `ws-scrcpy` (kind=systemd, данные
  `/opt/ws-scrcpy`), теперь работают `aistack ws-scrcpy start|stop|autostart|status`.

## [0.12.72] — 2026-12-24

### Добавлено
- Сервис **`ws-scrcpy`** (`services.d/ws-scrcpy.yaml`, задача в `engine.sh`):
  веб-просмотр Android (веб-клиент scrcpy) на `127.0.0.1:8000`.
  Установка: Node/npm, клон и сборка ws-scrcpy (с патчем «proxy over adb»),
  конфиг, systemd-юнит `ws-scrcpy.service`, `adb connect 127.0.0.1:5555`.
  Доступ: SSH-туннель (`ssh -N -L 8000:127.0.0.1:8000 root@сервер`) или
  Caddy (`web.yaml`: `android: <домен>` + `ANDROID_WEB_PASSWORD`; в `caddy_sync`
  добавлен алиас `ws-scrcpy`).

## [0.12.71] — 2026-12-24

### Исправлено
- **lmkd-цикл на ядре 7.0** (Android 15): `lmkd` зацикливался на
  `epoll_wait failed (errno=22)` (PSI-монитор) → system_server вис на
  `LmkdConnection.waitForConnection` → Watchdog kill. Обход: отключить PSI
  (`persist.device_config.lmkd_native.use_psi=false`). Теперь
  `aistack android restart` и установка Redroid (`engine.sh`) выставляют это
  свойство автоматически (применяется после перезапуска Android).

## [0.12.70] — 2026-12-24

### Добавлено
- `aistack android restart` — перезапуск контейнера Redroid с ожиданием
  `sys.boot_completed=1` (до 120 с) и `adb connect`.
- `aistack android agent-access on|off|status` — доступ пользователю `openclaw`
  (агенту) к статусу/перезапуску Redroid через узкий sudo-враппер
  `/usr/local/sbin/aistack-redroid` (`status|restart`, NOPASSWD).
  Не требует добавления openclaw в группу `docker`.
- `engine.sh`: доступ настраивается автоматически после установки Redroid.

## [0.12.69] — 2026-12-24

### Исправлено
- `routerai-ignore.txt`: комментарии (`# …`) теперь отбрасываются до разбиения
  по пробелам/запятым (раньше слова комментария попадали в `provider.ignore`).

## [0.12.68] — 2026-12-24

### Добавлено
- `models cache-rank --ignore <p1,p2>` (и файл `/etc/aistack/routerai-ignore.txt`):
  исключённые провайдеры не попадают в `order` и пишутся в `provider.ignore`
  (RouterAI не будет к ним откатываться даже при сбое).
  На проде исключён `byteplus` — по бенчмарку (38 задач) он в 2.6× дороже
  modelrun при том же качестве.

## [0.12.67] — 2026-12-24

### Добавлено
- Учёт **квантования весов** провайдеров (`quantization` из `/endpoints`):
  колонка `quant` в `models cache-rank` и флаг `--quant-policy`:
  - `any` — не учитывать (по умолчанию);
  - `prefer` — не выбирать fp4/mxfp4, если есть fp8/bf16/fp16;
  - `strict` — только fp8/bf16/fp16.

## [0.12.66] — 2026-12-24

### Изменено
- `models cache-rank` (без явного списка моделей) теперь берёт модели **из каталога
  провайдера `routerai`** (`models.providers.routerai.models[]`), а не только из
  `agents.defaults.models`/ролей — выбор дешёвого провайдера работает для всех
  моделей роутера (deepseek, xiaomi, qwen, claude, gemini и т.д.).

## [0.12.65] — 2026-12-24

### Изменено
- `cache-rank`: `--min-interval` по умолчанию **3 дня** (было 7);
  добавлен payback-критерий (`--payback-days 7`): primary не меняется, если
  экономия не окупает холодный старт кэша нового провайдера
  (`cold = токены/час × (prompt − cache_read)`, `payback = cold / экономия_в_день`).
  В статистику `oc_usage.py json` добавлены `tokens` по моделям.

## [0.12.64] — 2026-12-24

### Добавлено
- Защита от «перепрыгиваний» провайдеров (кэш у каждого провайдера свой):
  - `cache-rank --min-interval N` (по умолчанию 7 дн) — primary (order[0])
    не меняется чаще, чем раз в N дней, даже если новый дешевле >10%;
  - `--pin <provider>` — жёстко закрепить primary, автотюн только переставляет fallback;
  - состояние автотюна `/var/lib/aistack/cache-tune-state.json`
    (`primary`, `changed_at`, `history`) + показ в `models cache-tune status`.

## [0.12.63] — 2026-12-24

### Исправлено
- `models cache-rank --apply` пишет маршрут **нативно** в
  `agents.defaults.models["routerai/…"].params.extra_body.provider`
  (OpenClaw мержит `extra_body` в тело запроса — проверено: цена запроса
  упала с $0.002896 у byteplus до $0.000487 у modelrun).
  Ключ `params.provider` OpenClaw игнорирует — он теперь удаляется.
- `models routing` (прокси 127.0.0.1:8099) остаётся опциональным fallback.

## [0.12.62] — 2026-12-24

### Исправлено
- `models cache-rank`: после добавления hit/measured в строки рейтинга цикл
  распаковки `rows` падал (ValueError) — не печатались `ORDER`/`NOTE` и
  `--apply` не записывал маршруты.

## [0.12.61] — 2026-12-24

### Добавлено
- `aistack models routing on|off|status` — локальный прокси маршрутизации RouterAI
  (`lib/routerai_proxy.py`, 127.0.0.1:8099): OpenClaw в managed-режиме
  **не передаёт** `params.provider` в тело запроса (проверено), поэтому
  `models.providers.routerai.baseUrl` переключается на прокси, а он добавляет
  `"provider": {"order": [...], "allow_fallbacks": true}` для моделей из
  `/etc/aistack/routerai-routing.json` и стримит ответ (SSE).
- `cache-rank --apply` пишет маршруты в `/etc/aistack/routerai-routing.json`
  (прокси читает файл по mtime, без перезапуска).

## [0.12.60] — 2026-12-24

### Добавлено
- `aistack models cache-providers [--days 7] [--sample 60] [--json]` —
  hit rate кэша **по каждому провайдеру RouterAI**: берёт `responseId` из
  сессий OpenClaw (JSONL + SQLite `transcript_events`) и запрашивает
  `/api/v1/generation?id=…` (`provider`, `input_cached_tokens`).
  Результаты кэшируются инкрементально (`/var/lib/aistack/provider-cache-stats.json`).
- `cache-rank` использует измеренный hit rate провайдера (если есть), иначе —
  hit rate модели из статистики OpenClaw: `eff = hit*(cache_read) +
  (1-hit)*prompt + out_ratio*completion`. Флаг `--no-provider-stats` отключает.

## [0.12.59] — 2026-12-24

### Добавлено
- `aistack models cache-stats [--days 7] [--agent main] [--json]` — статистика
  OpenClaw по кэшу промптов из БД агентов (`session_usage_models`):
  hit rate, input/cacheRead/output, стоимость — по периодам, агентам, моделям.
- `aistack models cache-rank` теперь использует **реальный hit rate и out/in**
  из статистики OpenClaw (`lib/oc_usage.py`), а не фиксированные 98%;
  формула `eff = hit*cache_read + (1-hit)*prompt + out_ratio*completion`.
  Добавлены: `--days`, `--top` (по умолчанию 4), `--include-tiers`
  (исключает `/flex` и `/priority`), sticky-приоритет (`--min-save 0.10`,
  `--no-sticky`) — первый провайдер не меняется, пока новый не дешевле >10%
  (смена провайдера сбрасывает кэш).
- `aistack models cache-tune on|off|status|run` — ежедневный systemd-таймер
  (04:15) автотюна порядка провайдеров по кэшу.

## [0.12.58] — 2026-12-24

### Добавлено
- `aistack models cache-rank [--cache-hit 0.98] [--top 5] [--apply] [routerai/<model> ...]`
  — рейтинг провайдеров RouterAI по **эффективной цене входа с учётом кэша**
  (`eff = hit*input_cache_read + (1-hit)*prompt`), фильтр по поддержке `tools`.
  С `--apply` прописывает `agents.defaults.models["routerai/…"].params.provider.order`.

## [0.12.57] — 2026-12-24

### Исправлено
- `aistack android`: все вызовы `adb shell`/`install`/`screencap` теперь с
  `< /dev/null` — раньше adb съедал stdin, и вызов из скрипта (heredoc)
  обрывался после первой команды.

## [0.12.56] — 2026-12-24

### Добавлено
- **Автоматизация Redroid на сервере**:
  - `engine.sh`: адаптивный binder — на новых ядрах (binderfs, напр. 7.x)
    устройства `/dev/binder*` не нужны (Android монтирует binderfs сам);
    на старых (6.x) — `binder_linux` + bind-mount;
  - сервис `mcp-android` (`services.d/mcp-android.yaml`): регистрирует
    `mcp.servers.android` (npx `@mobilenext/mobile-mcp`) в OpenClaw;
  - новый CLI `aistack android`:
    `install <файл|url>` (APK/XAPK, url скачивается), `apps`, `launch`,
    `screenshot`, `adb …`, статус.

## [0.12.55] — 2026-12-23

### Добавлено
- Веб-просмотр Android (ws-scrcpy) за Caddy: `android.nl.l1n.ru` →
  `127.0.0.1:8000` с basic-auth (`ANDROID_WEB_PASSWORD` в secrets.yaml).
  В `caddy_sync` добавлен сервис `android` (порт 8000) и адаптивная директива
  basic-auth: `basic_auth` для Caddy ≥ 2.8, `basicauth` для старых (2.6).

## [0.12.54] — 2026-12-23

### Изменено
- **Redroid**: сервис переведён на `erstt/redroid:15.0.0_ndk_litegapps_AVD`
  (Android 15 + NDK-трансляция ARM + LiteGapps: Play Store и GMS).
  Причины: официальный Android 16 падает в surfaceflinger
  (`output buffer not gpu writeable`), а `teddynight/redroid16` не содержит
  libndk_translation — arm64-приложения (напр. «Мой Билайн») не запускаются.
  В образе erstt нет симлинка `libnb.so` → движок кладёт копию
  `libndk_translation.so` в `/opt/redroid/libnb.so` и монтирует её в контейнер.
  Проверено: Android 15, boot_completed=1, Play Store + GMS, приложение
  «Мой Билайн» (`ru.beeline.services`, arm64) запускается.

## [0.12.53] — 2026-12-23

### Добавлено
- **Redroid (Android 16) — новый рабочий стол агента** как сервис реестра:
  `services.d/redroid.yaml`, задача `redroid` в движке, `aistack services`
  показывает/останавливает/запускает `redroid`.
  Установка: `modprobe binder_linux/loop/dm_mod/ext4`, udev-права на binder,
  `/system/apex` на диске (обход overlayfs), образ `teddynight/redroid16:latest`
  (патч Android 16 для surfaceflinger, без него — `output buffer not gpu writeable`),
  ADB на `127.0.0.1:5555`.

## [0.12.52] — 2026-12-23

### Добавлено
- **Топология Chrome-расширения в настройках OpenClaw**:
  - группа `browser` в «Настройки OpenClaw» (`aistack tuning` / меню): 
    `gateway.nodes.browser.mode` (off/auto/manual), `.node`, `browser.enabled`,
    `browser.extensionRelay.allowLegacyAuth`; в экране группы — пункт `S`
    (статус топологии + pairing-строка);
  - вопрос `browser_topology` в разделе «Браузер агента» (настройки установки):
    browser-node / direct-remote / local.

## [0.12.51] — 2026-12-23

### Исправлено
- `doctor`: проверки reasoning/контекста/SecretRef/MCP-env читали
  захардкоженный `/home/openclaw/.openclaw/openclaw.json` — на Mac (remote)
  из-за этого ложно срабатывало `reasoningDefault не задан`. Теперь
  используется `oc_json_path`/`oc_state`. Mac: `29 проверок · 0 ошибок ·
  0 предупреждений`.

## [0.12.50] — 2026-12-23

### Исправлено
- `aistack browser pair direct <origin>`: диспетчер передаёт origin в `bm_pair`
  (раньше второй аргумент терялся, и на сервере команда просила origin повторно).

## [0.12.49] — 2026-12-23

### Добавлено
- **Настройка топологии Chrome-расширения в AI-Stack**:
  - `aistack browser pair [node|direct|local]` — pairing-строка
    (node — browser-node: Chrome → локальный relay Mac → нода → gateway;
    direct — Chrome → gateway напрямую; local — локальный gateway).
    Строка генерируется только в правильном контексте: browser-node — на
    remote-клиенте (Mac), direct-remote — на gateway (серверный relay-токен).
  - `aistack browser topology [status|node [нода]|direct]` — на gateway
    настраивает `gateway.nodes.browser.mode` (auto/manual/off).
  - меню «рабочие окружения» → пункт 5: статус топологии + pairing-строка/подсказки.

## [0.12.48] — 2026-12-23

### Добавлено
- `doctor` (CORE): проверка `SECURITY WARNING` от OpenClaw — если Node.js
  ниже рекомендуемого патч-уровня, выводится предупреждение с версией и
  подсказкой обновить Node.

### Прод
- Node.js обновлён 24.22.1 → 24.24.0 (LTS, sha256 сверен) в
  `/opt/openclaw/tools/node-v24.24.0`; symlink `tools/node` переведён на него;
  `openclaw-gateway.service` и `/usr/local/bin/openclaw` используют
  `/opt/openclaw/tools/node/bin/node` (без привязки к версии); gateway
  перезапущен.

## [0.12.47] — 2026-12-23

### Исправлено
- `doctor` на remote-клиенте (Mac, `gateway.mode=remote`) больше не ругается
  серверными проверками: пропускаются роли моделей (chat/utility/vision),
  память/эмбеддинги, edge/сертификаты и пакет `rclone`. Было 8 предупреждений —
  осталось 2 (оба снимаются `aistack reasoning quiet`).

## [0.12.46] — 2026-12-23

### Исправлено
- `aistack versions` / `doctor`: учитывают префикс-установку OpenClaw
  `/opt/openclaw/tools/node-*/lib/node_modules/openclaw`. Раньше вторая копия
  (старая 2026.12.7 после автообновления через веб-интерфейс в
  `~/.openclaw/git-install`) не показывалась, и рассинхрон версий не был виден.
- На проде: старые обёртки `/opt/openclaw/bin/openclaw` и
  `/opt/openclaw/tools/node/bin/openclaw` переведены на актуальный
  `/usr/local/bin/openclaw`; устаревший пакет 2026.12.7 переименован в
  `openclaw.bak-0.12.7` (node из `/opt/openclaw` оставлен — его использует
  gateway).

## [0.12.45] — 2026-12-23

### Исправлено
- bash 3.2 (`set -u`): пустой массив `args[@]` больше не роняет
  `aistack reasoning quiet|off|on|stream`, `models reasoning`, `provider remove`
  и HTTP-хелпер (`${args[@]+"${args[@]}"}`).

## [0.12.44] — 2026-12-23

### Исправлено
- `aistack-doctor.service`: добавлен `SuccessExitStatus=0 2` — `doctor --notify`
  возвращает 2 при «только предупреждениях», и systemd считал юнит упавшим.
- `doctor` (CORE): на remote-клиенте (Mac, `gateway.mode=remote`) больше не
  ругается «openclaw-gateway не найден» — выводит
  «remote-клиент: локальный gateway не требуется»; версия конфига читается
  через `oc_json_path` (раньше был захардкожен Linux-путь).
- `doctor` (MCP): токен для HTTP-проверки берётся из актуального
  `~/.openclaw/gateway.systemd.env` (старый `/etc/openclaw-gateway.env`
  содержал устаревший токен → ложный 401); OAuth-серверы (weeek) пропускаются.

### Добавлено
- `aistack models reset-pins [agent|--all]` — сброс закреплённых
  пользователем моделей сессий (`modelOverrideSource=user`).
- `aistack models catalogs clean [--all]` — удаление устаревших кэшей каталогов.

## [0.12.43] — 2026-12-23

### Исправлено
- `aistack versions` / `doctor`: теперь видят **app-managed CLI** —
  установку из бандла приложения в `~/.openclaw/tools/node-*/lib/node_modules/openclaw`
  (её ставит `OpenClaw.app/Contents/Resources/install-cli.sh --prefix ~/.openclaw`).
  Раньше показывалась только копия app runtime, хотя `openclaw` в PATH уже был.
  На Mac: `копий OpenClaw: 2, версия одна (2026.12.18)`.

## [0.12.42] — 2026-12-23

### Исправлено
- `engine.sh` (бэкап): при stale-lock в restic-репозитории (например, после
  прерванного запуска) `restic check` и `restic forget` теперь автоматически
  снимают lock (`restic unlock`) и повторяются — раньше бэкап завершался
  с «⚠ restic check вернул предупреждения» и «⚠ retention не применён».
- `lib/browser-mode.sh`: убран текст про «взаимоисключающие» окружения;
  `aistack browser ghostdesk` больше не выключает встроенный браузер.

## [0.12.41] — 2026-12-23

### Изменено
- **Рабочие окружения агента — нескольких одновременно.** Убрано
  «взаимоисключающее» ограничение browser ↔ GhostDesk: у агента может быть
  и встроенный браузер, и GhostDesk, и Obscura, и Hermes-стол одновременно.
  - `aistack desktop` — состояние всех 4 окружений (включён/—), список
    включённых, подсказки по включению/выключению; vision-предупреждение
    только если включены ghostdesk/hermes и модель без vision;
  - `aistack desktop on <builtin|obscura|ghostdesk|hermes>` и
    `aistack desktop off <вариант>` — включение/выключение без трогания
    остальных;
  - меню `browser_setup` — переключатели (вкл/выкл) для каждого окружения;
  - `doctor` показывает список включённых окружений;
  - `aistack desktop builtin|...` работает как `on` (совместимость).

## [0.12.40] — 2026-12-23

### Исправлено
- `doctor` (MODELS) и `aistack models roles`: закреплёнными считаются только
  сессии с `modelOverrideSource == "user"` (а не `default`/`auto`).
  Раньше doctor ложно ругался на cron-сессии и main после смены модели.

## [0.12.39] — 2026-12-23

### Добавлено
- **Бэкап сервисов по реестру**: в `services.d/*.yaml` поля `data:` (пути) и
  `volumes:` (тома `vol:контейнер`); `engine.sh` собирает цели restic и дампы
  томов из реестра, а не из жёсткого списка (`/root/.hermes`, `/opt/ghostdesk`).
- **Выбор рабочего стола агента (спека 002)**:
  - `aistack desktop` — единый экран 4 вариантов (встроенный / Obscura /
    GhostDesk / Hermes) с RAM, vision и описанием; предупреждение о конфликте
    browser ↔ GhostDesk; проверка vision у основной модели;
  - меню `browser_setup` переведено на `dk_status`/`dk_set`;
  - `doctor` показывает текущий выбор и его состояние.
- **`aistack models catalogs refresh`** + синхронизация `/etc/aistack/providers.yaml`
  из `models.providers` OpenClaw (`providers_sync_from_oc`). Меню выбора моделей
  теперь видит провайдера, даже если его добавляли не через меню.
- **`doctor` (MODELS)**:
  - предупреждение об алиасах `~` в `models.providers.*.models[].id`
    (OpenClaw срежет `~` → 400);
  - предупреждение о закреплённых моделях сессий (`modelOverrideSource`).
- **`aistack browser builtin|ghostdesk`** больше не перезаписывает
  `plugins.allow` целиком: добавляет/убирает только `browser`, сохраняя
  `talk-voice`, `device-pair` и остальные. Плагин включается через
  `plugins.entries.browser.enabled` (штатный `plugins enable` на занятом
  gateway может зависать).

### Исправлено
- `lib/catalog.sh`: единый поиск кэша каталога (`<pid>.json` или
  `<sha1(endpoint)>.json`) — раньше меню и CLI искали в разных местах.
- `docs/roadmap.md` актуализирован под 0.12.39.

## [0.12.38] — 2026-12-22

### Добавлено
- `aistack models roles <primary> [fallback]` теперь выполняет полную
  процедуру смены модели:
  1. разрешает алиасы провайдера (`~deepseek/deepseek-v4-flash-latest` →
     канонический `deepseek/deepseek-v4.1-flash-1214`) — OpenClaw срезает
     ведущую `~`, из-за чего RouterAI отвечает `400 Model not found`;
  2. добавляет модель в `models.providers.<pid>.models`, если её нет;
  3. выставляет `agents.defaults.models["<pid>/<mid>"].params.chat_template_kwargs.enable_thinking=false`;
  4. ставит primary + fallbacks;
  5. сбрасывает закреплённые модели сессий (`modelOverrideSource`) через
     gateway RPC `sessions.list` / `sessions.patch {key, model:null}`
     (только для основного агента `agent:main:*`);
  6. проверяет модель запросом `openclaw infer model run`.
- `aistack models verify <prov>/<model>` — проверка модели одним запросом.
- `lib/model-probe.sh`: `mp__key` ищет ключ ещё и в secret-store OpenClaw
  (`state/openclaw.sqlite`, таблица `secret_store_entries`) — на проде
  `LLM_ROUTERAI_KEY` лежит только там.
- Меню: `all_models` не показывает алиасы `~`; `apply_slots` резолвит
  алиасы, объявляет модели и сбрасывает закреплённые модели сессий.

### Разобрано
- RouterAI отдаёт «latest»-алиасы с ведущей `~`; OpenClaw
  (`normalizeOpenRouterModelFamilyId`) срезает `~` перед запросом →
  провайдер отвечает 400. Канонический ID берём из каталога по `name`.
- Основная сессия `agent:main:main` после смены default продолжала ходить
  в старую модель, пока не сбросить `modelOverride` через `sessions.patch`.

## [0.12.37] — 2026-12-21

### Добавлено
- `aistack doctor --group CORE`: проверка **зависших записей обновлений
  OpenClaw** (`update_runs` со `status=running`). Из-за такой записи
  `openclaw status` бесконечно пишет «OpenClaw update in progress: activating»
  и блокирует новые обновления. Выводится:
  `⚠ зависшая запись обновления OpenClaw: daba509b · activating · с 2026-12-08`
  с подсказкой `openclaw update repair --yes`.

### Разобрано
- На Mac в `~/.openclaw/state/openclaw.sqlite` найдена запись от 8 декабря
  (обновление 2026.12.3 → 2026.12.4), застрявшая в фазе `activating`.
  Она и давала строку «Update run: OpenClaw update in progress: activating».
- `openclaw update --dry-run` при brew-установке отвечает: «This OpenClaw
  installation is managed by Homebrew. Run: brew upgrade openclaw-cli».
- `openclaw status` показывает «Update: npm» — это внутренняя классификация
  `installKind=package`, а не признак npm-установки; обновляется brew-формулой.

## [0.12.36] — 2026-12-21

### Исправлено
- `aistack doctor` падал на macOS с `missing[@]: unbound variable`
  (bash 3.2 + `set -u`, пустой массив) → `doctor --json` отдавал пустой вывод.
  Добавлены guard-ы `${arr[@]+...}` в секции SECRETS.
- `aistack doctor`: «копий OpenClaw: 2, версия одна (1)» → печатается сама
  версия (2026.12.16).
- `aistack versions`: добавлен встроенный runtime приложения
  `/Applications/OpenClaw.app/Contents/Resources/runtime/...` — теперь видно
  обе копии: brew-CLI и app-runtime (обе 2026.12.16, schema 42).

## [0.12.35] — 2026-12-21

### Исправлено
- `aistack versions`: не находил CLI, установленный Homebrew-формулой
  `openclaw-cli` (`/opt/homebrew/opt/openclaw-cli/libexec/lib/node_modules/openclaw`
  и `/usr/local/opt/...`). Теперь brew-копия видна.
- `aistack versions`: на macOS при пустом списке копий падал с
  `cand[@]: unbound variable` (bash 3.2, `set -u`).

## [0.12.34] — 2026-12-21

### Исправлено
- `aistack versions` / `doctor`: схема копии OpenClaw не определялась на
  Linux-сервере — `~` раскрывалась в `$HOME` (у root это `/root`), а не в
  домашний каталог OpenClaw (`/home/openclaw`). Теперь `~` раскрывается от
  `oc_user_home`.

## [0.12.33] — 2026-12-21

### Добавлено
- `aistack versions`: показывает **схему БД OpenClaw** и **схему каждой копии**
  (`oc_state_schema`, `oc_copy_schema`).
- `aistack doctor --group CORE`: предупреждение, если копия OpenClaw старее
  схемы БД — «копии со старой схемой БД (нужна 42): 2026.12.3(schema 41)…».
  Именно это ломало node-host на Mac (`gateway.maintenance_required`).
- README: Mac-клиент — один канал установки (brew **или** npm, не оба),
  GUI через `brew install --cask openclaw`, CLI через `brew install openclaw-cli`.

## [0.12.32] — 2026-12-21

### Исправлено
- `aistack versions`: на Linux (bash 5) путь копии печатался как
  `/root/.openclaw/...` вместо `~/.openclaw/...` — `~` в замене
  `${p/$h/~}` bash 5 раскрывает в `$HOME`. Теперь префикс.

## [0.12.31] — 2026-12-21

### Исправлено
- `aistack versions` на macOS-клиенте молча падал (rc=1, пустой вывод):
  `oc_gateway_version` возвращал 1, а `set -e` обрывал команду. Теперь
  `|| true`, и в remote-режиме команда честно пишет «локального gateway нет».
- `aistack versions` показывает **все действующие копии OpenClaw** на машине
  (версия + путь). Старые релизы в `git-install/releases` и
  `node-runtime/releases` не считаются — только активные симлинки.
- `doctor` (CORE): предупреждение при рассинхроне копий OpenClaw —
  «копий OpenClaw: N, версий: M — рассинхрон».

### Mac: разобрана причина падений node-host
- На Mac оказалось 3 действующие копии OpenClaw: brew/npm **2026.12.8**,
  `~/.openclaw/npm` **2026.12.3**, `node-runtime` **2026.12.5**
  (плюс старые релизы 2026.12.4/2026.12.5 в `releases/`).
- БД Mac — state schema **42**; `node-runtime 2026.12.5` умеет только **41** →
  `gateway.maintenance_required`, node-host падал при каждом старте
  (`runs=10645`, `last exit code=1`).
- CLI 2026.12.8 поддерживает schema 42 — с ним БД совместима.
- `openclaw node uninstall` выполнен: сервис `ai.openclaw.node` снят с
  launchd (не загружен). Плист остался (EPERM в песочнице) — удалить вручную.

## [0.12.30] — 2026-12-21

### Добавлено
- В каталог `aistack tuning` (77 ключей) добавлены:
  - **STT** в группе `voice`: `stt_enabled`, `stt_language`, `stt_timeout`;
  - новая группа **`access`** (4 ключа): `tools.deny`, `agentToAgent`,
    `plugins.deny`, `plugins.allow`.
- Профиль `prod` теперь включает Talk и access (STT + deny/allow) —
  проверено: **0 отличий** от прод-конфига.
- README: разделы «Mac как клиент OpenClaw» и «Mac как сервер OpenClaw».

### Прод
- **`device-pair` включён** (`plugins.allow` +, `plugins.deny` −) — доступны
  `/pair`, `/pair qr`, `/pair pending`, `/pair approve`.
- **`google`** остался в `plugins.deny` (плагин-провайдер Google, не нужен).
- `talk.silenceTimeoutMs: 1000` (ровно 1 секунда, как просили).

### Mac: диагностика
- Node-host (`ai.openclaw.node`, launchd) не запускается: **три версии OpenClaw**
  (CLI 2026.12.8 · `~/.openclaw/npm` 2026.12.3 · node-runtime 2026.12.5)
  и БД Mac на schema 42, а node-runtime поддерживает 41 →
  `gateway.maintenance_required`. Лечится обновлением node-runtime
  (`openclaw node install --force`).
- Получен join-code для подключения Mac как node (`devices join-code`).

## [0.12.29] — 2026-12-21

### Добавлено
- **Скорость TTS-моделей** в каталоге: `aistack tts models` и `tts menu`
  показывают цену **и** среднее время синтеза (замер: один текст ~60 симв.,
  3 прогона). Каталог отсортирован по скорости:
  Grok 1.17 с · Fish 1.18 с · Microsoft 1.93 с · ElevenLabs v4 2.09 с ·
  Gemini Lite 2.76 с.
- Группа **`talk`** в `aistack tuning` (4 ключа): `talk.provider`,
  `talk.realtime.mode`, `talk.silenceTimeoutMs`, `talk.interruptOnSpeech`.
  Каталог вырос до **70 ключей**.
- Профиль `prod` включает Talk (`openrouter` + `stt-tts`) и `silenceTimeoutMs 2000`.

### Исправлено
- `tts_fallback_voice` в каталоге смотрел в `tts.providers.openai.voice`,
  а прод пишет `speakerVoice` → профиль давал 1 отличие. Теперь
  `speakerVoice`; профиль `prod` снова **0 отличий**.

### Прод
- `tools.deny`: убран `tts` (7 запретов вместо 8) → инструмент `tts`
  снова доступен агенту; авто-озвучка не менялась.
- `plugins.deny`: убран `talk-voice`; добавлен в `plugins.allow` →
  плагин **enabled**, доступны инструмент `talk_voice` и команда `/voice`.
- `talk.silenceTimeoutMs: 2000` (было 900) — пауза перед отправкой фразы
  в браузерном Talk, чтобы не обрывать речь на середине.

## [0.12.28] — 2026-12-21

### Исправлено
- `aistack tts status`: голос резервной Fish Audio читался из `voice`, а лежит
  в `speakerVoice` → показывался `(—)`. Теперь читается оба поля.
- `aistack tts status`: добавлена строка «локальный: Piper (…)» или подсказка
  `aistack tts local on`.

## [0.12.27] — 2026-12-21

### Добавлено
- **Локальные резервы голоса** (`lib/local-voice.sh`):
  - `aistack tts local status|on|off` — **Piper** (локальный синтез,
    последний резерв в цепочке `openrouter → openai → microsoft → tts-local-cli`);
  - `aistack stt local status|on|off` — **whisper.cpp** (OpenClaw сам
    подхватывает `local/whisper-cli` как резервный STT).
  - TUI: «Настройки» → «Голос» → «Синтез речи» → `5) Локальный резерв (Piper)`.
- В каталог `tuning` добавлены 3 ключа локального TTS (всего 66).

### Прод
- **TTS-цепочка**: Grok (openrouter) → Fish Audio (openai) → Microsoft →
  **Piper** (локально, `/opt/aistack/piper-venv` + голос `ru_RU-irina-medium`).
  Piper проверен: `tts.convert` → `provider: tts-local-cli`, wav.
- **STT**: Groq → RouterAI → **whisper.cpp** (`whisper-cli`,
  `/usr/share/whisper-cpp/ggml-base.bin`). OpenClaw видит
  `local/whisper-cli` (`available:true, configured:true`).
- **Talk `stt-tts` включён**: `talk.provider: openrouter`,
  `talk.realtime.mode: stt-tts` → `speech.ready: true`, транскрипция groq.

### macOS
- README: раздел «macOS» — что нужно и что работает.
- Полное тестирование на macOS 27.3 (bash 3.2.57): `bash -n` 0 ошибок,
  smoke 5/5, аудиты 0 нарушений, 16 CLI-команд rc=0 без bash-ошибок,
  меню и все экраны открываются.

### Прочее
- Профиль `prod` теперь воспроизводит **все 5** параметров субагентов
  (`delegationMode`, `maxConcurrent`, `maxChildrenPerAgent`,
  `runTimeoutSeconds`, `allowAgents`) — проверено: 0 отличий.
- Выяснено: `tools.deny` (8 инструментов) и `plugins.deny`
  (`device-pair`, `talk-voice`, `google`) — **не из AI-Stack**, они были
  в конфиге ещё до нас (самый ранний бэкап 03.12). AI-Stack их не писал.

## [0.12.26] — 2026-12-21

### Исправлено
- `menu.sh`: при замене пути к конфигу на `$OC_JSON` внутри `python3 -c "..."`
  двойные кавычки закрывали shell-строку — подпункты OpenClaw в главном меню
  снова показывались как `·`. Заменено на одинарные кавычки (4 места).

## [0.12.25] — 2026-12-21

### macOS: полноценная работа (bash 3.2 + BSD-утилиты)

Раньше на маке работали только `version`, `help`, `doctor --json` и `tools/*`.
Главное меню вообще не запускалось: `/bin/bash` на macOS — **3.2.57**, а код
использовал bash 4+. Исправлено:

- **`lib/tui.sh` + `lib/core.sh`** — переносимые примитивы:
  `aa_set/aa_get/aa_has` (эмуляция `declare -A`), `up`/`lo` (вместо `${x^^}`/`${x,,}`),
  `file_mtime`/`file_size` (`stat -c` → `stat -f`), `sed_i` (GNU/BSD), `date_to_epoch`.
- **`install/ui/menu.sh`** — убраны `declare -A` (2), `mapfile` (3), `${x^^}`/`${x,,}` (32);
  меню запускается на macOS.
- **Пути** — `oc_json_path()` / `oc_state_dir()` / `oc_home()` / `oc_state()`:
  Linux → `/home/openclaw/.openclaw`, macOS → `$HOME/.openclaw`; заменены жёсткие
  пути в `oc-tuning`, `tts-tuning`, `telegram-tuning`, `models`, `reasoning`,
  `provider-remove`, `menu.sh`.
- **`oc_cli`** — на macOS без пользователя `openclaw`/`runuser`: запуск от текущего.
- **`require_root`** — на macOS не требуется; read-only команды (`models list`,
  `reasoning status`) не требуют root и на Linux.
- **`preflight`** — на macOS не ставит пакеты через apt, подсказывает `brew install`.
- **`selftest.sh`** — проверки `systemctl` пропускаются, если systemd нет.
- **`doctor.sh`** — `ps | grep | head` под `pipefail` (SIGPIPE) → `|| true`.
- **`test-agents.sh`** — путь к конфигу + без `mapfile`; `grep -q` по here-string.
- **`test-memory-mode.sh`** — понятная ошибка при отсутствии аргументов.
- **`engine.sh`** — `sed -i` → `sed_i`, `date -d` → `date_to_epoch`.

### Проверено на macOS 27.3 (arm64, bash 3.2.57)

- `bash -n` всех файлов — 0 ошибок; `tests/smoke.sh` 5/5.
- `tools/audit-constitution.sh` — 0 нарушений; `audit-menu.sh` — 0 проблем.
- Меню: главный экран, «Настройки», `U) OpenClaw`, `T) Telegram`, `aistack tuning menu`,
  `aistack tts menu`, «Голос (STT и TTS)» — открываются.
- CLI: `tuning status voice`, `tts status`, `telegram status`, `models list`,
  `reasoning status`, `doctor --json`, `report`, `preflight`, `self list` — rc=0 без
  bash-ошибок.
- Профиль `prod` на копии прод-конфига — по-прежнему 0 отличий.

### Ограничения macOS

- Mac — **remote-клиент** прод-gateway (`gateway.mode: remote`), локального
  secret store нет: TTS-ключ RouterAI на маке не читается, поэтому `aistack tts
  probe/set` требует ключ (на проде работает).
- systemd/apt/docker-проверки на macOS пропускаются (Linux-only).

## [0.12.24] — 2026-12-20

### Исправлено
- Возвращены `job_running` и `bar` в `lib/tui.sh` — потерялись при удалении
  дублей из `menu.sh` в 0.12.23 (главное меню сыпало `job_running: command not found`).

## [0.12.23] — 2026-12-20

### UX-аудит меню OpenClaw (глубокие настройки)

- **`lib/tui.sh`** — общие TUI-хелперы (рамка, ANSI-aware выравнивание,
  ввод). Раньше жили только в `menu.sh`, поэтому `aistack tuning menu` и
  `aistack tts menu` падали с `ctrunc: command not found`. Дубли из
  `menu.sh` удалены.
- **Выравнивание колонок** — `_vstrip`/`_vlen`, ANSI-aware `ctrunc`,
  `cpad`, `trunc`, `pad`, `row`. Кириллица и цвета больше не «съезжают».
- **`aistack tuning menu`** переписан: 6 групп → подгруппы
  (Вид, Стриминг, Реакции, …), `●/○` для bool, ✓ у текущего значения,
  описания по-человечески. Каталог вырос до **63 ключей**.
- **Telegram-тюнинг** — единый экран `oct_menu_group telegram`
  (был дубль плоского списка из 38 ключей).
- **TTS в меню** переписан на реальный конфиг: провайдер, модель·голос,
  резерв, суммаризация, auto/mode; выбор резервной модели (Fish Audio)
  с проверкой синтеза; экономия (summaryModel, maxTextLength).
- **Исправлено:** «синтез речи» в главном меню и разделе «Голос»
  показывался как не настроенный (смотрели `tools.tts` вместо `tts.provider`).
- **Кэш каталога RouterAI** — `/var/cache/aistack/rai-models.json`,
  TTL 7 дней (был в `/tmp`).
- `tools/audit-menu.sh` — убрано ложное срабатывание regex.

### Прод: TTS

- **Основная модель — Grok** `x-ai/grok-voice-tts-1.0`, голос `eve`
  (проверено: mp3 80 КБ, отправлен в Telegram).
- **Резерв — Fish Audio** `fish-audio/s3-pro`, голос `alloy` — отдельный
  провайдер `openai` с baseUrl RouterAI. Fallback проверен: при поломке
  основной модели `tts.convert` вернул `provider: openai` (mp3 36 КБ).
  Порядок: `openrouter → openai (Fish) → microsoft`.
- `aistack tts status` показывает резерв.

### Проверено

- Профиль `prod` на копии прод-конфига — 0 отличий.
- Субагенты на проде: 5 задач (19.12), 4 done, 1 failed (отказ провайдера
  «high risk», перезапущена как v2) — делегирование работает.

## [0.12.22] — 2026-12-20

### Добавлено
- **`aistack tts`** — выбор TTS-модели и голоса RouterAI из CLI и меню:
  `status`, `models` (каталог с фактическими ценами), `voices <модель>`,
  `probe <модель> [голос]`, `set <модель> [голос]` (с проверкой синтеза),
  `menu`.
- TUI: «Настройки» → «Голос (STT и TTS)» → `R) RouterAI: выбрать модель и голос`.
- `lib/tts-tuning.sh` (~245 строк), подключён в `menu.sh` и `aistack`.
- Голоса фильтруются: для многоязычных моделей показываются только русские
  (Microsoft — 4, Deepgram — 9).

### Измерено
- Фактические цены TTS-моделей RouterAI (через `/api/v1/generation`):
  Gemini 3.8 Flash Lite — ×11 (самая выгодная), Grok Voice — ×15,
  Microsoft MAI-Voice-2.1 Flash — ×15, ElevenLabs v4 — ×85,
  MiniMax HD — ×101.
- Gemini через OpenClaw отдаёт WAV (не mp3), но Telegram проигрывает.

## [0.12.21] — 2026-12-20

### Добавлено
- **`aistack tuning`** — единый каталог тонких настроек OpenClaw (33 ключа,
  6 групп: telegram, voice, agents, queue, reasoning, session):
  `status [группа]`, `set <ключ> <знач>`, `profile <имя>`, `profiles`, `menu`.
- Профили: `prod` (всё как на проде — проверено: 0 отличий от прод-конфига),
  `telegram`, `voice`, `agents`, `queue`.
- TUI: «Настройки» → `U) OpenClaw: тонкая настройка`.
- `lib/oc-tuning.sh` (~250 строк), подключён в `menu.sh` и `aistack`.

### Изменено (прод)
- TTS переведён на **ElevenLabs через RouterAI**:
  `tts.provider: openrouter`, `baseUrl: https://routerai.ru/api/v1`,
  `model: elevenlabs/eleven-v4`, `speakerVoice: alice`, ключ —
  SecretRef `LLM_ROUTERAI_KEY`. Fallback — `microsoft`.
  Проверено: `tts.convert` → mp3 106 КБ, 6.8 с (отправлен в Telegram).
- `tts.summaryModel: routerai/qwen/qwen3.8-flash` — суммаризация длинных
  ответов перед TTS идёт через дешёвую модель, а не через основную.

## [0.12.20] — 2026-12-20

### Исправлено (macOS)
- `doctor`: `sshd -T` на macOS возвращает rc=1 («no hostkeys available»),
  а `set -e` убивал весь doctor → `doctor --json` печатал пустоту.
  Теперь код возврата глушится.
- `doctor`: пайп `dig | grep | head` падал при `pipefail` → добавлен `|| true`.
- `doctor`: `DOCTOR_NOTIFY` не объявлена при вызове не из `aistack`
  (`${DOCTOR_NOTIFY:-0}`).
- `tests/smoke.sh` теперь проходит на macOS (все 5 проверок).

### Изменено
- `docs/roadmap.md`: бэклог переписан (закрытые пункты убраны).
- Удалён пустой `modules.d/`.

### Проверено
- Все 12 скриптов `tools/*.sh` — rc=0 на macOS.
- TTS через RouterAI: 17 голосов, все HTTP 200 (microsoft/mai-voice-2.1,
  deepgram/flux-tts, qwen3-tts, grok-voice-tts, gemini-tts, elevenlabs, fish-audio,
  minimax). Документ: `docs/spec/tts-routerai.md`.
- npm publish: токен в `~/.npmrc` недействителен (401/404) — публикация
  не выполнена, нужен новый токен.

## [0.12.19] — 2026-12-19

### Добавлено
- Документ `docs/spec/subagent-delegation-2026-12-19.md`: почему `main`
  не делегировал субагентам (0 вызовов `sessions_spawn` за всю историю)
  и что включено.

### Изменено (прод)
- `agents.defaults.subagents.delegationMode: "prefer"`, `maxConcurrent: 4`
- `workspace/SOUL.md`: правило «большую задачу — параллельно субагентам»
  + cron-рецепт `collect=true` + `agents_wait`
- `workspace/AGENTS.md`: блок `office` переписан — убран дубль Инбокса,
  добавлены «Когда делегировать» и «Ожидание результата»

## [0.12.18] — 2026-12-19

### Добавлено
- Каталог `aistack telegram`: ключи `streaming_max_lines`
  (`channels.telegram.streaming.progress.maxLines`) и `streaming_max_line_chars`
  (`...maxLineChars`) — тип `int`.

### Изменено
- На проде `maxLines` = **16** (было по умолчанию 8): строк «бегущего лога»
  в черновике вдвое больше. `maxLineChars` не меняли (дефолт 120).

## [0.12.17] — 2026-12-19

### Добавлено
- **`CHANGELOG.md`** в корне репозитория — история всех версий в формате
  Keep a Changelog: 0.12.0 → 0.12.17.
- `scripts/changelog-extract.sh <версия>` — печатает секцию для версии
  (используется в CI и в `release.sh`).
- GitHub Releases теперь получают **заметки из CHANGELOG** (`body_path`
  в `release.yml` вместо статичного текста).
- `.github/workflows/release-notes.yml` — ручной запуск, заполняет заметки
  у уже существующих релизов (v0.12.3 … v0.12.16).
- `release.sh` предупреждает, если для версии нет секции в CHANGELOG.

## [0.12.16] — 2026-12-19

### Добавлено
- **R13: экран «Назначение сервера»** — выбор роли (VPN-сервер, AI-агент, служебные,
  дополнительные) отмечает связанные сервисы в `CHOSEN` и сохраняет выбор.
  Главное меню: `2) Назначение сервера`, нумерация сдвинута (`3) Настройки`,
  `4) Система`, `5) Диагностика`, `6) Ссылки`, `7) Лог установки`).
- Роли читаются из `roles.d/*.yaml`: `multi: true` — несколько вариантов,
  `multi: false` — одиночный выбор.

### Удалено
- Мёртвые UI-файлы: `install/ui/boot.sh`, `frame.sh`, `gum_ui.sh`, `prototype.sh`
  (42 КБ, ссылок в коде не было).

## [0.12.15] — 2026-12-19

### Добавлено
- **R8: `aistack update check`** — проверка новой версии на GitHub
  (`--json`, `--quiet`). Коды возврата: 0 — есть новая, 1 — актуально,
  2 — GitHub недоступен. Сравнение версий по числам (`0.9.0 < 0.10.0`).
- **R9: `aistack report`** — отчёт «что изменилось» после установки:
  установлено / не вышло / пропущено, человеческие имена из `services.d`.
  Флаги `--json`, `--history` (последние 10 установок).
- `engine.sh` в конце установки пишет итог в `/var/lib/aistack/install-history.log`.

## [0.12.14] — 2026-12-19

### Добавлено
- **R10: приоритизация doctor** — сводка «Что сломано и почему» в конце отчёта:
  `✗ КРИТИЧНО` (err) → `⚠ ВАЖНО` (warn) → `○ МЕЛОЧЬ`.
- В `aistack doctor --json` добавлено поле `problems` с `priority`.
- `rep()` принимает 5-й аргумент для ручного переопределения приоритета.

## [0.12.13] — 2026-12-19

### Добавлено
- Telegram-профиль **`partial`**: текст ответа стримится в правящемся сообщении,
  строки инструментов с иконками (`streaming.preview.toolProgress: true`,
  `commandText: status` — только название инструмента).
- Ключи каталога `aistack telegram`: `streaming_preview_tool_progress`,
  `streaming_preview_command_text`, `streaming_progress_narration`.
- Профиль `full` теперь стартует с `partial`.

## [0.12.12] — 2026-12-19

### Исправлено
- `preflight`: `pf_tcp` резолвит IPv4 через `getent ahostsv4` — `/dev/tcp`
  по IPv6 зависал.
- `preflight`: apt-репозитории проверяются по порту 80, а не 443.
- `preflight`: провайдер определяется по основной модели
  (`agents.defaults.model.primary`), а не первый из `models.providers`.

## [0.12.11] — 2026-12-19

### Добавлено
- **R7: `aistack preflight`** — проверка критичного минимума хостов до установки:
  GitHub, репозитории пакетов, Docker Hub, API провайдера, Telegram, S3.
  Флаги: `--provider`, `--s3`, `--profile`, `--json`, `--quiet`.
- Preflight встроен перед установкой из меню (гейт `pf_gate` с вопросом
  «продолжить?») и в `unattended` (обход: `AISTACK_PF_FORCE=1`).
- Спека `specs/007-preflight/spec.md`.

## [0.12.10] — 2026-12-19

### Добавлено
- **Тонкая настройка Telegram-канала**: `aistack telegram status|set|profile`
  и экран `T) Telegram-канал` в «Настройках» — 32 ключа с описаниями.
- Профили `quiet`, `progress`, `full`.

## [0.12.9] — 2026-12-19

### Добавлено
- **R4 / 006: каналы бэкапа** — `aistack backup target add|list|enable|disable|remove|test`,
  виды `s3 | webdav | drive | local` (лимит 2 активных).
- `rclone.conf` собирается из секретов во временный файл `0600` и удаляется.
- Тест канала: доступность → запись → чтение → удаление.

## [0.12.8] — 2026-12-19

### Добавлено
- **R2/R3 / 005: экспорт и импорт конфигурации**:
  `aistack export cloud-init`, `export answers`, `import <file>`,
  `import cloud-init`, `import backup` (`--yes`).
- Исправлено: `ua_write_profile` писал `email:` вместо `acme_email:`.

### Изменено
- Документация и спеки консолидированы в репозитории (`docs/`, `specs/`,
  `.specify/`, `.dsh/`); приватное вынесено.

## [0.12.7] — 2026-12-18

### Исправлено
- TUI «Настройки»: выравнивание по символам (кириллица), номера разделов,
  убран дубль заголовка.

## [0.12.6] — 2026-12-18

### Добавлено
- **Экран «Настройки»** (8 разделов) + «Сохранить → cloud-init.yaml».
- `lib/settings.sh`: `st_sections`, `st_collect_answers`, `st_write_cloud_init`.
- `menu.sh` подключает `lib/*.sh` (исправлено: 6 функций не находились).

## [0.12.5] — 2026-12-18

### Исправлено
- Reasoning RouterAI: `params` в `agents.defaults.models`
  (`chat_template_kwargs.enable_thinking: false`) для 5 моделей.

## [0.12.4] — 2026-12-18

### Добавлено
- Бэкап покрывает `/root/.hermes` и `/opt/ghostdesk`.
- `restore` применяется на пустом сервере; doctor по расписанию; `wizard.sh` удалён.
- Сайт проекта (GitHub Pages) и новый README.

## [0.12.3] — 2026-12-17

### Изменено
- Чистый публичный релиз: `docs/`, `backups/`, `interview/`, `.minisign`, `*.tgz`
  исключены из tarball.
- npm-пакет `@l1ner/aistack`.

## [0.12.2] — 2026-12-17

### Добавлено
- `unattended` выбирает провайдера моделей (`AISTACK_PROVIDER` + `AI_KEY`),
  роли и каталог.
- `recommended` + роли для RouterAI; README про переменные моделей.

### Исправлено
- `unattended`-провайдер передавал только одну модель (`${want[@]}`).

## [0.12.1] — 2026-12-17

### Добавлено
- `unattended`-требования по сервисам; npm-обёртка; README one-click.
- minisign-подпись релиза (Ed25519), `install.sh` сам ставит `minisign`.
- URL релиза по умолчанию — GitHub `releases/latest`.

### Исправлено
- Устойчивый разбор `MINISIGN_SECRET_KEY` (2 строки / base64 / CRLF).
- `unattended` возвращал `rc=1` из `ua_write_secrets` (`set -e` убивал установку).

## [0.12.0] — 2026-12-13

### Добавлено
- Версия в CLI; пункт «Обновить AI-Stack» в диагностике.
- TTS (8 провайдеров) и веб-поиск (Tavily / SearXNG) как настройки OpenClaw
  и задачи движка; `tts.providers.<id>`, `tools.web.search`.
- SearXNG в Docker; n8n / ollama / ghostdesk — группа «Дополнительные».
- `aistack` как точка входа CLI (`aistack menu`).
- `audit-constitution.sh` — проверка 10 принципов; `doctor` в меню.

### Изменено
- Переименование appstack → AI-Stack (команда `aistack`, пути `/opt/aistack`,
  `/etc/aistack`).
- UI переведён на `box` / `ask_num` / `pause`; удалены 6 мёртвых функций.

## [0.11.0] и ранее — 2026-12-06…12-12

- Установщик: профили `minimal` / `ai` / `full`, `unattended`, cloud-init.
- Меню: сервисы, настройки, система, диагностика, база, ссылки.
- Сервисы: OpenClaw, Hermes, GhostDesk, Ollama, SearXNG, N8N, WPP, Caddy.
- Бэкап и восстановление, doctor, reasoning RouterAI, desktop-выбор.
- Подпись релизов minisign; первый публичный репозиторий.
