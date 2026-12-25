# dotfiles

This repository contains the [Mac mini configuration](mac-mini/README.md)
and standalone GNU Stow packages for Apple silicon Macs and Linux.

## Mac mini

The [root flake](flake.nix) and [lockfile](flake.lock) pin nix-darwin,
Home Manager, the system packages and the development shell. Run these
commands from the repository root on an Apple silicon Mac with Nix.

| Task | Command or guide |
| --- | --- |
| Enter the development shell | `nix develop --no-update-lock-file` |
| Check a clean commit without activating it | `bash mac-mini/ci.sh` |
| Build on the target mini | `./mac-mini/bootstrap.sh --build` |
| Prepare a replacement Mac | [First boot and recovery](mac-mini/docs/RECOVERY.md) |
| Set up credentials and direnv | [Developer access](mac-mini/docs/DEVELOPER.md) |
| Edit on the mini from a MacBook | [VS Code over SSH](mac-mini/docs/VSCODE.md) |
| Activate a reviewed commit | [iPhone approval](mac-mini/docs/DEPLOY.md) |

## Stow packages

The [justfile](justfile) selects platform packages for Linux or Apple
silicon macOS, then installs the shared dotfiles. Review the recipe before
running `just install`. The mini uses Home Manager for its home directory,
so skip Stow there. The separate [Linux installer](install.sh) also installs
system packages and development tools.
