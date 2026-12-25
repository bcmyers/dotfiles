# Local observability

Run `mac-mini-observe open` on the mini to open [Mini Overview](http://127.0.0.1:3000/d/mini-overview/mini-overview).
The local URL works inside a private desktop session as well.

The overview shows host capacity, network activity, OpenTelemetry intake,
the seven Prometheus targets and a timeline of local Codex health. Select a
start time under **Recent traces**, or expand a **Health log** entry and
choose **Open trace**. Mini Trace shows the time spent reading the local
report and measuring storage. A trace expires sooner than its log entry.

## Grafana on the paired iPhone

Connect Tailscale on the [paired phone](DEPLOY.md), open the existing
approval page in Safari and tap **Open Grafana**. Bookmark the resulting
page. On the mini, `mac-mini-grafana-phone url` prints the direct HTTPS URL.
The phone uses the Grafana Viewer role. There is no Grafana password or
extra Face ID prompt for reading a dashboard. Deployment approvals still
require a verified passkey assertion on the original origin.

- The [Nix module](../../modules/darwin/grafana-phone.nix) runs a separate system job. It waits
  for the existing pairing and a valid approval route on port 443. The
  supervisor opens a root-only Unix socket and starts a foreground
  [Tailscale Serve](https://tailscale.com/docs/features/tailscale-serve)
  session on HTTPS port 8443. The session ends with the job. An occupied
  port, an unexpected approval route or enabled Funnel blocks setup.
- The HTTP process runs as the built-in `_www` user. It receives the
  hostname, pinned device ID and owner ID through a pipe. It checks Serve
  headers and the local Tailscale identity for each request. Other devices
  on the same account cannot open this route. The existing SSH and desktop
  permissions remain independent. Dashboard queries and Grafana Live stay
  on the new origin. The gateway strips cookies and identity headers.
- The phone and mini must both be online and tailnet policy must permit
  TCP 8443 between them. Enrollment, HTTPS and pairing are the same
  [one-time steps](DEPLOY.md) as the approval service. There are no device
  addresses or credentials to put in Nix. Losing the phone requires
  immediate device revocation in Tailscale. Unpairing stops the gateway
  and enrolling a replacement phone starts it with the new binding.
- On the mini run `mac-mini-grafana-phone check`. It verifies both Serve
  routes, checks HTTPS with certificate validation and expects a denial
  from the mini itself. Then open Grafana on the phone, check the live
  target count and select a start time under **Recent traces**. Check
  for the three spans. Use cellular with Wi-Fi off to test offsite access.
- For diagnosis inspect `launchctl print system/org.nixos.mini-grafana-phone`,
  `tailscale serve status --json` and `/var/log/mac-mini-grafana-phone.log`.
  The service records successful overview, query and trace requests at
  most once per type per five minutes. There is no request-body logging.
  If a different route owns port 8443, review it before making changes.
  Do not reset Serve. To withdraw only Grafana access, roll back to the
  local-only generation or remove this module and its page link. Local
  monitoring continues independently.

## Install and test

The mini flake imports [observability.nix](../../modules/darwin/observability.nix). Use the
normal [bootstrap](../README.md) and [phone approval](DEPLOY.md) process.
The build validates the service configurations, health adapter, dashboard
references and launchd plists. No installer, container runtime, Grafana
password or cloud account is required for this stack. After a switch allow
about a minute for Loki, the first scheduled sample and two scrapes.

```sh
mac-mini-observe check
mac-mini-observe verify
mac-mini-observe open
```

- `check` checks six endpoints, two dashboards, all seven scrape targets
  and a recent scheduled sample. Run `mac-mini-codex check` separately for
  Codex itself. A working monitor can report a degraded service.
- `verify` also sends a marked health probe to the Collector over OTLP/HTTP.
  It queries Grafana's three data sources for the test metric, a log with
  the generated trace ID, and its three spans. Allow up to 80 seconds for
  batching and scraping. A manual test cannot refresh the scheduled timestamp.
- `mac-mini-verify` includes the read-only check. An unavailable cloud
  account, broken offsite path or host outage requires separate diagnosis.
  This installation sends no notifications.

## Collection and access

System launchd jobs run as the primary user without requiring a desktop
login. Six long-running processes restart on exit and a seventh job samples
every 30 seconds. The desktop check is expected to be down before login.
The [Codex monitor](CODEX.md) provides the local health report. Only fixed
status flags, sample times and disk counts are emitted. State changes and
five-minute heartbeats generate correlated log entries. Traces describe the
health sampler. There is no ingestion of conversations, prompts, shell
history, personal files, unified logs or model calls.

All monitoring backends listen on `127.0.0.1`. Local processes can read data and submit
telemetry. Grafana grants a local Viewer role, with dashboard edits,
initial administrator creation and the login form disabled. Treat local
processes as trusted. Do not forward these ports publicly or point an
unfiltered application exporter at the Collector.

| Process | Local TCP ports | Purpose |
| --- | --- | --- |
| Grafana | 3000 | Provisioned dashboards and data source queries |
| Prometheus | 9090 | Scrapes every 15 seconds |
| Node exporter | 9100 | CPU, memory, load, disk, boot and network metrics |
| OpenTelemetry Collector | 4317, 4318 | OTLP gRPC and HTTP ingestion |
| Collector diagnostics | 8888, 9464, 13133 | Internal metrics, exported metrics and health |
| Loki | 3100, 9095 | Local log storage and queries |
| Tempo | 3200, 9096, 14318 | Trace queries, internal RPC and Collector input |

## Storage and troubleshooting

State lives under `~/Library/Application Support/mini-observability/` in a
private directory per job. Grafana's signing secret is generated there on
first use. No database, signing key or machine identity is part of the flake.
Prometheus retains blocks for 15 days or 2 GiB, whichever limit comes
first. Loki compacts logs after seven days and Tempo retains trace blocks
for 72 hours. Compaction is asynchronous. These limits do not cap all disk
usage, especially active write-ahead logs. History is local and disposable.

Inspect a job with `launchctl print system/org.nixos.mini-observe-tempo`.
Replace `tempo` with `grafana`, `prometheus`, `loki`, `node`, `collector`
or `sample` as needed. Long-running jobs write diagnostics to their own
`service.log`. The sampler truncates them above 4 MiB. Inspect the owning
process if a port is occupied. For a failed release, use the [system
rollback procedure](../README.md). Rolling back code leaves data in place.
Avoid running older binaries against incompatible database formats.

## Reuse in a guest

The [configuration files](../../pkgs/mac-mini/observability/config), [dashboard JSON](../../pkgs/mac-mini/observability/dashboards)
and [Grafana provisioning](../../pkgs/mac-mini/observability/provisioning) are plain upstream
formats. Preserve the data source UIDs and set `MINI_DASHBOARDS` to the
mounted dashboard directory. Keep a private, writable working directory
per service. Use the corresponding Grafana distribution's bundled data
sources. The [plugin package](../../pkgs/mac-mini/observability/plugins.nix) fills a gap in the
pinned Darwin package using only three plugins from the matching
[Grafana OSS archive](https://grafana.com/api/downloads/grafana/versions/13.3.3).

A guest with separate pods needs its own service addresses, access controls
and volumes in place of loopback and relative storage. Adapt host queries
for Linux metric names and network interfaces. Keep the Mac-specific
sampler with the mini, or replace it with an OTLP producer for that host.
The launchd wrapper, macOS paths and Darwin binary archive stay outside
the portable configuration. No guest or cluster is provisioned here.

See the upstream [Grafana file provisioning guide](https://grafana.com/docs/grafana/latest/administration/provisioning/)
and [Loki retention guide](https://grafana.com/docs/loki/latest/operations/storage/retention/).
