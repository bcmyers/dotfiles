#!/bin/bash
# Check a staged output without privileges, or exercise the installed rules.
set -euo pipefail
export LC_ALL=C PATH=/usr/bin:/bin:/usr/sbin:/sbin
die() { echo "$*" >&2; exit 1; }
account=$(id -un)
case ${1:-} in
    --help) echo 'verify-admin.sh --build STORE_OUTPUT [PRIMARY_USER] | --live [--repair|--reapply]'; exit 0 ;;
    --build)
        [[ $# == 2 || $# == 3 ]] || die "Supply the build output"
        out=$2
        # Hosted runners have a different login name from the target Mac.
        account=${3:-$account}
        ;;
    --live)
        [[ $# == 1 || ( $# == 2 && ( $2 == --repair || $2 == --reapply ) ) ]] || die "Unexpected arguments"
        out=$(readlink -f /run/current-system)
        ;;
    *) die "See --help" ;;
esac
[[ $EUID != 0 && $out == /nix/store/* ]] || die "Run as the primary user against a store path"
client="$out/sw/bin/mac-mini-admin"
file="$out/mac-mini-sudoers"
link=sudoers.d/10-nix-darwin-extra-config
expectedTarget="/private/etc/.$(basename "$(readlink "$file")")"
[[ $(readlink "$out/etc/$link") == "$expectedTarget" ]] || die "Wrong sudoers target"
/usr/sbin/visudo -qcsf "$file"
"$client" --help >/dev/null
helper=$(awk '/NOPASSWD:/ {print $5; exit}' "$file")
[[ $helper =~ ^/nix/store/[0-9a-z]{32}-mac-mini-admin-root$ &&
   -x $helper && ! -L $helper && $(stat -f '%u:%Lp' "$helper") == 0:555 ]] ||
    die "Unexpected privileged helper"
# Compare complete rules, not just a substring of an argument list.
expected=$(for action in check restart-guard repair-remote reapply; do
    printf '%s ALL=(root) NOPASSWD: NOSETENV: %s %s\n' "$account" "$helper" "$action"
done)
[[ $(grep 'NOPASSWD' "$file") == "$expected" ]] || die "Unexpected passwordless commands"
echo "PASS  Four exact rules and root-owned store helper"
[[ $1 == --live ]] || exit 0
[[ $(readlink -f "/etc/$link") == "$expectedTarget" &&
   $(stat -f '%u:%g:%Lp' "$expectedTarget") == 0:0:440 ]] || die "Wrong live sudoers fragment"
# -k on each invocation ignores any current sudo timestamp. Avoid running
# destructive operations even if an unexpected permission is present.
denied() {
    local msg
    if msg=$(/usr/bin/sudo -n -k -- "$@" </dev/null 2>&1); then die "Unexpected grant for $1"; fi
    case "$msg" in
        *'password is required'*|*'not allowed to execute'*) ;;
        *) die "Could not establish denial for $1" ;;
    esac
}
denied /usr/bin/id -u
denied /bin/sh -c 'exit 0'
denied "$helper" check extra
denied "$helper" unknown
denied /bin/launchctl print system/com.tailscale.tailscaled
echo "PASS  Unrelated commands, shell, extra arguments and unknown action denied"
runs() { launchctl print system/org.nixos.mac-mini-desktop-guard | awk '$1=="runs" {print $3; exit}'; }
"$client" check
if [[ ${2:-} == --repair ]]; then
    before=$(runs)
    "$client" restart-guard
    after=$(runs)
    [[ $before =~ ^[0-9]+$ && $after =~ ^[0-9]+$ && $after -gt $before ]] || die "Missing guard run"
    echo "PASS  Desktop guard ran again"
    "$client" repair-remote
fi
if [[ ${2:-} == --reapply ]]; then
    "$client" reapply
    [[ $(readlink -f /run/current-system) == "$out" &&
       $(readlink -f /nix/var/nix/profiles/system) == "$out" ]] || die "Unexpected generation"
    echo "PASS  Reapplied selected system without changing generation"
fi
if [[ $# == 2 ]]; then "$client" check; fi
denied /usr/bin/id -u
echo "PASS  No general passwordless root access"
