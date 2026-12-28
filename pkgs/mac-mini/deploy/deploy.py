"""Local control socket, pinned phone gateway and single-use activation worker."""
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
import ctypes
import fcntl
import ipaddress
import json
import os
from pathlib import Path
import pwd
import re
import selectors
import socket
import stat
import subprocess as sp
import sys
import tempfile
import threading
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
import approval as auth
from approval import require, Refused

ROOT = Path("/private/var/db/mac-mini-deploy")
STATE = ROOT / "state.json"
WEB = ROOT / "https.sock"
CONTROL = ROOT / "control.sock"
GC_ROOT = Path("/nix/var/nix/gcroots/mac-mini-deployment")
PROFILE = Path("/nix/var/nix/profiles/system")
ACTIVE = Path("/run/current-system")
SYSTEM = r"/nix/store/[0-9a-z]{32}-darwin-system-[a-zA-Z0-9._+-]+"
REV = r"[0-9a-f]{40}"
LABEL = "system/org.nixos.mac-mini-switch"
NIX = os.environ.get("MINI_NIX")
ACCOUNT = os.environ.get("MINI_ACCOUNT")


def init():
    os.umask(0o077)
    os.chdir("/")
    ROOT.mkdir(mode=0o711, exist_ok=True)
    meta = ROOT.lstat()
    require(stat.S_ISDIR(meta.st_mode) and meta.st_uid == 0 and not meta.st_mode & 0o022)
    ROOT.chmod(0o711)


def retained_output(state):
    item = state.get("pending") or state.get("ticket", {}).get("item") or state.get("running")
    return item["output"] if item else None


def retain(output):
    # One fixed, root-owned GC root. Never derive a link name from a request.
    if output is None:
        if GC_ROOT.is_symlink():
            GC_ROOT.unlink()
        return
    require(re.fullmatch(SYSTEM, output), "Invalid deployment output")
    if GC_ROOT.is_symlink() and os.readlink(GC_ROOT) == output:
        return
    temporary = GC_ROOT.with_suffix(".new")
    temporary.unlink(missing_ok=True)
    temporary.symlink_to(output)
    os.replace(temporary, GC_ROOT)


