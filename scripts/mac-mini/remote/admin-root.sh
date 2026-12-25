# shellcheck shell=bash
# Constants and the environment-clearing interpreter come from permissions.nix.
# shellcheck disable=SC2154
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME=/var/root USER=root LOGNAME=root LC_ALL=C
umask 022
cd /
exec </dev/null
die() { echo "$*" >&2; exit 1; }
[[ $EUID == 0 && $# == 1 ]] || die 'Expected one approved operation as root'
case $1 in check|restart-guard|repair-remote|reapply) ;; *) die 'Unknown operation' ;; esac

# Require the root-selected generation and the active generation to agree.
# Pin the resolved output once, never evaluate a flake or follow a caller path.
system=$(/usr/bin/readlink -f /nix/var/nix/profiles/system)
[[ $system =~ ^/nix/store/[0-9a-z]{32}-darwin-system-[a-zA-Z0-9._+-]+$ &&
   $(/usr/bin/readlink -f /run/current-system) == "$system" &&
   $(/usr/bin/stat -f '%u' "$system") == 0 &&
   $(/usr/bin/readlink -f "$system/sw/bin/mac-mini-access") == "$access" ]] ||
    die 'Review active and selected system generations'
job=org.nixos.mac-mini-desktop-guard
cmp -s "$system/Library/LaunchDaemons/$job.plist" "/Library/LaunchDaemons/$job.plist" ||
    die 'Desktop protection job differs from the selected generation'
printf 'mac-mini-admin %s (uid %s)\n' "$1" "$EUID"
case $1 in
    check) exec "$access" check ;;
    restart-guard)
        # Only the short-lived guard, never the VPN or SSH connection.
        launchctl kickstart -k "system/$job"
        for ((i=0; i<15; i++)); do
            if launchctl print "system/$job" | awk '
                $1=="state" && $3=="not" && $4=="running" { idle=1 }
                $1=="last" && $2=="exit" && $3=="code" && $5=="0" { ok=1 }
                END { exit !(idle && ok) }'; then
                exec "$guard" check "$rules"
            fi
            sleep 1
        done
        die 'Desktop protection job did not complete successfully' ;;
    repair-remote)
        "$guard" enforce "$rules"
        "$members" apply "$account" "$json"
        exec "$access" check ;;
    reapply)
        [[ -f $system/activate && ! -L $system/activate &&
           $(stat -f '%u:%Lp' "$system/activate") == 0:555 &&
           $(cat "$system/systemConfig") == "$system" ]] ||
            die 'Unexpected activation program'
        exec "$system/activate" ;;
esac
