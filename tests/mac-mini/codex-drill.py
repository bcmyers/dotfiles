#!/usr/bin/python3
"""Run a real launchd recovery drill using disposable Codex data and a private socket."""
import json
import os
from pathlib import Path
import plistlib
import pwd
import signal
import socket
import subprocess as sp
import sys
import tempfile
import time
import uuid

SOCK = ".codex/app-server-control/app-server-control.sock"


def owner(sock_path):
    with socket.socket(socket.AF_UNIX) as sock:
        sock.settimeout(2)
        sock.connect(str(sock_path.resolve()))
        return sock.getsockopt(0, 2)  # macOS SOL_LOCAL / LOCAL_PEERPID


def wait_until(check, seconds):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        try:
            result = check()
            if result:
                return result
        except (FileNotFoundError, ConnectionRefusedError):
            pass
        time.sleep(1)
    raise RuntimeError("Timed out waiting for the isolated job")


def drill(system, home):
    actual = Path(pwd.getpwuid(os.getuid()).pw_dir)
    if not os.getuid() or home.resolve() == actual or not (system / "systemConfig").exists():
        raise SystemExit("Run as the primary user against a built system")
    production = owner(actual / SOCK)
    name = "org.nixos.mac-mini-codex"
    spec = plistlib.loads((system / "Library/LaunchDaemons" / (name + ".plist")).read_bytes())
    if spec.pop("UserName") != pwd.getpwuid(os.getuid()).pw_name:
        raise SystemExit("Unexpected service account")
    spec["Label"] = name + ".drill." + uuid.uuid4().hex
    env = spec["EnvironmentVariables"]
    env.update(HOME=str(home), CODEX_HOME=str(home / ".codex"))
    (home / ".codex").mkdir(mode=0o700)
    (home / ".codex/config.toml").write_text('cli_auth_credentials_store = "file"\n')
    spec["WorkingDirectory"] = str(home)
    job = home / "job.plist"
    job.write_bytes(plistlib.dumps(spec))
    domain = "gui/" + str(os.getuid())
    cli = str(system / "sw/bin/codex")
    cache = home / "Library/Caches/org.nixos.mac-mini-codex/server"
    sock = home / SOCK
    def check():
        report = json.loads(cache.read_bytes())
        if report["server"] == "ready" and report["account"] == "sign-in-required":
            return report
    def isolated_pid():
        pid = owner(sock)
        if pid in (production, owner(actual / SOCK)) or sock.resolve() == (actual / SOCK).resolve():
            raise RuntimeError("Refusing to target the production daemon")
        return pid
    def confirm():
        data = json.loads(sp.check_output([cli, "app-server", "daemon", "version"],
                                          env=env, cwd=home, timeout=8))
        if data["status"] != "running" or Path(data["socketPath"]) != sock:
            raise RuntimeError("Wrong app-server socket")
    first = sp.Popen([cli, "-c", "features.code_mode_host=true", "app-server", "--listen", "unix://"],
                     env=env, cwd=home, stdin=sp.DEVNULL, stdout=sp.DEVNULL, stderr=sp.DEVNULL)
    loaded = False
    try:
        wait_until(lambda: isolated_pid() == first.pid, 15)
        confirm()
        sp.run(["/bin/launchctl", "bootstrap", domain, str(job)], check=True)
        loaded = True
        before = wait_until(check, 45)
        print("PASS  Isolated launchd job registered, server responding and signed out", flush=True)
        if isolated_pid() != first.pid:
            raise RuntimeError("The healthy server was replaced")
        start = time.monotonic()
        first.kill()
        first.wait(timeout=5)
        def recovered():
            info = check()
            return info and info.get("attempt") and info["checked"] > before["checked"] and isolated_pid()
        pid = wait_until(recovered, 80)
        confirm()
        print(f"PASS  Real test server recovered in {time.monotonic()-start:.1f}s ({first.pid} to {pid})",
              flush=True)
        stamp = check()["checked"]
        wait_until(lambda: check() and check()["checked"] > stamp, 55)
        if isolated_pid() != pid or owner(actual / SOCK) != production:
            raise RuntimeError("Unexpected server replacement")
        print("PASS  Next periodic check retained the replacement. Live server unchanged.")
    finally:
        if loaded:
            sp.run(["/bin/launchctl", "bootout", domain + "/" + spec["Label"]], check=True)
        if first.poll() is None:
            first.terminate()
            first.wait(timeout=8)
        try:
            if isolated_pid() != first.pid:
                confirm()
                os.kill(isolated_pid(), signal.SIGTERM)
        except (FileNotFoundError, ConnectionRefusedError):
            pass


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="mini-codex-", dir="/private/tmp") as tmp:
        drill(Path(sys.argv[1] if len(sys.argv) == 2 else "/run/current-system"), Path(tmp))
