"""Offline checks. Use fake device identities and never contact tailscaled."""
import asyncio
from pathlib import Path
import sys
from types import SimpleNamespace

from multidict import CIMultiDict

sys.path.insert(0, str(Path(__file__).resolve().parent))
import proxy
import service as s

host = "test.example.ts.net"
pin = dict(host=host, phone="ios1", owner=13)
assert s.binding({}) is None and s.binding(pin) is None
assert s.binding(dict(pin, key="public", pending="unrelated")) == pin


def site(port, path):
    return {"TCP": {port: {"HTTPS": True}},
            "Web": {host + ":" + port: {"Handlers": {"/": {"Proxy": "unix:" + str(path)}}}}}


approval = site("443", s.DIR / "https.sock")
dashboard = site("8443", s.SOCKET)
active = dict(approval, Foreground={"session": dashboard})
assert s.allowed(approval, host, False) and not s.allowed(approval, host, True)
assert s.allowed(active, host, True) and not s.allowed(active, host, False)
for bad in ({}, dashboard, site("443", "/tmp/unrelated"),
            dict(active, AllowFunnel={host + ":8443": True}),
            dict(approval, TCP={**approval["TCP"], "8443": {"HTTPS": True}}),
            dict(approval, Foreground={"session": site("8443", "/tmp/other")}),
            dict(approval, Foreground={"session": dict(dashboard, AllowFunnel={"x": True})})):
    assert not s.allowed(bad, host, True)
    assert not s.allowed(bad, host, False)
assert not s.allowed(active, "other.example.ts.net", True)


async def checks():
    identity = dict(StableID="ios1", User=13)
    headers = {"X-Forwarded-Host": host + ":8443", "X-Forwarded-Proto": "https",
               "X-Forwarded-For": "100.64.0.7", "Tailscale-User-Login": "test"}
    async def authorized(h, node=identity, method="GET"):
        async def lookup(addr):
            assert addr in ("100.64.0.7", "fd7a:115c:a1e0::7")
            return dict(Node=node, UserProfile=dict(LoginName="test"))
        req = SimpleNamespace(method=method, headers=CIMultiDict(h))
        return await proxy.permitted(req, pin, lookup)

    assert await authorized(headers)
    assert await authorized({**headers, "X-Forwarded-For": "fd7a:115c:a1e0::7"})
    assert not await authorized(headers, method="POST")
    assert await authorized(dict(headers, Origin="https://" + host + ":8443"), method="POST")
    assert not await authorized(dict(headers, Origin="https://" + host), method="POST")
    assert not await authorized(dict(headers, Upgrade="websocket"))
    assert not await authorized(dict(headers, Origin="null"))
    for change in (dict(StableID="other"), dict(User=14), dict(Tags=["tag:other"]),
                   dict(Expired=True), dict(ShareeNode=True)):
        assert not await authorized(headers, dict(identity, **change))
    for k in headers:
        assert not await authorized({a: b for a, b in headers.items() if a != k})
        assert not await authorized({**headers, k: "wrong"})
        assert not await authorized([*headers.items(), (k, headers[k])])
    assert not await authorized({**headers, "Tailscale-Funnel-Request": "?1"})
    assert not await authorized({**headers, "X-Forwarded-Host": host})
    assert not await authorized({**headers, "X-Forwarded-For": "100.64.0.7, 100.64.0.8"})


asyncio.run(checks())
print("PASS  Paired phone, owner, origin, Tailscale headers, route isolation and revocation")
