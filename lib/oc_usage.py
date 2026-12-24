#!/usr/bin/env python3
"""Статистика OpenClaw по кэшу промптов.

Источник: <openclaw>/agents/*/agent/openclaw-agent.sqlite
таблица session_usage_models (input, output, cache_read, cache_write, total_cost).

  oc_usage.py table [--days N] [--agent NAME]
  oc_usage.py json  [--days N] [--agent NAME]
  oc_usage.py root
"""
import collections
import glob
import json
import os
import sqlite3
import subprocess
import sys
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor

DAY = 86400 * 1000


def find_root():
    for c in (os.environ.get("OPENCLAW_HOME"), "/home/openclaw", os.path.expanduser("~")):
        if not c:
            continue
        p = os.path.join(c, ".openclaw")
        if os.path.isdir(p):
            return p
    return os.path.expanduser("~/.openclaw")


def load(root):
    rows = []
    for db in glob.glob(os.path.join(root, "agents", "*", "agent", "openclaw-agent.sqlite")):
        agent = db.split(os.sep + "agents" + os.sep)[1].split(os.sep)[0]
        try:
            con = sqlite3.connect("file:%s?mode=ro" % db, uri=True)
            cur = con.execute(
                "select quarter_time, provider, model, calls, input, output, "
                "cache_read, cache_write, total_cost from session_usage_models"
            )
            for qt, prov, model, calls, inp, out, cr, cw, cost in cur:
                rows.append({
                    "agent": agent,
                    "ts": int(qt or 0),
                    "provider": prov or "?",
                    "model": model or "?",
                    "calls": int(calls or 0),
                    "input": int(inp or 0),
                    "output": int(out or 0),
                    "cache_read": int(cr or 0),
                    "cache_write": int(cw or 0),
                    "cost": float(cost or 0),
                })
        except Exception:
            continue
    return rows


def agg(rs):
    calls = sum(r["calls"] for r in rs)
    inp = sum(r["input"] for r in rs)
    out = sum(r["output"] for r in rs)
    cr = sum(r["cache_read"] for r in rs)
    cw = sum(r["cache_write"] for r in rs)
    cost = sum(r["cost"] for r in rs)
    total_in = inp + cr
    return {
        "calls": calls,
        "input": inp,
        "output": out,
        "cache_read": cr,
        "cache_write": cw,
        "total_in": total_in,
        "cost": cost,
        "hit": (cr / total_in) if total_in else 0.0,
        "out_ratio": (out / total_in) if total_in else 0.0,
    }


def fmt_int(n):
    return "{:,}".format(int(n)).replace(",", " ")


def fmt_m(n):
    if n >= 1e9:
        return "%.2fB" % (n / 1e9)
    if n >= 1e6:
        return "%.1fM" % (n / 1e6)
    if n >= 1e3:
        return "%.1fK" % (n / 1e3)
    return str(int(n))


def table(rows, days, agent_filter):
    now = int(time.time() * 1000)
    if not rows:
        print("  нет данных: не найдены БД агентов OpenClaw (%s/agents/*/agent/openclaw-agent.sqlite)" % find_root())
        print("  запустите команду на сервере, где работает OpenClaw")
        return
    if agent_filter:
        rows = [r for r in rows if r["agent"] == agent_filter]
    print("  агентов: %d | строк usage: %d | период: %s → %s UTC" % (
        len(set(r["agent"] for r in rows)), len(rows),
        time.strftime("%Y-%m-%d %H:%M", time.gmtime(min((r["ts"] for r in rows), default=0) / 1000)),
        time.strftime("%Y-%m-%d %H:%M", time.gmtime(max((r["ts"] for r in rows), default=0) / 1000)),
    ))
    day_start = int(time.mktime(time.strptime(time.strftime("%Y-%m-%d", time.gmtime()), "%Y-%m-%d")) * 1000) - time.timezone * 1000
    print("  --- по периодам ---")
    print("  %-14s %-7s %-9s %-9s %-8s %-6s %s" % ("период", "вызовов", "input", "cacheRead", "output", "HIT", "cost"))
    for label, cut in (("сегодня (UTC)", day_start), ("24 часа", now - DAY), ("7 дней", now - 7 * DAY),
                       ("30 дней", now - 30 * DAY), ("всё", 0)):
        a = agg([r for r in rows if r["ts"] >= cut])
        print("  %-14s %-7d %-9s %-9s %-8s %5.1f%%  $%.2f" % (
            label, a["calls"], fmt_m(a["input"]), fmt_m(a["cache_read"]), fmt_m(a["output"]),
            a["hit"] * 100, a["cost"]))
    win = now - days * DAY
    print("  --- по агентам (%d дн) ---" % days)
    by = collections.defaultdict(list)
    for r in rows:
        if r["ts"] >= win:
            by[r["agent"]].append(r)
    for name, rs in sorted(by.items(), key=lambda kv: -sum(x["cache_read"] for x in kv[1]))[:10]:
        a = agg(rs)
        print("  %-10s вызовов=%-5d HIT=%5.1f%%  cacheRead=%-9s input=%-8s cost=$%.2f" % (
            name, a["calls"], a["hit"] * 100, fmt_m(a["cache_read"]), fmt_m(a["input"]), a["cost"]))
    print("  --- по моделям (%d дн, топ-8) ---" % days)
    bm = collections.defaultdict(list)
    for r in rows:
        if r["ts"] >= win:
            bm[r["model"]].append(r)
    for model, rs in sorted(bm.items(), key=lambda kv: -sum(x["cache_read"] for x in kv[1]))[:8]:
        a = agg(rs)
        print("  %-46s вызовов=%-5d HIT=%5.1f%%  out/in=%.3f%%  cost=$%.2f" % (
            model[:46], a["calls"], a["hit"] * 100, a["out_ratio"] * 100, a["cost"]))


