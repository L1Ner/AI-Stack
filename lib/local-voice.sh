#!/usr/bin/env bash
# Локальные резервы голоса (без интернета и без денег):
#   TTS — Piper (tts-local-cli, последний в цепочке fallback)
#   STT — whisper.cpp (OpenClaw сам подхватывает как local/whisper-cli)
#
#   aistack tts local status|on|off
#   aistack stt local status|on|off
#
# Ставится в /opt/aistack/piper-venv + /opt/aistack/piper-voices (TTS)
# и системный whisper.cpp + /usr/share/whisper-cpp (STT).

LV_ROOT="${AISTACK_LV_ROOT:-/opt/aistack}"
LV_VENV="$LV_ROOT/piper-venv"
LV_VOICES="$LV_ROOT/piper-voices"
LV_VOICE="ru_RU-irina-medium"
LV_VOICE_URL="https://huggingface.co/rhasspy/piper-voices/resolve/main/ru/ru_RU/irina/medium"
LV_WHISPER_DIR="/usr/share/whisper-cpp"
LV_WHISPER_MODEL="ggml-base.bin"
LV_WHISPER_URL="https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.bin"

lv_tts_installed() { [[ -x "$LV_VENV/bin/piper" && -r "$LV_VOICES/$LV_VOICE.onnx" ]]; }
lv_stt_installed() { command -v whisper-cli >/dev/null 2>&1 && [[ -r "$LV_WHISPER_DIR/$LV_WHISPER_MODEL" ]]; }

# ── TTS: Piper ─────────────────────────────────────────────────────
lv_tts_status() {
  echo "Локальный резерв TTS (Piper)"
  echo "────────────────────────────────────────────"
  if lv_tts_installed; then
    echo "  установлен: да"
    echo "  движок:     $LV_VENV/bin/piper"
    echo "  голос:      $LV_VOICE ($(du -sh "$LV_VOICES" 2>/dev/null | cut -f1))"
  else
    echo "  установлен: нет"
  fi
  local cur; cur=$(oct_show_val tts.providers.tts-local-cli.command 2>/dev/null || true)
  if [[ -n "$cur" && "$cur" != "—" ]]; then
    echo "  в конфиге:  да ($cur)"
    echo "  позиция:    последний резерв (tts-local-cli, autoSelectOrder 1000)"
  else
    echo "  в конфиге:  нет"
  fi
}

lv_tts_on() {
  if ! lv_tts_installed; then
    echo "→ ставлю Piper в $LV_VENV (≈210 МБ) + голос $LV_VOICE (≈60 МБ)…"
    python3 -m venv "$LV_VENV" >/dev/null 2>&1 || { echo "✗ не удалось создать venv (нужен python3-venv)" >&2; return 1; }
    "$LV_VENV/bin/pip" install -q piper-tts >/dev/null 2>&1 || { echo "✗ pip install piper-tts не удался" >&2; return 1; }
    mkdir -p "$LV_VOICES"
    curl -sL -m 300 -o "$LV_VOICES/$LV_VOICE.onnx" "$LV_VOICE_URL/$LV_VOICE.onnx" || { echo "✗ не скачался голос" >&2; return 1; }
    curl -sL -m 60 -o "$LV_VOICES/$LV_VOICE.onnx.json" "$LV_VOICE_URL/$LV_VOICE.onnx.json" || true
    chmod -R a+rX "$LV_VENV" "$LV_VOICES" 2>/dev/null || true
    chmod a+rx "$LV_VENV/bin/piper" 2>/dev/null || true
  fi
  # проверка синтеза до записи в конфиг
  local out; out=$(mktemp --suffix=.wav 2>/dev/null || mktemp /tmp/lv-XXXX.wav)
  if ! printf 'Проверка локального синтеза.' | "$LV_VENV/bin/piper" -m "$LV_VOICES/$LV_VOICE.onnx" -f "$out" >/dev/null 2>&1; then
    rm -f "$out"; echo "✗ Piper не синтезирует — конфиг не изменён" >&2; return 1
  fi
  local sz; sz=$(file_size "$out"); rm -f "$out"
  (( sz > 1000 )) || { echo "✗ пустой wav ($sz Б) — конфиг не изменён" >&2; return 1; }

  local cfg
  cfg=$(python3 - "$LV_VENV/bin/piper" "$LV_VOICES/$LV_VOICE.onnx" <<'PY'
import json, sys
print(json.dumps({"command": sys.argv[1], "args": ["-m", sys.argv[2], "-f", "{{OutputPath}}"], "outputFormat": "wav", "timeoutMs": 60000}, ensure_ascii=False))
PY
)
  oc_cli config set tts.providers.tts-local-cli "$cfg" --strict-json >/dev/null 2>&1 \
    || { echo "✗ не удалось записать конфиг" >&2; return 1; }
  echo "✓ локальный резерв TTS включён (Piper · $LV_VOICE, $(( sz / 1024 )) КБ тест)"
  echo "  цепочка: основная → Fish → Microsoft → Piper"
}

