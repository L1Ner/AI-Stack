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

# Контекст: OpenClaw по умолчанию берёт 200k (DEFAULT_CONTEXT_TOKENS=2e5),
# что занижает модели с 1M. Тянем реальный размер из каталога провайдера.
catalog = {}
try:
    _req = urllib.request.Request(
        base.rstrip('/') + '/models',
        headers={'Authorization': 'Bearer ' + key})
    with urllib.request.urlopen(_req, timeout=30) as _r:
        _cat = json.load(_r)
    for _m in (_cat.get('data') or []):
        _cw = (_m.get('context_length') or _m.get('context_window')
               or _m.get('max_input_tokens'))
        if _m.get('id') and _cw:
            catalog[_m['id']] = int(_cw)
except Exception:
    catalog = {}

out = []
for m in lst:
    e = dict(m)
    mid = str(e.get('id', ''))
    # контекст ставим ВСЕМ — включая эмбеддинги и whisper (им он тоже нужен
    # как лимит входного текста, иначе OpenClaw возьмёт 200k по умолчанию)
    _cw = catalog.get(mid)
    if _cw:
        e.setdefault('contextWindow', _cw)
        if not any(k in mid.lower() for k in skip):
            e.setdefault('maxTokens', min(32768, max(8192, _cw // 32)))
    if any(k in mid.lower() for k in skip):
        out.append(e)
        continue
    has = probe(mid)
    if has:
        e['reasoning'] = True
    mark = '✓' if has else ('?' if has is None else '—')
    print(f'   {mid}: reasoning={mark}', file=sys.stderr)
    out.append(e)
print(json.dumps(out, ensure_ascii=False))
