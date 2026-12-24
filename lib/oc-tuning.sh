#!/usr/bin/env bash
# Тонкая настройка OpenClaw (R14): единый каталог настроек, которые мы
# проверяем на проде. Группы: telegram, voice, agents, queue, reasoning, session.
#
#   aistack tuning status [группа]      текущие значения
#   aistack tuning set <ключ> <знач>    изменить одну настройку
#   aistack tuning profile <имя>        применить профиль
#   aistack tuning profiles             список профилей
#   aistack tuning menu [группа]        интерактивный экран (TUI)
#
# Значения пишутся через официальный `openclaw config set <path> <json> --strict-json`.

OCT_CFG="${AISTACK_OC_JSON:-$(oc_json_path 2>/dev/null || echo /home/openclaw/.openclaw/openclaw.json)}"

# ── каталог ────────────────────────────────────────────────────────
# Формат: группа|ключ|путь в openclaw.json|тип|значения|пояснение
#   тип: bool | choice | int | text | json
oct_catalog() {
  cat <<'C'
telegram|widgets|channels.telegram.widgets|bool||Виджеты Bot API 10.4 (интерактивные карточки в личке)
telegram|streaming_mode|channels.telegram.streaming.mode|choice|off,partial,block,progress|Стриминг ответа: partial — правящееся сообщение, progress — черновик статуса
telegram|streaming_tool_progress|channels.telegram.streaming.progress.toolProgress|bool||Строки инструментов в progress-черновике
telegram|streaming_preview_tool_progress|channels.telegram.streaming.preview.toolProgress|bool||Строки инструментов в partial-черновике
telegram|streaming_preview_command_text|channels.telegram.streaming.preview.commandText|choice|status,raw|В строках инструментов: status — только название, raw — сама команда
telegram|streaming_max_lines|channels.telegram.streaming.progress.maxLines|int||Сколько строк «бегущего лога» в черновике (дефолт 8)
telegram|streaming_max_line_chars|channels.telegram.streaming.progress.maxLineChars|int||Сколько символов в одной строке лога (дефолт 120)
telegram|streaming_progress_narration|channels.telegram.streaming.progress.narration|bool||Utility-филлер статуса (Discord; на Telegram — преамбула модели)
telegram|streaming_commentary|channels.telegram.streaming.progress.commentary|bool||Показывать «мысли вслух» модели отдельными строками
telegram|streaming_chunk_mode|channels.telegram.streaming.chunkMode|choice|length,newline|Как резать длинный текст: по символам или по абзацам
telegram|rich_messages|channels.telegram.richMessages|bool||Bot API 10.3: нативные таблицы, details, формулы
telegram|link_preview|channels.telegram.linkPreview|bool||Превью ссылок
telegram|markdown_tables|channels.telegram.markdown.tables|choice|off,bullets,code,block|Как рисовать таблицы
telegram|response_prefix|channels.telegram.responsePrefix|text||Префикс к каждому ответу бота (например 🤖)
telegram|commands_native|channels.telegram.commands.native|bool||Показывать в меню бота стандартные команды OpenClaw
telegram|commands_native_skills|channels.telegram.commands.nativeSkills|bool||Показывать в меню команды навыков
telegram|ack_reaction|channels.telegram.ackReaction|text||Эмодзи-подтверждение (например 👀). Пусто — выключить
telegram|ack_scope|messages.ackReactionScope|choice|group-mentions,group-all,direct,all,off|Когда ставить ack: direct — только в личке
telegram|status_reactions|messages.statusReactions.enabled|bool||Lifecycle-реакции: 👀 → 🤔 → ✅ / ❌
telegram|reaction_level|channels.telegram.reactionLevel|choice|off,ack,minimal,extensive|Насколько агент сам ставит реакции
telegram|reaction_notifications|channels.telegram.reactionNotifications|choice|off,own,all|Присылать агенту события реакций
telegram|error_policy|channels.telegram.errorPolicy|choice|always,once,silent|Показывать ошибки в чат
telegram|silent_error_replies|channels.telegram.silentErrorReplies|bool||Ошибки без звука
telegram|history_limit|channels.telegram.historyLimit|int||Сколько сообщений группы держать в контексте
telegram|dm_history_limit|channels.telegram.dmHistoryLimit|int||То же для лички
telegram|reply_to_mode|channels.telegram.replyToMode|choice|off,first,all|Отвечать реплаем на сообщение
telegram|auto_topic_label|channels.telegram.autoTopicLabel|bool||Автопереименование DM-тем через LLM
telegram|join_intro|channels.telegram.joinIntro|bool||Приветствие при добавлении бота в группу
telegram|media_max_mb|channels.telegram.mediaMaxMb|int||Лимит медиа, МБ
telegram|actions_reactions|channels.telegram.actions.reactions|bool||Разрешить агенту ставить реакции
telegram|actions_send_message|channels.telegram.actions.sendMessage|bool||Разрешить отправку сообщений
telegram|actions_poll|channels.telegram.actions.poll|bool||Разрешить опросы
telegram|actions_delete_message|channels.telegram.actions.deleteMessage|bool||Разрешить удаление сообщений
telegram|actions_edit_message|channels.telegram.actions.editMessage|bool||Разрешить редактирование
telegram|actions_sticker|channels.telegram.actions.sticker|bool||Разрешить стикеры
telegram|actions_create_topic|channels.telegram.actions.createForumTopic|bool||Разрешить создание тем
telegram|actions_edit_topic|channels.telegram.actions.editForumTopic|bool||Разрешить правку тем
telegram|exec_approvals|channels.telegram.execApprovals.enabled|choice|auto,true,false|Подтверждение опасных команд через Telegram
voice|tts_auto|tts.auto|choice|off,always,inbound,tagged|Авто-озвучка: inbound — только ответы на голосовые
voice|tts_mode|tts.mode|choice|final,all|Озвучивать только финальный ответ или все блоки
voice|tts_provider|tts.provider|text||Провайдер TTS: openrouter | microsoft | openai
voice|tts_base_url|tts.providers.openrouter.baseUrl|text||Base URL OpenAI-совместимого TTS (routerai: https://routerai.ru/api/v1)
voice|tts_api_key|tts.providers.openrouter.apiKey|json||Ссылка на ключ в secret store, напр. {"source":"store","provider":"store","id":"LLM_ROUTERAI_KEY"}
voice|tts_model|tts.providers.openrouter.model|text||Основная TTS-модель (например x-ai/grok-voice-tts-1.0)
voice|tts_voice|tts.providers.openrouter.speakerVoice|text||Голос основной модели (например eve)
voice|tts_summary_model|tts.summaryModel|text||Дешёвая модель для суммаризации длинных ответов перед TTS
voice|tts_max_text|tts.maxTextLength|int||Максимум символов на один синтез
voice|tts_fallback_base_url|tts.providers.openai.baseUrl|text||Base URL резервного провайдера openai (routerai: https://routerai.ru/api/v1)
voice|tts_fallback_api_key|tts.providers.openai.apiKey|json||Ключ резервного провайдера (SecretRef LLM_ROUTERAI_KEY)
voice|tts_fallback_model|tts.providers.openai.model|text||Резервная TTS-модель (например fish-audio/s3-pro) — провайдер openai с baseUrl RouterAI
voice|tts_fallback_voice|tts.providers.openai.speakerVoice|text||Голос резервной модели (например alloy)
voice|tts_local_command|tts.providers.tts-local-cli.command|text||Команда локального TTS (Piper) — последний резерв
voice|tts_local_args|tts.providers.tts-local-cli.args|json||Аргументы локального TTS (модель голоса и {{OutputPath}})
voice|tts_local_format|tts.providers.tts-local-cli.outputFormat|choice|mp3,opus,wav|Формат локального TTS
voice|stt_enabled|tools.media.audio.enabled|bool||Распознавание речи (STT) включено
voice|stt_language|tools.media.audio.language|text||Язык распознавания (ru)
voice|stt_timeout|tools.media.audio.timeoutSeconds|int||Таймаут STT, сек
access|tools_deny|tools.deny|json||Запрещённые инструменты (JSON-массив)
access|agent_to_agent|tools.agentToAgent.enabled|bool||Агенты могут общаться друг с другом
access|plugins_deny|plugins.deny|json||Запрещённые плагины (JSON-массив)
access|plugins_allow|plugins.allow|json||Разрешённые плагины (JSON-массив)
agents|sub_delegation|agents.defaults.subagents.delegationMode|choice|suggest,prefer|Делегирование субагентам: prefer — раздел Delegation в промпте
agents|sub_max_concurrent|agents.defaults.subagents.maxConcurrent|int||Сколько субагентов одновременно
agents|sub_max_children|agents.defaults.subagents.maxChildrenPerAgent|int||Сколько детей у одной сессии
agents|sub_timeout|agents.defaults.subagents.runTimeoutSeconds|int||Таймаут субагента, сек
agents|sub_allow|agents.entries.main.subagents.allowAgents|json||Каким агентам можно спавнить (JSON-массив, например ["*"])
queue|queue_telegram|messages.queue.byChannel.telegram|choice|steer,followup,collect,interrupt|Очередь Telegram: followup — не вклиниваться в чужой ход
queue|queue_mode|messages.queue.mode|choice|steer,followup,collect,interrupt|Очередь по умолчанию для всех каналов
reasoning|think_default|agents.defaults.thinkingDefault|choice|off,minimal,low,medium,high,adaptive|Thinking по умолчанию
reasoning|reason_default|agents.defaults.reasoningDefault|choice|off,on,stream|Показывать reasoning
reasoning|verbose_default|agents.defaults.verboseDefault|choice|off,on,full|Подробный вывод инструментов
reasoning|params_thinking|agents.defaults.params.chat_template_kwargs.enable_thinking|bool||Передавать enable_thinking=false всем моделям
session|session_dm_scope|session.dmScope|choice|main,per-peer,per-channel-peer,per-account-channel-peer|Изоляция личных чатов
talk|talk_provider|talk.provider|text||Провайдер голоса Talk (openrouter = RouterAI)
talk|talk_mode|talk.realtime.mode|choice|realtime,stt-tts,transcription|Режим Talk: stt-tts — речь→текст→агент→голос
talk|talk_silence|talk.silenceTimeoutMs|int||Сколько тишины ждать перед отправкой фразы (мс; дефолт 900)
talk|talk_interrupt|talk.interruptOnSpeech|bool||Прерывать ответ, когда пользователь заговорил
browser|extension_topology|gateway.nodes.browser.mode|choice|off,auto,manual|Топология Chrome-расширения: auto — Chrome → нода (Mac) → gateway; off — Chrome → gateway напрямую (direct-remote)
browser|extension_node|gateway.nodes.browser.node|text||Нода для browser-node (имя или ID; пусто — авто)
browser|extension_relay_legacy|browser.extensionRelay.allowLegacyAuth|bool||Разрешить старую авторизацию relay v1 (не рекомендуется)
browser|browser_control|browser.enabled|bool||Управление браузером включено
C
}

# ── метаданные для меню ────────────────────────────────────────────
# Формат: ключ|подгруппа|короткое название
oct_meta() {
  cat <<'M'
extension_topology|Топология|Топология Chrome-расширения
extension_node|Топология|Нода для browser-node (имя/ID)
extension_relay_legacy|Relay|Разрешить старую авторизацию relay v1
browser_control|Relay|Управление браузером включено
widgets|Вид|Виджеты Bot API 10.4
streaming_mode|Стриминг|Режим стриминга ответа
streaming_tool_progress|Стриминг|Строки инструментов (progress)
streaming_preview_tool_progress|Стриминг|Строки инструментов (partial)
streaming_preview_command_text|Стриминг|Текст строк инструментов
streaming_max_lines|Стриминг|Строк «бегущего лога»
streaming_max_line_chars|Стриминг|Символов в строке лога
streaming_progress_narration|Стриминг|Филлер статуса
streaming_commentary|Стриминг|«Мысли вслух» в черновике
streaming_chunk_mode|Стриминг|Нарезка длинного текста
rich_messages|Вид|Нативные таблицы и details
link_preview|Вид|Превью ссылок
markdown_tables|Вид|Как рисовать таблицы
response_prefix|Вид|Префикс к ответам
commands_native|Команды|Нативные команды в меню бота
commands_native_skills|Команды|Команды навыков в меню
ack_reaction|Реакции|Эмодзи-подтверждение (ack)
ack_scope|Реакции|Где ставить ack
status_reactions|Реакции|Lifecycle-реакции 👀→✅
reaction_level|Реакции|Насколько агент ставит реакции
reaction_notifications|Реакции|Уведомлять агента о реакциях
error_policy|Ошибки|Показывать ошибки в чат
silent_error_replies|Ошибки|Ошибки без звука
history_limit|Контекст|Сообщений группы в контексте
dm_history_limit|Контекст|Сообщений лички в контексте
reply_to_mode|Контекст|Отвечать реплаем
auto_topic_label|Контекст|Автопереименование DM-тем
join_intro|Контекст|Приветствие при добавлении в группу
media_max_mb|Контекст|Лимит медиа, МБ
actions_reactions|Действия|Агент может ставить реакции
actions_send_message|Действия|Агент может отправлять сообщения
actions_poll|Действия|Агент может создавать опросы
actions_delete_message|Действия|Агент может удалять сообщения
actions_edit_message|Действия|Агент может редактировать
actions_sticker|Действия|Агент может отправлять стикеры
actions_create_topic|Действия|Агент может создавать темы
actions_edit_topic|Действия|Агент может править темы
exec_approvals|Действия|Подтверждение опасных команд
tts_auto|Авто-озвучка|Когда отвечать голосом
tts_mode|Авто-озвучка|Что озвучивать: финал или всё
tts_provider|Провайдер|Активный провайдер TTS
tts_base_url|Провайдер|Base URL RouterAI
tts_api_key|Провайдер|Ключ (SecretRef)
tts_model|Провайдер|Основная модель
tts_voice|Провайдер|Голос основной модели
tts_summary_model|Экономия|Модель суммаризации перед TTS
tts_max_text|Экономия|Максимум символов на синтез
tts_fallback_base_url|Резерв|Base URL резерва
tts_fallback_api_key|Резерв|Ключ резерва (SecretRef)
tts_fallback_model|Резерв|Резервная модель (Fish Audio)
tts_fallback_voice|Резерв|Голос резервной модели
tts_local_command|Локальный резерв|Команда Piper
tts_local_args|Локальный резерв|Аргументы (голос, OutputPath)
tts_local_format|Локальный резерв|Формат (wav)
stt_enabled|STT|Распознавание речи включено
stt_language|STT|Язык распознавания
stt_timeout|STT|Таймаут STT, сек
tools_deny|Инструменты|Запрещённые инструменты
agent_to_agent|Инструменты|Агенты общаются друг с другом
plugins_deny|Плагины|Запрещённые плагины
plugins_allow|Плагины|Разрешённые плагины
sub_delegation|Субагенты|Режим делегирования
sub_max_concurrent|Субагенты|Субагентов одновременно
sub_max_children|Субагенты|Детей у одной сессии
sub_timeout|Субагенты|Таймаут субагента, сек
sub_allow|Субагенты|Кому можно спавнить
queue_telegram|Очередь|Очередь Telegram
queue_mode|Очередь|Очередь по умолчанию
think_default|Thinking|Thinking по умолчанию
reason_default|Thinking|Показывать reasoning
verbose_default|Thinking|Подробный вывод инструментов
params_thinking|Thinking|enable_thinking=false всем моделям
session_dm_scope|Сессии|Изоляция личных чатов
talk_provider|Talk|Провайдер голоса
talk_mode|Talk|Режим (stt-tts)
talk_silence|Talk|Тишина до отправки, мс
talk_interrupt|Talk|Прерывать ответ при речи
M
}

oct_meta_line() { oct_meta | awk -F'|' -v k="${1:?ключ}" '$1==k{print; exit}'; }
oct_subgroup()  { local l; l=$(oct_meta_line "$1"); [[ -n "$l" ]] && printf '%s' "${l#*|}" | cut -d'|' -f1; }
oct_label()     { local l; l=$(oct_meta_line "$1"); if [[ -n "$l" ]]; then printf '%s' "${l##*|}"; else printf '%s' "$1"; fi; }

# ── чтение / запись ────────────────────────────────────────────────
oct_line() { oct_catalog | awk -F'|' -v k="${1:?ключ}" '$2==k{print; exit}'; }

oct_read() {
  local path="${1:?путь}"
  [[ -r "$OCT_CFG" ]] || return 0
  python3 - "$OCT_CFG" "$path" <<'PY' 2>/dev/null
import json, sys
f, path = sys.argv[1], sys.argv[2]
try: d = json.load(open(f))
except Exception: sys.exit(0)
cur = d
for p in path.split('.'):
    if isinstance(cur, dict) and p in cur: cur = cur[p]
    else: sys.exit(0)
print(json.dumps(cur, ensure_ascii=False))
PY
}

oct_show_val() {
  local path="${1:?путь}" v
  v=$(oct_read "$path")
  [[ -z "$v" || "$v" == "null" ]] && { printf '—'; return 0; }
  v="${v%\"}"; v="${v#\"}"
  printf '%s' "$v"
}

oct_set_json() {
  local path="${1:?путь}" val="${2:?значение}"
  oc_cli config set "$path" "$val" --strict-json >/dev/null 2>&1
}

oct_set() {
  local key="${1:?ключ}" val="${2:?значение}"
  local line; line=$(oct_line "$key")
  [[ -n "$line" ]] || { printf '✗ неизвестный ключ: %s\n' "$key" >&2; return 1; }
  local grp _ path type enum _
  IFS='|' read -r grp _ path type enum _ <<< "$line"
  case "$type" in
    bool)
      case "$val" in
        true|false) ;;
        1|on|yes|вкл) val="true" ;;
        0|off|no|выкл) val="false" ;;
        *) printf '✗ для %s нужно true|false (или on|off)\n' "$key" >&2; return 1 ;;
      esac
      oct_set_json "$path" "$val" ;;
    choice)
      if [[ -n "$enum" && ",$enum," != *",$val,"* ]]; then
        printf '✗ для %s допустимо: %s\n' "$key" "$enum" >&2; return 1
      fi
      oct_set_json "$path" "\"$val\"" ;;
    int)
      [[ "$val" =~ ^[0-9]+$ ]] || { printf '✗ для %s нужно число\n' "$key" >&2; return 1; }
      oct_set_json "$path" "$val" ;;
    json)
      printf '%s' "$val" | python3 -c 'import json,sys; json.load(sys.stdin)' 2>/dev/null \
        || { printf '✗ для %s нужен валидный JSON\n' "$key" >&2; return 1; }
      oct_set_json "$path" "$val" ;;
    text|"")
      local esc="${val//\\/\\\\}"; esc="${esc//\"/\\\"}"
      oct_set_json "$path" "\"$esc\"" ;;
  esac
}