lv_tts_off() {
  oc_cli config unset tts.providers.tts-local-cli >/dev/null 2>&1 || true
  echo "✓ локальный резерв TTS отключён (файлы в $LV_ROOT остались)"
}

# ── STT: whisper.cpp ───────────────────────────────────────────────
lv_stt_status() {
  echo "Локальный резерв STT (whisper.cpp)"
  echo "────────────────────────────────────────────"
  if lv_stt_installed; then
    echo "  установлен: да"
    echo "  движок:     $(command -v whisper-cli)"
    echo "  модель:     $LV_WHISPER_DIR/$LV_WHISPER_MODEL ($(du -h "$LV_WHISPER_DIR/$LV_WHISPER_MODEL" 2>/dev/null | cut -f1))"
  else
    echo "  установлен: нет"
  fi
  # OpenClaw сам находит local/whisper-cli, если бинарь и модель на месте
  if command -v openclaw >/dev/null 2>&1; then
    local seen
    seen=$(oc_cli infer audio providers 2>/dev/null | grep -c '"id":"local/whisper-cli"' || true)
    [[ "$seen" -gt 0 ]] && echo "  OpenClaw:   видит local/whisper-cli (авто-резерв)" || echo "  OpenClaw:   пока не видит"
  fi
}

lv_stt_on() {
  if ! command -v whisper-cli >/dev/null 2>&1; then
    echo "→ ставлю whisper.cpp из apt…"
    apt-get install -y -qq whisper.cpp >/dev/null 2>&1 || { echo "✗ apt install whisper.cpp не удался" >&2; return 1; }
  fi
  mkdir -p "$LV_WHISPER_DIR"
  if [[ ! -r "$LV_WHISPER_DIR/$LV_WHISPER_MODEL" ]]; then
    echo "→ качаю модель $LV_WHISPER_MODEL (≈141 МБ)…"
    curl -sL -m 300 -o "$LV_WHISPER_DIR/$LV_WHISPER_MODEL" "$LV_WHISPER_URL" || { echo "✗ не скачалась модель" >&2; return 1; }
    chmod a+r "$LV_WHISPER_DIR/$LV_WHISPER_MODEL"
  fi
  # проверка: синтезируем фразу Piper (или берём любой wav) и распознаём
  local wav; wav=$(mktemp /tmp/lv-stt-XXXX.wav)
  if lv_tts_installed; then
    printf 'Проверка локального распознавания.' | "$LV_VENV/bin/piper" -m "$LV_VOICES/$LV_VOICE.onnx" -f "$wav" >/dev/null 2>&1 || true
  fi
  local txt=""
  if [[ -s "$wav" ]]; then
    txt=$(whisper-cli -m "$LV_WHISPER_DIR/$LV_WHISPER_MODEL" -f "$wav" -l ru -nt 2>/dev/null | tr -d '\n' | sed 's/^ *//')
  fi
  rm -f "$wav"
  if [[ -n "$txt" ]]; then
    echo "✓ локальный STT включён (whisper.cpp · $LV_WHISPER_MODEL)"
    echo "  проверка: «$(printf '%s' "$txt" | cut -c1-80)»"
  else
    echo "✓ whisper.cpp и модель на месте (тестовая фраза не распознана — проверьте вручную)"
  fi
  echo "  OpenClaw подхватывает local/whisper-cli сам — как последний резерв после groq/routerai"
}

lv_stt_off() {
  echo "ℹ whisper.cpp — системный бинарь, OpenClaw использует его только как резерв."
  echo "  Чтобы убрать: apt-get remove whisper.cpp && rm -rf $LV_WHISPER_DIR"
}

# ── CLI ────────────────────────────────────────────────────────────
lv_cli() {  # lv_cli tts|stt status|on|off
  local kind="${1:-}" sub="${2:-status}"
  case "$kind:$sub" in
    tts:status) lv_tts_status ;;
    tts:on)     lv_tts_on ;;
    tts:off)    lv_tts_off ;;
    stt:status) lv_stt_status ;;
    stt:on)     lv_stt_on ;;
    stt:off)    lv_stt_off ;;
    *) printf 'использование: aistack %s local status|on|off\n' "${kind:-tts|stt}" >&2; return 1 ;;
  esac
}
