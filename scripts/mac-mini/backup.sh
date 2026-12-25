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
        # Paths are literal, absolute, existing files/directories, one per line.
        count=0
        while IFS= read -r path || [[ -n "$path" ]]; do
            [[ "$path" == /* && "$path" != / && "$path" != "$config" && "$path" != "$config/"* && -e "$path" ]] || die "Invalid or nonexistent backup path"
            count=$((count + 1))
        done < "$config/paths"
        [[ "$count" -gt 0 ]] || die "No approved backup paths"
        if [[ "$action" == dry-run ]]; then
            exec "${restic_cmd[@]}" backup --dry-run --exclude "$config" --files-from-verbatim "$config/paths"
        fi
        exec "${restic_cmd[@]}" backup --exclude "$config" --files-from-verbatim "$config/paths"
        ;;
    check) exec "${restic_cmd[@]}" check ;;
    snapshots) exec "${restic_cmd[@]}" snapshots ;;
esac
