"""Unprivileged, bounded health checks for the mini's two Codex processes."""
import argparse
from contextlib import contextmanager
import fcntl
import json
import os
from pathlib import Path
import pwd
import socket
import subprocess as sp
import sys
import tempfile
import time

from websockets.sync.client import unix_connect

HOME = Path.home()
CACHE = HOME / "Library/Caches/org.nixos.mac-mini-codex"
SOCKET = HOME / ".codex/app-server-control/app-server-control.sock"
CONTROL = "/private/var/db/mac-mini-deploy/control.sock"
APP = "/Applications/ChatGPT.app"
STALE = 100


def probe():
    """Classify an absent listener separately from an existing but busy one."""
    try:
        ws = unix_connect(str(SOCKET.resolve()), open_timeout=3, close_timeout=1,
                          ping_interval=None, max_size=1024 * 1024)
    except (FileNotFoundError, ConnectionRefusedError):
        return "absent", "unknown"
    except Exception:
        return "unresponsive", "unknown"

    try:
        with ws:
            def request(i, method, params):
                end = time.monotonic() + 3
                ws.send(json.dumps(dict(id=i, method=method, params=params)))
                while time.monotonic() < end:
                    msg = json.loads(ws.recv(timeout=max(0, end - time.monotonic())))
                    if msg.get("id") == i and "method" not in msg:
                        return msg["result"]
                raise TimeoutError()

            hello = request(1, "initialize", {"clientInfo": {"name": "mini_health",
                                                            "version": "1"}})
            if not hello.get("userAgent"):
                raise ValueError()
            ws.send('{"method":"initialized"}')
            result = request(2, "account/read", {"refreshToken": False})
            if "account" not in result:
                return "ready", "unknown"
            kind = (result["account"] or {}).get("type")
            return "ready", "signed-in" if kind == "chatgpt" else "sign-in-required"
    except Exception:
        return "unresponsive", "unknown"


def desktop():
    try:
        if os.stat("/dev/console").st_uid != os.getuid():
            return "logged-out"
        check = sp.run(["/usr/bin/pgrep", "-U", str(os.getuid()), "-x", "ChatGPT"],
                       stdout=sp.DEVNULL, stderr=sp.DEVNULL, timeout=3)
        return {0: "running", 1: "closed"}.get(check.returncode, "unknown")
    except (OSError, sp.TimeoutExpired):
        return "unknown"


def desktop_health():
    state = desktop()
    if state == "running":
        age = int(time.time()) - read("desktop").get("checked", 0)
        if not 0 <= age <= STALE:
            return "guard-stale"
    return state


def network():
    try:
        data = json.loads(sp.check_output([os.environ["MINI_TS"], "status", "--json", "--peers=false"],
                                          timeout=4, stderr=sp.DEVNULL))
        return "online" if data["BackendState"] == "Running" and data["Self"]["Online"] else "offline"
    except Exception:
        return "unknown"


def read(name):
    try:
        data = json.loads((CACHE / name).read_bytes())
        return data if isinstance(data, dict) else {}
    except (ValueError, OSError):
        return {}


def write(name, data):
    with tempfile.NamedTemporaryFile(dir=CACHE, delete=False) as f:
        f.write(json.dumps(data).encode())
    os.replace(f.name, CACHE / name)


@contextmanager
def lock(name):
    CACHE.mkdir(parents=True, mode=0o700, exist_ok=True)
    with (CACHE / (name + ".lock")).open("a") as f:
        # Maintenance waits for an in-flight launch. Duplicate scheduled
        # workers still exit immediately instead of queuing another restart.
        flags = fcntl.LOCK_EX if name == "maintenance" else fcntl.LOCK_EX | fcntl.LOCK_NB
        fcntl.flock(f, flags)
        yield


def allowed(previous, now):
    return not (CACHE / "paused").exists() and not 0 <= now - previous.get("attempt", 0) < previous.get("delay", 0)


def attempt(previous, now):
    previous.update(attempt=now, delay=min(900, max(60, 2 * previous.get("delay", 0))))


