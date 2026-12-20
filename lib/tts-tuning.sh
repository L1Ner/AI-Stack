#!/usr/bin/env bash
# Выбор TTS-модели и голоса RouterAI (для tts.provider=openrouter + baseUrl routerai).
#
#   aistack tts status              что сейчас стоит
#   aistack tts models              модели с ценой (замер на одном тексте)
#   aistack tts voices <модель>     голоса модели
#   aistack tts set <модель> [голос] применить (с проверкой синтеза)
#   aistack tts menu                интерактивный выбор (TUI)
#
# Цены — фактические: POST /audio/speech → x-generation-id →
# GET /api/v1/generation?id=... → total_cost. Один и тот же текст,
# ~95 символов, ~6 с аудио. Единицы — как в биллинге RouterAI.

TT_CFG="${AISTACK_OC_JSON:-$(oc_json_path 2>/dev/null || echo /home/openclaw/.openclaw/openclaw.json)}"
TT_EP="https://routerai.ru/api/v1"

# ── каталог моделей ────────────────────────────────────────────────
# Формат: id|подпись|цена_замера|флаги|пояснение
#   флаги: ru (русские голоса в списке), wav (возвращает WAV), '' 
# Формат: id|подпись|цена|флаги|пояснение|скорость_с
#   скорость — среднее из 3 замеров (один и тот же текст ~60 символов), сек.
#   флаги: ru — есть русские голоса
tt_catalog() {
  cat <<'C'
x-ai/grok-voice-tts-1.0|Grok Voice TTS 1.0|0.1513||5 голосов, 20+ языков|1.17
fish-audio/s3-pro|Fish Audio S3 Pro|0.2652||флагман Fish, живой|1.18
microsoft/mai-voice-2.1|Microsoft MAI-Voice-2.1|0.2219|ru|то же, качественнее|1.93
elevenlabs/eleven-v4|ElevenLabs v4|0.8474||дорогая, выразительная|2.09
google/gemini-3.8-flash-lite-tts|Gemini 3.8 Flash Lite TTS|0.1151|ru|самая дешёвая, RU ок|2.76
google/gemini-3.8-flash-tts|Gemini 3.8 Flash TTS|0.1662|ru|тот же голос, чуть богаче|
microsoft/mai-voice-2.1-flash|Microsoft MAI-Voice-2.1 Flash|0.1513|ru|4 русских голоса, 23 языка|
heygen/heygen-voice-1-turbo|HeyGen Voice Turbo|0.0404||очень дёшево, 39 языков|
speechify/simba-3.5|Speechify Simba 3.5|0.1513||48 языков, 20 голосов|
qwen/qwen3-tts-1.7b|Qwen3 TTS 1.7B|0.2825|ru|10 языков, 9 голосов|
deepgram/flux-tts|Deepgram Flux TTS|0.4540|ru|239 голосов, 9 русских|
elevenlabs/eleven-flash-v2.5|ElevenLabs Flash v2.5|0.4237||вдвое дешевле v4|
minimax/speech-2.8-turbo|MiniMax Speech 2.8 Turbo|0.6053||45 голосов|
minimax/speech-2.8-hd|MiniMax Speech 2.8 HD|1.0089||самая дорогая|
hexgrad/kokoro-82m|Kokoro 82M|0.0100||почти бесплатно, но без RU|
C
}

tt_model_line() { tt_catalog | awk -F'|' -v m="${1:?модель}" '$1==m{print; exit}'; }

# ── голоса модели (из каталога RouterAI / кэш) ────────────────────
# кэш каталога моделей RouterAI: /var/cache/aistack (переживает перезагрузку),
# иначе /tmp; обновляется, если старше 7 дней
TT_CACHE="${AISTACK_TTS_CACHE:-/var/cache/aistack/rai-models.json}"
TT_CACHE_TTL="${AISTACK_TTS_CACHE_TTL:-604800}"

