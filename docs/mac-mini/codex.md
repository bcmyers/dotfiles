# Codex availability on the mini

Open the private [deployment page](deploy.md) in Safari on the paired
phone with Tailscale connected. The Codex panel shows the last check
received by the mini. The idle page refreshes every 30 seconds. While a
deployment is waiting, use Refresh status to fetch a new report. A report
older than 100 seconds is stale. Reopen the page after an upgrade.

For a local diagnosis, run these commands as the primary account.

```sh
mac-mini-codex check
mac-mini-deploy status
launchctl print system/org.nixos.mac-mini-codex
launchctl print "gui/$(id -u)/org.nixos.mac-mini-chatgpt"
```

Both launchd jobs are short periodic checks. Between runs, look for recent
reports, increasing run counts and last exit code 0. A job can be idle
while the server is running. The latest check and restart attempts are
kept under ~/Library/Caches/org.nixos.mac-mini-codex with user-only access.

## Recovery behavior

- Every 30 seconds, a system LaunchDaemon running as the primary user
  checks the private Unix socket, performs an app-server handshake and
  reads the account type without requesting a token refresh. It checks
  local Tailscale status separately. It starts the locked Nix CLI on a
  missing or refused socket after a second check. No network listener,
  extra Codex installer, remote-control pairing or sudo rule is added.
- The existing Aqua LaunchAgent checks the ChatGPT process every 30
  seconds and uses open -g if missing. It runs only in the signed-in
  desktop session. After a reboot, sign in through [Screen Sharing](remote-access.md)
  for desktop features. Automatic login stays off.
- A healthy server is left running. On repeated crashes the restart delay
  doubles from one minute to at most 15 minutes. A live but unresponsive
  server, sign-in failure or lost network is reported without killing active
  work. Reconnect the client after a crash and review any interrupted task.
- Before an intentional quit, use `mac-mini-codex pause`. This pauses both
  relaunches while health checks continue. Use `mac-mini-codex resume` when
  ready. Clear the pause before leaving the machine unattended.
- The phone receives only fixed status values and a timestamp through the
  existing paired route. The primary user can report health, so this is an
  operational signal. Reports never authorize a deployment. Neither the
  account type nor a running process proves cloud access or end-to-end
  phone connectivity. Test by sending a message to the mini from the phone.
  There is no independent alert if the whole host or home network goes down.

## Reproduce the checks

Build with `bash scripts/mac-mini/bootstrap.sh --build`. The package tests check
authentication state, transient refusal, timeout, backoff, maintenance
mode, stale data, GUI behavior and the broker's report validation. After
[approval](deploy.md), allow two intervals for both reports and run
`mac-mini-codex check` followed by `mac-mini-admin check`.

With the live server running and the desktop signed in, run
`/usr/bin/python3 tests/mac-mini/codex-drill.py` from the deployed checkout.
It uses the system job's definition in a temporary launchd
job in the user session with a disposable home, no login and a separate socket. It kills
only its own test child, waits for scheduled recovery and confirms that
the following check retains the replacement. It verifies that the live
server PID stays unchanged and removes the test job and data. The drill
does not restart the desktop, log out or prove pre-login recovery.
