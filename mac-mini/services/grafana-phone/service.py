"""Manage the lifetime of a second, private Tailscale Serve origin."""
import json
import os
from pathlib import Path
import pwd
import re
import socket
import stat
import subprocess as sp
import sys
import time

DIR = Path("/private/var/db/mac-mini-deploy")
SOCKET = DIR / "grafana.sock"
STATE = DIR / "state.json"
TS = [os.environ.get("MINI_TS", "tailscale"), "--socket=/var/run/tailscaled.socket"]
HOST = r"[a-z0-9-]+[.][a-z0-9-]+[.]ts[.]net"


def binding(state):
    # No passkey data, approval challenges or deployment authority go to Grafana.
    if not state.get("key"):
        return None
    host = state.get("host", "")
    if not re.fullmatch(HOST, host) or not state.get("phone") or not state.get("owner"):
        raise ValueError("Invalid phone binding")
    return {k: state[k] for k in ("host", "phone", "owner")}


def paired():
    try:
        for f in (DIR, STATE):
            meta = f.lstat()
            if meta.st_uid or meta.st_mode & 0o022 or stat.S_ISLNK(meta.st_mode):
                raise ValueError("Unsafe pairing state")
        return binding(json.loads(STATE.read_bytes()))
    except FileNotFoundError:
        return None


def routes():
    return json.loads(sp.check_output([*TS, "serve", "status", "--json"], timeout=8)) or {}


def handler(cfg, host, port, path):
    return (cfg.get("TCP", {}).get(port) == {"HTTPS": True} and
            cfg.get("Web", {}).get(host + ":" + port) ==
            {"Handlers": {"/": {"Proxy": "unix:" + str(path)}}})


def allowed(cfg, host, live):
    # Foreground sessions vanish with the CLI, including on rollback. Never
    # overwrite a background listener, another session, or the approval site.
    configs = [cfg, *(cfg.get("Foreground") or {}).values()]
    if any(any((c.get("AllowFunnel") or {}).values()) for c in configs):
        return False
    if not handler(cfg, host, "443", DIR / "https.sock"):
        return False
    owners = [c for c in configs if "8443" in (c.get("TCP") or {}) or
              any(k.endswith(":8443") for k in (c.get("Web") or {}))]
    if not live:
        return not owners
    return (len(owners) == 1 and owners[0] is not cfg and
            handler(owners[0], host, "8443", SOCKET))


def stop(child):
    if child.poll() is None:
        child.terminate()
        try:
            child.wait(5)
        except sp.TimeoutExpired:
            child.kill()
            child.wait()


def run():
    if os.getuid():
        raise SystemExit("Managed by launchd")
    os.umask(0o077)
    os.chdir("/")
    pin = paired()
    while pin is None:
        time.sleep(5)
        pin = paired()
    if not allowed(routes(), pin["host"], False):
        raise SystemExit("Review the existing Tailscale routes. Nothing was replaced.")
    account = pwd.getpwnam("_www")
    with socket.socket(socket.AF_UNIX) as sock:
        if SOCKET.exists():
            if not stat.S_ISSOCK(SOCKET.lstat().st_mode):
                raise ValueError("Unexpected socket path")
            SOCKET.unlink()
        sock.bind(str(SOCKET))
        SOCKET.chmod(0o600)
        sock.listen(128)
        proxy = sp.Popen([sys.executable, "-IB", str(Path(__file__).with_name("proxy.py")),
                          str(sock.fileno())], stdin=sp.PIPE, pass_fds=[sock.fileno()],
                         user=account.pw_uid, group=account.pw_gid, extra_groups=[],
                         env={"PATH": "/usr/bin:/bin", "HOME": "/var/empty"})
    try:
        with proxy.stdin:
            proxy.stdin.write(json.dumps(pin).encode())
        # No --bg, --yes, reset, Funnel or policy changes. The CLI rejects
        # an occupied port. Its foreground session follows this launchd job.
        route = sp.Popen([*TS, "serve", "--https=8443", "unix:" + str(SOCKET)],
                         stdin=sp.DEVNULL, stdout=sp.DEVNULL)
        try:
            while proxy.poll() is None and route.poll() is None and paired() == pin:
                time.sleep(1)
        finally:
            stop(route)
    finally:
        stop(proxy)
        SOCKET.unlink(missing_ok=True)


def main(args):
    if args == ["run"]:
        run()
    elif args in (["url"], ["check"]):
        host = json.loads(sp.check_output([*TS, "status", "--json"], timeout=8))["Self"]["DNSName"].rstrip(".")
        if not re.fullmatch(HOST, host) or not allowed(routes(), host, True):
            raise SystemExit("Check iPhone pairing and private Serve routes")
        url = "https://" + host + ":8443/"
        if args == ["check"]:
            # This machine is not the paired iPhone. Require a valid TLS
            # certificate and the specific denial produced by our gateway.
            answer = sp.check_output(["/usr/bin/curl", "--noproxy", "*", "-sS",
                                      "--max-time", "10", "-w", "%{http_code}", url], timeout=12)
            if answer != b"Paired iPhone required.403":
                raise SystemExit("Unexpected response from the Grafana phone gateway")
            print("PASS  Private HTTPS, unchanged approval route, no Funnel and unpaired device denied")
        print(url)
    else:
        print("mac-mini-grafana-phone url | check")
        return 0 if args == ["--help"] else 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
