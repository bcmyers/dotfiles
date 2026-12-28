"""Offline WebAuthn and authorization tests. No deployed credentials or sudo."""
import hashlib
import io
import json
from pathlib import Path
import secrets
import socket
import struct
import tempfile
import threading
import sys
from unittest.mock import patch

import cbor2
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec
from webauthn.helpers.exceptions import WebAuthnException

sys.path.insert(0, str(Path(__file__).resolve().parent))
import approval as a
import deploy
import web

host = "mini.test"
origin = "https://" + host
key = ec.generate_private_key(ec.SECP256R1())
cid = secrets.token_bytes(32)
rp = hashlib.sha256(host.encode()).digest()


def credential(options, create=False, uv=True, site=origin):
    client = json.dumps({"type": "webauthn.create" if create else "webauthn.get",
                         "origin": site, "challenge": options["challenge"]}).encode()
    response = {"clientDataJSON": a.enc(client)}
    data = rp + struct.pack(">BI", 1 + 4 * uv + 64 * create, 0)
    if create:
        k = key.public_key().public_numbers()
        public = {1: 2, 3: -7, -1: 1, -2: k.x.to_bytes(32), -3: k.y.to_bytes(32)}
        data += bytes(16) + struct.pack(">H", len(cid)) + cid + cbor2.dumps(public)
        response["attestationObject"] = a.enc(cbor2.dumps(dict(fmt="none", attStmt={}, authData=data)))
    else:
        response["authenticatorData"] = a.enc(data)
        signed = data + hashlib.sha256(client).digest()
        response["signature"] = a.enc(key.sign(signed, ec.ECDSA(hashes.SHA256())))
    return dict(id=a.enc(cid), rawId=a.enc(cid), type="public-key", response=response)


def denied(fn, *args):
    try:
        fn(*args)
    except (a.Refused, WebAuthnException):
        return
    raise AssertionError("Unexpected authorization")


s = a.pairing(host, "phone", 42)
opts = a.page(s)["options"]
assert opts["authenticatorSelection"]["userVerification"] == "required"
reg = credential(opts, create=True)
denied(a.verify, s, "pair", credential(opts, create=True, uv=False))
denied(a.verify, s, "pair", credential(opts, create=True, site="https://different.test"))
a.verify(s, "pair", reg)
denied(a.verify, s, "pair", reg)
assert "options" not in a.page(s)
denied(a.request, s, "a" * 40, "current", "current")
a.request(s, "a" * 40, "current", "target")
denied(a.request, s, "b" * 40, "current", "another")
opts = a.page(s)["options"]
assert opts["userVerification"] == "required"
proof = credential(opts)
denied(a.verify, s, "approve", credential(opts, uv=False))
denied(a.verify, s, "approve", credential(opts, site="https://different.test"))
denied(a.verify, s, "approve", dict(proof, id="different"))
for field in s["pending"]:
    modified = dict(s, pending=dict(s["pending"], **{field: a.now()+30 if field == "expires" else "changed"}))
    denied(a.verify, modified, "approve", proof)
with patch.object(a, "now", return_value=s["pending"]["expires"]):
    denied(a.verify, dict(s), "approve", proof)
assert "ticket" not in s

# Exercise the web-to-broker contract including the forwarded iPhone identity.
q = dict(action="approve", addr="100.64.0.1", host=host, proto="https", origin=origin, login="owner")
peer = dict(Node=dict(StableID="phone", User=42), UserProfile=dict(LoginName="owner"))
with patch.object(deploy, "ts", return_value=json.dumps(peer)):
    deploy.phone(s, q, deploy.lookup(q))
    for field in ("phone", "owner"):
        denied(deploy.phone, dict(s, **{field: "other"}), q, peer)
    for field in ("origin", "host", "proto", "login"):
        denied(deploy.phone, s, dict(q, **{field: "other"}), peer)
    payload = json.dumps(proof).encode()
    env = dict(REQUEST_METHOD="POST", PATH_INFO="/approve", CONTENT_TYPE="application/json",
               HTTP_X_FORWARDED_FOR=q["addr"], HTTP_X_FORWARDED_HOST=host, HTTP_X_FORWARDED_PROTO="https",
               HTTP_TAILSCALE_USER_LOGIN="owner", HTTP_ORIGIN=origin)
    def broker(message):
        deploy.phone(s, message, deploy.lookup(message))
        a.verify(s, message["action"], message["credential"])
        return {}
    def post(headers):
        codes = []
        web.application(broker)({**headers, "wsgi.input": io.BytesIO(payload)}, lambda c, _: codes.append(c))
        return codes[0]
    assert post(dict(env, HTTP_ORIGIN="https://other.test")) == "403 Forbidden"
    assert post(env) == "200 OK"
    assert post(env) == "403 Forbidden"

