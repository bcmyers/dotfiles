#!/bin/bash
# Read-only local preflight; remote and restore acceptance tests are separate.
set -uo pipefail
export LC_ALL=C

if [[ "${1:-}" == --help ]]; then
    printf 'Usage: mac-mini-verify [--tailscale|--icloud]\nCheck local readiness without changing settings.\n'
    exit 0
fi
[[ $# -eq 0 || ( $# -eq 1 && ( $1 == --tailscale || $1 == --icloud ) ) ]] || exit 2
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

check_icloud() {
    local state name dir cloud
    if [[ $(id -u) == 0 ]]; then
        fail "Check iCloud as the primary user without sudo"
        return
    fi
    # Parse the user inventory in memory. Read the effective restriction
    # independently and inspect folder metadata without enumerating files.
    if ! state=$(profiles list -type configuration -output stdout-xml 2>/dev/null |
        osascript -l JavaScript -e '
        ObjC.import("Foundation");
        const input = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
        const plist = $.NSPropertyListSerialization.propertyListWithDataOptionsFormatError(input, 0, null, null);
        const entries = ObjC.deepUnwrap(plist)[$.NSUserName().js] || [];
        const installed = entries.some(p =>
            (p.ProfileIdentifier || p.profileIdentifier) === "com.bcmyers.mac-mini.local-folders");
        const policy = $.NSUserDefaults.alloc.initWithSuiteName("com.apple.applicationaccess");
        const restricted = policy.objectForKey("allowCloudDesktopAndDocuments").js === false;
        const fm = $.NSFileManager.defaultManager;
        function local(name) {
            const path = $.NSHomeDirectory().stringByAppendingPathComponent(name);
            const url = $.NSURL.fileURLWithPath(path);
            return !fm.isUbiquitousItemAtURL(url);
        }
        JSON.stringify({installed, restricted, Desktop: local("Desktop"), Documents: local("Documents")});
        '); then
        fail "Unable to inspect the user profile and iCloud folder state"
        return
    fi
    if jq -e '.installed == true' <<< "$state" >/dev/null; then
        pass "Local Desktop and Documents profile installed"
    else
        fail "Local folders profile missing. Open /etc/mac-mini/local-folders.mobileconfig on the mini"
    fi
    if jq -e '.restricted == true' <<< "$state" >/dev/null; then
        pass "iCloud Desktop and Documents restriction effective"
    else
        fail "iCloud Desktop and Documents restriction not confirmed"
    fi
    for name in Desktop Documents; do
        dir="$HOME/$name"
        cloud="$HOME/Library/Mobile Documents/com~apple~CloudDocs/$name"
        if [[ -d "$dir" && ! -L "$dir" && ! "$dir" -ef "$cloud" ]] &&
            jq -e --arg name "$name" '.[$name] == true' <<< "$state" >/dev/null; then
            pass "$name is local"
        else
            fail "$name is still in iCloud or its local status could not be verified"
        fi
    done
}

if [[ ${1:-} != --tailscale ]]; then
    check_icloud
    if [[ ${1:-} == --icloud ]]; then
        [[ "$failures" -eq 0 ]] || exit 1
        exit 0
    fi
fi

if launchctl print system/com.tailscale.tailscaled 2>/dev/null |
    awk '$1 == "state" && $2 == "=" && $3 == "running" { ok=1 } END { exit !ok }'; then
    pass "Tailscale system daemon running"
else
    fail "Tailscale system daemon not running"
fi
if tailscale --socket=/var/run/tailscaled.socket status --json --peers=false 2>/dev/null |
    jq -e '.BackendState == "Running" and .Self.Online == true' >/dev/null 2>&1; then
    pass "Tailscale locally online"
else
    fail "Tailscale offline or enrollment required. See RECOVERY.md"
fi

if [[ ${1:-} == --tailscale ]]; then
    [[ "$failures" -eq 0 ]] || exit 1
    exit 0
fi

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

# The desktop SSH client prepends its install directory to the login PATH.
ssh_codex=$(PATH="${CODEX_INSTALL_DIR:-$HOME/.local/bin}:$PATH" command -v codex) || ssh_codex=
if [[ -x /run/current-system/sw/bin/codex && "$ssh_codex" -ef /run/current-system/sw/bin/codex ]]; then
    pass "Codex SSH resolves to the active Nix CLI"
else
    fail "Codex CLI missing or shadowed on the SSH path. See REMOTE-ACCESS.md"
fi

power=$(pmset -g custom 2>/dev/null) || power=
setting_is() {
    printf '%s\n' "$power" | awk -v key="$1" -v expected="$2" '
        $1 == key { found = 1; if ($2 != expected) bad = 1 }
        END { exit !(found && !bad) }
    '
}
setting_is autorestart 1 && pass "Restart after power failure" || fail "Restart after power failure unverified"
setting_is sleep 0 && pass "Computer sleep disabled" || fail "Computer sleep setting unverified"

case "$(fdesetup status 2>/dev/null)" in
    "FileVault is On.") pass "FileVault on. Local tailscaled cannot unlock a cold boot" ;;
    "FileVault is Off.") printf 'WARN  FileVault off. Protect physical access and review RECOVERY.md\n' ;;
    *) fail "FileVault status unknown" ;;
esac
if [[ ! -e /etc/kcpassword ]] &&
   plutil -convert json -o - /Library/Preferences/com.apple.loginwindow.plist 2>/dev/null |
       jq -e 'has("autoLoginUser") | not' >/dev/null; then
    pass "No automatic login configuration detected"
else
    fail "Check automatic login in Users & Groups"
fi
/usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate 2>/dev/null | grep -qi 'Firewall is enabled' \
    && pass "Application firewall enabled" || fail "Firewall status not verified"

for app in Firefox ChatGPT; do
    [[ -d "/Applications/$app.app" ]] && pass "$app installed" || fail "$app not installed"
done

if command -v mac-mini-backup >/dev/null 2>&1 && mac-mini-backup status >/dev/null 2>&1; then
    pass "Local scheduled backup succeeded within 36 hours"
else
    fail "No recent successful scheduled backup; finish the backup setup and restore drill"
fi

printf '\nNot tested by this local check: pre-login reachability, offsite SSH/screen sharing, FileVault unlock, app sign-ins and permissions, Codex connectivity, repository integrity or restore. Use RECOVERY.md.\n'
[[ "$failures" -eq 0 ]] || exit 1
