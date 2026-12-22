#!/bin/bash
# Unprivileged evidence of an already configured mini. Read-only; never prompts.
set -euo pipefail
export LC_ALL=C PATH=/run/current-system/sw/bin:/usr/bin:/bin:/usr/sbin:/sbin
die() { echo "$*" >&2; exit 1; }
[[ ${1:-} != --help ]] || { echo 'remote-status.sh EXPECTED_DNS_LABEL'; exit 0; }
[[ $# == 1 && $1 =~ ^[a-z]([a-z0-9-]*[a-z0-9])?$ && ${#1} -le 63 ]] || die "Expected a DNS label"
cd "$(dirname "$0")"
bin=/run/current-system/sw/bin
ts() { "$bin/tailscale" --socket=/var/run/tailscaled.socket "$@"; }
"$bin/mac-mini-access" policy
for key in ComputerName HostName LocalHostName; do
    [[ $(scutil --get "$key") == "$1" ]] || die "Host name differs"
done
ts status --json --peers=false | jq -e --arg label "$1" '
    .BackendState == "Running" and .Self.Online and
    (.Self.DNSName | split(".")[0]) == $label' >/dev/null || die "Check enrollment and MagicDNS"
ts debug prefs | jq -e --arg label "$1" '
    .Hostname == $label and .RunSSH and (.ShieldsUp | not)' >/dev/null || die "Check SSH preferences"
ts serve status --json | jq -e '
    .TCP["5900"].TCPForward == "127.0.0.1:5900" and
    ((.AllowFunnel // {}) | all(.[]; . != true))' >/dev/null || die "Review Serve configuration"
job=org.nixos.mac-mini-desktop-guard
cmp -s "/Library/LaunchDaemons/$job.plist" "/run/current-system/Library/LaunchDaemons/$job.plist" ||
    die "Guard plist differs from active system"
launchctl print "system/$job" | grep -E 'last exit code = 0$' >/dev/null || die "Guard has not reported success"
alf=/usr/libexec/ApplicationFirewall/socketfilterfw
"$alf" --getglobalstate | grep -qi 'firewall is enabled' || die "Application firewall unavailable"
"$alf" --getappblocked /System/Library/CoreServices/RemoteManagement/screensharingd.bundle/Contents/MacOS/screensharingd |
    grep -i 'is blocked' >/dev/null || die "Screen Sharing restriction missing"
[[ ! -e /Library/Preferences/com.apple.VNCSettings.txt ]] || die "Review legacy VNC password"
sockets=$(netstat -an -p tcp)
if grep -E '[.]22[[:space:]].*LISTEN' <<< "$sockets" >/dev/null; then die "Direct SSH listener detected"; fi
/bin/bash sharing-members.sh check "$(id -un)" "$bin/jq"
echo "Remote configuration matches. Last firewall job succeeded."
/usr/bin/perl -MIO::Socket::INET -e '
    alarm 5;
    my $s=IO::Socket::INET->new(PeerAddr=>"127.0.0.1",PeerPort=>5900,Timeout=>3) or exit 1;
    my $b=<$s>;
    exit($b =~ /^RFB [0-9]{3}\.[0-9]{3}\n$/ ? 0 : 1)' ||
    { echo "Check Apple Screen Sharing consent and service" >&2; exit 3; }
echo "Local desktop handshake passed. Test offsite access separately."
