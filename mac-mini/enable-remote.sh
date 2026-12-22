#!/bin/bash
# Run once after activation and personal enrollment. Never cache a password.
set -euo pipefail
if [[ ${1:-} == --help ]]; then
    echo 'Usage: enable-remote.sh --approved NEW_DNS_LABEL'
    echo 'Names this Mac, enables Tailscale SSH including root and sets up the private desktop relay.'
    exit 0
fi
[[ $# == 2 && $1 == --approved && ${#2} -le 63 && $2 =~ ^[a-z]([a-z0-9-]*[a-z0-9])?$ ]] ||
    { echo 'Review REMOTE-ACCESS.md and supply a lowercase DNS label.' >&2; exit 2; }
[[ $EUID != 0 ]] || { echo 'Start as the local admin user.' >&2; exit 1; }
access=/run/current-system/sw/bin/mac-mini-access
[[ -x $access ]] || { echo 'Activate the remote module first.' >&2; exit 1; }
"$access" policy
if [[ -t 0 ]]; then /usr/bin/sudo -v; else /usr/bin/sudo -n -v; fi
/usr/bin/sudo -n "$access" name "$2"
/usr/bin/sudo -n "$access" ssh
/usr/bin/sudo -n "$access" guard
/usr/bin/sudo -n "$access" desktop