# ── профили ────────────────────────────────────────────────────────
oct_profiles() {
  cat <<'P'
prod      всё как на проде: Telegram partial + maxLines 16, TTS inbound +
          Grok eve + Fish Audio резерв, очередь telegram=followup,
          субагенты prefer/4, thinking выключен, Talk stt-tts (тишина 1000 мс)
telegram  только Telegram-тюнинг (стриминг, реакции, виджеты)
voice     только голос (TTS inbound + провайдер RouterAI + резерв Fish + экономия)
agents    только субагенты и reasoning
queue     только очередь сообщений
P
}

oct_profile_apply() {
  local p="${1:?профиль}"
  case "$p" in
    prod)
      # внутренние вызовы — молча, итог печатает вызывающий
      { oct_profile_apply telegram; oct_profile_apply voice;
        oct_profile_apply agents; oct_profile_apply queue;
        oct_profile_apply talk; oct_profile_apply access; } >/dev/null
      ;;
    telegram)
      oct_set widgets true
      oct_set streaming_mode partial
      oct_set streaming_preview_tool_progress true
      oct_set streaming_preview_command_text status
      oct_set streaming_max_lines 16
      oct_set rich_messages true
      oct_set ack_reaction '👀'
      oct_set ack_scope direct
      oct_set status_reactions true
      oct_set reaction_level minimal
      oct_set reaction_notifications own
      ;;
    voice)
      oct_set tts_auto inbound
      oct_set tts_mode final
      oct_set tts_provider openrouter
      oct_set tts_base_url 'https://routerai.ru/api/v1'
      oct_set tts_api_key '{"source":"store","provider":"store","id":"LLM_ROUTERAI_KEY"}'
      oct_set tts_model 'x-ai/grok-voice-tts-1.0'
      oct_set tts_voice eve
      oct_set tts_summary_model 'routerai/deepseek/deepseek-v4.1-flash-1214'
      oct_set tts_fallback_base_url 'https://routerai.ru/api/v1'
      oct_set tts_fallback_api_key '{"source":"store","provider":"store","id":"LLM_ROUTERAI_KEY"}'
      oct_set tts_fallback_model 'fish-audio/s3-pro'
      oct_set tts_fallback_voice alloy
      oct_set stt_enabled true
      oct_set stt_language ru
      oct_set stt_timeout 180
      ;;
    agents)
      oct_set think_default off
      oct_set reason_default off
      oct_set verbose_default off
      oct_set params_thinking false
      oct_set sub_delegation prefer
      oct_set sub_max_concurrent 4
      oct_set sub_max_children 8
      oct_set sub_timeout 3600
      oct_set sub_allow '["*"]'
      ;;
    queue)
      oct_set queue_telegram followup
      ;;
    talk)
      oct_set talk_provider openrouter
      oct_set talk_mode stt-tts
      oct_set talk_silence 1000
      ;;
    access)
      oct_set tools_deny '["x_search","gateway","ask_user","nodes","canvas","music_generate","video_generate"]'
      oct_set agent_to_agent true
      oct_set plugins_deny '["google"]'
      oct_set plugins_allow '["telegram","openai","memory-core","groq","admin-http-rpc","document-extract","file-transfer","memory-wiki","workboard","skill-workshop","tavily","talk-voice","device-pair"]'
      ;;
    *) printf '✗ неизвестный профиль: %s (см. aistack tuning profiles)\n' "$p" >&2; return 1 ;;
  esac
  return 0
}

