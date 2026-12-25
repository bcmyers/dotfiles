"""Private Grafana Viewer gateway. Inherits only a Serve socket and phone binding."""
import asyncio
import ipaddress
import json
import os
import socket
import sys
import time

import aiohttp
from aiohttp import web, WSMsgType
from yarl import URL

LOCAL = "http://127.0.0.1:3000"
LOCAL_API = "/var/run/tailscaled.socket"
OVERVIEW = "/d/mini-overview/mini-overview"
READ_POST = {"/api/ds/query", "/ofrep/v1/evaluate/flags"}
DASHBOARD_API = "/apis/dashboard.grafana.app/v2/namespaces/default/dashboards/"
SAFE_HEADERS = {"accept", "accept-language", "content-type", "if-none-match", "if-modified-since",
                "x-grafana-org-id", "x-dashboard-uid", "x-panel-id", "x-datasource-uid"}
REPLY_HEADERS = {"content-type", "last-modified", "etag", "cache-control", "x-content-type-options",
                 "x-frame-options", "retry-after", "content-encoding", "vary"}


def peer_matches(pin, login, info):
    node = info["Node"]
    return (node["StableID"] == pin["phone"] and node["User"] == pin["owner"]
            and not any(node.get(k) for k in ("Tags", "Expired", "ShareeNode"))
            and login == info["UserProfile"]["LoginName"])


async def permitted(req, pin, whois):
    try:
        h = req.headers
        def one(name):
            value, = h.getall(name)
            return value
        host = pin["host"] + ":8443"
        if (one("X-Forwarded-Host") != host or one("X-Forwarded-Proto") != "https"
                or "Tailscale-Funnel-Request" in h):
            return False
        if "Origin" in h or req.method == "POST" or "Upgrade" in h:
            if one("Origin") != "https://" + host:
                return False
        login = one("Tailscale-User-Login")
        addr = ipaddress.ip_address(one("X-Forwarded-For"))
        return bool(login) and peer_matches(pin, login, await whois(str(addr)))
    except (KeyError, ValueError, TypeError, OSError, aiohttp.ClientError, TimeoutError):
        return False


async def bridge(req, client):
    # Never forward credentials, Tailscale headers or arbitrary upgrade targets.
    async with client.ws_connect(LOCAL + "/api/live/ws", origin=LOCAL, heartbeat=30) as upstream:
        downstream = web.WebSocketResponse(heartbeat=30)
        await downstream.prepare(req)

        async def pump(source, dest):
            async for msg in source:
                if msg.type == WSMsgType.TEXT:
                    await dest.send_str(msg.data)
                elif msg.type == WSMsgType.BINARY:
                    await dest.send_bytes(msg.data)
                else:
                    break

        tasks = [asyncio.create_task(pump(a, b)) for a, b in
                 ((upstream, downstream), (downstream, upstream))]
        try:
            await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
        finally:
            for task in tasks:
                task.cancel()
            await asyncio.gather(*tasks, return_exceptions=True)
            await downstream.close()
        return downstream


def application(pin, local_api=LOCAL_API):
    sessions = {}
    origin = "https://" + pin["host"] + ":8443"
    recorded = {}

    async def clients(app):
        async with (aiohttp.ClientSession(connector=aiohttp.UnixConnector(path=local_api),
                                          timeout=aiohttp.ClientTimeout(total=4)) as api,
                    aiohttp.ClientSession(cookie_jar=aiohttp.DummyCookieJar(), auto_decompress=False,
                                          timeout=aiohttp.ClientTimeout(total=35)) as upstream):
            sessions.update(api=api, upstream=upstream)
            yield

    async def whois(addr):
        async with sessions["api"].get("http://local-tailscaled.sock/localapi/v0/whois",
                                       params={"addr": addr}) as r:
            r.raise_for_status()
            return await r.json(content_type=None)

    async def handler(req):
        if not await permitted(req, pin, whois):
            return web.Response(status=403, text="Paired iPhone required.",
                                headers={"Cache-Control": "no-store"})
        path = req.path
        if req.method == "POST" and path == "/api/frontend-metrics":
            # Do not retain phone browser telemetry.
            return web.Response(status=204)
        if req.method not in ("GET", "HEAD") and not (req.method == "POST" and path in READ_POST):
            raise web.HTTPMethodNotAllowed(req.method, ["GET", "HEAD"])
        if not req.raw_path.startswith("/") or path.startswith("//") or "\\" in path:
            raise web.HTTPBadRequest()
        if path == "/":
            raise web.HTTPFound(OVERVIEW)
        if "Upgrade" in req.headers:
            if path != "/api/live/ws" or req.headers["Upgrade"].lower() != "websocket":
                raise web.HTTPForbidden()
            return await bridge(req, sessions["upstream"])
        headers = {k: v for k, v in req.headers.items() if k.lower() in SAFE_HEADERS}
        # Retain compression for immutable assets. Render Grafana's public
        # URL in the bootstrap HTML for this origin only, preserving localhost.
        static = path.startswith("/public/")
        headers["Accept-Encoding"] = "gzip" if static and "gzip" in req.headers.get("Accept-Encoding", "") else "identity"
        if "Origin" in req.headers:
            headers["Origin"] = LOCAL
        body = await req.read() if req.method == "POST" else None
        target = URL(LOCAL + req.raw_path, encoded=True)
        async with sessions["upstream"].request(req.method, target, data=body,
                                               headers=headers, allow_redirects=False) as r:
            out = {k: v for k, v in r.headers.items() if k.lower() in REPLY_HEADERS}
            out["Referrer-Policy"] = "no-referrer"
            if not static:
                out["Cache-Control"] = "no-store"
            if "Location" in r.headers:
                location = r.headers["Location"]
                if location.startswith(LOCAL + "/"):
                    location = location[len(LOCAL):]
                if not location.startswith("/") or location.startswith("//") or "\\" in location:
                    raise web.HTTPBadGateway()
                out["Location"] = location
            if r.content_type == "text/html" and not static:
                html = (await r.read()).replace((LOCAL + "/").encode(), (origin + "/").encode())
                return web.Response(status=r.status, body=html, headers=out)
            reply = web.StreamResponse(status=r.status, headers=out)
            await reply.prepare(req)
            async for chunk in r.content.iter_chunked(65536):
                await reply.write(chunk)
            await reply.write_eof()
            # Record only a bounded set of success markers. No IP, queries,
            # tokens, user names or dashboard data in the service log.
            marker = {"/api/ds/query": "query", DASHBOARD_API + "mini-overview/dto": "overview",
                      DASHBOARD_API + "mini-trace/dto": "trace"}.get(path)
            if marker and r.status == 200 and recorded.get(marker, -301) < time.monotonic() - 300:
                recorded[marker] = time.monotonic()
                print(time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
                      "Served paired phone Grafana " + marker, file=sys.stderr, flush=True)
            return reply

    app = web.Application(client_max_size=2 * 1024 * 1024)
    app.cleanup_ctx.append(clients)
    app.router.add_route("*", "/{path:.*}", handler)
    return app


if __name__ == "__main__":
    if not os.getuid():
        raise SystemExit("HTTP worker must be unprivileged")
    listener = socket.socket(fileno=int(sys.argv[1]))
    web.run_app(application(json.load(sys.stdin)), sock=listener, print=None, access_log=None,
                shutdown_timeout=2, handler_cancellation=True)
