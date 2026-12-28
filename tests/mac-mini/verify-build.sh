#!/bin/bash
# Shared by the real hardware bootstrap and an unprivileged macOS CI runner.
set -euo pipefail
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
[[ $# == 3 ]] || die "Supply a system output, primary user and revision"
out=$1
configured_user=$2
revision=$3
cd "$(dirname "$0")/../.."
[[ "$out" == /nix/store/* && -x "$out/sw/bin/darwin-rebuild" ]] || die "Unexpected build result"
launcher="$out/sw/bin/codex"
[[ -x $launcher ]] && grep -Fq '/Applications/ChatGPT.app/Contents/Resources/codex-cli/' "$launcher" ||
    die "Missing ChatGPT launcher"
if [[ -d /Applications/ChatGPT.app ]]; then
    "$out/sw/bin/codex-code-mode-host" --help >/dev/null || die "Check the signed Codex code-mode host"
    "$launcher" app-server proxy --help >/dev/null || die "Check the signed ChatGPT CLI and SSH proxy"
else
    # Hosted runners lack the desktop app. Fail closed instead of using another CLI on PATH.
    code=0
    "$launcher" --version >/dev/null 2>&1 || code=$?
    [[ $code == 127 ]] || die "Expected the missing-app diagnostic"
fi
"$out/sw/bin/mac-mini-codex" --help >/dev/null
# Validate the generated jobs without starting them or using local data.
"$out/sw/bin/mac-mini-observe" --help >/dev/null
for role in prometheus node loki tempo collector grafana sample; do
    job="$out/Library/LaunchDaemons/org.nixos.mini-observe-$role.plist"
    [[ $(plutil -extract UserName raw -o - "$job") == "$configured_user" &&
       $(plutil -extract RunAtLoad raw -o - "$job") == true &&
       $(plutil -extract ProgramArguments.2 raw -o - "$job") == *"/bin/mac-mini-observe run $role" ]] ||
        die "Invalid observability job for $role"
    if [[ $role == sample ]]; then
        [[ $(plutil -extract StartInterval raw -o - "$job") == 30 ]] ||
            die "Unexpected sampling interval"
    else
        [[ $(plutil -extract KeepAlive raw -o - "$job") == true ]] ||
            die "Missing automatic restart for $role"
    fi
done
watcher="$out/Library/LaunchDaemons/org.nixos.mac-mini-codex.plist"
gui="$out/user/Library/LaunchAgents/org.nixos.mac-mini-chatgpt.plist"
[[ $(plutil -extract UserName raw -o - "$watcher") == "$configured_user" &&
   $(plutil -extract AbandonProcessGroup raw -o - "$watcher") == true &&
   $(plutil -extract StartInterval raw -o - "$watcher") == 30 &&
   $(plutil -extract RunAtLoad raw -o - "$watcher") == true &&
   $(plutil -extract LimitLoadToSessionType raw -o - "$gui") == Aqua &&
   $(plutil -extract StartInterval raw -o - "$gui") == 30 &&
   $(plutil -extract RunAtLoad raw -o - "$gui") == true ]] ||
    die "Unexpected Codex recovery jobs"
plist="$out/Library/LaunchDaemons/com.tailscale.tailscaled.plist"
[[ -x "$out/sw/bin/tailscale" && -x "$out/sw/bin/tailscaled" &&
   $(plutil -extract Label raw -o - "$plist") == com.tailscale.tailscaled &&
   $(plutil -extract RunAtLoad raw -o - "$plist") == true &&
   $(plutil -extract KeepAlive raw -o - "$plist") == true ]] ||
    die "Missing or invalid system Tailscale LaunchDaemon in build"
browser="$out/user/Library/LaunchAgents/org.nixos.mac-mini-chrome-updates.plist"
[[ -x "$out/sw/bin/mac-mini-browser" &&
   $(plutil -extract ProgramArguments.1 raw -o - "$browser") == updates &&
   $(plutil -extract StartCalendarInterval.Hour raw -o - "$browser") == 3 &&
   $(plutil -extract StartCalendarInterval.Minute raw -o - "$browser") == 15 ]] ||
    die "Missing Chrome update check"
"$out/sw/bin/mac-mini-browser" --help >/dev/null
guard="$out/Library/LaunchDaemons/org.nixos.mac-mini-desktop-guard.plist"
[[ -x "$out/sw/bin/mac-mini-access" &&
   $(plutil -extract Label raw -o - "$guard") == org.nixos.mac-mini-desktop-guard &&
   $(plutil -extract RunAtLoad raw -o - "$guard") == true &&
   $(plutil -extract StartInterval raw -o - "$guard") == 60 ]] ||
    die "Missing or invalid desktop protection job"
"$out/sw/bin/mac-mini-access" --help >/dev/null
/sbin/pfctl -q -a com.apple/000.mac-mini-desktop -nf scripts/mac-mini/remote/desktop.pf
/bin/bash tests/mac-mini/verify-admin.sh --build "$out" "$configured_user"
gateway="$out/Library/LaunchDaemons/org.nixos.mini-grafana-phone.plist"
"$out/sw/bin/mac-mini-grafana-phone" --help >/dev/null
[[ $(plutil -extract ProgramArguments.2 raw -o - "$gateway") == *"/bin/mac-mini-grafana-phone run" &&
   $(plutil -extract KeepAlive raw -o - "$gateway") == true &&
   $(plutil -extract RunAtLoad raw -o - "$gateway") == true ]] ||
    die "Unexpected Grafana phone job"
deploy="$out/sw/bin/mac-mini-deploy"
"$deploy" --help >/dev/null
[[ "$(plutil -extract configurationRevision raw -o - "$out/darwin-version.json")" == "$revision" ]] ||
    die "Deployment revision does not match the checkout"
for label in deploy switch; do
    job="org.nixos.mac-mini-$label"
    file="$out/Library/LaunchDaemons/$job.plist"
    [[ $(plutil -extract Label raw -o - "$file") == "$job" ]] || die "Check $job"
done
