#!/bin/bash
# Explicit, encrypted backup of reviewed paths. Never creates or prunes a repo.
set -euo pipefail

usage() {
    printf '%s\n' 'Usage: mac-mini-backup [dry-run|backup|check|snapshots|enable-after-restore|disable|status]' \
        'Requires private repository, password, and paths files in ~/.config/mac-mini/backup.' \
        'See docs/mac-mini/recovery.md for setup and restoration; defaults to dry-run.'
}
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

[[ $# -le 1 ]] || die "Unexpected arguments"
action=${1:-dry-run}
case "$action" in
    -h|--help) usage; exit 0 ;;
    dry-run|backup|check|snapshots|enable-after-restore|disable|status|scheduled) ;;
    *) usage >&2; exit 2 ;;
esac
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || die "Expected macOS on Apple silicon"
[[ "$(id -u)" != 0 ]] || die "Run backups as the dedicated account, not root"
command -v restic >/dev/null 2>&1 || die "restic not on PATH"
config="$HOME/.config/mac-mini/backup"
umask 077

# The launchd job is inert until explicitly enabled after a successful backup
# and restore drill. A bare marker from older releases cannot authorize a run.
if [[ "$action" == scheduled && ! -f "$config/enabled" ]]; then
    exit 0
fi
[[ -d "$config" && ! -L "$config" && "$(stat -f '%u' "$config")" == "$(id -u)" && "$(stat -f '%Lp' "$config")" == 700 ]] || die "Require a private, user-owned backup directory (chmod 700)"

private_file() {
    [[ -f "$1" && ! -L "$1" && -s "$1" ]] || die "Missing or unsafe private file: $1"
    [[ "$(stat -f '%u' "$1")" == "$(id -u)" ]] || die "Wrong file owner: $1"
    [[ "$(stat -f '%Lp' "$1")" == 600 ]] || die "Require chmod 600: $1"
}

# Explicit flags take precedence over inherited environment settings; never put
# the repository value or password itself on a command line or in the Nix store.
unset RESTIC_REPOSITORY RESTIC_REPOSITORY_FILE RESTIC_PASSWORD RESTIC_PASSWORD_FILE RESTIC_PASSWORD_COMMAND
if [[ $action == disable ]]; then
    rm -f "$config/enabled"
    exit 0
fi

private_file "$config/repository"
private_file "$config/password"
# Use the very same private locator and physical paths for consent and backup.
work=$(mktemp -d "$config/.run.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
locator=$(cat "$config/repository")
[[ -n $locator && $locator != *$'\n'* ]] || die "Expected one repository locator"
case "$locator" in
    /*|local:/*) locator=$(/usr/bin/readlink -f "${locator#local:}") ;;
    *:*) [[ $locator != local:* ]] || die "Use an absolute local repository" ;;
    *) die "Use an absolute local repository or a remote backend" ;;
esac
printf '%s\n' "$locator" > "$work/repository"
restic_cmd=(restic --repository-file "$work/repository" --password-file "$config/password")
case "$action" in
    check|snapshots) "${restic_cmd[@]}" "$action"; exit 0 ;;
esac

private_file "$config/paths"
private=$(/usr/bin/readlink -f "$config")
list="$work/paths"
while IFS= read -r path || [[ -n "$path" ]]; do
    [[ "$path" == /* && -e "$path" ]] || die "Invalid or nonexistent backup path"
    resolved=$(/usr/bin/readlink -f "$path") || die "Cannot resolve backup path"
    [[ "$resolved" == /* && "$resolved" != *$'\n'* && "$resolved" -ef "$path" &&
       ! "$resolved" -ef / ]] || die "Unsafe backup path"
    # Compare physical identities too, including case-insensitive paths
    # and macOS data-volume aliases. Keep the exclusion spelling exact.
    parent=$resolved
    while [[ "$parent" != / ]]; do
        [[ ! "$parent" -ef "$private" ]] || die "Private backup configuration"
        parent=${parent%/*}
        parent=${parent:-/}
    done
    parent=$private
    while [[ "$parent" != / ]]; do
        if [[ "$resolved" -ef "$parent" ]]; then resolved=$parent; break; fi
        parent=${parent%/*}
        parent=${parent:-/}
    done
    printf '%s\n' "$resolved" >> "$list"
done < "$config/paths"
[[ -s "$list" ]] || die "No approved backup paths"

digest() { /usr/bin/shasum -a 256 | cut -d ' ' -f1; }
scope=$({ printf '%s\0' "$locator"; cat "$list"; } | digest)
repository_id() {
    # A new repository mounted at the same path also requires a new drill.
    "${restic_cmd[@]}" cat config > "$work/config" || return $?
    [[ -s "$work/config" ]] || return 1
    digest < "$work/config"
}
backup() {
    "${restic_cmd[@]}" backup "$@" --exclude "$private" --files-from-verbatim - < "$list"
}
check_scope() {
    private_file "$config/$1"
    [[ $(head -n 1 "$config/$1") == "$scope" ]] ||
        die "Backup scope or destination changed. Review and repeat the restore drill."
}
case "$action" in
    dry-run) backup --dry-run ;;
    backup)
        id=$(repository_id)
        backup
        printf '%s\n%s\n' "$scope" "$id" > "$work/reviewed"
        mv -f "$work/reviewed" "$config/reviewed" ;;
    enable-after-restore)
        check_scope reviewed
        id=$(repository_id)
        [[ $id == "$(sed -n '2p' "$config/reviewed")" ]] || die "Repository changed"
        printf '%s\n%s\n' "$scope" "$id" > "$work/enabled"
        rm -f "$config/last-run"
        mv -f "$work/enabled" "$config/enabled" ;;
    scheduled)
        check_scope enabled
        rc=0
        id=$(repository_id 2>/dev/null) || rc=$?
        if [[ $rc == 0 ]]; then
            [[ $id == "$(sed -n '2p' "$config/enabled")" ]] || rc=1
        fi
        if [[ $rc == 0 ]]; then backup >/dev/null 2>&1 || rc=$?; fi
        printf '%s\n%s\nexit_code=%s\n' "$scope" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$rc" > "$work/last-run"
        mv -f "$work/last-run" "$config/last-run"
        exit "$rc" ;;
    status)
        check_scope enabled
        check_scope last-run
        sed -n '2,3p' "$config/last-run"
        grep -qx 'exit_code=0' "$config/last-run" || die "Last scheduled backup failed"
        modified=$(stat -f '%m' "$config/last-run")
        now=$(date +%s)
        [[ $now -ge $modified && $((now - modified)) -lt 129600 ]] ||
            die "Last backup result is more than 36 hours old or the clock changed" ;;
esac