def start_server():
    # Use the same local transport as the SSH client. The daemon installer
    # would download a second, auto-updating CLI into the user's home.
    sp.Popen([os.environ["MINI_CLI"], "-c", "features.code_mode_host=true",
              "app-server", "--listen", "unix://"], cwd=HOME, start_new_session=True,
             stdin=sp.DEVNULL, stdout=sp.DEVNULL, stderr=sp.DEVNULL)


def broker(args):
    with socket.socket(socket.AF_UNIX) as sock:
        sock.settimeout(3)
        sock.connect(CONTROL)
        sock.sendall(json.dumps(args).encode() + b"\n")
        result = json.loads(sock.makefile("rb").readline(8192))
        if "error" in result:
            raise ValueError("report unavailable")
        return result


def restart(name, last, launch):
    # A pause may have completed during the probe. Serialize the final check
    # and spawn with pause/resume, leaving probes and readiness waits outside.
    with lock("maintenance"):
        now = int(time.time())
        if not allowed(last, now):
            return False
        attempt(last, now)
        write(name, last)
        launch()
        return True


def watch():
    with lock("server"):
        last = read("server")
        now = int(time.time())
        server, auth = probe()
        if server == "absent" and allowed(last, now):
            time.sleep(2)
            server, auth = probe()
            if server == "absent":
                try:
                    if restart("server", last, start_server):
                        for _ in range(8):
                            time.sleep(1)
                            server, auth = probe()
                            if server != "absent":
                                break
                except OSError:
                    pass
        if server == "ready" and now - last.get("attempt", 0) >= 120:
            last["delay"] = 0
        info = dict(server=server, account=auth, desktop=desktop_health(), tailscale=network(),
                    recovery="paused" if (CACHE / "paused").exists() else "enabled")
        last.update(info, checked=int(time.time()))
        write("server", last)
        # Isolated drills must never update the real phone's health report.
        if HOME == Path(pwd.getpwuid(os.getuid()).pw_dir):
            broker(["codex-health", info])


def guard_desktop():
    with lock("desktop"):
        last = read("desktop")
        now = int(time.time())
        state = desktop()
        if state == "closed" and Path(APP).is_dir():
            restart("desktop", last, lambda: sp.run(["/usr/bin/open", "-g", APP], check=True, timeout=12))
        elif state == "running" and now - last.get("attempt", 0) >= 120 and last.get("delay"):
            last["delay"] = 0
        last["checked"] = now
        write("desktop", last)


def check():
    report = broker(["status"]).get("codex", {})
    server, account = probe()
    local = dict(server=server, account=account, desktop=desktop_health(), tailscale=network())
    age = int(time.time()) - report.get("checked", 0)
    fresh = 0 <= age <= STALE
    print("Monitor:", f"{age}s ago" if fresh else "missing or stale")
    print("Recovery:", report.get("recovery", "unknown"))
    for key, value in local.items():
        print(key.capitalize() + ":", value)
    for name in ("server", "desktop"):
        when = read(name).get("attempt")
        if when:
            print("Last", name, "start attempt:", time.strftime("%Y-%m-%d %H:%M:%S %Z", time.localtime(when)))
    ok = (fresh and report.get("recovery") == "enabled" and not (CACHE / "paused").exists()
          and all(report.get(key) == value for key, value in local.items()))
    return 0 if ok and local == dict(server="ready", account="signed-in",
                                    desktop="running", tailscale="online") else 1


def main():
    parser = argparse.ArgumentParser(description="Check Codex or pause/resume automatic restarts.")
    parser.add_argument("action", choices=["check", "watch", "desktop", "pause", "resume"])
    action = parser.parse_args().action
    if not os.getuid():
        raise SystemExit("Run as the primary user")
    os.umask(0o077)
    os.environ["CODEX_HOME"] = str(HOME / ".codex")
    if action == "check":
        return check()
    if action == "watch":
        watch()
    elif action == "desktop":
        guard_desktop()
    else:
        with lock("maintenance"):
            if action == "pause":
                (CACHE / "paused").touch()
                print("Automatic restarts paused. Health checks continue.")
            else:
                (CACHE / "paused").unlink(missing_ok=True)
                print("Automatic restarts enabled. The next scheduled check will run within 30 seconds.")


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, sp.SubprocessError) as e:
        raise SystemExit("Codex monitor unavailable (" + type(e).__name__ + ")")