tt_fetch_catalog() {
  local key now mtime
  if [[ -s "$TT_CACHE" ]]; then
    now=$(date +%s); mtime=$(file_mtime "$TT_CACHE")
    (( now - mtime < TT_CACHE_TTL )) && return 0
  fi
  # каталог нужен только для списка голосов; без ключа — пробуем старый кэш
  key=$(tt_key) || { [[ -s "$TT_CACHE" ]] && return 0 || return 1; }
  mkdir -p "$(dirname "$TT_CACHE")" 2>/dev/null || TT_CACHE=/tmp/aistack-tts-models.json
  curl -s -m 25 -H "Authorization: Bearer $key" "$TT_EP/models" -o "${TT_CACHE}.tmp" 2>/dev/null || { rm -f "${TT_CACHE}.tmp"; [[ -s "$TT_CACHE" ]] && return 0 || return 1; }
  if [[ -s "${TT_CACHE}.tmp" ]]; then mv -f "${TT_CACHE}.tmp" "$TT_CACHE"; else rm -f "${TT_CACHE}.tmp"; [[ -s "$TT_CACHE" ]] && return 0 || return 1; fi
}

# tt_voices <модель> — список голосов (по одному в строке), с фильтром ru для многоязычных
tt_voices() {
  local model="${1:?модель}" raw
  tt_fetch_catalog || return 1
  raw=$(python3 - "$TT_CACHE" "$model" <<'PY' 2>/dev/null
import json, sys
f, mid = sys.argv[1], sys.argv[2]
d = json.load(open(f))
items = d if isinstance(d, list) else (d.get('data') or d.get('models') or [])
for m in items:
    if str(m.get('id')) == mid:
        v = m.get('supported_tts_voices') or []
        # микрофонные/русские фильтруем: если есть ru-*, показываем только их
        ru = [x for x in v if str(x).lower().endswith('-ru') or str(x).startswith('ru-')]
        out = ru if ru else v
        print('\n'.join(out))
        break
PY
)
  printf '%s\n' "$raw"
}

# ── ключ RouterAI ──────────────────────────────────────────────────
tt_key() {
  local k=""
  type keys_get >/dev/null 2>&1 && k=$(keys_get LLM_ROUTERAI_KEY 2>/dev/null)
  if [[ -z "$k" ]]; then
    # secret-kind: openclaw secrets store get не отдаёт, читаем из sqlite (root)
    k=$(AISTACK_STATE_DIR="$(oc_state_dir 2>/dev/null || echo /home/openclaw/.openclaw/state)" python3 - <<'PY' 2>/dev/null
import sqlite3
try:
    import os
    db = os.environ.get('AISTACK_STATE_DIR', '/home/openclaw/.openclaw/state') + '/openclaw.sqlite'
    con = sqlite3.connect('file:' + db + '?mode=ro', uri=True)
    r = con.execute("select value from secret_store_entries where name='LLM_ROUTERAI_KEY' and deleted_at_ms is null").fetchone()
    print(r[0] if r and r[0] else '')
except Exception:
    pass
PY
)
  fi
  [[ -n "$k" ]] || return 1
  printf '%s' "$k"
}

# ── текущее состояние ──────────────────────────────────────────────
tt_read() {
  local path="${1:?путь}"
  [[ -r "$TT_CFG" ]] || return 0
  python3 - "$TT_CFG" "$path" <<'PY' 2>/dev/null
import json, sys
f, path = sys.argv[1], sys.argv[2]
try: d = json.load(open(f))
except Exception: sys.exit(0)
cur = d
for p in path.split('.'):
    if isinstance(cur, dict) and p in cur: cur = cur[p]
    else: sys.exit(0)
print(cur if isinstance(cur, str) else json.dumps(cur, ensure_ascii=False))
PY
}

