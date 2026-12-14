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

out = []
for m in lst:
    e = dict(m)
    mid = str(e.get('id', ''))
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
