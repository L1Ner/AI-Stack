#!/usr/bin/env bash
# Тонкая настройка Telegram-канала OpenClaw (R14).
#
#   aistack telegram status            текущие значения всех настроек
#   aistack telegram set <key> <val>   изменить одну настройку
#   aistack telegram profile <имя>     профиль: quiet | progress | full
#   aistack telegram menu              интерактивный экран (TUI)
#
# Ключи — короткие имена (см. tg_catalog), значения пишутся через
# официальный `openclaw config set <path> <json> --strict-json`.

TG_CFG="${AISTACK_OC_JSON:-$(oc_json_path 2>/dev/null || echo /home/openclaw/.openclaw/openclaw.json)}"

# ── каталог настроек ───────────────────────────────────────────────
# Формат: key|путь в openclaw.json|тип|значения|пояснение
#   тип: bool | choice | text | int
tg_catalog() {
  cat <<'C'
widgets|channels.telegram.widgets|bool||Виджеты Bot API 10.4 (интерактивные карточки в личке)
streaming_mode|channels.telegram.streaming.mode|choice|off,partial,block,progress|Стриминг: partial — текст ответа в правящемся сообщении; progress — статус-черновик
streaming_tool_progress|channels.telegram.streaming.progress.toolProgress|bool||Показывать в progress-черновике строки инструментов
streaming_preview_tool_progress|channels.telegram.streaming.preview.toolProgress|bool||Показывать строки инструментов в partial/block-черновике
streaming_preview_command_text|channels.telegram.streaming.preview.commandText|choice|status,raw|В строках инструментов: status — только название, raw — сама команда
streaming_max_lines|channels.telegram.streaming.progress.maxLines|int||Сколько строк «бегущего лога» держать в черновике (дефолт 8; 16 — с запасом до лимита Telegram 4096)
streaming_max_line_chars|channels.telegram.streaming.progress.maxLineChars|int||Сколько символов в одной строке лога (дефолт 120; длинные пути режутся с …)
streaming_progress_narration|channels.telegram.streaming.progress.narration|bool||Utility-филлер статуса (Discord; на Telegram — только преамбула модели)
streaming_commentary|channels.telegram.streaming.progress.commentary|bool||Показывать «мысли вслух» модели отдельными строками
streaming_chunk_mode|channels.telegram.streaming.chunkMode|choice|length,newline|Как резать длинный текст: по символам или по абзацам
rich_messages|channels.telegram.richMessages|bool||Bot API 10.3: нативные таблицы, details, формулы
link_preview|channels.telegram.linkPreview|bool||Превью ссылок
markdown_tables|channels.telegram.markdown.tables|choice|off,bullets,code,block|Как рисовать таблицы
response_prefix|channels.telegram.responsePrefix|text||Префикс к каждому ответу бота (например 🤖)
commands_native|channels.telegram.commands.native|bool||Показывать в меню бота стандартные команды OpenClaw
commands_native_skills|channels.telegram.commands.nativeSkills|bool||Показывать в меню команды навыков
ack_reaction|channels.telegram.ackReaction|text||Эмодзи-подтверждение (например 👀). Пусто — выключить
ack_scope|messages.ackReactionScope|choice|group-mentions,group-all,direct,all,off|Когда ставить ack: direct — в личке
status_reactions|messages.statusReactions.enabled|bool||Lifecycle-реакции: 👀 → 🤔 → ✅ / ❌
reaction_level|channels.telegram.reactionLevel|choice|off,ack,minimal,extensive|Насколько агент сам ставит реакции
reaction_notifications|channels.telegram.reactionNotifications|choice|off,own,all|Присылать агенту события реакций
error_policy|channels.telegram.errorPolicy|choice|always,once,silent|Показывать ошибки в чат
silent_error_replies|channels.telegram.silentErrorReplies|bool||Ошибки без звука
history_limit|channels.telegram.historyLimit|int||Сколько сообщений группы держать в контексте
dm_history_limit|channels.telegram.dmHistoryLimit|int||То же для лички
reply_to_mode|channels.telegram.replyToMode|choice|off,first,all|Отвечать реплаем на сообщение
auto_topic_label|channels.telegram.autoTopicLabel|bool||Автопереименование DM-тем через LLM
join_intro|channels.telegram.joinIntro|bool||Приветствие при добавлении бота в группу
media_max_mb|channels.telegram.mediaMaxMb|int||Лимит медиа, МБ
actions_reactions|channels.telegram.actions.reactions|bool||Разрешить агенту ставить реакции
actions_send_message|channels.telegram.actions.sendMessage|bool||Разрешить отправку сообщений
actions_poll|channels.telegram.actions.poll|bool||Разрешить опросы
actions_delete_message|channels.telegram.actions.deleteMessage|bool||Разрешить удаление сообщений
actions_edit_message|channels.telegram.actions.editMessage|bool||Разрешить редактирование
actions_sticker|channels.telegram.actions.sticker|bool||Разрешить стикеры
actions_create_topic|channels.telegram.actions.createForumTopic|bool||Разрешить создание тем
actions_edit_topic|channels.telegram.actions.editForumTopic|bool||Разрешить правку тем
exec_approvals|channels.telegram.execApprovals.enabled|choice|auto,true,false|Подтверждение опасных команд через Telegram
C
}

# tg_path <key> — путь в openclaw.json для короткого ключа
tg_path() {
  local k="${1:?ключ}"
  tg_catalog | awk -F'|' -v k="$k" '$1==k{print $2; exit}'
}