# ── статус ─────────────────────────────────────────────────────────
oct_status() {
  local only="${1:-}" grp key path type enum why cur sub lastgrp="" first=1
  local seen_str=""
  printf '  %s%s%s\n' "$B" "$(cpad "ЧТО МЕНЯЕМ" 34)$(cpad "СЕЙЧАС" 24)КЛЮЧ" "$R"
  while IFS='|' read -r grp key path type enum why; do
    [[ -n "$key" ]] || continue
    [[ -n "$only" && "$grp" != "$only" ]] && continue
    sub=$(oct_subgroup "$key")
    if [[ "$grp" != "$lastgrp" ]]; then
      (( first )) || printf '\n'
      first=0
      printf '\n  %s── %s ──%s\n' "$B" "$grp" "$R"
      lastgrp="$grp"; seen_str=" "
    fi
    if [[ "$seen_str" != *" $sub "* ]]; then
      seen_str="$seen_str$sub "
      printf '  %s%s%s\n' "$DIM" "$sub" "$R"
    fi
    cur=$(oct_show_val "$path")
    [[ "$cur" == "—" ]] && cur="·"
    printf '  %s%s%s\n' "$(cpad "$(ctrunc "$(oct_label "$key")" 34)" 34)" "$(cpad "$(ctrunc "$cur" 24)" 24)" "$key"
  done < <(oct_catalog)
}

