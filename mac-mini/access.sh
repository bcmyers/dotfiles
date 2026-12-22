#!/bin/bash
# Installed with immutable helper paths by system.nix. Do not log the netmap.
# Variables are provided by remote.nix. Dollar expressions inside jq belong to jq.
# shellcheck disable=SC2154,SC2016
set -euo pipefail
export LC_ALL=C
die() { echo "$*" >&2; exit 1; }
case ${1:-} in
    --help) echo "mac-mini-access {name DNS_LABEL|guard|desktop|ssh|check|policy}"; exit 0 ;;
    name) [[ $# == 2 && ${#2} -le 63 && $2 =~ ^[a-z]([a-z0-9-]*[a-z0-9])?$ ]] || die "Expected one lowercase DNS label" ;;
    guard|desktop|ssh|check|policy) [[ $# == 1 ]] || die "Unexpected arguments" ;;
    *) die "See mac-mini-access --help" ;;
esac
[[ $(uname -s) == Darwin && $(uname -m) == arm64 &&
   $(system_profiler SPHardwareDataType -json | plutil -extract SPHardwareDataType.0.machine_name raw -o - -) == "Mac mini" ]] ||
    die "Expected Apple silicon Mac mini"
ts() { "$cli" --socket=/var/run/tailscaled.socket "$@"; }
policy() {
    ts debug netmap | "$json" -e --arg user "$account" \
        --slurpfile status <(ts status --json) -f "$policyFile" >/dev/null
}
guard() { "$guardCmd" check "$rules"; }
online() { ts status --json --peers=false | "$json" -e '.BackendState=="Running" and .Self.Online==true' >/dev/null; }
desktop() {
    ts serve status --json | "$json" -e '
        (.TCP["5900"].TCPForward == "127.0.0.1:5900") and
        ((.AllowFunnel // {}) | all(.[]; . != true))' >/dev/null
}
if [[ $1 == policy ]]; then
    policy || die "Review changed owner or SSH permissions before enabling access"
    echo "Effective SSH policy permits root and the local account from personal devices"
    exit 0
fi
[[ $EUID == 0 ]] || die "Use sudo for this operation"
if [[ $1 == guard ]]; then guard; echo "Direct desktop ports protected"; exit 0; fi
online || die "Enroll Tailscale first"
case $1 in
    name)
        ts status --json | "$json" -e --arg label "$2" '
          all(.Peer[]; (.DNSName | split(".")[0]) != $label)' >/dev/null || die "Name in use by a peer"
        for key in ComputerName HostName LocalHostName; do
            if [[ $(scutil --get "$key" 2>/dev/null || true) != "$2" ]]; then scutil --set "$key" "$2"; fi
            [[ $(scutil --get "$key") == "$2" ]] || die "Check $key"
        done
        ts set --hostname="$2"
        echo "Mac and Tailscale hostname set. Check MagicDNS separately."
        ;;
    desktop)
        guard
        "$membersCmd" check "$account" "$json"
        [[ ! -e /Library/Preferences/com.apple.VNCSettings.txt ]] || die "Review legacy VNC authentication"
        if ! desktop; then
            if /usr/sbin/lsof -nP -iTCP:5900 -sTCP:LISTEN -F c | grep '^c' | grep -Ev '^c(launchd|screensharingd)$' >/dev/null; then
                die "Unexpected local Screen Sharing listener"
            fi
            ts serve status --json | "$json" -e '(. // {}) == {}' >/dev/null ||
                die "Review existing Serve or Funnel configuration"
            ts serve --bg --yes --tcp=5900 tcp://127.0.0.1:5900 >/dev/null
            desktop || die "Unexpected Serve configuration"
        fi
        echo "Private relay configured. Finish Apple Screen Sharing consent in Settings."
        ;;
    ssh)
        policy || die "SSH policy differs from the approved personal-device model"
        ts set --ssh
        ts debug prefs | "$json" -e '.RunSSH == true' >/dev/null || die "SSH not enabled"
        echo "Tailscale SSH enabled"
        ;;
    check)
        failures=0
        test_one() {
            local desc=$1
            shift
            if "$@"; then echo "PASS  $desc"; else echo "FAIL  $desc"; failures=$((failures+1)); fi
        }
        ssh_ready() { ts debug prefs | "$json" -e '.RunSSH and (.ShieldsUp | not)' >/dev/null && policy; }
        name_ready() {
            local label
            label=$(scutil --get LocalHostName) || return 1
            [[ $(scutil --get ComputerName) == "$label" && $(scutil --get HostName) == "$label" ]] &&
              ts status --json --peers=false | "$json" -e --arg label "$label" '(.Self.DNSName|split(".")[0])==$label' >/dev/null
        }
        rfb() {
            /usr/bin/perl -MIO::Socket::INET -e '
              alarm 5;
              my $s=IO::Socket::INET->new(PeerAddr=>"127.0.0.1",PeerPort=>5900,Timeout=>3) or exit 1;
              my $b=<$s>;
              exit($b =~ /^RFB [0-9]{3}\.[0-9]{3}\n$/ ? 0 : 1)'
        }
        no_direct_ssh() {
            local sockets
            sockets=$(netstat -an -p tcp) || return 1
            ! grep -E '[.]22[[:space:]].*LISTEN' <<< "$sockets" >/dev/null
        }
        test_one "Hostnames match MagicDNS" name_ready
        test_one "Tailscale SSH and personal-device policy for root and local account" ssh_ready
        test_one "Direct desktop ports protected" guard
        test_one "Private desktop relay" desktop
        test_one "Local Screen Sharing handshake" rfb
        test_one "Screen Sharing restricted to local account" "$membersCmd" check "$account" "$json"
        test_one "No direct SSH listener" no_direct_ssh
        test_one "No legacy VNC password file" test ! -e /Library/Preferences/com.apple.VNCSettings.txt
        ts status --json --peers=false | "$json" -r 'if .Self.KeyExpiry and (.Self.KeyExpiry | startswith("0001-") | not) then "Review Tailscale expiry " + .Self.KeyExpiry else "No key expiry reported" end'
        echo "Offsite connections and cold boot require a separate test."
        [[ $failures == 0 ]]
        ;;
esac
