"""Unprivileged, bounded health checks for the mini's two Codex processes."""
import argparse
from contextlib import contextmanager
import ctypes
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

sys.path.insert(0, str(Path(__file__).resolve().parent))
import handoff

HOME = Path.home()
CACHE = HOME / "Library/Caches/org.nixos.mac-mini-codex"
SOCKET = HOME / ".codex/app-server-control/app-server-control.sock"
CONTROL = "/private/var/db/mac-mini-deploy/control.sock"
APP = "/Applications/ChatGPT.app"
BUNDLED_CLI = Path(APP) / "Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
STALE = 100


def peer_executable(sock):
    # Darwin SOL_LOCAL / LOCAL_PEERPID identifies the actual listener, even
    # when both versions have the same process name or share a socket path.
    pid = sock.getsockopt(0, 2)
    buf = ctypes.create_string_buffer(4096)
    if ctypes.CDLL("/usr/lib/libproc.dylib").proc_pidpath(pid, buf, len(buf)) <= 0:
        raise OSError("Cannot identify app-server process")
    return Path(os.fsdecode(buf.value))


def runtime(sock, agent):
    try:
        installed = sp.check_output([os.environ["MINI_CLI"], "--version"], cwd=HOME,
                                    text=True, timeout=5, stderr=sp.DEVNULL).strip()
    except (OSError, sp.SubprocessError):
        return "unavailable"
    try:
        if peer_executable(sock) != BUNDLED_CLI:
            return "other-server"
    except OSError:
        return "unknown"
    name, _, version = installed.partition(" ")
    running = agent.split(" (", 1)[0].rpartition("/")[2]
    if name != "codex-cli" or not version or "/" not in agent:
        return "unknown"
    return "bundled" if version == running else "restart-required"


def computer_use():
    """Local indicators only. Never open a browser, inspect tabs or trigger a privacy prompt."""
    try:
        for name, missing in (("SkyComputerUseService", "service-missing"),
                              ("ChatGPT for Chrome", "chrome-disconnected")):
            result = sp.run(["/usr/bin/pgrep", "-U", str(os.getuid()), "-x", name],
                            stdout=sp.DEVNULL, stderr=sp.DEVNULL, timeout=3)
            if result.returncode:
                return missing if result.returncode == 1 else "unknown"
        # Filter at the source. Never persist or forward log messages.
        predicate = ('process == "SkyComputerUseService" AND '
                     'eventMessage CONTAINS "Sender process is not authenticated"')
        errors = sp.check_output(["/usr/bin/log", "show", "--last", "2m", "--style", "compact",
                                  "--predicate", predicate], stderr=sp.DEVNULL, timeout=5)
        if b"Sender process is not authenticated" in errors:
            return "auth-rejected"
        return "helpers-running"
    except (OSError, sp.SubprocessError):
        return "unknown"


@contextmanager
def connection():
    with unix_connect(str(SOCKET.resolve()), open_timeout=3, close_timeout=1,
                      ping_interval=None, max_size=1024 * 1024) as ws:
        serial = 0
        def request(method, params, deadline=None):
            nonlocal serial
            serial += 1
            end = min(deadline or float("inf"), time.monotonic() + 3)
            ws.send(json.dumps(dict(id=serial, method=method, params=params)))
            while time.monotonic() < end:
                msg = json.loads(ws.recv(timeout=max(0, end - time.monotonic())))
                if msg.get("id") == serial and "method" not in msg:
                    return msg["result"]
            raise TimeoutError()

        hello = request("initialize", {"clientInfo": {"name": "mini_health", "version": "1"}})
        if not hello.get("userAgent"):
            raise ValueError()
        ws.send('{"method":"initialized"}')
        yield ws.socket, hello["userAgent"], request


def probe():
    """Classify an absent listener separately from an existing but busy one."""
    try:
        with connection() as (sock, agent, request):
            result = request("account/read", {"refreshToken": False})
            source = runtime(sock, agent)
            if "account" not in result:
                return "ready", "unknown", source
            kind = (result["account"] or {}).get("type")
            return "ready", "signed-in" if kind == "chatgpt" else "sign-in-required", source
    except (FileNotFoundError, ConnectionRefusedError):
        return "absent", "unknown", "unknown"
    except Exception:
        return "unresponsive", "unknown", "unknown"