def as_json(rows, days):
    now = int(time.time() * 1000)
    win = now - days * DAY
    sel = [r for r in rows if r["ts"] >= win]
    total = agg(sel)
    per_model = {}
    bm = collections.defaultdict(list)
    for r in sel:
        bm[r["model"]].append(r)
    for model, rs in bm.items():
        a = agg(rs)
        per_model[model] = {
            "calls": a["calls"],
            "hit": round(a["hit"], 6),
            "out_ratio": round(a["out_ratio"], 6),
            "cost": round(a["cost"], 6),
            "tokens": int(a["total_in"]),
        }
    print(json.dumps({
        "days": days,
        "rows": len(sel),
        "hit": round(total["hit"], 6),
        "out_ratio": round(total["out_ratio"], 6),
        "calls": total["calls"],
        "cost": round(total["cost"], 6),
        "models": per_model,
    }, ensure_ascii=False))



# ── Per-provider статистика через RouterAI /api/v1/generation ──────────────
# OpenClaw хранит responseId (rai-…) в сессиях; generation отдаёт provider и
# usage (input_tokens, input_cached_tokens, output_tokens) → hit rate по провайдеру.

API = "https://routerai.ru/api/v1/generation?id="


def default_cache_file():
    env = os.environ.get("AISTACK_CACHE_STATS_FILE")
    if env:
        return env
    d = "/var/lib/aistack"
    if os.path.isdir(d) and os.access(d, os.W_OK):
        return os.path.join(d, "provider-cache-stats.json")
    return os.path.expanduser("~/.cache/aistack/provider-cache-stats.json")


def to_ms(v):
    if isinstance(v, (int, float)):
        return int(v)
    if isinstance(v, str):
        try:
            return int(v)
        except Exception:
            pass
        try:
            from datetime import datetime
            return int(datetime.fromisoformat(v.replace("Z", "+00:00")).timestamp() * 1000)
        except Exception:
            return 0
    return 0


def session_response_ids(root, days):
    """(ts, model, responseId) из JSONL-сессий и SQLite-транскриптов за N дней."""
    now = time.time()
    cutoff = int((now - days * 86400) * 1000)
    out = []

    def add(obj):
        m = obj.get("message") or {}
        if not isinstance(m, dict):
            return
        rid = m.get("responseId") or ""
        if not isinstance(rid, str) or not rid.startswith("rai-"):
            return
        ts = to_ms(m.get("timestamp") or obj.get("timestamp") or 0)
        if ts and ts < cutoff:
            return
        out.append((ts, m.get("model") or "?", rid))

    # 1) JSONL-сессии (в т.ч. zstd)
    for f in glob.glob(os.path.join(root, "agents", "*", "sessions", "*")):
        if not os.path.isfile(f):
            continue
        try:
            if now - os.path.getmtime(f) > days * 86400:
                continue
            if f.endswith(".zst"):
                raw = subprocess.run(["zstd", "-dc", f], capture_output=True, timeout=60).stdout
                text = raw.decode("utf-8", "replace")
            else:
                text = open(f, encoding="utf-8", errors="replace").read()
        except Exception:
            continue
        for line in text.splitlines():
            if '"responseId"' not in line:
                continue
            try:
                add(json.loads(line))
            except Exception:
                continue

    # 2) SQLite-транскрипты агентов
    for db in glob.glob(os.path.join(root, "agents", "*", "agent", "openclaw-agent.sqlite")):
        try:
            con = sqlite3.connect("file:%s?mode=ro" % db, uri=True)
            for (ej,) in con.execute(
                "select event_json from transcript_events where event_json like '%responseId%'"
            ):
                if not ej:
                    continue
                try:
                    add(json.loads(ej))
                except Exception:
                    continue
        except Exception:
            continue
    return out


