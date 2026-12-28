#!/bin/bash
# Run from a reviewed copy, even before Git is available.
set -euo pipefail
die() { printf '%s\n' "$*" >&2; exit 1; }
batch=no
if [[ ${2:-} == --install-approved ]]; then
    batch=yes
    set -- "$1" --install "${@:3}"
fi
[[ $# -ge 2 && $1 =~ ^[0-9a-f]{40}$ && (
    ( $# == 2 && ( $2 == --prepare || $2 == --install ) ) ||
    ( $# == 3 && $2 == --install && $3 == --allow-filevault-off )
) ]] || die "Usage: bash first-boot.sh REVIEWED_COMMIT --prepare | --install | --install-approved [--allow-filevault-off]"
script=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
rev=$1
[[ $(uname -s) == Darwin && $(uname -m) == arm64 && $(id -un) == bcmyers ]] || die "Wrong platform or account"
[[ " $(id -Gn) " == *" admin "* ]] || die "Expected an admin account"
model=$(system_profiler SPHardwareDataType -json | plutil -extract SPHardwareDataType.0.machine_name raw -o - -)
[[ $model == "Mac mini" ]] || die "Expected Mac mini"

cache="$HOME/Library/Caches/mac-mini-bootstrap"
(umask 077; mkdir -p "$cache")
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
cmp "$script" scripts/mac-mini/first-boot.sh || die "Use the script from the same revision"
bash tests/mac-mini/test-provisioning.sh
if [[ $2 == --prepare ]]; then
    if command -v nix >/dev/null || [[ -r $profile ]]; then
        bash scripts/mac-mini/bootstrap.sh --build
    else
        echo "Installers verified. Use --install from a local Terminal for Nix and Homebrew."
    fi
    exit 0
fi
require_admin() {
    [[ $batch == no ]] || /usr/bin/sudo -n -v || die "Authenticate locally with sudo -v and retry"
}
[[ $batch == yes || -t 0 ]] || die "Interactive Terminal required"
if ! command -v nix >/dev/null && [[ ! -r $profile ]]; then
    [[ ! -e /nix && ! -L /nix && ! -e /etc/nix ]] || die "Inspect existing Nix installation"
    bash scripts/mac-mini/provisioning/check-volume.sh "${3:-}"
    if [[ $batch == yes ]]; then
        # Upstream --yes can accept cleanup prompts. Only use on a fresh host.
        volumes=$(diskutil apfs list) || die "Cannot inspect APFS"
        [[ $volumes != *"Nix Store"* ]] || die "Review existing Nix volume"
        for file in /Library/LaunchDaemons/org.nixos.* /etc/*.backup-before-nix; do
            [[ ! -e $file && ! -L $file ]] || die "Inspect previous Nix installation"
        done
        for file in /etc/fstab /etc/synthetic.conf; do
            [[ ! -e $file ]] || [[ -r $file && $(cat "$file") != *nix* ]] || die "Review $file"
        done
        require_admin
    fi
    work=$(mktemp -d)
    bash scripts/mac-mini/provisioning/extract-nix.sh "$cache/$nix_dist.tar.xz" "$work"
    if [[ $batch == yes ]]; then
        NIX_BECOME='/usr/bin/sudo -n' /bin/sh "$work/$nix_dist/install" --daemon --yes --no-channel-add
    else
        /bin/sh "$work/$nix_dist/install" --daemon
    fi
    rm -rf "$work"
fi
bash scripts/mac-mini/bootstrap.sh --build
if [[ ! -x /opt/homebrew/bin/brew ]]; then
    [[ ! -e /opt/homebrew ]] || die "Inspect existing Homebrew directory"
    if [[ $batch == yes ]]; then
        require_admin
        unset SUDO_ASKPASS INTERACTIVE
        NONINTERACTIVE=1 /bin/bash "$cache/$brew_rev.sh"
    else
        /bin/bash "$cache/$brew_rev.sh"
    fi
fi
/opt/homebrew/bin/brew --version
echo "Build complete. Review before separate --apply."