# tg_read <path> — текущее значение из openclaw.json (JSON, пусто если нет)
tg_read() {
  local path="${1:?путь}"
  [[ -r "$TG_CFG" ]] || return 0
  python3 - "$TG_CFG" "$path" <<'PY' 2>/dev/null
import json, sys
f, path = sys.argv[1], sys.argv[2]
try:
    d = json.load(open(f))
except Exception:
    sys.exit(0)
cur = d
for p in path.split('.'):
    if isinstance(cur, dict) and p in cur:
        cur = cur[p]
    else:
        sys.exit(0)
print(json.dumps(cur, ensure_ascii=False))
PY
}

# tg_read_raw <path> — то же без кавычек (для показа человеку)
tg_show_val() {
  local path="${1:?путь}" v
  v=$(tg_read "$path")
  [[ -z "$v" || "$v" == "null" ]] && { printf '—'; return 0; }
  v="${v%\"}"; v="${v#\"}"
  printf '%s' "$v"
}

# tg_set_json <path> <json-значение> — записать через openclaw config set
tg_set_json() {
  local path="${1:?путь}" val="${2:?значение}"
  oc_cli config set "$path" "$val" --strict-json >/dev/null 2>&1
}

# tg_set <key> <value> — установить по короткому ключу
tg_set() {
  local key="${1:?ключ}" val="${2:?значение}"
  local line; line=$(tg_catalog | awk -F'|' -v k="$key" '$1==k{print; exit}')
  [[ -n "$line" ]] || { printf '✗ неизвестный ключ: %s\n' "$key" >&2; return 1; }
  local path type enum
  IFS='|' read -r _ path type enum _ <<< "$line"
  case "$type" in
    bool)
      case "$val" in
        true|false) ;;
        1|on|yes|вкл) val="true" ;;
        0|off|no|выкл) val="false" ;;
        *) printf '✗ для %s нужно true|false (или on|off)\n' "$key" >&2; return 1 ;;
      esac
      tg_set_json "$path" "$val" ;;
    choice)
      if [[ -n "$enum" && ",$enum," != *",$val,"* ]]; then
        printf '✗ для %s допустимо: %s\n' "$key" "$enum" >&2; return 1
      fi
      tg_set_json "$path" "\"$val\"" ;;
    int)
      [[ "$val" =~ ^[0-9]+$ ]] || { printf '✗ для %s нужно число\n' "$key" >&2; return 1; }
      tg_set_json "$path" "$val" ;;
    text|"")
      # строка: экранируем кавычки и обратные слэши
      local esc="${val//\\/\\\\}"; esc="${esc//\"/\\\"}"
      tg_set_json "$path" "\"$esc\"" ;;
  esac
}

# ── профили готовых наборов ────────────────────────────────────────
tg_profile_apply() {
  local p="${1:?профиль}"
  case "$p" in
    quiet)
      tg_set streaming_mode off
      tg_set status_reactions false
      tg_set ack_reaction '""' 2>/dev/null || tg_set_json channels.telegram.ackReaction '""'
      ;;
    progress)
      tg_set widgets true
      tg_set streaming_mode progress
      tg_set ack_reaction '👀'
      tg_set ack_scope direct
      tg_set status_reactions true
      tg_set reaction_level minimal
      tg_set reaction_notifications own
      tg_set actions_reactions true
      tg_set actions_send_message true
      tg_set actions_poll true
      tg_set actions_delete_message true
      tg_set actions_edit_message true
      tg_set actions_sticker true
      tg_set actions_create_topic true
      tg_set actions_edit_topic true
      ;;
    partial)
      # текст ответа стримится в правящемся сообщении + строки инструментов (только название)
      tg_set widgets true
      tg_set streaming_mode partial
      tg_set streaming_preview_tool_progress true
      tg_set streaming_preview_command_text status
      tg_set ack_reaction '👀'
      tg_set ack_scope direct
      tg_set status_reactions true
      tg_set reaction_level minimal
      tg_set reaction_notifications own
      tg_set actions_reactions true
      tg_set actions_send_message true
      tg_set actions_poll true
      tg_set actions_delete_message true
      tg_set actions_edit_message true
      tg_set actions_sticker true
      tg_set actions_create_topic true
      tg_set actions_edit_topic true
      ;;
    full)
      tg_profile_apply partial
      tg_set commands_native true
      tg_set link_preview true
      ;;
    *) printf '✗ неизвестный профиль: %s (quiet|progress|partial|full)\n' "$p" >&2; return 1 ;;
  esac
  printf '✓ профиль применён: %s\n' "$p"
}

# ── CLI: aistack telegram status ───────────────────────────────────
tg_status() {
  local key path type enum why cur
  printf '  %-24s %-16s %s\n' "КЛЮЧ" "ЗНАЧЕНИЕ" "ЧТО ДЕЛАЕТ"
  while IFS='|' read -r key path type enum why; do
    [[ -n "$key" ]] || continue
    cur=$(tg_show_val "$path")
    printf '  %-24s %-16s %s\n' "$key" "$cur" "$why"
  done < <(tg_catalog)
}

# ── CLI: aistack telegram set <key> <val> ──────────────────────────
tg_cli() {
  local sub="${1:-status}"; shift || true
  case "$sub" in
    status|"") tg_status ;;
    set) tg_set "${1:?ключ}" "${2:?значение}" && printf '✓ %s = %s\n' "$1" "$2" ;;
    profile) tg_profile_apply "${1:?профиль}" ;;
    *) printf 'использование: aistack telegram status|set|profile\n' >&2; return 1 ;;
  esac
}
