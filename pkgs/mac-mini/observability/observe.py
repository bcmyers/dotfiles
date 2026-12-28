"""Nix-pinned process launcher and local, content-free health telemetry."""
import argparse
import http.client
import json
import os
from pathlib import Path
import secrets
import shutil
import socket
import subprocess
import tempfile
import time
import urllib.parse

ROOT = Path(__file__).resolve().parent
CONFIG = ROOT / "config"
DATA = Path.home() / "Library/Application Support/mini-observability"
URL = "http://127.0.0.1:3000/d/mini-overview/mini-overview"
SERVICES = {
    "prometheus": (9090, "/-/ready"), "loki": (3100, "/ready"),
    "tempo": (3200, "/ready"), "collector": (13133, "/"),
    "grafana": (3000, "/api/health"), "node": (9100, "/metrics"),
}
ROLES = (*SERVICES, "sample")


def private_key(file):
    if not file.exists():
        with tempfile.NamedTemporaryFile(dir=file.parent, delete=False) as f:
            f.write(secrets.token_hex(32).encode())
        os.replace(f.name, file)
    return file.read_text().strip()


def launch(role):
    if not os.getuid():
        raise SystemExit("Use the unprivileged service account")
    os.umask(0o077)
    work = DATA / role
    work.mkdir(parents=True, exist_ok=True)
    os.chdir(work)
    os.environ.update(GOMAXPROCS="2", GOMEMLIMIT="384MiB")
    if role == "sample":
        sample()
        return
    if role == "grafana":
        # The local viewer cannot modify dashboards or administer the server.
        os.environ.update(
            GF_PATHS_DATA=str(work), GF_PATHS_LOGS=str(work / "log"),
            GF_PATHS_PLUGINS=str(work / "plugins"),
            GF_PATHS_PROVISIONING=str(ROOT / "provisioning"),
            GF_SECURITY_SECRET_KEY=private_key(work / "secret"),
            GF_DASHBOARDS_DEFAULT_HOME_DASHBOARD_PATH=str(ROOT / "dashboards/mini.json"),
            MINI_DASHBOARDS=str(ROOT / "dashboards"))
    args = {
        "prometheus": ["--config.file=" + str(CONFIG / "prometheus.yaml"),
                       "--web.listen-address=127.0.0.1:9090", "--storage.tsdb.path=./data",
                       "--log.level=warn"],
        "loki": ["-config.file=" + str(CONFIG / "loki.yaml")],
        "tempo": ["-config.file=" + str(CONFIG / "tempo.yaml")],
        "collector": ["--config=" + str(CONFIG / "collector.yaml")],
        "grafana": ["server", "--homepath=" + os.environ["GRAFANA_HOME"],
                    "--config=" + str(CONFIG / "grafana.ini")],
        "node": ["--web.listen-address=127.0.0.1:9100", "--web.disable-exporter-metrics",
                 "--collector.disable-defaults", "--collector.cpu", "--collector.meminfo",
                 "--collector.loadavg", "--collector.boottime", "--collector.diskstats",
                 "--collector.netdev", "--log.level=warn"],
    }
    # Keep native diagnostic files local. The sampler bounds them in place.
    fd = os.open("service.log", os.O_CREAT | os.O_WRONLY | os.O_APPEND, 0o600)
    os.dup2(fd, 1)
    os.dup2(fd, 2)
    os.close(fd)
    binary = os.environ["MINI_" + role.upper()]
    os.execv(binary, [binary, *args[role]])


def request_http(port, path, data=None, timeout=5):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=timeout)
    try:
        c.request("POST" if data else "GET", path, json.dumps(data) if data else None,
                  {"Content-Type": "application/json"} if data else {})
        r = c.getresponse()
        body = r.read(8_000_000)
        if not 200 <= r.status < 300:
            raise ValueError(f"HTTP {r.status} from port {port}")
        return body
    finally:
        c.close()


def read_health():
    """Consume only the fixed, credential-free fields of the local report."""
    try:
        with socket.socket(socket.AF_UNIX) as sock:
            sock.settimeout(3)
            sock.connect("/private/var/db/mac-mini-deploy/control.sock")
            sock.sendall(b'["status"]\n')
            report = json.loads(sock.makefile("rb").readline(8192))["codex"]
            return report if isinstance(report, dict) else {}
    except (OSError, ValueError, KeyError):
        return {}


def measurements(report, now, disk):
    checked = report.get("checked", 0)
    fresh = isinstance(checked, int) and 0 <= now - checked <= 100
    flags = {
        "mini_report_fresh": fresh,
        "mini_server_ready": fresh and report.get("server") == "ready",
        "mini_runtime_ready": fresh and report.get("runtime") == "bundled",
        "mini_computer_use_helpers_ready": fresh and report.get("computer_use") == "helpers-running",
        "mini_account_ready": fresh and report.get("account") == "signed-in",
        "mini_desktop_ready": fresh and report.get("desktop") == "running",
        "mini_tailnet_ready": fresh and report.get("tailscale") == "online",
        "mini_recovery_enabled": fresh and report.get("recovery") == "enabled",
    }
    return {**{k: int(v) for k, v in flags.items()},
            "mini_codex_ready": int(all(flags.values())),
            "mini_sample_timestamp_seconds": now,
            "mini_volume_free_bytes": disk.free, "mini_volume_size_bytes": disk.total}


def attr(k, v):
    return {"key": k, "value": {"stringValue": v}}


def post(kind, records):
    resource = {"attributes": [attr("service.name", "mini-health")]}
    key = "Spans" if kind == "Traces" else kind
    payload = {"resource" + key: [{"resource": resource, "scope" + key: [{
        "scope": {"name": "mini-observability"}, **records}]}]}
    result = json.loads(request_http(4318, "/v1/" + kind.lower(), payload))
    if any(result.get("partialSuccess", {}).values()):
        raise ValueError("Collector reported partial ingestion")


