import json, sys, urllib.request

base, key, models_json = sys.argv[1], sys.argv[2], sys.argv[3]
lst = json.loads(models_json)
skip = ('embed', 'rerank', 'bge', 'whisper', 'asr', 'tts')

def probe(mid):
    body = json.dumps({
        "model": mid, "max_tokens": 256,
        "messages": [{"role": "user",
                      "content": "What is 17*23? Think step by step, then give the answer."}],
    }).encode()
    req = urllib.request.Request(
        base.rstrip('/') + '/chat/completions', data=body, method='POST',
        headers={'Authorization': 'Bearer ' + key, 'Content-Type': 'application/json'})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            d = json.load(r)
        m = (d.get('choices') or [{}])[0].get('message') or {}
        return any(f in m for f in ('reasoning', 'reasoning_content', 'thinking'))
    except Exception:
        return None

# Контекст модели: OpenClaw по умолчанию даёт 200k (DEFAULT_CONTEXT_TOKENS=2e5),
# что занижает реальный размер у моделей с 1M. Берём из каталога провайдера.
catalog = {}
try:
    req = urllib.request.Request(
        base.rstrip('/') + '/models',
        headers={'Authorization': 'Bearer ' + key})
    with urllib.request.urlopen(req, timeout=30) as r:
        cat = json.load(r)
    for m in (cat.get('data') or []):
        cw = m.get('context_length') or m.get('context_window') or m.get('max_input_tokens')
        if m.get('id') and cw:
            catalog[m['id']] = int(cw)
except Exception:
    catalog = {}

out = []
for m in lst:
    e = dict(m)
    mid = str(e.get('id', ''))
    if any(k in mid.lower() for k in skip):
        cw = catalog.get(mid)
    if cw:
        e.setdefault('contextWindow', cw)
        e.setdefault('maxTokens', min(32768, max(8192, cw // 32)))
    out.append(e)
        continue
    has = probe(mid)
    if has:
        e['reasoning'] = True
    mark = '✓' if has else ('?' if has is None else '—')
    print(f'   {mid}: reasoning={mark}', file=sys.stderr)
    out.append(e)
print(json.dumps(out, ensure_ascii=False))