# ── TUI ────────────────────────────────────────────────────────────
oct_group_name() {
  case "$1" in
    telegram) printf 'Telegram — стриминг, вид, реакции, команды' ;;
    voice)    printf 'Голос — TTS, RouterAI, экономия' ;;
    agents)   printf 'Агенты — субагенты' ;;
    queue)    printf 'Очередь сообщений' ;;
    reasoning) printf 'Reasoning — thinking и verbose' ;;
    session)  printf 'Сессии — изоляция чатов' ;;
    talk)     printf 'Talk — голосовой чат в браузере' ;;
    access)   printf 'Доступ — инструменты и плагины' ;;
    browser)  printf 'Chrome-расширение и топология' ;;
    *)        printf '%s' "$1" ;;
  esac
}

# Главный экран: список групп
oct_menu() {
  local grp="${1:-}"
  [[ -n "$grp" ]] && { oct_menu_group "$grp"; return $?; }
  local a i=0 g n
  local -a gs=()
  while :; do
    local lines=("  Глубокая настройка OpenClaw: выбери раздел. Изменения — сразу," \
      "  через официальный openclaw config set (hot reload)." "" \
      "  ${B}РАЗДЕЛ${R}")
    i=0; gs=()
    for g in telegram voice agents queue reasoning session talk access browser; do
      i=$((i+1)); gs+=("$g")
      n=$(oct_catalog | awk -F'|' -v G="$g" '$1==G{c++} END{print c+0}')
      lines+=("  $(printf '%2d' $i)) $(cpad "$g" 11)$(cpad "$(oct_group_name "$g")" 44)${n} кл.")
    done
    lines+=("" "  P) применить профиль prod (всё как на проде)" \
      "  S) показать все настройки списком" \
      "  0) Назад")
    _clr
    box "Настройки OpenClaw" "${lines[@]}"
    printf '%s> %s' "$C2" "$R"
    IFS= read -r a || return 0
    case "$a" in
      0|q|Q) return 0 ;;
      p|P)
        local ok; printf '  применить профиль prod? [y/N]: '; IFS= read -r ok
        if [[ "$ok" == "y" || "$ok" == "Y" || "$ok" == "д" || "$ok" == "да" ]]; then
          oct_profile_apply prod >/dev/null && printf '  ✓ профиль prod применён\n' || printf '  ✗ ошибка\n'
        fi
        pause ;;
      s|S)
        [[ "$grp" == "browser" ]] || continue
        _clr
        bm_topology_status
        echo
        if oc_is_remote; then
          bm_pair node || true
        else
          echo "  browser-node: на Mac выполни  aistack browser pair node"
          echo "  direct-remote: здесь  aistack browser pair direct wss://<домен>"
        fi
        pause ;;
      s|S) _clr; oct_status; pause ;;
      *)
        if [[ "$a" =~ ^[0-9]+$ ]] && (( a >= 1 && a <= i )); then
          oct_menu_group "${gs[$((a-1))]}"
        fi ;;
    esac
  done
}

