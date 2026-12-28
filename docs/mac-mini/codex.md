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

## Updates and running versions

Install the current [ChatGPT desktop app](https://chatgpt.com/download/) in
`/Applications`. Keep its built-in automatic updater enabled. Use
**ChatGPT → Check for Updates** to install a pending release. Let the
updater relaunch the app. The app, its CLI version and your account stay
outside the Nix store. Nix installs launchers for the CLI and its matching code-mode helper.
SSH and recovery use the same CLI.
It verifies the bundled executable’s Apple signing chain, OpenAI team and
Codex identifier on every invocation. A missing or invalid binary stops
the launch. Reinstall the official app if verification fails.

```sh
codex --version
codex app-server daemon version
mac-mini-codex check
```

The first command follows the installed app immediately. The second compares
`cliVersion` and `appServerVersion`. The monitor also checks the executable
behind the local socket. A previous Nix server appears as `other-server`.
An older bundled server appears as `restart-required`. After an app update
the watchdog queues one idle switch for a bundled child it launched.
A server started elsewhere needs an explicit request. For the initial
migration or a retry, run once as the primary user.

```sh
mac-mini-codex switch-when-idle
```

This queues a one-hour request for the specific listener. The watchdog
requires two consecutive idle observations, normally 30 seconds apart.
It checks loaded thread status without requesting turn history. An active
thread resets the wait. A failed check, changed listener or pause cancels
the request. On success it asks that server to exit with SIGTERM and
starts the signed runtime through the usual recovery path. Clients may
need to reconnect. Avoid starting another task during the transition.
The command does not change pairing, account data or login settings.
After reconnecting, verify `Runtime: bundled` and matching versions.

## Checking Computer Use

The monitor checks the Computer Use and ChatGPT for Chrome helpers and
looks for sender authentication rejections in the last two minutes of
macOS logs. Only fixed states go to the phone and Grafana. A missing
helper, unreadable diagnostics, recent rejection or wrong runtime makes
the checks fail. `helpers-running` verifies local prerequisites only.
The monitor never opens tabs or requests privacy permissions. For an
end-to-end check, ask Codex in the reconnected thread to inspect a known
page in Chrome and confirm what it can see. If needed, review
[Chrome setup](recovery.md#chrome-for-codex).

## Recovery behavior

- Every 30 seconds, a system LaunchDaemon running as the primary user
  checks the private Unix socket, performs an app-server handshake and
  reads the account type without requesting a token refresh. It checks
  local Tailscale status separately. It starts the signed bundled
  CLI on a missing or refused socket after a second check. No network listener,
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

Before migrating a live Nix CLI, run the same drill against a staged system
with `--from-system /run/current-system` after the staged path. This checks
the real idle handoff using a disposable instance of the old CLI. The
drill verifies the new server’s executable and version and checks that
the production listener stayed unchanged.