def transition(arm=False, owner=None):
    """Adopt an older CLI by request, or refresh our own bundled child after an app update."""
    with lock("maintenance"):
        pending = read("handoff")
        if not arm and not pending:
            return
        if (CACHE / "paused").exists():
            raise ValueError("Paused")
        # Consume before acting. Any failed precondition or interrupted check
        # cancels the request instead of targeting a different server later.
        (CACHE / "handoff").unlink(missing_ok=True)
        with connection() as (sock, agent, request):
            def identity():
                return sock.getsockopt(0, 2), peer_executable(sock)

            pid, path = identity()
            if not handoff.eligible(path, BUNDLED_CLI):
                raise ValueError("Unexpected server executable")
            source = runtime(sock, agent)
            if owner is not None and (pid != owner or source != "restart-required"):
                raise ValueError("Server changed during update")
            if source not in ("other-server", "restart-required"):
                raise ValueError("No verified runtime change")
            sp.run([os.environ["MINI_CLI"], "app-server", "proxy", "--help"],
                   timeout=5, check=True, stdout=sp.DEVNULL, stderr=sp.DEVNULL)
            now = int(time.time())
            if arm:
                pending = dict(pid=pid, path=str(path), requested=now)
            else:
                pending = handoff.advance(pending, pid, path, BUNDLED_CLI, request, identity, now)
            if pending:
                write("handoff", pending)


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
    return sp.Popen([os.environ["MINI_CLI"], "-c", "features.code_mode_host=true",
                     "app-server", "--listen", "unix://"], cwd=HOME, start_new_session=True,
                    stdin=sp.DEVNULL, stdout=sp.DEVNULL, stderr=sp.DEVNULL).pid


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
        child = launch()
        if name == "server":
            last["launched"] = child
            write(name, last)
        return True


def watch():
    with lock("server"):
        last = read("server")
        now = int(time.time())
        server, auth, source = probe()
        # Automatic updates are limited to a bundled process this guard launched.
        # Allow one attempt per child. A canceled request needs an explicit retry.
        if (source == "restart-required" and last.get("launched") and
                not (CACHE / "handoff").exists() and allowed(last, now)):
            owner = last.pop("launched")
            write("server", last)
            try:
                transition(arm=True, owner=owner)
            except Exception as exc:
                print("Skipped Codex refresh:", type(exc).__name__, file=sys.stderr)
        if (CACHE / "handoff").exists():
            try:
                transition()
            except Exception as exc:
                print("Cancelled Codex handoff:", type(exc).__name__, file=sys.stderr)
            else:
                if not (CACHE / "handoff").exists():
                    time.sleep(1)
                    server, auth, source = probe()
        if server == "absent" and allowed(last, now):
            time.sleep(2)
            server, auth, source = probe()
            if server == "absent":
                try:
                    if restart("server", last, start_server):
                        for _ in range(8):
                            time.sleep(1)
                            server, auth, source = probe()
                            if server != "absent":
                                break
                except OSError:
                    pass
        if server == "ready" and now - last.get("attempt", 0) >= 120:
            last["delay"] = 0
        info = dict(server=server, account=auth, runtime=source, computer_use=computer_use(),
                    desktop=desktop_health(), tailscale=network(),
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
    server, account, source = probe()
    local = dict(server=server, account=account, runtime=source, computer_use=computer_use(),
                 desktop=desktop_health(), tailscale=network())
    age = int(time.time()) - report.get("checked", 0)
    fresh = 0 <= age <= STALE
    print("Monitor:", f"{age}s ago" if fresh else "missing or stale")
    print("Recovery:", report.get("recovery", "unknown"))
    for key, value in local.items():
        print(key.replace("_", " ").capitalize() + ":", value)
    for name in ("server", "desktop"):
        when = read(name).get("attempt")
        if when:
            print("Last", name, "start attempt:", time.strftime("%Y-%m-%d %H:%M:%S %Z", time.localtime(when)))
    ok = (fresh and report.get("recovery") == "enabled" and not (CACHE / "paused").exists()
          and all(report.get(key) == value for key, value in local.items()))
    return 0 if ok and local == dict(server="ready", account="signed-in",
                                    desktop="running", tailscale="online", runtime="bundled",
                                    computer_use="helpers-running") else 1


def main():
    parser = argparse.ArgumentParser(description="Check Codex, queue a runtime switch or control recovery.")
    parser.add_argument("action", choices=["check", "watch", "desktop", "pause", "resume", "switch-when-idle"])
    action = parser.parse_args().action
    if not os.getuid():
        raise SystemExit("Run as the primary user")
    os.umask(0o077)
    os.environ["CODEX_HOME"] = str(HOME / ".codex")
    if action == "check":
        return check()
    if action == "switch-when-idle":
        transition(arm=True)
        print("Waiting for two idle checks. Expires in one hour. Pause recovery to cancel.")
    elif action == "watch":
        watch()
    elif action == "desktop":
        guard_desktop()
    else:
        with lock("maintenance"):
            if action == "pause":
                (CACHE / "paused").touch()
                (CACHE / "handoff").unlink(missing_ok=True)
                print("Automatic restarts paused. Health checks continue.")
            else:
                (CACHE / "paused").unlink(missing_ok=True)
                print("Automatic restarts enabled. The next scheduled check will run within 30 seconds.")


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, sp.SubprocessError) as e:
        raise SystemExit("Codex monitor unavailable (" + type(e).__name__ + ")")
