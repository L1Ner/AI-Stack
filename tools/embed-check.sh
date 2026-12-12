#!/usr/bin/env bash
# Сравнение эмбеддингов двух моделей на нескольких текстах.
#   embed-check.sh <endpoint1> <key1> <model1> <endpoint2> <key2> <model2> [--samples N]
set -uo pipefail
python3 - "$@" <<'PY'
import sys, json, math, urllib.request

args = [a for a in sys.argv[1:] if not a.startswith("--samples")]
samples = 5
for i, a in enumerate(sys.argv[1:]):
    if a == "--samples":
        samples = int(sys.argv[i+2])
e1, k1, m1, e2, k2, m2 = args[:6]

TEXTS = [
    "Тестовая фраза для сравнения векторов.",
    "Короткая фраза.",
    "Более длинный пример текста, который проверяет устойчивость модели к длине входа и знакам препинания.",
    "Hello world, this is an English sentence.",
    "Смешанный текст: numbers 12345, символы !?., и немного эмодзи 🙂",
][:samples]

def vec(ep, key, model, text):
    data = json.dumps({"model": model, "input": text}).encode()
    req = urllib.request.Request(ep.rstrip("/") + "/embeddings", data=data,
                                 headers={"Content-Type": "application/json",
                                          **({"Authorization": f"Bearer {key}"} if key else {})})
    with urllib.request.urlopen(req, timeout=40) as r:
        d = json.load(r)
    v = d["data"][0]["embedding"] if isinstance(d.get("data"), list) else d["embedding"]
    return [float(x) for x in v]

def cos(a, b):
    dot = sum(x*y for x, y in zip(a, b))
    na = math.sqrt(sum(x*x for x in a)); nb = math.sqrt(sum(y*y for y in b))
    return dot/(na*nb) if na and nb else 0.0

diffs = []
dim1 = dim2 = None
for t in TEXTS:
    try:
        v1 = vec(e1, k1, m1, t); v2 = vec(e2, k2, m2, t)
    except Exception as ex:
        print(f"ошибка запроса: {ex}"); sys.exit(1)
    dim1, dim2 = len(v1), len(v2)
    if dim1 != dim2:
        print(f"размерность 1: {dim1}\nразмерность 2: {dim2}")
        print("ВЕКТОРЫ НЕСОВМЕСТИМЫ: разная размерность"); sys.exit(2)
    diffs.append((1-cos(v1, v2))*100)

avg = sum(diffs)/len(diffs)
print(f"модель 1: {m1}  (размерность {dim1})")
print(f"модель 2: {m2}  (размерность {dim2})")
print(f"образцов: {len(diffs)}")
for i, d in enumerate(diffs, 1):
    print(f"  {i}) расхождение {d:.3f}%")
print(f"среднее расхождение: {avg:.3f}%  (максимум {max(diffs):.3f}%)")
if max(diffs) < 1:
    print("СОВМЕСТИМЫ (все образцы < 1%) — переиндексация не нужна")
elif avg < 1:
    print("ЧАСТИЧНО СОВМЕСТИМЫ (среднее < 1%, есть выбросы) — переиндексация желательна")
else:
    print("НЕ СОВМЕСТИМЫ — нужна переиндексация (oc memory index)")
PY
