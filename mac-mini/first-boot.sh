#!/bin/bash
# Run from a reviewed copy, even before Git is available.
set -euo pipefail
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $# -ge 2 && $1 =~ ^[0-9a-f]{40}$ && (
    ( $# == 2 && ( $2 == --prepare || $2 == --install ) ) ||
    ( $# == 3 && $2 == --install && $3 == --allow-filevault-off )
) ]] || die "Usage: bash first-boot.sh REVIEWED_COMMIT --prepare | --install [--allow-filevault-off]"
script=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
rev=$1
[[ $(uname -s) == Darwin && $(uname -m) == arm64 && $(id -un) == bcmyers ]] || die "Wrong platform or account"
[[ " $(id -Gn) " == *" admin "* ]] || die "Expected an admin account"
model=$(system_profiler SPHardwareDataType -json | plutil -extract SPHardwareDataType.0.machine_name raw -o - -)
[[ $model == "Mac mini" ]] || die "Expected Mac mini"

cache="$HOME/Library/Caches/mac-mini-bootstrap"
mkdir -p -m 700 "$cache"
download() {
    local file="$cache/$1" url="$2" sha="$3"
    if [[ ! -f $file ]]; then
        curl -fLsS --proto '=https' --proto-redir '=https' --retry 3 "$url" -o "$file.part"
        mv "$file.part" "$file"
    fi
    [[ $(shasum -a 256 "$file" | cut -d ' ' -f1) == "$sha" ]] || die "Checksum mismatch: $file"
}
nix_dist=nix-2.36.1-aarch64-darwin
brew_rev=6e00322e1cb8d4a9f048a35857771ab8a3f4eb00
profile=/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
if ! command -v nix >/dev/null && [[ ! -r $profile ]]; then
    download "$nix_dist.tar.xz" "https://releases.nixos.org/nix/nix-2.36.1/$nix_dist.tar.xz" b5f22fcfc7c852758e7a3238ed28e64dd7b492fe0e158502b187950f4aaa8b02
fi
if [[ ! -x /opt/homebrew/bin/brew ]]; then
    download "$brew_rev.sh" "https://raw.githubusercontent.com/Homebrew/install/$brew_rev/install.sh" 1a3e980f037257256f665a6dd3a67091d6f760e62459ea73c1bbd2e454c6530b
fi
if ! xcode-select -p >/dev/null 2>&1; then
    if ! pgrep -f '/Install Command Line Developer Tools.app/Contents/MacOS/' >/dev/null; then
        xcode-select --install
    fi
    die "Complete Apple’s installer locally and rerun."
fi
xcrun --find git
repo="$HOME/dotfiles"
if [[ ! -e $repo ]]; then
    git clone --no-checkout https://github.com/bcmyers/dotfiles.git "$repo"
    git -C "$repo" checkout --detach "$rev"
fi
cd "$repo"
[[ $(git rev-parse --show-toplevel) == "$repo" && $(git rev-parse HEAD) == "$rev" && -z $(git status --porcelain) ]] ||
    die "Review the existing checkout. Expected a clean tree at $rev."
cmp "$script" mac-mini/first-boot.sh || die "Use the script from the same revision"
bash mac-mini/test-scripts.sh
if [[ $2 == --prepare ]]; then
    if command -v nix >/dev/null || [[ -r $profile ]]; then
        bash mac-mini/bootstrap.sh --build
    else
        echo "Installers verified. Use --install from a local Terminal for Nix and Homebrew."
    fi
    exit 0
fi
[[ -t 0 ]] || die "Interactive Terminal required"
if ! command -v nix >/dev/null && [[ ! -r $profile ]]; then
    [[ ! -e /nix && ! -L /nix && ! -e /etc/nix ]] || die "Inspect existing Nix installation"
    bash mac-mini/check-volume.sh "${3:-}"
    work=$(mktemp -d)
    bash mac-mini/extract-nix.sh "$cache/$nix_dist.tar.xz" "$work"
    /bin/sh "$work/$nix_dist/install" --daemon
    rm -rf "$work"
fi
bash mac-mini/bootstrap.sh --build
if [[ ! -x /opt/homebrew/bin/brew ]]; then
    [[ ! -e /opt/homebrew ]] || die "Inspect existing Homebrew directory"
    /bin/bash "$cache/$brew_rev.sh"
fi
/opt/homebrew/bin/brew --version
echo "Build complete. Review before separate --apply."
