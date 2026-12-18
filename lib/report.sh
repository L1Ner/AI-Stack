#!/usr/bin/env bash
# R9: отчёт «что изменилось» после установки/обновления.
#
#   aistack report            последний отчёт (что установлено / что не вышло)
#   aistack report --json     машиночитаемо
#   aistack report --history  история установок (последние 10)
#
# Источник: результаты engine.sh (/tmp/aistack-engine/{done,errors,skipped})
# + журнал /var/lib/aistack/install-history.log (пишется после каждой установки).

RPT_STATE="${AISTACK_STATE:-/tmp/aistack-engine}"
RPT_HISTORY="/var/lib/aistack/install-history.log"

# rpt_names — карта id → человеческое имя из services.d/*.yaml и TASKS
rpt_name() {
  local id="$1" n=""
  local root="${AISTACK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
  if [[ -r "$root/services.d/$id.yaml" ]]; then
    n=$(sed -n 's/^name:[[:space:]]*//p' "$root/services.d/$id.yaml" 2>/dev/null | head -1 | tr -d '"')
  fi
  [[ -n "$n" ]] || n="$id"
  printf '%s' "$n"
}

# rpt_save — записать итог текущей установки в историю
rpt_save() {
  local done_n=0 err_n=0 skip_n=0 ts ids=""
  ts=$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date +%Y-%m-%dT%H:%M:%S)
  [[ -r "$RPT_STATE/done" ]]    && done_n=$(grep -c . "$RPT_STATE/done" 2>/dev/null || true)
  [[ -r "$RPT_STATE/errors" ]]  && err_n=$(grep -c . "$RPT_STATE/errors" 2>/dev/null || true)
  [[ -r "$RPT_STATE/skipped" ]] && skip_n=$(grep -c . "$RPT_STATE/skipped" 2>/dev/null || true)
  done_n=${done_n:-0}; err_n=${err_n:-0}; skip_n=${skip_n:-0}
  [[ -r "$RPT_STATE/done" ]] && ids=$(tr '\n' ',' < "$RPT_STATE/done" 2>/dev/null | sed 's/,$//' || true)
  if mkdir -p "$(dirname "$RPT_HISTORY")" 2>/dev/null && [[ -w "$(dirname "$RPT_HISTORY")" ]]; then
    printf '%s|done=%s|err=%s|skip=%s|%s\n' "$ts" "$done_n" "$err_n" "$skip_n" "$ids" \
      >> "$RPT_HISTORY" 2>/dev/null || true
  fi
  return 0
}

# rpt_show [--json] — показать последний отчёт
rpt_show() {
  local json=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --json) json=1; shift ;;
      *) printf 'неизвестный аргумент: %s\n' "$1" >&2; return 1 ;;
    esac
  done

  local d="$RPT_STATE/done" e="$RPT_STATE/errors" s="$RPT_STATE/skipped"
  local nd=0 ne=0 ns=0
  [[ -r "$d" ]] && nd=$(grep -c . "$d" 2>/dev/null || echo 0)
  [[ -r "$e" ]] && ne=$(grep -c . "$e" 2>/dev/null || echo 0)
  [[ -r "$s" ]] && ns=$(grep -c . "$s" 2>/dev/null || echo 0)

  if (( json )); then
    local dj="" ej="" sj="" id nm esc sep=""
    if [[ -r "$d" ]]; then
      while IFS= read -r id; do
        [[ -n "$id" ]] || continue
        nm=$(rpt_name "$id"); esc=$(json_escape "$nm")
        dj+="${sep}{\"id\":\"$id\",\"name\":\"$esc\"}"
        sep=","
      done < "$d"
    fi
    sep=""
    if [[ -r "$e" ]]; then
      while IFS= read -r id; do
        [[ -n "$id" ]] || continue
        nm=$(rpt_name "$id"); esc=$(json_escape "$nm")
        ej+="${sep}{\"id\":\"$id\",\"name\":\"$esc\"}"
        sep=","
      done < "$e"
    fi
    sep=""
    if [[ -r "$s" ]]; then
      while IFS= read -r id; do
        [[ -n "$id" ]] || continue
        nm=$(rpt_name "$id"); esc=$(json_escape "$nm")
        sj+="${sep}{\"id\":\"$id\",\"name\":\"$esc\"}"
        sep=","
      done < "$s"
    fi
    printf '{"done":[%s],"errors":[%s],"skipped":[%s],"counts":{"done":%d,"errors":%d,"skipped":%d}}\n' \
      "$dj" "$ej" "$sj" "$nd" "$ne" "$ns"
    return 0
  fi

  if (( nd + ne + ns == 0 )); then
    printf 'Отчётов пока нет — установка ещё не запускалась.\n'
    printf '  запустить: aistack unattended   (или aistack menu → 1) Сервисы)\n'
    return 0
  fi

  printf '%bЧто изменилось (последняя установка):%b\n' "$C_BOLD" "$C_RESET"
  local id
  if (( nd > 0 )); then
    printf '  %b✓ установлено (%d):%b\n' "$C_GREEN" "$nd" "$C_RESET"
    while IFS= read -r id; do
      [[ -n "$id" ]] && printf '    %s\n' "$(rpt_name "$id")"
    done < "$d"
  fi
  if (( ne > 0 )); then
    printf '  %b✗ не вышло (%d):%b\n' "$C_RED" "$ne" "$C_RESET"
    while IFS= read -r id; do
      [[ -n "$id" ]] && printf '    %s\n' "$(rpt_name "$id")"
    done < "$e"
  fi
  if (( ns > 0 )); then
    printf '  %b○ пропущено (%d):%b\n' "$C_DIM" "$ns" "$C_RESET"
    while IFS= read -r id; do
      [[ -n "$id" ]] && printf '    %s\n' "$(rpt_name "$id")"
    done < "$s"
  fi
}

# rpt_history — история установок
rpt_history() {
  [[ -r "$RPT_HISTORY" ]] || { printf 'История установок пуста.\n'; return 0; }
  printf '%bИстория установок:%b\n' "$C_BOLD" "$C_RESET"
  tail -n 10 "$RPT_HISTORY" | while IFS='|' read -r ts done err skip ids; do
    printf '  %s  %s %s %s\n' "$ts" "$done" "$err" "$skip"
  done
}

# rpt_dispatch <args...>
rpt_dispatch() {
  local sub="${1:-show}"; shift || true
  case "$sub" in
    show|"") rpt_show "$@" ;;
    --json)  rpt_show --json ;;
    history) rpt_history ;;
    save)    rpt_save ;;
    *)       rpt_show "$@" ;;
  esac
}