def span(name, trace, begin, end, parent=None):
    record = {"traceId": trace, "spanId": secrets.token_hex(8), "name": name, "kind": 1,
              "startTimeUnixNano": str(begin), "endTimeUnixNano": str(end)}
    if parent:
        record["parentSpanId"] = parent
    return record


def sample(verify=False):
    # Collector failures must not disable local log maintenance.
    if not verify:
        for role in SERVICES:
            log = DATA / role / "service.log"
            if log.exists() and not log.is_symlink() and log.stat().st_size > 4 * 1024 * 1024:
                with log.open("r+b") as f:
                    f.truncate(0)
    start = time.time_ns()
    report = read_health()
    middle = time.time_ns()
    values = measurements(report, int(time.time()), shutil.disk_usage("/System/Volumes/Data"))
    end = time.time_ns()
    trace = secrets.token_hex(16)
    root = span("mini.health", trace, start, end)
    root["attributes"] = [attr("check.result", "ready" if values["mini_codex_ready"] else "degraded")]
    spans = [root, span("codex.read_report", trace, start, middle, root["spanId"]),
             span("storage.read_capacity", trace, middle, end, root["spanId"])]
    post("Traces", {"spans": spans})
    if verify:
        values["mini_test_timestamp_seconds"] = values.pop("mini_sample_timestamp_seconds")
    post("Metrics", {"metrics": [{"name": key, "gauge": {"dataPoints": [
        {"timeUnixNano": str(end), "asInt": str(value)}]}} for key, value in values.items()]})
    flags = {k: v for k, v in values.items() if k.endswith(("_ready", "_enabled", "_fresh"))}
    failed = [name[5:] for name, flag in flags.items() if not flag and name != "mini_codex_ready"]
    message = "Local checks passed" if not failed else "Check " + ", ".join(failed)
    marker = DATA / "sample/last"
    if not verify:
        if (marker.is_file() and 0 <= time.time() - marker.stat().st_mtime < 300
                and marker.read_text() == message):
            return
    level = "WARN" if failed else "INFO"
    body = ("Pipeline test · " if verify else "") + message + "  trace_id=" + trace
    post("Logs", {"logRecords": [{"timeUnixNano": str(end), "traceId": trace,
                                  "spanId": root["spanId"], "severityText": level,
                                  "severityNumber": 13 if failed else 9,
                                  "body": {"stringValue": body}}]})
    if verify:
        return trace, values["mini_test_timestamp_seconds"]
    marker.write_text(message)


def proxy(uid, path, **params):
    url = "/api/datasources/proxy/uid/mini-" + uid + path
    if params:
        url += "?" + urllib.parse.urlencode(params)
    return json.loads(request_http(3000, url))


def query(expr):
    return proxy("prom", "/api/v1/query", query=expr)["data"]["result"]


def check():
    for name, (port, path) in SERVICES.items():
        request_http(port, path)
        print("PASS ", name)
    for uid in ("mini-overview", "mini-trace"):
        dashboard = json.loads(request_http(3000, "/api/dashboards/uid/" + uid))
        if not dashboard["dashboard"].get("panels"):
            raise ValueError(f"{uid} not provisioned")
    targets = {r["metric"]["job"]: r["value"][1] for r in query("up")}
    expected = {"host", "otlp", "collector", "grafana", "loki", "tempo", "prometheus"}
    down = [job for job in sorted(expected) if targets.get(job) != "1"]
    if down:
        raise ValueError("Check scrape targets " + ", ".join(down))
    if not query('time() - mini_sample_timestamp_seconds{exported_job="mini-health"} < 100'):
        raise ValueError("Missing recent scheduled sample")
    print("PASS  Grafana dashboards, seven scrape targets and recent scheduled metrics")


def verify():
    trace, expected = sample(verify=True)
    pending = {"metric", "log", "trace"}
    started = time.monotonic()
    while pending and time.monotonic() - started < 80:
        for name in sorted(pending):
            try:
                if name == "metric":
                    ok = query("mini_test_timestamp_seconds == " + str(expected))
                elif name == "log":
                    logs = proxy("logs", "/loki/api/v1/query_range",
                                 query='{service_name="mini-health"} |= "' + trace + '"', limit=2)
                    ok = any(trace in line for stream in logs["data"]["result"]
                             for _, line, *_ in stream["values"])
                else:
                    spans = proxy("traces", "/api/traces/" + trace)
                    ok = all(s in json.dumps(spans) for s in ("mini.health", "codex.read_report",
                                                             "storage.read_capacity"))
            except (OSError, ValueError, KeyError, http.client.HTTPException):
                continue
            if ok:
                print("PASS  Collector → " + name + " → Grafana", flush=True)
                pending.remove(name)
        if pending:
            time.sleep(2)
    if pending:
        raise ValueError("Cannot read back " + ", ".join(sorted(pending)) + " via Grafana")
    print("Correlated trace", trace)


def main():
    p = argparse.ArgumentParser(description="Inspect the mini's local observability stack.")
    p.add_argument("command", choices=("check", "verify", "open", "url", "run"))
    p.add_argument("role", nargs="?", choices=ROLES)
    args = p.parse_args()
    if (args.command == "run") != bool(args.role):
        p.error("Only run takes a service name")
    if args.command == "run":
        launch(args.role)
    elif args.command == "url":
        print(URL)
    elif args.command == "open":
        subprocess.run(["/usr/bin/open", URL], check=True)
    else:
        check()
        if args.command == "verify":
            verify()


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, KeyError, http.client.HTTPException) as e:
        raise SystemExit("Observability check failed: " + str(e))