# Экран группы: ключи, сгруппированные по подгруппам
oct_menu_group() {
  local grp="${1:?группа}" a i sub key path type enum why cur n
  local -a rows=() order=()
  local subs_str=" "
  # порядок подгрупп — по первому появлению в каталоге
  while IFS='|' read -r g key path type enum why; do
    [[ "$g" == "$grp" ]] || continue
    sub=$(oct_subgroup "$key")
    if [[ "$subs_str" != *" $sub "* ]]; then subs_str="$subs_str$sub "; order+=("$sub"); fi
  done < <(oct_catalog)
  while :; do
    local lines=("  ${DIM}значение меняется сразу · 0 — назад${R}")
    i=0; rows=()
    local sg
    for sg in "${order[@]}"; do
      lines+=("" "  ${B}${sg}${R}")
      while IFS='|' read -r g key path type enum why; do
        [[ "$g" == "$grp" ]] || continue
        [[ "$(oct_subgroup "$key")" == "$sg" ]] || continue
        i=$((i+1)); rows+=("$key|$path|$type|$enum|$why")
        cur=$(oct_show_val "$path")
        [[ "$cur" == "—" ]] && cur="·"
        local mark="  "
        if [[ "$type" == "bool" ]]; then
          [[ "$cur" == "true" ]] && mark="${OK}●${R} " || mark="${DIM}○${R} "
        fi
        lines+=("  ${mark}$(printf '%2d' $i)) $(cpad "$(ctrunc "$(oct_label "$key")" 32)" 33)$(ctrunc "$cur" 20)")
      done < <(oct_catalog)
    done
    if [[ "$grp" == "browser" ]]; then
      lines+=("" "  S) статус топологии и pairing-строка")
    fi
    lines+=("" "  P) профиль prod  ·  0) Назад")
    _clr
    box "$(oct_group_name "$grp")" "${lines[@]}"
    printf '%s> %s' "$C2" "$R"
    IFS= read -r a || return 0
    case "$a" in
      0|q|Q) return 0 ;;
      p|P)
        local ok; printf '  применить профиль prod? [y/N]: '; IFS= read -r ok
        if [[ "$ok" == "y" || "$ok" == "Y" || "$ok" == "д" || "$ok" == "да" ]]; then
          oct_profile_apply prod >/dev/null && printf '  ✓ профиль prod применён\n' || printf '  ✗ ошибка\n'
        fi
        pause ;;
      *)
        if [[ "$a" =~ ^[0-9]+$ ]] && (( a >= 1 && a <= i )); then
          local row="${rows[$((a-1))]}"
          IFS='|' read -r key path type enum why <<< "$row"
          oct_menu_edit "$key" "$path" "$type" "$enum" "$why"
        fi ;;
    esac
  done
}

