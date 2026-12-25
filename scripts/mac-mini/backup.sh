#!/bin/bash
# Explicit, encrypted backup of reviewed paths. Never creates or prunes a repo.
set -euo pipefail

usage() {
    printf '%s\n' 'Usage: mac-mini-backup [dry-run|backup|check|snapshots|status]' \
        'Requires private repository, password, and paths files in ~/.config/mac-mini/backup.' \
        'See docs/mac-mini/recovery.md for setup and restoration; defaults to dry-run.'
}
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

[[ $# -le 1 ]] || die "Unexpected arguments"
action=${1:-dry-run}
case "$action" in
    -h|--help) usage; exit 0 ;;
    dry-run|backup|check|snapshots|status|scheduled) ;;
    *) usage >&2; exit 2 ;;
esac
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || die "Expected macOS on Apple silicon"
[[ "$(id -u)" != 0 ]] || die "Run backups as the dedicated account, not root"
command -v restic >/dev/null 2>&1 || die "restic not on PATH"
config="$HOME/.config/mac-mini/backup"
umask 077

# The launchd job is inert until explicitly enabled after a successful backup
# and restore drill. Job status records contain only a timestamp and exit code.
if [[ "$action" == scheduled && ! -f "$config/enabled" ]]; then
    exit 0
fi
[[ -d "$config" && ! -L "$config" && "$(stat -f '%u' "$config")" == "$(id -u)" && "$(stat -f '%Lp' "$config")" == 700 ]] || die "Require a private, user-owned backup directory (chmod 700)"

if [[ "$action" == scheduled ]]; then
    rc=0
    "$0" backup >/dev/null 2>&1 || rc=$?
    status=$(mktemp "$config/.last-run.XXXXXX")
    printf '%s\nexit_code=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$rc" > "$status"
    mv -f "$status" "$config/last-run"
    exit "$rc"
fi
if [[ "$action" == status ]]; then
    [[ -f "$config/enabled" && -f "$config/last-run" && ! -L "$config/last-run" ]] || die "No enabled scheduled backup result"
    cat "$config/last-run"
    grep -qx 'exit_code=0' "$config/last-run" || die "Last scheduled backup failed; run mac-mini-backup backup manually"
    modified=$(stat -f '%m' "$config/last-run")
    now=$(date +%s)
    [[ "$now" -ge "$modified" && $((now - modified)) -lt 129600 ]] || die "Last backup result is more than 36 hours old or the clock changed"
    exit 0
fi

private_file() {
    [[ -f "$1" && ! -L "$1" && -s "$1" ]] || die "Missing or unsafe private file: $1"
    [[ "$(stat -f '%u' "$1")" == "$(id -u)" ]] || die "Wrong file owner: $1"
    [[ "$(stat -f '%Lp' "$1")" == 600 ]] || die "Require chmod 600: $1"
}
private_file "$config/repository"
private_file "$config/password"

# Explicit flags take precedence over inherited environment settings; never put
# the repository value or password itself on a command line or in the Nix store.
unset RESTIC_REPOSITORY RESTIC_REPOSITORY_FILE RESTIC_PASSWORD RESTIC_PASSWORD_FILE RESTIC_PASSWORD_COMMAND
restic_cmd=(restic --repository-file "$config/repository" --password-file "$config/password")
case "$action" in
    dry-run|backup)
        private_file "$config/paths"
        # Keep the validated list private and never reopen the user-edited file.
        private=$(/usr/bin/readlink -f "$config")
        list=$(mktemp "$config/.validated.XXXXXXXX")
        trap 'rm -f "$list"' EXIT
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
        exec 3< "$list"
        rm -f "$list"
        trap - EXIT
        restic_cmd+=(backup)
        if [[ "$action" == dry-run ]]; then restic_cmd+=(--dry-run); fi
        exec "${restic_cmd[@]}" --exclude "$private" --files-from-verbatim - <&3
        ;;
    check) exec "${restic_cmd[@]}" check ;;
    snapshots) exec "${restic_cmd[@]}" snapshots ;;
esac
