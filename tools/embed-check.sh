#!/usr/bin/env bash
# Сравнение эмбеддингов двух моделей на одном тексте.
# Использование:
#   embed-check.sh <endpoint1> <key1> <model1> <endpoint2> <key2> <model2> [текст]
# Печатает размерности, косинусную близость и расхождение в %.
set -uo pipefail
E1="${1:?endpoint1}"; K1="${2:-}"; M1="${3:?model1}"
E2="${4:?endpoint2}"; K2="${5:-}"; M2="${6:?model2}"
TXT="${7:-Тестовая фраза для сравнения векторов.}"

get_vec() {
  local ep="$1" key="$2" model="$3" out
  out=$(curl -s --max-time 30 "$ep/embeddings" \
        -H 'Content-Type: application/json' \
        ${key:+-H "Authorization: Bearer $key"} \
        -d "{\"model\":\"$model\",\"input\":\"$TXT\"}" 2>/dev/null)
  printf '%s' "$out" | python3 -c '
import json,sys
try:
    d=json.load(sys.stdin)
    v=d["data"][0]["embedding"] if isinstance(d.get("data"),list) else d["embedding"]
    print(" ".join(map(str,v)))
except Exception:
    pass'
}

V1=$(get_vec "$E1" "$K1" "$M1")
V2=$(get_vec "$E2" "$K2" "$M2")
[[ -z "$V1" || -z "$V2" ]] && { echo "не удалось получить векторы"; exit 1; }

python3 - "$V1" "$V2" <<'PY'
import sys, math
a=[float(x) for x in sys.argv[1].split()]
b=[float(x) for x in sys.argv[2].split()]
print(f"размерность 1: {len(a)}")
print(f"размерность 2: {len(b)}")
if len(a)!=len(b):
    print("ВЕКТОРЫ НЕСОВМЕСТИМЫ: разная размерность")
    sys.exit(2)
dot=sum(x*y for x,y in zip(a,b))
na=math.sqrt(sum(x*x for x in a)); nb=math.sqrt(sum(y*y for y in b))
cos=dot/(na*nb) if na and nb else 0
diff=(1-cos)*100
print(f"косинусная близость: {cos:.5f}")
print(f"расхождение: {diff:.2f}%")
print("СОВМЕСТИМЫ (расхождение < 1%)" if diff < 1 else "НЕ СОВМЕСТИМЫ — нужна переиндексация")
PY