def fetch_generation(rid, key):
    try:
        req = urllib.request.Request(API + rid, headers={"Authorization": "Bearer " + key})
        with urllib.request.urlopen(req, timeout=15) as r:
            d = json.loads(r.read().decode("utf-8", "replace")).get("data") or {}
        u = d.get("usage") or {}
        return rid, {
            "provider": d.get("provider") or "?",
            "model": d.get("model") or "?",
            "input": int(u.get("input_tokens") or 0),
            "cached": int(u.get("input_cached_tokens") or 0),
            "output": int(u.get("output_tokens") or 0),
            "cost": float(d.get("total_cost") or 0),
            "created_at": d.get("created_at") or "",
        }
    except Exception:
        return rid, None


def providers_stats(root, days, sample, key, cache_file):
    ids = session_response_ids(root, days)
    ids.sort(reverse=True)
    seen, per_model_n, picked = set(), {}, []
    for ts, model, rid in ids:
        if rid in seen:
            continue
        seen.add(rid)
        n = per_model_n.get(model, 0)
        if n >= sample:
            continue
        per_model_n[model] = n + 1
        picked.append((ts, model, rid))

    cache = {}
    try:
        cache = json.load(open(cache_file, encoding="utf-8"))
    except Exception:
        cache = {}
    entries = cache.get("entries") or {}

    todo = [rid for _, _, rid in picked if rid not in entries]
    if todo and key:
        with ThreadPoolExecutor(max_workers=4) as ex:
            for rid, res in ex.map(lambda r: fetch_generation(r, key), todo):
                if res:
                    entries[rid] = res
        try:
            os.makedirs(os.path.dirname(cache_file), exist_ok=True)
            json.dump({"updated_at": int(time.time()), "entries": entries}, open(cache_file, "w", encoding="utf-8"))
        except Exception:
            pass

    per_model = {}
    for _, _, rid in picked:
        e = entries.get(rid)
        if not e:
            continue
        m = e.get("model") or "?"
        p = e.get("provider") or "?"
        mm = per_model.setdefault(m, {})
        pp = mm.setdefault(p, {"calls": 0, "input": 0, "cached": 0, "output": 0, "cost": 0.0})
        pp["calls"] += 1
        pp["input"] += e["input"]
        pp["cached"] += e["cached"]
        pp["output"] += e["output"]
        pp["cost"] += e["cost"]

    out = {"days": days, "sample": len(picked), "per_model": sample, "fetched": len(entries), "models": {}}
    for m, provs in per_model.items():
        tot_in = sum(v["input"] + v["cached"] for v in provs.values())
        tot_c = sum(v["cached"] for v in provs.values())
        tot_out = sum(v["output"] for v in provs.values())
        out["models"][m] = {
            "hit": round(tot_c / tot_in, 6) if tot_in else 0.0,
            "out_ratio": round(tot_out / tot_in, 6) if tot_in else 0.0,
            "providers": {
                p: {
                    "calls": v["calls"],
                    "hit": round(v["cached"] / (v["input"] + v["cached"]), 6) if (v["input"] + v["cached"]) else 0.0,
                    "input": v["input"],
                    "cached": v["cached"],
                    "cost": round(v["cost"], 6),
                }
                for p, v in provs.items()
            },
        }
    return out


def providers_table(st):
    print("  выборка: %d запросов (до %d на модель, за %d дн) · в кэше: %d" % (
        st["sample"], st.get("per_model", 0), st["days"], st["fetched"]))
    for m, mm in sorted(st["models"].items()):
        print("  === %s · HIT=%.1f%% ===" % (m, mm["hit"] * 100))
        print("  %-18s %-7s %-7s %-10s %-10s %s" % ("provider", "вызовов", "HIT", "input", "cached", "cost"))
        for p, v in sorted(mm["providers"].items(), key=lambda kv: -kv[1]["calls"]):
            print("  %-18s %-7d %5.1f%%  %-10s %-10s $%.2f" % (
                p, v["calls"], v["hit"] * 100, fmt_m(v["input"]), fmt_m(v["cached"]), v["cost"]))


def main():
    args = sys.argv[1:]
    mode = args[0] if args else "table"
    days = 7
    agent = None
    i = 1
    while i < len(args):
        if args[i] == "--days" and i + 1 < len(args):
            days = int(args[i + 1]); i += 2
        elif args[i] == "--agent" and i + 1 < len(args):
            agent = args[i + 1]; i += 2
        else:
            i += 1
    root = find_root()
    if mode == "root":
        print(root); return
    if mode == "providers":
        key = os.environ.get("ROUTERAI_KEY") or ""
        cf = default_cache_file()
        i = 1
        sample = 200
        while i < len(args):
            if args[i] == "--sample" and i + 1 < len(args):
                sample = int(args[i + 1]); i += 2
            elif args[i] == "--cache-file" and i + 1 < len(args):
                cf = args[i + 1]; i += 2
            else:
                i += 1
        st = providers_stats(root, days, sample, key, cf)
        if "--json" in args:
            print(json.dumps(st, ensure_ascii=False))
        else:
            providers_table(st)
        return
    rows = load(root)
    if mode == "json":
        as_json(rows, days)
    else:
        table(rows, days, agent)


if __name__ == "__main__":
    main()