tt_status() {
  local auto mode prov model voice sum fb fbvoice fburl
  auto=$(tt_read tts.auto); mode=$(tt_read tts.mode); prov=$(tt_read tts.provider)
  model=$(tt_read tts.providers.openrouter.model); voice=$(tt_read tts.providers.openrouter.speakerVoice)
  sum=$(tt_read tts.summaryModel)
  fb=$(tt_read tts.providers.openai.model)
  fbvoice=$(tt_read tts.providers.openai.speakerVoice); [[ "$fbvoice" == "—" || -z "$fbvoice" ]] && fbvoice=$(tt_read tts.providers.openai.voice)
  fburl=$(tt_read tts.providers.openai.baseUrl)
  local loc; loc=$(tt_read tts.providers.tts-local-cli.command)
  printf '  провайдер : %s\n' "${prov:-(не задан)}"
  printf '  основная  : %s · %s\n' "${model:-(не задана)}" "${voice:-(—)}"
  if [[ -n "$fb" ]]; then
    printf '  резерв    : %s · %s (провайдер openai, %s)\n' "$fb" "${fbvoice:-(—)}" "${fburl:-свой baseUrl}"
  else
    printf '  резерв    : — (не настроен)\n'
  fi
  if [[ -n "$loc" && "$loc" != "—" ]]; then
    printf '  локальный : Piper (%s)\n' "$loc"
  else
    printf '  локальный : — (не включён: aistack tts local on)\n'
  fi
  printf '  озвучка   : auto=%s mode=%s\n' "${auto:-(—)}" "${mode:-(—)}"
  printf '  суммариз. : %s\n' "${sum:-(основная модель)}"
}

# ── проверка синтеза ───────────────────────────────────────────────
# tt_probe <модель> <голос> → 0 ок, печатает размер и content-type
tt_probe() {
  local model="${1:?модель}" voice="${2:-}" key out code ct sz
  key=$(tt_key) || { printf 'нет ключа RouterAI\n' >&2; return 1; }
  out=$(mktemp)
  code=$(curl -s -m 60 -D "${out}.hdr" -o "$out" -w '%{http_code}' \
    -X POST "$TT_EP/audio/speech" \
    -H "Authorization: Bearer $key" -H "Content-Type: application/json" \
    -d "$(python3 -c "import json,sys; print(json.dumps({'model':sys.argv[1],'input':'Проверка синтеза речи','voice':sys.argv[2],'response_format':'mp3'}))" "$model" "$voice")" 2>/dev/null)
  sz=$(file_size "$out")
  ct=$(grep -i '^content-type' "${out}.hdr" 2>/dev/null | tr -d '\r' | awk '{print $2}')
  rm -f "$out" "${out}.hdr"
  if [[ "$code" == "200" ]] && (( sz > 3000 )); then
    printf 'ok %s %s' "$sz" "${ct:-?}"; return 0
  fi
  printf 'fail http=%s size=%s' "$code" "$sz"; return 1
}

# ── запись в конфиг ────────────────────────────────────────────────
tt_apply() {
  local model="${1:?модель}" voice="${2:-}"
  # все значения — валидный JSON (--strict-json), строки в кавычках
  oc_cli config set tts.provider '"openrouter"' --strict-json >/dev/null 2>&1 || return 1
  oc_cli config set tts.providers.openrouter.baseUrl "\"$TT_EP\"" --strict-json >/dev/null 2>&1 || return 1
  oc_cli config set tts.providers.openrouter.model "\"$model\"" --strict-json >/dev/null 2>&1 || return 1
  if [[ -n "$voice" ]]; then
    oc_cli config set tts.providers.openrouter.speakerVoice "\"$voice\"" --strict-json >/dev/null 2>&1 || return 1
  fi
  return 0
}

tt_set() {
  local model="${1:?модель}" voice="${2:-}" res
  if ! res=$(tt_probe "$model" "$voice"); then
    printf '✗ синтез не удался (%s) — конфиг не изменён\n' "$res" >&2
    return 1
  fi
  tt_apply "$model" "$voice" || { printf '✗ не удалось записать конфиг\n' >&2; return 1; }
  printf '✓ TTS: %s' "$model"; [[ -n "$voice" ]] && printf ' · голос %s' "$voice"; printf ' (проверка: %s)\n' "$res"
}

