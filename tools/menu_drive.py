#!/usr/bin/env python3
"""Драйвер меню: ждёт приглашение по шаблону и отвечает.
Использование: menu_drive.py --cmd "bash /opt/appstack/install/ui/menu.sh" \
                 --step "Назначение|Сервисы" "1" --step "Выбор \[0-6\]" "2" ...
Каждый шаг: регулярка ожидания (по накопленному выводу) + ответ.
"""
import argparse, os, pty, re, select, subprocess, sys, time

MAX_WAIT = 60.0

def read_until(fd, buf, pattern, timeout=MAX_WAIT):
    rx = re.compile(pattern, re.I)
    deadline = time.time() + timeout
    while time.time() < deadline:
        m = rx.search(buf)
        if m:
            return buf, m
        r, _, _ = select.select([fd], [], [], 0.3)
        if r:
            try:
                chunk = os.read(fd, 65536)
            except OSError:
                return buf, None
            if not chunk:
                return buf, None
            buf += chunk.decode("utf-8", "replace")
    return buf, None

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cmd", required=True)
    ap.add_argument("--step", nargs=2, action="append", default=[],
                    help="pattern answer")
    ap.add_argument("--log", default="/tmp/menu_drive.log")
    a = ap.parse_args()

    master, slave = pty.openpty()
    env = dict(os.environ, TERM="xterm-256color")
    p = subprocess.Popen(["bash", "-lc", a.cmd], stdin=slave, stdout=master,
                         stderr=master, env=env, preexec_fn=os.setsid)
    os.close(slave)
    buf = ""
    ok = True
    for pattern, answer in a.step:
        buf, m = read_until(master, buf, pattern)
        if not m:
            print(f"[FAIL] не дождался: {pattern}", file=sys.stderr)
            ok = False
            break
        time.sleep(0.3)
        os.write(master, (answer + "\n").encode())
        buf = buf[m.end():]
    # добираем остаток
    end = time.time() + 8
    while time.time() < end:
        r, _, _ = select.select([master], [], [], 0.3)
        if r:
            try:
                c = os.read(master, 65536)
            except OSError:
                break
            if not c:
                break
            buf += c.decode("utf-8", "replace")
    p.terminate()
    try:
        p.wait(timeout=5)
    except subprocess.TimeoutExpired:
        p.kill()
    open(a.log, "w").write(buf)
    print("[OK]" if ok else "[FAIL]")
    return 0 if ok else 1

if __name__ == "__main__":
    sys.exit(main())
