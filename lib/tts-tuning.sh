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

TT_CFG="${AISTACK_OC_JSON:-${OPENCLAW_HOME:-/home/openclaw}/.openclaw/openclaw.json}"
TT_EP="https://routerai.ru/api/v1"

# ── каталог моделей ────────────────────────────────────────────────
# Формат: id|подпись|цена_замера|флаги|пояснение
#   флаги: ru (русские голоса в списке), wav (возвращает WAV), '' 
tt_catalog() {
  cat <<'C'
google/gemini-3.8-flash-lite-tts|Gemini 3.8 Flash Lite TTS|0.1151|ru|самая дешёвая из «хороших»; 30 голосов; RU звучит хорошо
google/gemini-3.8-flash-tts|Gemini 3.8 Flash TTS|0.1662|ru|тот же голос, чуть богаче; 30 голосов
x-ai/grok-voice-tts-1.0|Grok Voice TTS 1.0|0.1513||5 голосов (eve, ara, rex, sal, leo); 20+ языков, авто-язык
heygen/heygen-voice-1-turbo|HeyGen Voice Turbo|0.0404||очень дёшево; 39 языков; 24 голоса
microsoft/mai-voice-2.1-flash|Microsoft MAI-Voice-2.1 Flash|0.1513|ru|4 русских голоса (Masha, Lev, Grant, Harper); 23 языка
microsoft/mai-voice-2.1|Microsoft MAI-Voice-2.1|0.2219|ru|то же, качественнее (не flash)
fish-audio/s3-pro|Fish Audio S3 Pro|0.2652||флагман Fish; выразительный; голос не задаётся списком
speechify/simba-3.5|Speechify Simba 3.5|0.1513||48 языков; 20 голосов
qwen/qwen3-tts-1.7b|Qwen3 TTS 1.7B|0.2825|ru|10 языков, русский в списке; 9 голосов
deepgram/flux-tts|Deepgram Flux TTS|0.4540|ru|239 голосов, из них 9 русских (natalia, polina, …)
elevenlabs/eleven-flash-v2.5|ElevenLabs Flash v2.5|0.4237||ультранизкая задержка; дешевле v4 вдвое
elevenlabs/eleven-v4|ElevenLabs v4|0.8474||дорогая, самая выразительная; 21 голос
minimax/speech-2.8-turbo|MiniMax Speech 2.8 Turbo|0.6053||45 голосов
minimax/speech-2.8-hd|MiniMax Speech 2.8 HD|1.0089||самая дорогая
hexgrad/kokoro-82m|Kokoro 82M|0.0100||почти бесплатно, но 8 языков и без явного RU
C
}

tt_model_line() { tt_catalog | awk -F'|' -v m="${1:?модель}" '$1==m{print; exit}'; }

# ── голоса модели (из каталога RouterAI / кэш) ────────────────────
TT_CACHE="${AISTACK_TTS_CACHE:-/tmp/aistack-tts-models.json}"

tt_fetch_catalog() {
  [[ -s "$TT_CACHE" ]] && return 0
  local key; key=$(tt_key) || return 1
  curl -s -m 25 -H "Authorization: Bearer $key" "$TT_EP/models" -o "$TT_CACHE" 2>/dev/null || return 1
  [[ -s "$TT_CACHE" ]] || return 1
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
    k=$(python3 - <<'PY' 2>/dev/null
import sqlite3
try:
    con = sqlite3.connect('file:/home/openclaw/.openclaw/state/openclaw.sqlite?mode=ro', uri=True)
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
  local auto mode prov model voice sum
  auto=$(tt_read tts.auto); mode=$(tt_read tts.mode); prov=$(tt_read tts.provider)
  model=$(tt_read tts.providers.openrouter.model); voice=$(tt_read tts.providers.openrouter.speakerVoice)
  sum=$(tt_read tts.summaryModel)
  printf '  провайдер : %s\n' "${prov:-(не задан)}"
  printf '  модель    : %s\n' "${model:-(не задана)}"
  printf '  голос     : %s\n' "${voice:-(не задан)}"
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
  sz=$(stat -c%s "$out" 2>/dev/null || echo 0)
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
  oc_cli config set tts.provider openrouter --strict-json >/dev/null 2>&1 || return 1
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
  local a i=0 m line label flags note cost voices cur_model cur_voice
  local -a mids=()
  cur_model=$(tt_read tts.providers.openrouter.model)
  cur_voice=$(tt_read tts.providers.openrouter.speakerVoice)
  while :; do
    local lines=("  Сейчас: ${cur_model:-—} · ${cur_voice:-—}" "" \
      "  Цена — замер на одном тексте (~6 с аудио), единицы биллинга RouterAI." "")
    i=0; mids=()
    while IFS='|' read -r m label cost flags note; do
      [[ -n "$m" ]] || continue
      i=$((i+1)); mids+=("$m")
      local mark="  "
      [[ "$m" == "$cur_model" ]] && mark="✓ "
      lines+=("  ${mark}$(printf '%2d' $i)) $(cpad "$label" 30) $(printf '%8s' "$cost")  $(ctrunc "$note" 40)")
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
    models)    tt_catalog | awk -F'|' '{printf "  %-36s %-30s %8s  %s\n", $1, $2, $3, $5}' ;;
    voices)    tt_voices "${1:?модель}" | sed 's/^/  /' ;;
    set)       tt_set "${1:?модель}" "${2:-}" ;;
    menu)      tt_menu ;;
    probe)     tt_probe "${1:?модель}" "${2:-}" ;;
    *) printf 'использование: aistack tts status|models|voices <модель>|set <модель> [голос]|menu\n' >&2; return 1 ;;
  esac
}
