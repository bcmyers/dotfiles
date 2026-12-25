"""Unprivileged HTTP frontend. Only tailscaled can open the inherited socket."""
import json
from pathlib import Path
import socket
import sys
import threading

from waitress import serve

PAGE = Path(__file__).with_name("index.html").read_bytes()
HEADERS = [
    ("Cache-Control", "no-store"), ("Referrer-Policy", "no-referrer"),
    ("X-Content-Type-Options", "nosniff"), ("X-Frame-Options", "DENY"),
    ("Content-Security-Policy", "default-src 'none'; connect-src 'self'; script-src 'unsafe-inline'; "
     "style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"),
]


def application(broker):
    def app(env, start):
        try:
            method, path = env["REQUEST_METHOD"], env["PATH_INFO"]
            routes = {("GET", "/"): "home", ("GET", "/state"): "state",
                      ("POST", "/pair"): "pair", ("POST", "/approve"): "approve"}
            action = routes[(method, path)]
            payload = dict(action=action, addr=env["HTTP_X_FORWARDED_FOR"],
                           host=env["HTTP_X_FORWARDED_HOST"], proto=env["HTTP_X_FORWARDED_PROTO"],
                           login=env["HTTP_TAILSCALE_USER_LOGIN"])
            if method == "POST":
                if env["CONTENT_TYPE"] != "application/json":
                    raise ValueError()
                payload.update(origin=env["HTTP_ORIGIN"],
                               credential=json.loads(env["wsgi.input"].read(32768)))
            data = broker(payload)
            if data.get("error"):
                raise ValueError()
        except Exception:
            start("403 Forbidden", HEADERS + [("Content-Type", "text/plain")])
            return [b"Request refused. Check the paired phone and refresh the page."]
        if action == "home":
            start("200 OK", HEADERS + [("Content-Type", "text/html; charset=utf-8")])
            return [PAGE]
        start("200 OK", HEADERS + [("Content-Type", "application/json")])
        return [json.dumps(data).encode()]
    return app


if __name__ == "__main__":
    listener = socket.socket(fileno=int(sys.argv[1]))
    channel = socket.socket(fileno=int(sys.argv[2]))
    stream = channel.makefile("rb")
    lock = threading.Lock()

    def relay(payload):
        with lock:
            channel.sendall(json.dumps(payload).encode() + b"\n")
            return json.loads(stream.readline(65536))

    serve(application(relay), sockets=[listener], threads=2, clear_untrusted_proxy_headers=False,
          max_request_body_size=32768, max_request_header_size=16384, connection_limit=16,
          channel_timeout=20, expose_tracebacks=False)
