#!/bin/bash
# Nix supplies checkMembers, repairMembers, peerRules, cli and json from immutable store paths.
# shellcheck disable=SC2154
# Called as root by launchd. Never flush the main ruleset or toggle PF globally.
set -euo pipefail
export LC_ALL=C PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077
anchor=com.apple/000.mac-mini-desktop
token=/var/run/org.nixos.mac-mini-desktop.token
alf=/usr/libexec/ApplicationFirewall/socketfilterfw
server=/System/Library/CoreServices/RemoteManagement/screensharingd.bundle/Contents/MacOS/screensharingd
die() { echo "$*" >&2; exit 1; }
[[ $EUID == 0 && $# == 2 && ( $1 == check || $1 == enforce || $1 == repair ) && -r $2 ]] || die "Expected root, check/enforce/repair and rules"
pf() { /sbin/pfctl "$@" 2>/dev/null; }
enabled() { pf -s info | grep 'Status: Enabled' >/dev/null; }
# Compare all rules, including their order and addresses, using PF's own printer.
sync_rules() {
    local wanted current
    wanted=$(pf -a "$anchor" -qnvf - <<< "$1") || return 1
    [[ -n $wanted ]] || return 1
    current=$(pf -a "$anchor" -sr) || return 1
    if [[ $current != "$wanted" && $mode == enforce ]]; then
        pf -a "$anchor" -f - <<< "$1" || return 1
        current=$(pf -a "$anchor" -sr) || return 1
    fi
    [[ $current == "$wanted" ]]
}
permitted() { "$alf" --getappblocked "$server" | grep -i 'is permitted' >/dev/null; }
block_server() {
    if ! "$alf" --getappblocked "$server" | grep -i 'is blocked' >/dev/null; then
        "$alf" --add "$server" || true
        "$alf" --blockapp "$server"
    fi
}
ts() { "$cli" --socket=/var/run/tailscaled.socket "$@"; }
# Serve obscures the viewer address needed by Apple's UDP streams. Remove only
# our former TCP proxy. Leave deployment HTTPS and all other routes intact.
routes() { ts serve status --json | "$json" -cS '(. // {}) | .TCP //= {}'; }
migrate() {
    local before expected
    before=$(routes)
    "$json" -e '(.AllowFunnel // {} | all(.[]; . != true))' <<< "$before" >/dev/null ||
        die "Review Funnel settings"
    if "$json" -e '.TCP["5900"] == null' <<< "$before" >/dev/null; then return; fi
    expected=$("$json" -ecS 'select(.TCP["5900"] == {"TCPForward":"127.0.0.1:5900"}) |
        del(.TCP["5900"])' <<< "$before") || die "Review unexpected Serve route on port 5900"
    ts serve --yes --tcp=5900 off >/dev/null
    [[ $(routes) == "$expected" ]] || die "Check remaining Serve routes"
}

# The pre-migration Serve route owns sockets on the two Tailscale addresses.
# Identify that daemon by its system launchd PID, never by a loose name match.
allowed_sockets() {
    awk -v daemon="$1" '
        /^p/ { pid=substr($0,2) }
        /^c/ && $0 !~ /^c(launchd|screensharingd)$/ && pid!=daemon { bad=1 }
        END { exit bad }'
}
known_listeners() {
    local daemon sockets rc=0
    daemon=$(launchctl print system/com.tailscale.tailscaled |
        awk '$1=="pid" && $2=="=" {print $3}') || return 1
    [[ $daemon =~ ^[1-9][0-9]*$ ]] || return 1
    sockets=$(/usr/sbin/lsof -nP -iTCP:5900 -sTCP:LISTEN -F pc 2>&1) || rc=$?
    # No listener is normal before the user grants Screen Sharing consent.
    if [[ $rc == 1 && -z $sockets ]]; then return 0; fi
    [[ $rc == 0 && -n $sockets ]] && allowed_sockets "$daemon" <<< "$sockets"
}

mode=$1
if [[ $mode == repair ]]; then mode=enforce; fi
# The socket firewall makes a second decision after PF. On any failed
# enforcement, reinstate its independent block. Checks never change policy.
if [[ $mode == enforce ]]; then trap block_server EXIT; fi
deny=$(cat "$2")
pf -sr | grep -F 'anchor "com.apple/*"' >/dev/null || die "Missing macOS PF anchor"
if [[ $mode == enforce ]]; then
    # Install the deny rules before waiting on Tailscale at startup.
    if [[ ! -s $token ]] || ! enabled; then
        block_server
        sync_rules "$deny" || die "Cannot install default desktop restrictions"
        result=$(/sbin/pfctl -E 2>&1)
        value=$(printf '%s\n' "$result" | awk '/Token *:/ {print $NF}')
        [[ $value =~ ^[0-9]+$ ]] || die "No PF reference returned"
        printf '%s\n' "$value" > "$token"
    fi
fi
enabled || die "Screen Sharing packet filter unavailable"
"$alf" --getglobalstate | grep -qi 'firewall is enabled' || die "Application firewall disabled"
# Repair the stock group only behind two verified blocks. On any failure
# keep both in place. The normal checks below still gate all allow rules.
if [[ $1 == repair ]]; then
    block_server
    "$alf" --getappblocked "$server" | grep -qi 'is blocked' || die "Cannot verify desktop block"
    sync_rules "$deny" || die "Cannot verify deny-only desktop rules"
    repairMembers
fi
# Reject an unrelated service on Apple's port or legacy VNC authentication.
if [[ -e /Library/Preferences/com.apple.VNCSettings.txt ]] || ! known_listeners || ! checkMembers; then
    sync_rules "$deny" || die "Check desktop packet filter"
    die "Review Screen Sharing service and authentication"
fi
if ! allow=$(peerRules) || [[ -z $allow ]] || ! sync_rules "$allow"$'\n'"$deny"; then
    sync_rules "$deny" || die "Check desktop packet filter"
    die "No verified private desktop path"
fi
if [[ $mode == enforce ]]; then
    migrate
    if ! permitted; then
        enabled || die "Packet filter disabled"
        sync_rules "$allow"$'\n'"$deny" || die "Desktop restrictions changed"
        "$alf" --unblockapp "$server"
    fi
fi
permitted || die "Screen Sharing blocked by application firewall"
trap - EXIT
