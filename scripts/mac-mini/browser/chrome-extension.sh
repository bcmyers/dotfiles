#!/bin/bash
# modules/darwin/browser.nix supplies fixed paths in the store wrapper. Chrome rejects Nix
# symlinks and unsafe parents for machine-wide external extension files.
# shellcheck disable=SC2154
set -euo pipefail
[[ $# == 1 && ( $1 == install || $1 == check ) ]] || exit 2
die() { echo "ChatGPT extension: $*" >&2; exit 1; }

check_dir() {
    [[ ! -L "$1" && -d "$1" && -x "$1" &&
       $(stat -f '%u:%g:%Lp' "$1") =~ ^0:(0|80):[0-7]{2,3}[0145]$ ]] ||
        die "Missing or unsafe directory $1"
}

dir="$library/Application Support"
check_dir /
check_dir "$library"
check_dir "$dir"
for part in Google Chrome "External Extensions"; do
    dir="$dir/$part"
    if [[ $1 == install && ! -e "$dir" && ! -L "$dir" ]]; then
        install -d -o root -g wheel -m 0755 "$dir"
    fi
    check_dir "$dir"
done

target="$dir/$extensionId.json"
if [[ -L "$target" || -e "$target" ]]; then
    [[ ! -L "$target" && -f "$target" && $(stat -f '%u:%l' "$target") == 0:1 ]] ||
        die "Unsafe file $target"
fi
if [[ $1 == install ]]; then
    install -C -o root -g wheel -m 0644 "$manifest" "$target"
fi
[[ -f "$target" && ! -L "$target" && $(stat -f '%u:%g:%Lp:%l' "$target") == 0:0:644:1 ]] ||
    die "Missing or unsafe Web Store registration $target"
cmp -s "$manifest" "$target" || die "Incorrect Web Store registration $target"
echo "ChatGPT Web Store registration verified. Check enablement in chrome://extensions."
