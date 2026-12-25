install: remove-ds-store
    #!/usr/bin/env bash

    set -euo pipefail

    platform="$(uname -s)-$(uname -m)"
    case "$platform" in
        Darwin-arm64) packages=(scripts-macos spotifyd-macos gpg-macos-aarch64) ;;
        Linux-*)      packages=(gpg-linux scripts-linux) ;;
        *) echo "Unsupported platform: $platform" >&2; exit 1 ;;
    esac

    mkdir -p ~/.local/bin
    for package in "${packages[@]}"; do
        stow -v --target ~ --no-folding "$package"
    done

    stow -v --target ~ bash
    stow -v --target ~ --no-folding gpg
    stow -v --target ~ nvim
    stow -v --target ~ --no-folding pyenv
    stow -v --target ~ --no-folding scripts
    stow -v --target ~ yarn

    if [[ ! -d $HOME/.nix-profile ]]; then
        stow -v --target ~ alacritty
        stow -v --target ~ bash-without-nix
        stow -v --target ~ git
        stow -v --target ~ tmux
    fi

remove-ds-store:
    find . -name '.DS_Store' -type f -delete
