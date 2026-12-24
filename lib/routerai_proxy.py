#!/usr/bin/env python3
"""Локальный прокси для RouterAI: добавляет provider-маршрутизацию в тело запроса.

Зачем: OpenClaw (managed-режим openai-completions) не пробрасывает
`agents.defaults.models[...].params.provider` в тело запроса — маршрутизация
RouterAI (`provider.order` / `only` / `ignore` / `allow_fallbacks`) не попадает
в API. Прокси слушает 127.0.0.1:8099, для моделей из routing-файла добавляет
объект "provider" в JSON-тело POST-запроса и стримит ответ обратно (SSE).

Файл маршрутизации: /etc/aistack/routerai-routing.json
  {"models": {"deepseek/deepseek-v4.1-flash-1214": {"order": ["cloudflare", ...]}}}

Запуск: python3 routerai_proxy.py [--port 8099] [--config /etc/aistack/routerai-routing.json]
"""
import argparse
import http.client
import json
import os
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

UPSTREAM_HOST = "routerai.ru"
ROUTING_FILE = "/etc/aistack/routerai-routing.json"
_cache = {"mtime": 0.0, "models": {}}


def routing_models():
    try:
        st = os.stat(ROUTING_FILE)
    except OSError:
        return {}
    if st.st_mtime != _cache["mtime"]:
        try:
            with open(ROUTING_FILE, encoding="utf-8") as f:
                d = json.load(f)
            _cache["models"] = d.get("models") or {}
            _cache["mtime"] = st.st_mtime
        except Exception:
            pass
    return _cache["models"]


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "aistack-routerai-proxy"

    def log_message(self, fmt, *args):
        return

    def _send_json_error(self, code, msg):
        body = json.dumps({"error": {"message": msg, "type": "proxy_error"}}).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)
        self.close_connection = True

    def _proxy(self):
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length) if length else None

        if body and self.command in ("POST", "PUT", "PATCH"):
            try:
                data = json.loads(body)
            except Exception:
                data = None
            if isinstance(data, dict):
                model = data.get("model")
                route = routing_models().get(model) if isinstance(model, str) else None
                if route and "provider" not in data:
                    data["provider"] = route
                    body = json.dumps(data, ensure_ascii=False).encode("utf-8")

        headers = {}
        for k, v in self.headers.items():
            if k.lower() in ("host", "content-length", "connection", "accept-encoding"):
                continue
            headers[k] = v
        headers["Host"] = UPSTREAM_HOST
        headers["Connection"] = "close"
        if body is not None:
            headers["Content-Length"] = str(len(body))

        conn = http.client.HTTPSConnection(UPSTREAM_HOST, timeout=900)
        try:
            conn.request(self.command, self.path, body=body, headers=headers)
            resp = conn.getresponse()
        except Exception as e:
            conn.close()
            self._send_json_error(502, "upstream error: %s" % e)
            return

        try:
            self.send_response(resp.status)
            for k, v in resp.getheaders():
                if k.lower() in ("transfer-encoding", "content-length", "connection"):
                    continue
                self.send_header(k, v)
            self.send_header("Transfer-Encoding", "chunked")
            self.send_header("Connection", "close")
            self.end_headers()
            self.close_connection = True
            while True:
                chunk = resp.read1(8192)
                if not chunk:
                    break
                self.wfile.write(b"%x\r\n" % len(chunk))
                self.wfile.write(chunk)
                self.wfile.write(b"\r\n")
                self.wfile.flush()
            self.wfile.write(b"0\r\n\r\n")
            self.wfile.flush()
        except Exception:
            pass
        finally:
            try:
                conn.close()
            except Exception:
                pass

    do_GET = _proxy
    do_POST = _proxy
    do_PUT = _proxy
    do_PATCH = _proxy
    do_DELETE = _proxy
    do_HEAD = _proxy
    do_OPTIONS = _proxy


def main():
    global ROUTING_FILE
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8099)
    ap.add_argument("--bind", default="127.0.0.1")
    ap.add_argument("--config", default=ROUTING_FILE)
    a = ap.parse_args()
    ROUTING_FILE = a.config
    srv = ThreadingHTTPServer((a.bind, a.port), Handler)
    srv.daemon_threads = True
    print("routerai-proxy: listening on %s:%d, routing=%s" % (a.bind, a.port, ROUTING_FILE), flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