# ── TUI ────────────────────────────────────────────────────────────
tt_menu() {
  local a i=0 m label cost flags note cur_model cur_voice fb_model
  local -a mids=()
  cur_model=$(tt_read tts.providers.openrouter.model)
  cur_voice=$(tt_read tts.providers.openrouter.speakerVoice)
  fb_model=$(tt_read tts.providers.openai.model)
  while :; do
    local lines=("  ${B}Основная:${R} ${cur_model:-—} · голос ${cur_voice:-—}" \
      "  ${B}Резерв:${R}   ${fb_model:-—}  ${DIM}(OpenClaw → voice → Резерв)${R}" "" \
      "  Цена — замер на одном тексте (~6 с аудио), единицы биллинга RouterAI." "" \
      "  ${B}МОДЕЛЬ                              ЦЕНА   СЕК  ЧЕМ ХОРОША${R}")
    i=0; mids=()
    while IFS='|' read -r m label cost flags note spd; do
      [[ -n "$m" ]] || continue
      i=$((i+1)); mids+=("$m")
      local mark="  "
      [[ "$m" == "$cur_model" ]] && mark="${OK}✓${R} "
      lines+=("  ${mark}$(printf '%2d' $i)) $(cpad "$(ctrunc "$label" 30)" 31)$(cpad "$cost" 7)$(cpad "${spd:-—}" 5)$(ctrunc "$note" 25)")
    done < <(tt_catalog)
    lines+=("" "  0) Назад")
    _clr
    box "Синтез речи: модель и голос (RouterAI)" "${lines[@]}"
    ask_num "Выбор [0-$i]: " || continue
    a="$REPLY"
    [[ "$a" == "0" ]] && return 0
    if [[ "$a" =~ ^[0-9]+$ ]] && (( a >= 1 && a <= i )); then
      tt_choose_voice "${mids[$((a-1))]}"
      cur_model=$(tt_read tts.providers.openrouter.model)
      cur_voice=$(tt_read tts.providers.openrouter.speakerVoice)
    fi
  done
}

tt_choose_voice() {
  local model="${1:?модель}" a i=0 v
  local -a voices=()
  while IFS= read -r v; do [[ -n "$v" ]] && voices+=("$v"); done < <(tt_voices "$model")
  # если голосов нет — применить модель без голоса
  if (( ${#voices[@]} == 0 )); then
    _clr; box "Голос" "  у модели нет списка голосов — применяю модель без голоса" "" \
      "  модель: $model"
    if tt_set "$model" ""; then pause; else pause; fi
    return 0
  fi
  while :; do
    local lines=("  Модель: $model" "  Голосов: ${#voices[@]}" "")
    i=0
    for v in "${voices[@]}"; do
      i=$((i+1))
      local mark="  "; [[ "$v" == "$(tt_read tts.providers.openrouter.speakerVoice)" ]] && mark="✓ "
      lines+=("  ${mark}$(printf '%2d' $i)) $v")
    done
    lines+=("" "  0) Назад")
    _clr
    box "Голос для $model" "${lines[@]}"
    ask_num "Выбор [0-$i]: " || continue
    a="$REPLY"
    [[ "$a" == "0" ]] && return 0
    if [[ "$a" =~ ^[0-9]+$ ]] && (( a >= 1 && a <= i )); then
      local voice="${voices[$((a-1))]}"
      _clr
      box "Проверка" "  модель: $model" "  голос: $voice" "" "  синтезирую…"
      tt_set "$model" "$voice"
      pause
      return 0
    fi
  done
}

# ── CLI ────────────────────────────────────────────────────────────
tt_cli() {
  local sub="${1:-status}"; shift || true
  case "$sub" in
    status|"") tt_status ;;
    models)    printf '  %-36s %-30s %8s %6s  %s\n' "МОДЕЛЬ" "НАЗВАНИЕ" "ЦЕНА" "СЕК" "ЧЕМ ХОРОША"
               tt_catalog | awk -F'|' '{printf "  %-36s %-30s %8s %6s  %s\n", $1, $2, $3, ($6==""?"—":$6), $5}' ;;
    voices)    tt_voices "${1:?модель}" | sed 's/^/  /' ;;
    set)       tt_set "${1:?модель}" "${2:-}" ;;
    menu)      tt_menu ;;
    probe)     tt_probe "${1:?модель}" "${2:-}" ;;
    *) printf 'использование: aistack tts status|models|voices <модель>|set <модель> [голос]|menu\n' >&2; return 1 ;;
  esac
}
