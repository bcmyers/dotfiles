#!/bin/bash
# Build first; activation requires explicit consent on the physical mini.
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: mac-mini/bootstrap.sh [--build | --apply LOCAL_HOSTNAME]
  --ensure-approved LOCAL_HOSTNAME REVISION  Skip switching an already active output.
  --apply-approved LOCAL_HOSTNAME REVISION  Use prior approval and nonprompting sudo.
  --build   Evaluate and build the pinned system without activating (default).
  --apply   Build, confirm the named Mac mini, then activate interactively.
Prerequisites: macOS setup, command-line tools, Nix; Homebrew for activation.
See mac-mini/RECOVERY.md for the interactive prerequisites.
EOF
}

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

mode=build
expected=
approved=
case "${1:-}" in
    -h|--help) usage; exit 0 ;;
    ""|--build) [[ $# -le 1 ]] || die "Unexpected arguments" ;;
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
    [[ -x /opt/homebrew/bin/brew ]] || die "Install Apple-silicon Homebrew first (RECOVERY.md)"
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
    [[ -r "$profile" ]] || die "Install Nix using the supported installer (RECOVERY.md)"
    set +u
    # shellcheck disable=SC1090
    . "$profile"
    set -u
fi
command -v nix >/dev/null 2>&1 || die "Nix is not on PATH; open a fresh terminal"

cd "$(dirname "$0")/.."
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
out=$("${nix_cmd[@]}" build --no-update-lock-file --no-link --print-out-paths .#darwinConfigurations.mac-mini.system)
[[ "$out" == /nix/store/* && -x "$out/sw/bin/darwin-rebuild" ]] || die "Unexpected build result"
"$out/sw/bin/codex" app-server proxy --help >/dev/null ||
    die "The system Codex CLI must support the SSH app-server proxy"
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
/sbin/pfctl -q -a com.apple/000.mac-mini-desktop -nf mac-mini/desktop.pf
/bin/bash mac-mini/verify-admin.sh --build "$out"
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
printf 'Built %s\n' "$out"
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
printf 'Activation completed. Run mac-mini-verify after a fresh login and finish RECOVERY.md.\n'
