# dotfiles

One [Nix flake](flake.nix) defines two personal Macs, a ThinkPad, a work Mac
and Linux development environments for two architectures. Start with the
target machine. Building a configuration leaves the running system alone.

| Target | Manager | Build on its platform | Setup |
| --- | --- | --- | --- |
| [Mac mini](hosts/mac-mini) | nix-darwin + Home Manager | `just build-mac-mini` | [First boot](mac-mini/docs/RECOVERY.md) · [Phone approval](mac-mini/docs/DEPLOY.md) |
| [Personal MacBook](hosts/personal-mac) | nix-darwin + Home Manager | `just build-personal-mac` | [Migration](docs/install-personal-mac.md) |
| [ThinkPad](hosts/thinkpad) | NixOS + Home Manager | `just build-thinkpad` | [Installation](docs/install-thinkpad.md) · [Recovery](docs/thinkpad-availability.md) |
| [Work Mac](hosts/work-mac) | Home Manager | `just build-work-mac` | [Work Mac](docs/install-work-mac.md) |
| [Work devbox](hosts/work-devbox) | Home Manager | `just build-work-devbox` | [x86_64 and ARM64 Linux](docs/install-work-devbox.md) |

**Edit the mini from the MacBook** with the [VS Code Remote – SSH guide](mac-mini/docs/VSCODE.md).
The [mini operator guide](mac-mini/README.md) covers remote access, Codex,
Grafana, backup and recovery. The two personal Macs use the same account name
but have separate homes in Nix. The mini uses Zsh and per-device SSH signing.
The workstation uses Fish and the personal GPG and SOPS configuration.

## Work on the configuration

Use a reviewed checkout with Nix installed. The bootstrap wrapper enables
flakes even when they have yet to be enabled globally.

```sh
./scripts/nix-flake.sh develop --no-update-lock-file
just                 # list tasks
just check           # scan for secrets and evaluate every host
just format          # format Nix sources
```

[CI](.github/workflows/nix.yml) evaluates the flake across all three platforms.
Apple silicon builds the two Darwin systems, the work Mac home and both VS Code
profiles. Linux builds each devbox home on its own architecture. The ThinkPad
system and its VM tests are evaluated in CI. Run the actual [VM tests](docs/install-thinkpad.md#verify-a-new-revision)
on a Linux builder before installing on hardware.

## Where changes belong

| Change | Location |
| --- | --- |
| Select a machine’s OS, accounts and features | [hosts](hosts) |
| Change shared Nix settings or mini services | [modules/system](modules/system) · [modules/darwin](modules/darwin) |
| Configure a program or package group | [modules/home](modules/home) |
| Compose workstation and headless environments | [profiles/home](profiles/home) |
| Select account identity, SSH or signing policy | [users](users) · [credentials](docs/ssh.md) |
| Package applications, service code or editor extensions | [pkgs](pkgs) |
| Maintain Neovim configuration and public trust files | [files](files) |
| Run checks and operate a machine | [justfile](justfile) · [scripts](scripts) · [tests](tests) · [mini operations](mac-mini) |

## Updates and migration

The [lockfile](flake.lock) pins the shared Nixpkgs, Home Manager and nix-darwin
26.11 inputs, the ThinkPad boot and hardware modules, SOPS and the custom
prompt. For revision-pinned inputs, change the URL in the flake before
refreshing the lock. Keep each host’s `stateVersion` at its original
compatibility level. Rebuild affected targets and review the diff before
switching. Each host guide describes activation separately.

Moving from the old package directories? Follow the [Stow migration guide](docs/migration.md)
before changing a checkout with active links. Personal credentials stay
[encrypted](secrets/README.md). Run `just install-hooks` to enable the
pinned Gitleaks pre-commit check in this clone.
