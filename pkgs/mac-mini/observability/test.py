"""Build-time checks. No user session, network, or live services required."""
import json
import sys
import tempfile
from unittest.mock import patch
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).resolve().parent))
import observe as o

disk = SimpleNamespace(free=100, total=200)
ready = dict(checked=900, server="ready", account="signed-in", desktop="running",
             runtime="bundled", computer_use="helpers-running",
             tailscale="online", recovery="enabled", unrelated="private")
values = o.measurements(ready, 1000, disk)
assert values["mini_codex_ready"] == 1
assert all(isinstance(v, int) for v in values.values())
for key in ready.keys() - {"unrelated"}:
    assert not o.measurements({**ready, key: "invalid"}, 1000, disk)["mini_codex_ready"]
for when in (899, 1001):
    assert not o.measurements(ready, when, disk)["mini_codex_ready"]
assert not o.measurements({}, 1000, disk)["mini_codex_ready"]
dashboard = json.loads((o.ROOT / "dashboards/mini.json").read_text())
assert "/d/" + dashboard["uid"] + "/" in o.URL
panels = dashboard["panels"]
assert len({p["id"] for p in panels}) == len(panels)
assert {p["datasource"]["uid"] for p in panels} == {"mini-prom", "mini-logs", "mini-traces"}
sent = {}
def receive(port, path, data):
    assert port == 4318
    sent[path] = data
    return b'{}'

o.read_health = lambda: ready
o.shutil.disk_usage = lambda _: disk
o.request_http = receive
trace, timestamp = o.sample(verify=True)
assert "private" not in json.dumps(sent)
spans = sent["/v1/traces"]["resourceSpans"][0]["scopeSpans"][0]["spans"]
log = sent["/v1/logs"]["resourceLogs"][0]["scopeLogs"][0]["logRecords"][0]
metrics = sent["/v1/metrics"]["resourceMetrics"][0]["scopeMetrics"][0]["metrics"]
assert len(spans) == 3 and all(s["traceId"] == trace for s in spans)
assert all(s["parentSpanId"] == spans[0]["spanId"] for s in spans[1:])
assert log["traceId"] == trace and trace in log["body"]["stringValue"]
assert {m["name"] for m in metrics} == (set(values) - {"mini_sample_timestamp_seconds"}) | {"mini_test_timestamp_seconds"}
assert int(metrics[-1]["gauge"]["dataPoints"][0]["asInt"]) == timestamp

with tempfile.TemporaryDirectory() as tmp, patch.object(o, "DATA", Path(tmp)), \
        patch.object(o, "post", side_effect=OSError("offline")):
    log = o.DATA / "collector/service.log"
    log.parent.mkdir()
    for verify in (True, False, False):
        with log.open("wb") as stream:
            stream.truncate(4 * 1024 * 1024 + 1)
        try:
            o.sample(verify=verify)
        except OSError as exc:
            assert str(exc) == "offline"
        else:
            raise AssertionError("expected collector failure")
        assert log.stat().st_size == (4 * 1024 * 1024 + 1 if verify else 0)
print("PASS  Repeated collector failures do not prevent log cleanup")
