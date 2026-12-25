#!/bin/bash
# Exercise the legacy installer against a scratch home without applying Stow.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp justfile "$tmp/"
export REPO="$PWD" HOME="$tmp/home" PATH="$tmp:$PATH"
cd "$tmp"
mkdir "$HOME"
cat > ./uname <<'SH'
#!/bin/bash
case "$1" in
    -s) echo "$OS" ;;
    -m) echo "$ARCH" ;;
    *) exit 1 ;;
esac
SH
cat > ./stow <<'SH'
#!/bin/bash
set -eu
package=${!#}
[[ -d "$REPO/$package" && "$3" == "$HOME" ]]
echo "$package" >> packages
SH
chmod +x uname stow
for platform in Darwin-arm64 Linux-x86_64 Darwin-x86_64 FreeBSD-arm64; do
    export OS="${platform%-*}" ARCH="${platform#*-}"
    : > packages
    case "$platform" in
        Darwin-arm64) expected="scripts-macos spotifyd-macos gpg-macos-aarch64" ;;
        Linux-*) expected="gpg-linux scripts-linux" ;;
        *)
            if just --quiet install >output 2>&1; then exit 1; fi
            grep -Fq "Unsupported platform: $platform" output
            [[ ! -s packages ]]
            continue ;;
    esac
    just --quiet install
    [[ $(paste -sd ' ' packages) == "$expected bash gpg nvim pyenv yarn alacritty bash-without-nix git tmux" ]]
done
echo 'Stow platform checks passed.'