oct_menu_edit() {
  local key="$1" path="$2" type="$3" enum="$4" why="$5" cur
  cur=$(oct_show_val "$path")
  _clr
  local lines=("  ${B}$(oct_label "$key")${R}" "  $why" "" \
    "  ${DIM}ключ: $key${R}" "  ${DIM}путь: $path${R}" \
    "  сейчас: ${B}${cur}${R}" "")
  case "$type" in
    bool)
      local m1=" " m2=" "; [[ "$cur" == "true" ]] && m1="✓"; [[ "$cur" == "false" ]] && m2="✓"
      lines+=("  ${m1} 1) включить (true)" "  ${m2} 2) выключить (false)" "" "  0) Назад")
      box "$(oct_label "$key")" "${lines[@]}"
      ask_num "Выбор [0-2]: " || return 0
      case "$REPLY" in
        1) oct_set "$key" true  && printf '   ✓ %s = true\n' "$(oct_label "$key")" ;;
        2) oct_set "$key" false && printf '   ✓ %s = false\n' "$(oct_label "$key")" ;;
        *) return 0 ;;
      esac ;;
    choice)
      local -a vals; IFS=',' read -r -a vals <<< "$enum"
      local i=0 v
      for v in "${vals[@]}"; do
        i=$((i+1)); local mk="  "; [[ "$v" == "$cur" ]] && mk="✓ "
        lines+=("  ${mk}$i) $v")
      done
      lines+=("" "  0) Назад")
      box "$(oct_label "$key")" "${lines[@]}"
      ask_num "Выбор [0-$i]: " || return 0
      if [[ "$REPLY" =~ ^[0-9]+$ ]] && (( REPLY >= 1 && REPLY <= i )); then
        oct_set "$key" "${vals[$((REPLY-1))]}" \
          && printf '   ✓ %s = %s\n' "$(oct_label "$key")" "${vals[$((REPLY-1))]}" \
          || printf '   ✗ не удалось\n'
      fi ;;
    int|text|json|"")
      lines+=("  введи новое значение (Enter — оставить как есть):" "" "  0) Назад")
      box "$(oct_label "$key")" "${lines[@]}"
      printf '   > '; local val; IFS= read -r val || val=""
      [[ -z "$val" || "$val" == "0" ]] && return 0
      oct_set "$key" "$val" && printf '   ✓ %s = %s\n' "$(oct_label "$key")" "$val" \
        || printf '   ✗ не удалось (см. сообщение выше)\n' ;;
  esac
  sleep 1
}

# ── CLI ────────────────────────────────────────────────────────────
oct_cli() {
  local sub="${1:-status}"; shift || true
  case "$sub" in
    status|"") oct_status "${1:-}" ;;
    set)       oct_set "${1:?ключ}" "${2:?значение}" && printf '✓ %s = %s\n' "$1" "$2" ;;
    profile)   oct_profile_apply "${1:?профиль}" && printf '✓ профиль применён: %s\n' "$1" ;;
    profiles|list) oct_profiles ;;
    menu)      oct_menu "${1:-}" ;;
    *) printf 'использование: aistack tuning status|set <ключ> <знач>|profile <имя>|profiles|menu\n' >&2; return 1 ;;
  esac
}
