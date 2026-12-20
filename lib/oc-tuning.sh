#!/usr/bin/env bash
# Тонкая настройка OpenClaw (R14): единый каталог настроек, которые мы
# проверяем на проде. Группы: telegram, voice, agents, queue, reasoning.
#
#   aistack tuning status [группа]      текущие значения
#   aistack tuning set <ключ> <знач>    изменить одну настройку
#   aistack tuning profile <имя>        применить профиль
#   aistack tuning profiles             список профилей
#   aistack tuning menu                 интерактивный экран (TUI)
#
# Значения пишутся через официальный `openclaw config set <path> <json> --strict-json`.

OCT_CFG="${AISTACK_OC_JSON:-${OPENCLAW_HOME:-/home/openclaw}/.openclaw/openclaw.json}"

# ── каталог ────────────────────────────────────────────────────────
# Формат: группа|ключ|путь в openclaw.json|тип|значения|пояснение
oct_catalog() {
  cat <<'C'
telegram|tg_widgets|channels.telegram.widgets|bool||Виджеты Bot API 10.4 (интерактивные карточки в личке)
telegram|tg_streaming_mode|channels.telegram.streaming.mode|choice|off,partial,block,progress|Стриминг: partial — текст ответа в правящемся сообщении
telegram|tg_tool_progress|channels.telegram.streaming.preview.toolProgress|bool||Строки инструментов в partial-черновике
telegram|tg_command_text|channels.telegram.streaming.preview.commandText|choice|status,raw|В строках инструментов: status — только название
telegram|tg_max_lines|channels.telegram.streaming.progress.maxLines|int||Сколько строк бегущего лога в черновике (дефолт 8)
telegram|tg_max_line_chars|channels.telegram.streaming.progress.maxLineChars|int||Символов в одной строке лога (дефолт 120)
telegram|tg_rich_messages|channels.telegram.richMessages|bool||Нативные таблицы, details, формулы
telegram|tg_ack_reaction|channels.telegram.ackReaction|text||Эмодзи-подтверждение (например 👀)
telegram|tg_ack_scope|messages.ackReactionScope|choice|group-mentions,group-all,direct,all,off|Когда ставить ack
telegram|tg_status_reactions|messages.statusReactions.enabled|bool||Lifecycle-реакции 👀 → 🤔 → ✅/❌
telegram|tg_reaction_level|channels.telegram.reactionLevel|choice|off,minimal,ack,full|Уровень реакций агента
telegram|tg_reaction_notifications|channels.telegram.reactionNotifications|choice|off,own,all|О каких реакциях уведомлять
telegram|tg_commands_native|channels.telegram.commands.native|bool||Нативное меню команд бота
voice|tts_auto|tts.auto|choice|off,always,inbound,tagged|Авто-озвучка: inbound — только ответы на голосовые
voice|tts_mode|tts.mode|choice|final,all|Озвучивать только финальный ответ или все блоки
voice|tts_provider|tts.provider|text||Провайдер TTS: microsoft | openrouter
voice|tts_base_url|tts.providers.openrouter.baseUrl|text||Base URL OpenAI-совместимого TTS (routerai: https://routerai.ru/api/v1)
voice|tts_api_key|tts.providers.openrouter.apiKey|json||Ссылка на ключ в secret store, напр. {"source":"store","provider":"store","id":"LLM_ROUTERAI_KEY"}
voice|tts_model|tts.providers.openrouter.model|text||Модель TTS для openrouter (например elevenlabs/eleven-v4)
voice|tts_voice|tts.providers.openrouter.speakerVoice|text||Голос TTS (например alice)
voice|tts_summary_model|tts.summaryModel|text||Дешёвая модель для суммаризации длинных ответов перед TTS (по умолчанию — основная)
voice|tts_max_text|tts.maxTextLength|int||Максимум символов на один синтез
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
C
}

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
      # проверяем, что это валидный JSON, и пишем как есть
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
prod      всё как на проде: telegram partial + maxLines 16, TTS inbound +
          elevenlabs через RouterAI, очередь telegram=followup,
          субагенты prefer/4, thinking выключен
telegram  только Telegram-тюнинг (стриминг, реакции, виджеты)
voice     только голос (TTS inbound + провайдер)
agents    только субагенты и reasoning
queue     только очередь сообщений
P
}

