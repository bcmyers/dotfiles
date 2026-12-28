"""Run inside the package build without services, network or real accounts."""
from pathlib import Path
import sys
import tempfile
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import monitor as m

with tempfile.TemporaryDirectory() as tmp:
    m.HOME = m.CACHE = Path(tmp)
    m.SOCKET = Path(tmp) / "missing.sock"
    ready = ("ready", "signed-in", "bundled")
    missing = ("absent", "unknown", "unknown")
    assert m.probe() == missing
    with (patch.dict(m.os.environ, MINI_CLI="/test/launcher"),
          patch.object(m, "peer_executable", return_value=m.BUNDLED_CLI) as peer,
          patch.object(m.sp, "check_output", return_value="codex-cli 1.2.3\n") as run):
        assert m.runtime(None, "Codex Desktop/1.2.3 (Mac OS)") == "bundled"
        assert m.runtime(None, "codex-cli/1.2.2 (Mac OS)") == "restart-required"
        peer.return_value = Path("/nix/store/old/bin/codex")
        assert m.runtime(None, "codex-cli/1.2.3 (Mac OS)") == "other-server"
        run.side_effect = m.sp.CalledProcessError(126, "launcher")
        assert m.runtime(None, "codex-cli/1.2.3 (Mac OS)") == "unavailable"
    with (patch.object(m.sp, "run") as proc,
          patch.object(m.sp, "check_output", return_value=b"") as logs):
        proc.return_value.returncode = 0
        assert m.computer_use() == "helpers-running"
        logs.return_value = b"Sender process is not authenticated"
        assert m.computer_use() == "auth-rejected"
        logs.side_effect = m.sp.TimeoutExpired("log", 5)
        assert m.computer_use() == "unknown"
        proc.return_value.returncode = 1
        assert m.computer_use() == "service-missing"
        proc.side_effect = [m.sp.CompletedProcess([], 0), m.sp.CompletedProcess([], 1)]
        assert m.computer_use() == "chrome-disconnected"
    with patch.object(m, "unix_connect", side_effect=TimeoutError()):
        assert m.probe() == ("unresponsive", "unknown", "unknown")
    with (patch.object(m, "start_server", return_value=42) as start,
          patch.object(m, "probe") as probe,
          patch.object(m, "desktop", return_value="running") as gui,
          patch.object(m, "network", return_value="online"),
          patch.object(m, "computer_use", return_value="helpers-running") as helpers,
          patch.object(m.time, "sleep"),
          patch.object(m, "broker") as report):
        for state in (ready, ("ready", "sign-in-required", "bundled"), ("unresponsive", "unknown", "unknown")):
            probe.return_value = state
            m.watch()
            assert m.read("server")["account"] == state[1]
        probe.side_effect = [missing, ready]
        m.watch()
        start.assert_not_called()
        (m.CACHE / "paused").touch()
        probe.side_effect = [missing]
        m.watch()
        start.assert_not_called()
        (m.CACHE / "paused").unlink()
        def pause():
            with patch.object(sys, "argv", ["mac-mini-codex", "pause"]):
                m.main()

        # Issue the actual pause command during the second confirmation.
        def confirming():
            yield missing
            pause()
            yield missing

        probe.side_effect = confirming()
        m.watch()
        start.assert_not_called()
        assert m.read("server")["recovery"] == "paused"
        (m.CACHE / "paused").unlink()
        probe.side_effect = [missing, missing, ready]
        m.watch()
        start.assert_called_once()
        probe.side_effect = [missing]
        m.watch()
        start.assert_called_once()
        report.assert_not_called()
        probe.side_effect = None
        probe.return_value = ready
        assert m.read("server")["launched"] == 42
        now = m.time.time()
        with patch.object(m, "transition") as switch, patch.object(m.time, "time", return_value=now + 200):
            probe.return_value = ("ready", "signed-in", "restart-required")
            m.watch()
            m.watch()
            switch.assert_called_once_with(arm=True, owner=42)
        probe.return_value = ready
        assert m.desktop_health() == "guard-stale"
        m.guard_desktop()
        assert m.desktop_health() == "running"
        sample = dict(checked=int(m.time.time()), recovery="enabled", server="ready",
                      account="signed-in", desktop="running", tailscale="online",
                      runtime="bundled", computer_use="helpers-running")
        report.return_value = {"codex": sample}
        assert m.check() == 0
        for key, value in (("runtime", "other-server"), ("computer_use", "auth-rejected")):
            old = sample[key]
            sample[key] = value
            helpers.return_value = sample["computer_use"]
            probe.return_value = (*ready[:2], sample["runtime"])
            assert m.check() == 1
            m.watch()
            assert start.call_count == 1  # degraded observations never kill or restart work
            sample[key] = old
        helpers.return_value = sample["computer_use"]
        probe.return_value = ready
        sample["checked"] -= 101
        assert m.check() == 1
        with patch.object(m.sp, "run") as op, patch.object(m, "APP", tmp):
            for state in ("logged-out", "unknown", "running"):
                gui.return_value = state
                m.guard_desktop()
            op.assert_not_called()
            def closed_during_pause():
                pause()
                return "closed"

            gui.side_effect = closed_during_pause
            m.guard_desktop()
            op.assert_not_called()
            (m.CACHE / "paused").unlink()
            gui.side_effect = None
            gui.return_value = "closed"
            m.guard_desktop()
            m.guard_desktop()
            op.assert_called_once_with(["/usr/bin/open", "-g", tmp], check=True, timeout=12)
print("PASS  Health, transient outage, crash, backoff, pause, stale report and desktop checks")

# A handoff is opt-in, time limited and bound to the observed executable and PID.
old = Path("/nix/store/" + "a" * 32 + "-codex-0.171.0/bin/codex")
assert m.handoff.eligible(old, m.BUNDLED_CLI)
assert not m.handoff.eligible(Path("/tmp/codex"), m.BUNDLED_CLI)
assert m.handoff.eligible(m.BUNDLED_CLI, m.BUNDLED_CLI)
marker = dict(pid=77, path=str(old), requested=100)
def advance(marker, now, state="idle", peer=77):
    def request(method, params, deadline):
        if method == "thread/loaded/list":
            return {"data": ["a", "b"], "nextCursor": "more" if state == "partial" else None}
        assert method == "thread/read" and params["includeTurns"] is False
        return {"thread": {"status": {"type": state if params["threadId"] == "b" else "idle"}}}
    return m.handoff.advance(dict(marker), 77, old, m.BUNDLED_CLI, request,
                             lambda: (peer, old), now)

with patch.object(m.handoff.os, "kill") as stop:
    first = advance(marker, 130)
    assert first["idle"] == 130
    assert advance(first, 160, "active") == marker
    assert advance(first, 160, "notLoaded") == marker
    assert advance(first, 136)["idle"] == 136
    assert advance(first, 550)["idle"] == 550
    assert not advance(first, 3800)
    assert not advance(first, 160, peer=78)
    assert not advance(dict(first, pid=80), 160)
    try:
        advance(first, 160, "partial")
    except ValueError:
        pass
    else:
        raise AssertionError("Expected refusal of incomplete thread inventory")
    stop.assert_not_called()
    assert not advance(first, 160)
    stop.assert_called_once_with(77, m.handoff.signal.SIGTERM)
print("PASS  Handoff guards active work, stale requests, process replacement and partial replies")
