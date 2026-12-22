#!/bin/bash
# Called as root by launchd. Never flush the main ruleset or toggle PF globally.
set -euo pipefail
export LC_ALL=C PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077
anchor=com.apple/000.mac-mini-desktop
token=/var/run/org.nixos.mac-mini-desktop.token
alf=/usr/libexec/ApplicationFirewall/socketfilterfw
server=/System/Library/CoreServices/RemoteManagement/screensharingd.bundle/Contents/MacOS/screensharingd
die() { echo "$*" >&2; exit 1; }
[[ $EUID == 0 && $# == 2 && ( $1 == check || $1 == enforce ) && -r $2 ]] || die "Expected root, check/enforce and rules"
pf() { /sbin/pfctl "$@" 2>/dev/null; }
enabled() { pf -s info | grep 'Status: Enabled' >/dev/null; }
protected() {
    local rules
    rules=$(pf -a "$anchor" -sr) || return 1
    [[ $(printf '%s\n' "$rules" | grep -c '^block drop in quick on ! lo0 ') == 5 ]] || return 1
    for label in mini-rfb-tcp mini-rfb-udp mini-ard-tcp mini-ard-udp mini-ssh-tcp; do
        [[ $rules == *"label \"$label\""* ]] || return 1
    done
}
blocked() { "$alf" --getappblocked "$server" | grep -i 'is blocked' >/dev/null; }

# macOS evaluates direct children of this anchor in lexical order.
pf -sr | grep -F 'anchor "com.apple/*"' >/dev/null || die "Missing macOS PF anchor"
if [[ $1 == enforce ]]; then
    if ! protected; then
        pf -a "$anchor" -nf "$2"
        pf -a "$anchor" -f "$2"
    fi
    # Keep our own enable reference across service reloads. /var/run resets at boot.
    if [[ ! -s $token ]] || ! enabled; then
        result=$(/sbin/pfctl -E 2>&1)
        value=$(printf '%s\n' "$result" | awk '/Token *:/ {print $NF}')
        [[ $value =~ ^[0-9]+$ ]] || die "No PF reference returned"
        printf '%s\n' "$value" > "$token"
    fi
    if ! blocked; then
        "$alf" --add "$server"
        "$alf" --blockapp "$server"
    fi
fi
if ! enabled || ! protected; then die "Screen Sharing packet filter unavailable"; fi
"$alf" --getglobalstate | grep -qi 'firewall is enabled' || die "Application firewall disabled"
blocked || die "Screen Sharing firewall rule unavailable"