oct_profile_apply() {
  local p="${1:?профиль}"
  case "$p" in
    prod)
      # внутренние вызовы — молча, итог печатаем один раз
      { oct_profile_apply telegram; oct_profile_apply voice;
        oct_profile_apply agents; oct_profile_apply queue; } >/dev/null
      ;;
    telegram)
      oct_set tg_widgets true
      oct_set tg_streaming_mode partial
      oct_set tg_tool_progress true
      oct_set tg_command_text status
      oct_set tg_max_lines 16
      oct_set tg_rich_messages true
      oct_set tg_ack_reaction '👀'
      oct_set tg_ack_scope direct
      oct_set tg_status_reactions true
      oct_set tg_reaction_level minimal
      oct_set tg_reaction_notifications own
      ;;
    voice)
      oct_set tts_auto inbound
      oct_set tts_mode final
      oct_set tts_provider openrouter
      oct_set tts_base_url 'https://routerai.ru/api/v1'
      oct_set tts_api_key '{"source":"store","provider":"store","id":"LLM_ROUTERAI_KEY"}'
      oct_set tts_model 'elevenlabs/eleven-v4'
      oct_set tts_voice alice
      oct_set tts_summary_model 'routerai/qwen/qwen3.8-flash'
      ;;
    agents)
      oct_set think_default off
      oct_set reason_default off
      oct_set verbose_default off
      oct_set params_thinking false
      oct_set sub_delegation prefer
      oct_set sub_max_concurrent 4
      ;;
    queue)
      oct_set queue_telegram followup
      ;;
    *) printf '✗ неизвестный профиль: %s (см. aistack tuning profiles)\n' "$p" >&2; return 1 ;;
  esac
  printf '✓ профиль применён: %s\n' "$p"
}

# ── статус ─────────────────────────────────────────────────────────
oct_status() {
  local only="${1:-}" grp key path type enum why cur last=""
  printf '  %-22s %-18s %s\n' "КЛЮЧ" "ЗНАЧЕНИЕ" "ЧТО ДЕЛАЕТ"
  while IFS='|' read -r grp key path type enum why; do
    [[ -n "$key" ]] || continue
    [[ -n "$only" && "$grp" != "$only" ]] && continue
    if [[ "$grp" != "$last" ]]; then
      printf '\n  %s\n' "── $grp ──"
      last="$grp"
    fi
    cur=$(oct_show_val "$path")
    printf '  %-22s %-18s %s\n' "$key" "$cur" "$why"
  done < <(oct_catalog)
}

# ── TUI ────────────────────────────────────────────────────────────
oct_menu() {
  local a i grp key path type enum why cur
  local -a rows=()
  while :; do
    local lines=("  Тонкие настройки OpenClaw. Выбери пункт — изменится сразу." "")
    i=0; rows=()
    while IFS='|' read -r grp key path type enum why; do
      [[ -n "$key" ]] || continue
      i=$((i+1)); rows+=("$grp|$key|$path|$type|$enum|$why")
      cur=$(oct_show_val "$path")
      lines+=("  $(printf '%2d' $i)) $(printf '%-22s' "$key") $(printf '%-16s' "$cur") $(ctrunc "$why" 34)")
    done < <(oct_catalog)
    lines+=("" "  P) профиль prod · 0) Назад")
    _clr
    box "Тонкие настройки OpenClaw" "${lines[@]}"
    ask_num "Выбор [0-$i]: " || continue
    a="$REPLY"
    case "$a" in
      0) return 0 ;;
      p|P) oct_profile_apply prod; pause; continue ;;
    esac
    if [[ "$a" =~ ^[0-9]+$ ]] && (( a >= 1 && a <= i )); then
      local row="${rows[$((a-1))]}"
      IFS='|' read -r grp key path type enum why <<< "$row"
      oct_menu_edit "$key" "$path" "$type" "$enum" "$why"
    fi
  done
}

oct_menu_edit() {
  local key="$1" path="$2" type="$3" enum="$4" why="$5" cur val
  cur=$(oct_show_val "$path")
  _clr
  box "$key" "  $why" "" "  путь: $path" "  сейчас: $cur" "" \
    "$( [[ "$type" == "bool" ]] && echo '  введи true / false' || ([[ "$type" == "choice" ]] && echo "  варианты: $enum" || echo '  введи новое значение'))" \
    "  0) Назад"
  printf '   > '; IFS= read -r val || return 0
  [[ "$val" == "0" || -z "$val" ]] && return 0
  oct_set "$key" "$val" && printf '   ✓ %s = %s\n' "$key" "$val" || printf '   ✗ не удалось\n'
  sleep 1
}

# ── CLI ────────────────────────────────────────────────────────────
oct_cli() {
  local sub="${1:-status}"; shift || true
  case "$sub" in
    status|"") oct_status "${1:-}" ;;
    set)       oct_set "${1:?ключ}" "${2:?значение}" && printf '✓ %s = %s\n' "$1" "$2" ;;
    profile)   oct_profile_apply "${1:?профиль}" ;;
    profiles|list) oct_profiles ;;
    menu)      oct_menu ;;
    *) printf 'использование: aistack tuning status|set <ключ> <знач>|profile <имя>|profiles|menu\n' >&2; return 1 ;;
  esac
}
