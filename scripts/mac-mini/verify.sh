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
    # Read folder metadata only. A path can also refer to the same directory
    # as iCloud Drive even when it looks like an ordinary local directory.
    if ! state=$(osascript -l JavaScript -e '
        ObjC.import("Foundation");
        const fm = $.NSFileManager.defaultManager;
        function local(name) {
            const path = $.NSHomeDirectory().stringByAppendingPathComponent(name);
            return !fm.isUbiquitousItemAtURL($.NSURL.fileURLWithPath(path));
        }
        JSON.stringify({Desktop: local("Desktop"), Documents: local("Documents")});
    '); then
        fail "Unable to inspect iCloud folder metadata"
        return
    fi
    for name in Desktop Documents; do
        dir="$HOME/$name"
        cloud="$HOME/Library/Mobile Documents/com~apple~CloudDocs/$name"
        if [[ "$dir" -ef "$cloud" ]] ||
            jq -e --arg name "$name" '.[$name] == false' <<< "$state" >/dev/null; then
            printf 'WARN  %s is synced with iCloud Drive\n' "$name"
            if [[ $1 == --icloud ]]; then failures=$((failures + 1)); fi
        elif [[ -d "$dir" && ! -L "$dir" ]] &&
            jq -e --arg name "$name" '.[$name] == true' <<< "$state" >/dev/null; then
            pass "$name is local"
        else
            fail "Could not verify whether $name is local"
        fi
    done
}

if [[ ${1:-} != --tailscale ]]; then
    check_icloud "${1:-}"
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
    fail "Tailscale offline or enrollment required. See docs/mac-mini/recovery.md"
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
    pass "Codex SSH resolves to the ChatGPT launcher"
else
    fail "Codex CLI missing or shadowed on the SSH path. See docs/mac-mini/remote-access.md"
fi

if /run/current-system/sw/bin/mac-mini-codex check; then
    pass "Codex monitor, local handshake, ChatGPT account, desktop and Tailscale"
else
    fail "Check mac-mini-codex and docs/mac-mini/codex.md"
fi

if /run/current-system/sw/bin/mac-mini-observe check; then
    pass "Observability services and recent metrics"
else
    fail "Check mac-mini-observe and docs/mac-mini/observability.md"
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
setting_is displaysleep 0 && pass "Display sleep disabled" || fail "Display sleep can lock the desktop"
if [[ $(/usr/bin/defaults -currentHost read com.apple.screensaver idleTime 2>/dev/null) == 0 ]]; then
    pass "Idle screen saver disabled"
else
    fail "Check the idle screen saver timer as the primary user"
fi
for corner in tl tr bl br; do
    if [[ $(/usr/bin/defaults read com.apple.dock "wvous-$corner-corner" 2>/dev/null) != 1 ]]; then
        fail "Check the $corner hot corner for unexpected desktop actions"
    fi
done

case "$(fdesetup status 2>/dev/null)" in
    "FileVault is On.") pass "FileVault on. Local tailscaled cannot unlock a cold boot" ;;
    "FileVault is Off.") printf 'WARN  FileVault off. Protect physical access and review docs/mac-mini/recovery.md\n' ;;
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

if mac-mini-browser check; then
    pass "Chrome handlers, first-run settings, ChatGPT registration and Google Updater"
else
    fail "Check Chrome setup with mac-mini-browser check"
fi
if launchctl print "gui/$(id -u)/org.nixos.mac-mini-chrome-updates" >/dev/null 2>&1; then
    pass "Nightly Chrome update check loaded"
else
    fail "Nightly Chrome check unavailable in this login session"
fi

if [[ -d /Applications/ChatGPT.app ]]; then pass "ChatGPT installed"; else fail "ChatGPT not installed"; fi

if command -v mac-mini-backup >/dev/null 2>&1 && mac-mini-backup status >/dev/null 2>&1; then
    pass "Local scheduled backup succeeded within 36 hours"
else
    fail "No recent successful scheduled backup; finish the backup setup and restore drill"
fi

printf '\nNot tested by this local check: pre-login reachability, offsite SSH/screen sharing, FileVault unlock, app sign-ins and permissions, Codex connectivity, repository integrity or restore. Use docs/mac-mini/recovery.md.\n'
[[ "$failures" -eq 0 ]] || exit 1
