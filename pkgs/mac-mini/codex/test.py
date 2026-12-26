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
    ready = ("ready", "signed-in")
    missing = ("absent", "unknown")
    assert m.probe() == missing
    with patch.object(m, "unix_connect", side_effect=TimeoutError()):
        assert m.probe() == ("unresponsive", "unknown")
    with (patch.object(m, "start_server") as start,
          patch.object(m, "probe") as probe,
          patch.object(m, "desktop", return_value="running") as gui,
          patch.object(m, "network", return_value="online"),
          patch.object(m.time, "sleep"),
          patch.object(m, "broker") as report):
        for state in (ready, ("ready", "sign-in-required"), ("unresponsive", "unknown")):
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
        assert m.desktop_health() == "guard-stale"
        m.guard_desktop()
        assert m.desktop_health() == "running"
        sample = dict(checked=int(m.time.time()), recovery="enabled", server="ready",
                      account="signed-in", desktop="running", tailscale="online")
        report.return_value = {"codex": sample}
        assert m.check() == 0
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
