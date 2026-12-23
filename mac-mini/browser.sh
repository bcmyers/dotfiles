#!/bin/bash
# Paths and user are supplied by system.nix.
# shellcheck disable=SC2154
set -euo pipefail
die() { echo "$*" >&2; exit 1; }
case ${1:-} in
    --help) echo "mac-mini-browser {check|set-default|updates}"; exit 0 ;;
    check|set-default|updates) [[ $# == 1 ]] || exit 2 ;;
    *) exit 2 ;;
esac
[[ $EUID != 0 && $(id -un) == "$account" ]] || die "Run as the primary user without sudo"
app="/Applications/Google Chrome.app"
plist="$app/Contents/Info.plist"
[[ $(plutil -extract CFBundleIdentifier raw -o - "$plist") == com.google.Chrome ]] ||
    die "Install Google Chrome Stable first"
version=$(plutil -extract CFBundleShortVersionString raw -o - "$plist")
echo "Installed Google Chrome $version"

updates() {
    # Google installs an updater per user or system-wide. No second updater,
    # scheduled brew upgrades, forced quits, or access to browsing history.
    if ! launchctl print "gui/$(id -u)" | grep -E 'com\.google\.GoogleUpdater\.wake' >/dev/null &&
       ! launchctl print system | grep -E 'com\.google\.GoogleUpdater\.wake' >/dev/null; then
        die "Google Updater wake job missing. Open Chrome and check About Google Chrome."
    fi
    echo "Google Updater wake job registered"
    local pid running
    pid=$(pgrep -U "$(id -u)" -x 'Google Chrome') || return 0
    [[ $pid =~ ^[0-9]+$ ]] || die "Check multiple Chrome processes"
    # The main process keeps the old framework mapped until it relaunches.
    running=$(lsof -nP -a -p "$pid" -d txt -Fn |
        sed -nE 's|^n/Applications/Google Chrome\.app/Contents/Frameworks/Google Chrome Framework\.framework/Versions/([0-9.]+)/Google Chrome Framework$|\1|p' |
        sort -u) || die "Could not inspect running Chrome"
    [[ -n $running ]] || die "Could not determine running Chrome version"
    echo "Running Google Chrome $running"
    [[ $running == "$version" ]] || die "Relaunch pending. Close Chrome windows when idle."
}

case $1 in
    set-default)
        [[ $(stat -f %Su /dev/console) == "$account" ]] || die "Sign in on the mini first"
        codesign --verify --strict -R='anchor apple generic and identifier "com.google.Chrome" and certificate leaf[subject.OU] = "EQHXZ8M8AV"' "$app"
        exec /usr/bin/swift "$handlers" set-default ;;
    updates) updates ;;
    check)
        /usr/bin/swift "$handlers" check || die "Run mac-mini-browser set-default in the desktop session"
        data="$HOME/Library/Application Support/Google/Chrome"
        [[ -f "$data/Default/Preferences" && -f "$data/Local State" ]] ||
            die "Open Chrome once to create the local profile"
        # Never print account or profile data. The initial preferences are
        # seeds, so check the profile Chrome actually created.
        "$json" -e '.profile.info_cache.Default |
            type == "object" and (.is_consented_primary_account != true) and
            ((.user_name // "") == "") and ((.gaia_id // "") == "")' "$data/Local State" >/dev/null ||
            die "Check the Chrome profile is local and signed out"
        "$json" -e '.sync.requested != true' "$data/Default/Preferences" >/dev/null ||
            die "Check Chrome sign-in and sync for the local profile"
        updates ;;
esac
