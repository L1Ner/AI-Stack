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
import sys
import time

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
    rows = load(root)
    if mode == "json":
        as_json(rows, days)
    else:
        table(rows, days, agent)


if __name__ == "__main__":
    main()
