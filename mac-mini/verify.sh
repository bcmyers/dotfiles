#!/bin/bash
# Read-only local preflight; remote and restore acceptance tests are separate.
set -uo pipefail
export LC_ALL=C

if [[ "${1:-}" == --help ]]; then
    printf 'Usage: mac-mini-verify\nCheck local readiness without changing settings.\n'
    exit 0
fi
[[ $# -eq 0 ]] || exit 2
if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
    printf 'Expected an Apple-silicon Mac.\n' >&2
    exit 1
fi

failures=0
pass() { printf 'PASS  %s\n' "$*"; }
fail() { printf 'FAIL  %s\n' "$*"; failures=$((failures + 1)); }

model=$(system_profiler SPHardwareDataType -json 2>/dev/null | plutil -extract SPHardwareDataType.0.machine_name raw -o - - 2>/dev/null) || model=
if [[ "$model" != "Mac mini" ]]; then
    printf 'Expected a Mac mini; refusing to check other machines.\n' >&2
    exit 1
fi
pass "Mac mini hardware"

[[ -L /run/current-system && -x /run/current-system/sw/bin/darwin-rebuild ]] \
    && pass "nix-darwin system active" || fail "nix-darwin system not found"
if command -v git >/dev/null && { [[ $(command -v git) != /usr/bin/git ]] || xcode-select -p >/dev/null 2>&1; } && git --version >/dev/null 2>&1; then
    pass "Git available"
else
    fail "Git unavailable or Apple developer tools missing"
fi
for tool in nix jq restic; do
    command -v "$tool" >/dev/null 2>&1 && pass "$tool on PATH" || fail "$tool missing from PATH"
done

power=$(pmset -g custom 2>/dev/null) || power=
setting_is() {
    printf '%s\n' "$power" | awk -v key="$1" -v expected="$2" '
        $1 == key { found = 1; if ($2 != expected) bad = 1 }
        END { exit !(found && !bad) }
    '
}
setting_is autorestart 1 && pass "Restart after power failure" || fail "Restart after power failure unverified"
setting_is sleep 0 && pass "Computer sleep disabled" || fail "Computer sleep setting unverified"

fdesetup status 2>/dev/null | grep -q '^FileVault is On\.' \
    && pass "FileVault enabled" || fail "FileVault not enabled or status unavailable"
/usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate 2>/dev/null | grep -qi 'Firewall is enabled' \
    && pass "Application firewall enabled" || fail "Firewall status not verified"

for app in Firefox ChatGPT; do
    [[ -d "/Applications/$app.app" ]] && pass "$app installed" || fail "$app not installed"
done

if command -v tailscale >/dev/null 2>&1; then
    if TAILSCALE_BE_CLI=1 tailscale status --json 2>/dev/null | jq -e '.BackendState == "Running"' >/dev/null 2>&1; then
        pass "Tailscale locally connected"
    else
        fail "Tailscale local connection not verified"
    fi
else
    fail "Tailscale CLI missing; enable the standalone client's CLI integration"
fi

if command -v mac-mini-backup >/dev/null 2>&1 && mac-mini-backup status >/dev/null 2>&1; then
    pass "Local scheduled backup succeeded within 36 hours"
else
    fail "No recent successful scheduled backup; finish the backup setup and restore drill"
fi

printf '\nNot tested by this local check: offsite SSH/screen sharing, FileVault unlock before login, app sign-ins and permissions, Codex connectivity, repository integrity or restore. Use RECOVERY.md.\n'
[[ "$failures" -eq 0 ]] || exit 1
