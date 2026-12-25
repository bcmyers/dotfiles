# Move from Stow to Home Manager

If your machine already uses a Nix profile, use its [host guide](../README.md)
directly. The mini has never needed a Stow step.

## Before switching a linked checkout

1. Keep the old checkout at its current revision until you have inventoried
   its links. A branch switch can remove their targets. Build the new profile
   in a separate clone or Git worktree first.
2. Save local edits, private files, keys and the output of `git status`.
   Check links to the old tree under `~/.config`, `~/.local/bin`, `~/.gnupg`
   and the home directory itself. A symlinked directory can contain a mix
   of personal files and repository files.
3. In the **old** checkout, run `stow --simulate --verbose --delete --target "$HOME" PACKAGE`
   for each package you actually linked. Review the proposed removals,
   then repeat without `--simulate` only for the confirmed packages.
   Leave unrelated links and real files alone.
4. Follow the target's activation guide. Inspect Home Manager backups and
   verify a fresh login, Git identity, SSH and editor before retiring the old
   checkout. Restore missing personal settings through the appropriate module.
   Keep the old revision available for rollback.

## Ownership after migration

| Previous files or commands | Owner now |
| --- | --- |
| Bash, Fish, readline, Git, tmux and Neovim | [Home Manager programs](../modules/home/programs) and [editor files](../files/nvim) |
| Alacritty and graphical apps | [Host-selected applications](../modules/home/apps) |
| Personal GPG, SSH, AWS and credential helpers | [Personal workstation account](../users/bcmyers) |
| Language tools, build dependencies and infrastructure CLIs | [Package groups](../modules/home/packages) selected by [profiles](../profiles/home) |
| Shell, signing and developer tools on the mini | [Dedicated mini home](../hosts/mac-mini/home.nix) |
| Updates, garbage collection and switching | [Flake tasks](../justfile) and per-host Nix settings |
| Old nginx and Certbot files | [Undeployed archive](../archive/web-server) |

The former Ubuntu installer, pyenv hooks, global Yarn package list, Spotify
daemon and ad hoc `~/.local/bin` helpers are retired. Retrieve an old helper
from Git history if you need to port it. The work profiles never receive
personal SOPS credentials. The [mini](../mac-mini/README.md) has its own
bootstrap, backup and deployment procedures.