@contextmanager
def transaction():
    with (ROOT / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        s = json.loads(STATE.read_bytes()) if STATE.exists() else {}
        before = dict(s)
        yield s
        if before != s:
            tmp = ROOT / "new"
            with tmp.open("wb") as f:
                f.write(json.dumps(s).encode())
                f.flush()
                os.fsync(f)
            old, new = retained_output(before), retained_output(s)
            # Publish only after installing the root. On teardown persist
            # consumption first, so an interruption can only leave an extra root.
            if new and new != old:
                retain(new)
            try:
                os.replace(tmp, STATE)
            except OSError:
                if new != old:
                    retain(old)
                raise
            if old and not new:
                retain(None)


def maintain():
    # Expire even if no phone or CLI reconnects. Reconcile after daemon reload.
    with transaction() as s:
        original = retained_output(s)
        auth.expire(s)
        if "ticket" in s and s["ticket"]["until"] <= auth.now():
            del s["ticket"]
            s["result"] = "Approval expired"
        if original == retained_output(s):
            retain(original)


def ts(*args):
    return sp.check_output([os.environ["MINI_TS"], "--socket=/var/run/tailscaled.socket", *args],
                           timeout=25, text=True)


def configure(args):
    # Explicit root-only pairing. No enrollment just because credentials went missing.
    with transaction() as s:
        require("running" not in s and "ticket" not in s, "Deployment in progress")
        routes = json.loads(ts("serve", "status", "--json")) or {}
        tcp = routes.get("TCP", {})
        require(not any((routes.get("AllowFunnel") or {}).values()), "Funnel must be off")
        if args == ["unpair"]:
            require("host" in s)
            if "443" in tcp:
                require(ours(routes, s["host"]), "Unexpected HTTPS route")
                ts("serve", "--yes", "--https=443", "off")
            s.clear()
            return
        require("key" not in s, "Already paired. Revoke locally first")
        net = json.loads(ts("status", "--json"))
        me = net["Self"]
        host = me["DNSName"].rstrip(".")
        require(me["Online"] and host in net["CertDomains"] and
                re.fullmatch(r"[a-z0-9-]+[.][a-z0-9-]+[.]ts[.]net", host), "Check Tailscale HTTPS")
        peers = [n for n in net["Peer"].values() if n["OS"] == "iOS" and not n.get("Tags")
                 and n["UserID"] == me["UserID"] and (len(args) == 1 or args[1] in n["TailscaleIPs"])]
        require(len(peers) == 1, "Specify one personal iPhone's Tailscale IP after pair")
        require(stat.S_ISSOCK(WEB.lstat().st_mode), "Deployment daemon unavailable")
        if "443" not in tcp:
            require(not routes.get("Web"), "Review existing web routes")
            ts("serve", "--bg", "--yes", "--https=443", "unix:" + str(WEB))
        updated = json.loads(ts("serve", "status", "--json"))
        require(ours(updated, host) and all(updated["TCP"].get(k) == v for k, v in tcp.items())
                and not any((updated.get("AllowFunnel") or {}).values()), "Check Tailscale routes")
        s.clear()
        s.update(auth.pairing(host, peers[0]["ID"], me["UserID"]))
        print("Pair in Safari within 30 minutes at https://" + host + "/")


def ours(routes, host):
    return (routes.get("TCP", {}).get("443") == {"HTTPS": True} and
            routes.get("Web") == {host + ":443": {"Handlers": {"/": {"Proxy": "unix:" + str(WEB)}}}})


def check_origin(s, q):
    require(s.get("host") and q["host"] in (s["host"], s["host"] + ":443") and
            q["proto"] == "https" and q["login"])
    if q["action"] in ("pair", "approve"):
        require(q.get("origin") == "https://" + s["host"])


def lookup(q):
    return json.loads(ts("whois", "--json", str(ipaddress.ip_address(q["addr"]))))


def phone(s, q, peer):
    check_origin(s, q)
    node = peer["Node"]
    require(node["StableID"] == s["phone"] and node["User"] == s["owner"] and
            not node.get("Tags") and not node.get("Expired") and
            q["login"] == peer["UserProfile"]["LoginName"])


def selected():
    path = str(ACTIVE.resolve(strict=True))
    require(re.fullmatch(SYSTEM, path) and path == str(PROFILE.resolve(strict=True)),
            "Review active and selected generations")
    return path


def revision(out):
    require(re.fullmatch(SYSTEM, out))
    path = Path(out)
    meta = path.lstat()
    require(stat.S_ISDIR(meta.st_mode) and meta.st_uid == 0 and not meta.st_mode & 0o222)
    for name, mode in (("activate", 0o555), ("systemConfig", 0o444)):
        meta = (path / name).lstat()
        require(meta.st_uid == 0 and stat.S_ISREG(meta.st_mode) and stat.S_IMODE(meta.st_mode) == mode)
    require((path / "systemConfig").read_text().strip() == out)
    version = str((path / "darwin-version.json").resolve(strict=True))
    require(re.fullmatch(r"/nix/store/[0-9a-z]{32}-darwin-version[.]json", version))
    return json.loads(Path(version).read_bytes()).get("configurationRevision")


def unprivileged():
    user = pwd.getpwnam("_www")
    return dict(user=user.pw_uid, group=user.pw_gid, extra_groups=[])


def evaluate(rev):
    # Independently resolve a fixed public repository and full commit. No user
    # checkout, tokens, user Nix config, root evaluation or flake-provided commands.
    require(isinstance(rev, str) and re.fullmatch(REV, rev), "Supply a full Git commit")
    with tempfile.TemporaryDirectory(dir="/private/var/tmp") as tmp:
        low = unprivileged()
        os.chown(tmp, low["user"], low["group"])
        env = dict(PATH="/usr/bin:/bin:/usr/sbin:/sbin", HOME=tmp, TMPDIR=tmp, USER="_www",
                   NIX_REMOTE="daemon", NIX_SSL_CERT_FILE="/etc/ssl/certs/ca-certificates.crt")
        url = "github:bcmyers/dotfiles/" + rev + "#darwinConfigurations.mac-mini.system.outPath"
        out = sp.check_output([NIX + "/nix", "eval", "--raw", "--no-update-lock-file",
                               "--option", "allow-import-from-derivation", "false",
                               "--option", "accept-flake-config", "false", url],
                              timeout=180, text=True, env=env, **low)
    require(re.fullmatch(SYSTEM, out) and os.path.exists(out), "Build the published commit first")
    # Confirm registration in the multi-user store before inspecting files.
    sp.run([NIX + "/nix-store", "-q", "--hash", out], check=True, timeout=15, stdout=sp.DEVNULL)
    require(revision(out) == rev, "Build does not record this Git revision")
    return out


# Volatile display data only. Never use a health report for authorization,
# write it to the deployment state, or read a user-controlled path as root.
HEALTH = {}
FIELDS = {
    "server": ("ready", "absent", "unresponsive"),
    "account": ("signed-in", "sign-in-required", "unknown"),
    "desktop": ("running", "closed", "logged-out", "guard-stale", "unknown"),
    "tailscale": ("online", "offline", "unknown"),
    "recovery": ("enabled", "paused"),
    "runtime": ("bundled", "other-server", "restart-required", "unavailable", "unknown"),
    "computer_use": ("helpers-running", "auth-rejected", "chrome-disconnected", "service-missing", "unknown"),
}


def control(args):
    if args[:1] == ["codex-health"] and len(args) == 2:
        info = args[1]
        require(isinstance(info, dict) and info.keys() == FIELDS.keys() and
                all(info[k] in values for k, values in FIELDS.items()))
        HEALTH.update(info, checked=auth.now())
        return {}

    with transaction() as s:
        if args == ["cancel"]:
            require("pending" in s, "No waiting request")
            del s["pending"]
            s["result"] = "Request cancelled"
        else:
            require(args == ["status"])
        return dict(auth.status(s), codex=HEALTH.copy())


def remote(q):
    action = q["action"]
    with transaction() as s:
        check_origin(s, q)
        pairing = s["handle"]
    # Neither the event loop nor the state lock waits on tailscaled.
    peer = lookup(q)
    with transaction() as s:
        require(s.get("handle") == pairing, "Pairing changed during lookup")
        phone(s, q, peer)
        if action == "home":
            return {}
        if action == "state":
            return dict(auth.page(s), codex=HEALTH.copy())
        auth.verify(s, action, q["credential"])
    if action == "approve":
        try:
            sp.run(["/bin/launchctl", "kickstart", LABEL], check=True, timeout=10)
        except Exception:
            with transaction() as s:
                if s.pop("ticket", None):
                    s["result"] = "Could not start worker"
            raise
    return {}


def activate(item):
    out = item["output"]
    require(selected() == item["current"] and revision(out) == item["revision"],
            "Stale or missing generation")
    # Same profile/activate sequence as the pinned darwin-rebuild switch.
    # Run nix-darwin preflight before changing the boot generation.
    cmd = [out + "/activate"]
    # Bypass the env -i shebang only for preflight so checkActivation survives.
    sp.run([os.environ["MINI_BASH"], *cmd], env={"checkActivation": "1"}, check=True)
    require(selected() == item["current"])
    sp.run([NIX + "/nix-env", "-p", str(PROFILE), "--set", out], check=True)
    sp.run(cmd, check=True)
    require(selected() == out, "Activation did not select the approved output")


def switch():
    # Home Manager and Homebrew output belongs in a private, local log.
    fd = os.open(ROOT / "activation.log", os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    os.dup2(fd, 1)
    os.dup2(fd, 2)
    os.close(fd)
    with transaction() as s:
        if "ticket" not in s:
            return
        try:
            item = auth.consume(s)
        except Refused:
            s["result"] = "Approval expired"
            return
    result = "Deployment failed. Review the mini"
    try:
        print("Activating", item["revision"], item["output"], flush=True)
        activate(item)
        result = "Deployed " + item["revision"][:12]
    finally:
        with transaction() as s:
            s.pop("running", None)
            s["result"] = result
        print(result, flush=True)


def listener(path, mode):
    path.unlink(missing_ok=True)
    sock = socket.socket(socket.AF_UNIX)
    sock.bind(str(path))
    path.chmod(mode)
    sock.listen(8)
    return sock


def send(sock, msg):
    sock.sendall(json.dumps(msg).encode() + b"\n")


def handle(function, *args):
    try:
        return function(*args)
    except Refused as e:
        return {"error": str(e)}
    except Exception as e:
        print("Request failed:", type(e).__name__, file=sys.stderr)
        return {"error": "Check the service log (" + type(e).__name__ + ")"}


class DeploymentRequests:
    """One background evaluation at a time, with publication on the control loop."""

    def __init__(self):
        self.worker = ThreadPoolExecutor(max_workers=1)
        self.job = None

    def dispatch(self, sock, data):
        args = json.loads(data)
        if args == ["cancel"] and self.job is not None:
            self.cancelled = True
            return {"result": "Evaluation cancelled"}
        if not (isinstance(args, list) and len(args) == 2 and args[0] == "request"):
            return control(args)

        require(self.job is None, "An evaluation is already running")
        with transaction() as s:
            auth.expire(s)
            require("handle" in s and not any(k in s for k in ("pending", "ticket", "running")),
                    "Check pairing and outstanding requests")
            self.pairing = s["handle"]
            self.base = selected()
        self.rev = args[1]
        self.cancelled = False
        self.reply = sock.dup()
        try:
            self.job = self.worker.submit(evaluate, self.rev)
        except Exception:
            self.reply.close()
            raise
        # Hold the original CLI request open while the broker handles other clients.
        return None

    def publish(self):
        require(not self.cancelled, "Evaluation cancelled")
        target = self.job.result()
        with transaction() as s:
            require(s.get("handle") == self.pairing and selected() == self.base,
                    "Pairing or current generation changed during evaluation")
            auth.request(s, self.rev, self.base, target)
            old = revision(self.base)
            if old and re.fullmatch(REV, old):
                s["pending"]["fromRev"] = old
            return auth.status(s)

    def poll(self):
        if self.job is not None and self.job.done():
            with self.reply:
                result = handle(self.publish)
                self.job = None
                try:
                    send(self.reply, result)
                except OSError:
                    pass  # The caller disconnected. State is available through status.


def local(sock, requests):
    with sock:
        sock.settimeout(3)
        uid, gid = ctypes.c_uint(), ctypes.c_uint()
        result = ctypes.CDLL(None).getpeereid(sock.fileno(), ctypes.byref(uid), ctypes.byref(gid))
        if result == 0 and uid.value == pwd.getpwnam(ACCOUNT).pw_uid:
            data = sock.makefile("rb").readline(512)
            reply = handle(requests.dispatch, sock, data)
            if reply is not None:
                send(sock, reply)


def serve():
    web = listener(WEB, 0o600)
    client = listener(CONTROL, 0o666)
    parent, child = socket.socketpair()
    files = (web.fileno(), child.fileno())
    proc = sp.Popen([sys.executable, "-IB", str(Path(__file__).with_name("web.py")), *map(str, files)],
                    pass_fds=files, **unprivileged())
    web.close()
    child.close()
    try:
        broker_loop(client, parent, proc)
    finally:
        parent.close()
        client.close()


def relay(parent):
    # The web frontend already serializes this channel. Keep replies in order
    # and keep blocking identity lookups and launchctl off the local control loop.
    with parent.makefile("rb") as stream:
        while data := stream.readline(65536):
            require(data.endswith(b"\n"), "Incomplete frontend request")
            send(parent, handle(lambda: remote(json.loads(data))))


def broker_loop(client, parent, proc):
    frontend = threading.Thread(target=relay, args=(parent,), daemon=True)
    frontend.start()
    requests = DeploymentRequests()
    next_cleanup = 0
    with selectors.DefaultSelector() as sel:
        sel.register(client, selectors.EVENT_READ)
        while proc.poll() is None and frontend.is_alive():
            requests.poll()
            if time.monotonic() >= next_cleanup:
                maintain()
                next_cleanup = time.monotonic() + 5
            if sel.select(0.1 if requests.job is not None else 1):
                try:
                    local(client.accept()[0], requests)
                except OSError:
                    pass
    raise SystemExit("Web service exited")


def main(args):
    if args in ([], ["--help"]):
        print("mac-mini-deploy status | request FULL_COMMIT | cancel | pair [PHONE_IP] | unpair")
        return
    if os.geteuid():
        require(args in (["status"], ["cancel"]) or (len(args) == 2 and args[0] == "request"))
        with socket.socket(socket.AF_UNIX) as sock:
            sock.settimeout(210)
            sock.connect(str(CONTROL))
            send(sock, args)
            reply = json.loads(sock.makefile("rb").readline(8192))
            if "error" in reply:
                raise SystemExit(reply["error"])
            print(json.dumps(reply, indent=2))
        return

    init()
    os.environ.update(HOME="/var/root", USER="root", LOGNAME="root", LC_ALL="C")
    if args == ["clear-interrupted"]:
        # Recovery after a crash or power loss. Never recreate an approval.
        report = sp.check_output(["/bin/launchctl", "print", LABEL], text=True)
        require(re.search(r"(?m)^\s*state = not running$", report), "Worker busy")
        with transaction() as s:
            require("running" in s or "ticket" in s, "No interrupted switch")
            s.pop("ticket", None)
            s.pop("running", None)
            s["result"] = "Interrupted deployment cleared"
    elif args == ["serve"]:
        serve()
    elif args == ["switch"]:
        switch()
    elif args == ["unpair"] or (args[0] == "pair" and len(args) <= 2):
        configure(args)
    else:
        raise SystemExit("Unexpected privileged operation")


if __name__ == "__main__":
    main(sys.argv[1:])
