#!/bin/bash
# Run once after activation and personal enrollment. Never cache a password.
set -euo pipefail
if [[ ${1:-} == --help ]]; then
    echo 'Usage: enable-remote.sh --approved NEW_DNS_LABEL'
    echo 'Names this Mac, enables Tailscale SSH including root and checks private desktop access.'
    exit 0
fi
[[ $# == 2 && $1 == --approved && ${#2} -le 63 && $2 =~ ^[a-z]([a-z0-9-]*[a-z0-9])?$ ]] ||
    { echo 'Review docs/mac-mini/remote-access.md and supply a lowercase DNS label.' >&2; exit 2; }
[[ $EUID != 0 ]] || { echo 'Start as the local admin user.' >&2; exit 1; }
access=/run/current-system/sw/bin/mac-mini-access
[[ -x $access ]] || { echo 'Activate the remote module first.' >&2; exit 1; }
# An unchanged repeat needs no administrative authority, even in a fresh shell.
if /bin/bash "$(dirname "$0")/remote-status.sh" "$2"; then
    exit 0
else
    rc=$?
    if [[ $rc == 3 ]]; then exit 3; fi
fi
"$access" policy
if [[ -t 0 ]]; then /usr/bin/sudo -v; else /usr/bin/sudo -n -v; fi
/usr/bin/sudo -n "$access" name "$2"
/usr/bin/sudo -n "$access" ssh
# Refresh immediately after enrollment instead of waiting for the next minute.
# The fixed admin helper verifies the active system and installed job.
/run/current-system/sw/bin/mac-mini-admin restart-guard
/usr/bin/sudo -n "$access" desktop
