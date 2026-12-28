"""Run the packaged broker against temporary state, sockets and a private Nix store."""
import json
import os
from pathlib import Path
import pwd
import socket
import subprocess
import sys
import tempfile
import threading
from unittest.mock import Mock, patch

sys.path.insert(0, sys.argv[1])
import deploy as d

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp).resolve()
    store = root / "store"
    store.mkdir()
    fixture = root / "darwin-system-fixture"
    fixture.mkdir()
    fixture.joinpath("payload").write_text("disposable")
    # Every query explicitly targets the fixture store. Never collect on the host.
    def nix(*args):
        return subprocess.check_output(["nix-store", "--store", str(store), *args], text=True).strip()

    output = nix("--add", str(fixture))
    d.ROOT = root
    d.STATE = root / "state.json"
    d.GC_ROOT = store / "nix/var/nix/gcroots/mac-mini-deployment"
    d.ACCOUNT = pwd.getpwuid(os.getuid()).pw_name
    d.CONTROL = Path("control.sock")
    os.chdir(root)  # keep the Darwin socket path short
    rev = "b" * 40

    def rooted(expected):
        assert (str(d.GC_ROOT) in nix("--query", "--roots", output)) == expected
        assert (output in nix("--gc", "--print-dead").splitlines()) != expected

    def pending():
        with d.transaction() as state:
            state.clear()
            state.update(d.auth.pairing("mini.invalid", "phone", 42), key="test")
            d.auth.request(state, rev, "base", output)
        rooted(True)

    rooted(False)
    pending()
    d.GC_ROOT.unlink()
    d.maintain()  # reload with a pending request
    rooted(True)
    d.control(["cancel"])
    rooted(False)
    for stage in ("pending", "ticket", "running"):
        pending()
        if stage != "pending":
            with d.transaction() as state:
                state["ticket"] = dict(item=state.pop("pending"), until=d.auth.now() + 90)
            rooted(True)
        if stage == "running":
            with d.transaction() as state:
                d.auth.consume(state)
            rooted(True)
        with patch.object(d.auth, "now", return_value=d.auth.now() + 1300):
            d.maintain()
        if stage == "running":
            rooted(True)
            with d.transaction() as state:
                state.pop("running")
        rooted(False)
    pending()
    with d.transaction() as state:
        state.clear()
    rooted(False)
    print("Verified Nix retention through approval, consumption, reload, expiry, revocation and release.")

    # Use the production event loop and local peer-UID check. The phone and
    # tailscaled are simulated. Hold lookup until the local response arrives.
    with d.transaction() as state:
        state.update(d.auth.pairing("mini.invalid", "phone", 42), key="example")
    peer = dict(Node=dict(StableID="phone", User=42), UserProfile=dict(LoginName="owner"))
    request = dict(action="state", addr="192.0.2.1", host="mini.invalid", proto="https", login="owner")
    started, resume = threading.Event(), threading.Event()

    def slow(*args):
        assert args[0] == "whois"
        started.set()
        assert resume.wait(10)
        return json.dumps(peer)

    def local(*args):
        with socket.socket(socket.AF_UNIX) as client:
            client.settimeout(3)
            client.connect(str(d.CONTROL))
            d.send(client, args)
            return json.loads(client.makefile("rb").readline())

    channel, phone = socket.socketpair()
    proc = Mock()
    proc.poll.return_value = None
    with d.listener(d.CONTROL, 0o600) as listener, channel, phone, patch.object(d, "ts", slow):
        loop = threading.Thread(target=d.broker_loop, args=(listener, channel, proc), daemon=True)
        loop.start()
        phone.settimeout(5)
        for revoke in (False, True):
            started.clear()
            resume.clear()
            d.send(phone, request)
            assert started.wait(3)
            assert local("status")["paired"]
            assert local("codex-health", {key: values[0] for key, values in d.FIELDS.items()}) == {}
            assert local("status")["codex"]["server"] == "ready"
            if revoke:
                with d.transaction() as state:
                    state.clear()
                    state.update(d.auth.pairing("mini.invalid", "phone", 42), key="replaced")
            resume.set()
            reply = json.loads(phone.recv(65536))
            assert ("error" in reply) == revoke, reply
        proc.poll.return_value = 0
        phone.shutdown(socket.SHUT_WR)
        loop.join(4)
        assert not loop.is_alive()
    os.chdir("/")
print("Verified local health and phone revocation during a blocked Tailscale lookup.")