assert "pending" not in s and "ticket" in s
with patch.object(a, "now", return_value=s["ticket"]["until"]):
    denied(a.consume, dict(s))
item = a.consume(s)
assert "ticket" not in s and item["output"] == "target"
with patch.object(deploy, "selected", return_value="stale"):
    denied(deploy.activate, item)
denied(deploy.evaluate, "--help")
del s["running"]
a.request(s, item["revision"], item["current"], item["output"])
denied(a.verify, s, "approve", proof)
print("PASS: phone, origin, registration, UV, exact request, expiry, activation guard and replay")

# A report only updates display data, never the approval or deployment state.
info = dict(server="ready", account="signed-in", desktop="running", tailscale="online",
            recovery="enabled", runtime="bundled", computer_use="helpers-running")
deploy.control(["codex-health", info])
checked = deploy.HEALTH.copy()
assert checked["checked"] > 0 and checked["server"] == "ready"
for invalid in [dict(info, server="<script>"), dict(info, checked=1), {"server": "ready"}, None]:
    denied(deploy.control, ["codex-health", invalid])
assert deploy.HEALTH == checked
with patch.object(deploy, "transaction") as transaction, patch.object(deploy, "lookup", return_value=peer):
    transaction.return_value.__enter__.return_value = s
    assert deploy.remote(dict(q, action="state"))["codex"] == checked
    assert "codex" not in s
print("PASS  Health reports are bounded and separate from the approval state")


# Drive the same socket dispatch as the service without root, Nix or any real state.
with tempfile.TemporaryDirectory() as tmp, patch.object(deploy, "ROOT", Path(tmp)), \
        patch.object(deploy, "STATE", Path(tmp) / "state.json"), \
        patch.object(deploy, "GC_ROOT", Path(tmp) / "gc-root"), \
        patch.object(deploy, "selected", return_value="base") as selected, \
        patch.object(deploy, "revision", return_value=None):
    requests = deploy.DeploymentRequests()
    for outcome in ("cancel", "pairing-changed", "switched", "ok"):
        started, resume = threading.Event(), threading.Event()

        def slow(rev):
            started.set()
            assert resume.wait(5)
            return "/nix/store/" + "a" * 32 + "-darwin-system-test"

        with deploy.transaction() as state:
            state.clear()
            state.update(a.pairing(host, "phone", 42), key="test")
        selected.return_value = "base"
        request = json.dumps(["request", "a" * 40])
        with patch.object(deploy, "evaluate", slow):
            client, server = socket.socketpair()
            with client, server:
                client.settimeout(2)
                assert requests.dispatch(server, request) is None and started.wait(2)
                denied(requests.dispatch, server, request)
                assert requests.dispatch(server, json.dumps(["codex-health", info])) == {}
                assert requests.dispatch(server, '["status"]')["codex"]["server"] == "ready"
                if outcome == "cancel":
                    requests.dispatch(server, '["cancel"]')
                if outcome == "pairing-changed":
                    with deploy.transaction() as state:
                        state.update(a.pairing(host, "other", 42))
                if outcome == "switched":
                    selected.return_value = "new-base"
                resume.set()
                requests.job.result(timeout=2)
                requests.poll()
                reply = json.loads(client.recv(8192))
                assert ("error" in reply) == (outcome != "ok"), reply
                with deploy.transaction() as state:
                    assert ("pending" in state) == (outcome == "ok")
                assert deploy.GC_ROOT.is_symlink() == (outcome == "ok")
    requests.worker.shutdown()
    deploy.control(["cancel"])
    assert not deploy.GC_ROOT.is_symlink()

    for failure in (False, True):
        with deploy.transaction() as state:
            a.request(state, "a" * 40, "base", "/nix/store/" + "a" * 32 + "-darwin-system-test")
            state["ticket"] = dict(item=state.pop("pending"), until=a.now() + 90)

        def activate(item):
            assert deploy.GC_ROOT.readlink() == Path(item["output"])
            if failure:
                raise a.Refused("Mock activation failed")

        with patch.object(deploy.os, "dup2"), patch.object(deploy, "activate", activate):
            if failure:
                denied(deploy.switch)
            else:
                deploy.switch()
        assert not deploy.GC_ROOT.is_symlink()
        assert deploy.control(["status"])["result"].startswith("Deployment failed" if failure else "Deployed")
print("PASS  Health during evaluation, competing requests, cancellation and stale deployment state")
