#!/bin/bash
# Build first. Activation requires local confirmation or a separate phone approval.
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: scripts/mac-mini/bootstrap.sh [--build | --request | --apply LOCAL_HOSTNAME]
  --ensure-approved LOCAL_HOSTNAME REVISION  Skip switching an already active output.
  --apply-approved LOCAL_HOSTNAME REVISION  Use prior approval and nonprompting sudo.
  --build   Evaluate and build the pinned system without activating (default).
  --request Build and retain the system for one phone approval request.
  --apply   Build, confirm the named Mac mini, then activate interactively.
Prerequisites: macOS setup, command-line tools, Nix; Homebrew for activation.
See docs/mac-mini/recovery.md for the interactive prerequisites.
EOF
}

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

mode=build
expected=
approved=
case "${1:-}" in
    -h|--help) usage; exit 0 ;;
    ""|--build) [[ $# -le 1 ]] || die "Unexpected arguments" ;;
    --request) [[ $# == 1 ]] || die "Unexpected arguments"; mode=request ;;
    --apply-approved|--ensure-approved)
        [[ $# -eq 3 && -n "$2" && $3 =~ ^[0-9a-f]{40}$ ]] || die "Supply hostname and reviewed revision"
        mode=apply
        expected=$2
        approved=$3 ;;
    --apply)
        [[ $# -eq 2 && -n "$2" ]] || die "Supply the Mac mini's LocalHostName"
        mode=apply
        expected=$2 ;;
    *) usage >&2; exit 2 ;;
esac

[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || die "Expected an Apple-silicon Mac"
[[ "$(id -u)" != 0 ]] || die "Run as the local admin user, not sudo/root"
model=$(system_profiler SPHardwareDataType -json | plutil -extract SPHardwareDataType.0.machine_name raw -o - -)
[[ "$model" == "Mac mini" ]] || die "This configuration is for a Mac mini, not $model"
host=$(scutil --get LocalHostName)
if [[ "$mode" == apply ]]; then
    [[ "$host" == "$expected" ]] || die "Hostname does not match $expected"
    [[ -x /opt/homebrew/bin/brew ]] || die "Install Apple-silicon Homebrew first (docs/mac-mini/recovery.md)"
    [[ -n "$approved" || -t 0 ]] || die "Activation needs an interactive terminal"
    for client in /Applications/Tailscale.app "$HOME/Applications/Tailscale.app" \
        /opt/homebrew/bin/tailscaled /usr/local/bin/tailscaled; do
        [[ ! -e "$client" ]] || die "Review existing Tailscale installation at $client before activation"
    done
    service=Library/LaunchDaemons/com.tailscale.tailscaled.plist
    if [[ -e /$service || -S /var/run/tailscaled.socket ]] || pgrep -x tailscaled >/dev/null; then
        cmp -s "/$service" "/run/current-system/$service" ||
            die "Existing Tailscale service is not managed by the current nix-darwin generation"
    fi
fi
xcode-select -p >/dev/null 2>&1 || die "Install the Xcode command-line tools first"

if ! command -v nix >/dev/null 2>&1; then
    profile=/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
    [[ -r "$profile" ]] || die "Install Nix using the supported installer (docs/mac-mini/recovery.md)"
    set +u
    # shellcheck disable=SC1090
    . "$profile"
    set -u
fi
command -v nix >/dev/null 2>&1 || die "Nix is not on PATH; open a fresh terminal"

cd "$(dirname "$0")/../.."
repo=$(git rev-parse --show-toplevel)
cd "$repo"
[[ -f flake.lock ]] || die "Missing committed flake.lock"
git ls-files --error-unmatch flake.lock >/dev/null || die "Track flake.lock first"

# Git-backed flakes exclude untracked files. Require reviewed tracked contents.
if ! git diff --quiet -- || ! git diff --cached --quiet; then
    die "Commit reviewed tracked changes before running this script"
fi
revision=$(git rev-parse HEAD)
[[ -z "$approved" || "$revision" == "$approved" ]] || die "Approved revision mismatch"
nix_cmd=(nix --extra-experimental-features 'nix-command flakes')
configured_user=$("${nix_cmd[@]}" eval --raw --no-update-lock-file .#darwinConfigurations.mac-mini.config.system.primaryUser)
[[ "$(id -un)" == "$configured_user" ]] || die "This flake expects local user $configured_user"

printf 'Building %s at %s on %s (no activation yet).\n' "$repo" "$revision" "$host"
"${nix_cmd[@]}" flake check --no-build --no-update-lock-file
link=(--no-link)
if [[ $mode == request ]]; then
    command -v mac-mini-deploy >/dev/null && command -v jq >/dev/null || die "Complete phone setup first"
    hold=$(mktemp -d)
    trap 'rm -f "$hold/system"; rmdir "$hold"' EXIT
    link=(--out-link "$hold/system")
fi
out=$("${nix_cmd[@]}" build --no-update-lock-file "${link[@]}" --print-out-paths .#darwinConfigurations.mac-mini.system)
/bin/bash tests/mac-mini/verify-build.sh "$out" "$configured_user" "$revision"
printf 'Built %s\n' "$out"
if [[ $mode == request ]]; then
    [[ $(readlink "$hold/system") == "$out" ]] || die "Cannot retain the tested build"
    reply=$(mac-mini-deploy request "$revision")
    jq -e --arg output "$out" --arg commit "$revision" \
        '.pending.output == $output and .pending.revision == $commit' <<< "$reply" >/dev/null ||
        die "Phone request differs from the tested system. Do not approve."
    printf '%s\n' "$reply"
    # During the first upgrade the installed broker predates its own GC root.
    if [[ $(readlink /nix/var/nix/gcroots/mac-mini-deployment || :) != "$out" ]]; then
        echo 'Keep this command running through the first approval to retain the build.'
        while :; do
            status=$(mac-mini-deploy status)
            if ! jq -e --arg output "$out" \
                '.pending.output == $output or .result == "Approved. Starting deployment" or .result == "Deploying"' \
                <<< "$status" >/dev/null; then break; fi
            sleep 3
        done
    fi
fi
[[ "$mode" == apply ]] || exit 0

sudo_cmd=(/usr/bin/sudo)
if [[ -n "$approved" ]]; then
    sudo_cmd+=(-n)
else
    printf 'Activate the reviewed Mac mini configuration on %s? Type its hostname: ' "$host"
    read -r confirmation
    [[ "$confirmation" == "$host" ]] || die "Activation cancelled"
fi
[[ "$(git rev-parse HEAD)" == "$revision" ]] || die "The Git revision changed; rebuild before activation"
if ! git diff --quiet -- || ! git diff --cached --quiet; then
    die "Tracked files changed; rebuild before activation"
fi

# Compare the exact build with both the running system and the selected profile.
# --apply-approved still forces a switch after a partial activation or drift.
if [[ $1 == --ensure-approved &&
      $(/usr/bin/readlink -f /run/current-system) == "$out" &&
      $(/usr/bin/readlink -f /nix/var/nix/profiles/system) == "$out" ]]; then
    echo "Built system already selected and active. Skipping privileged switch."
    exit 0
fi

# An administrator-selected output can be replayed without authorizing
# darwin-rebuild or evaluating a user-writable checkout under passwordless sudo.
if [[ $1 == --apply-approved &&
      $(/usr/bin/readlink -f /run/current-system) == "$out" &&
      $(/usr/bin/readlink -f /nix/var/nix/profiles/system) == "$out" ]]; then
    exec "$out/sw/bin/mac-mini-admin" reapply
fi

# Use nix-darwin's switch mechanism so the system profile and generations remain
# consistent. The clean, unchanged flake and lockfile select the tested inputs.
"${sudo_cmd[@]}" "$out/sw/bin/darwin-rebuild" switch --flake "$repo#mac-mini" --no-update-lock-file
printf 'Activation completed. Run mac-mini-verify after a fresh login and finish docs/mac-mini/recovery.md.\n'
