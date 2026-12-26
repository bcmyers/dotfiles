# Install Home Manager on a work devbox

These targets manage only root's files and Nix profile under `/root` on
`x86_64-linux` and `aarch64-linux` devboxes. The Nix package manager must
already work as root. They do not install or configure Nix, use NixOS, modify
`/etc`, manage services, or change the login shell.

Start the SSH connection from the Nix-managed Alacritty configuration on a Mac
or the ThinkPad. Alacritty allows OSC 52 clipboard writes but deliberately
blocks remote clipboard reads.

Stop if `id -u` is not `0`, `HOME` is not `/root`, or `uname -m` is neither
`x86_64` nor `aarch64`/`arm64`.

## 1. Verify the existing Nix installation

```console
id -u
printf '%s\n' "$HOME"
uname -sm
nix --version
git --version
nix --extra-experimental-features 'nix-command flakes' flake metadata \
  'github:NixOS/nixpkgs/nixos-26.11'
```

## 2. Check out exactly one reviewed Git revision

Choose the full 40-character commit SHA that was reviewed and approved. Do not
bootstrap root from a branch name: a branch can move between the build and the
activation. Clone the repository, detach the checkout at it, and verify that
Git resolved the exact value you supplied:

```console
(
  set -eu
  revision='<full 40-character reviewed commit SHA>'
  [[ $revision =~ ^[0-9a-f]{40}$ ]]
  mkdir -p /root/lib
  git clone --no-checkout https://github.com/bcmyers/dotfiles.git /root/lib/dotfiles
  cd /root/lib/dotfiles
  git switch --detach "$revision"
  test "$(git rev-parse HEAD)" = "$revision"
)
```

## 3. Build and activate that same checkout

Run `./scripts/work-devbox/switch.sh --build-only` to exercise the Home
Manager selector without activating. For first activation use the reviewed
SHA again. No global Home Manager installation is needed.

```bash
cd /root/lib/dotfiles && ./scripts/work-devbox/switch.sh '<full reviewed commit SHA>'
```

The script checks Linux, the architecture, the root account, `/root` and a
clean detached checkout. It builds and switches from the same immutable Git
revision. Inspect any `.home-manager-backup` files before removing them.

## 4. Update to another reviewed revision

The first activation supplies Just. Run this from the existing checkout.

```bash
cd /root/lib/dotfiles && just update-work-devbox '<new full reviewed commit SHA>'
```

The update fetches the exact SHA, verifies the detached checkout and runs
the reviewed switch script. A failed fetch, check or build stops activation.
Use `just switch-work-devbox` with the full SHA for an already detached checkout.

## 5. Shell behavior

Home Manager installs and configures Fish but deliberately leaves root's login
shell and Bash startup files under devbox management. Start the managed shell
explicitly with `/root/.nix-profile/bin/fish`. If the devbox platform has an
approved startup hook, that hook may launch Fish separately; do not change
`/etc/passwd` merely to activate this profile.

The managed Fish startup never deletes universal or global `fish_user_paths`.
That preserves paths installed by the devbox platform and work tooling.

## 6. Verify the boundary

Start or attach to tmux with `tmux new -As main`, then run these checks inside
that session:

```console
type -a fish fzf prompt nvim tmux
git config --global user.email
git config --global commit.gpgsign
printf '%s\n' "${SSH_AUTH_SOCK-}"
tmux show -s set-clipboard
tmux info | grep 'Ms:'
```

The Git email should be `brianmyers@openai.com`; commit signing should be
unset. Home Manager does not start a GPG SSH agent or replace `SSH_AUTH_SOCK`,
and it does not manage `~/.aws/config`. The deliberately narrow devbox profile
also omits GPG, Password Store, SOPS, age, AWS, cloud deployment tools, and
workstation network-administration tools.

Alacritty, desktop fonts, Wayland clipboard utilities, Caffeine, and Thaw are
intentionally absent. Run Neovim inside tmux on a devbox. Tmux uses its native
OSC 52 support to send copied text through SSH to the attached terminal; it
does not use a platform-specific clipboard helper or read `SSH_TTY` directly.
`set-clipboard` should report `external`, and `Ms` must not report `[missing]`.
Use Command-V on macOS or Control-Shift-V on Linux to paste local clipboard
contents into a remote terminal instead of allowing remote clipboard reads.

Never copy the personal age identity, GPG private keys, Password Store data,
or `secrets/personal.yaml` access to a work devbox.

## 7. Recover or roll back

Home Manager activation is not transactional after its preflight checks. If an
activation exits nonzero, read the final failed activation phase, correct that
specific problem, and rerun the same reviewed checkout before starting a new
shell.

List retained standalone Home Manager generations:

```console
home-manager generations
```

Each entry includes an immutable generation path. To restore one, run its
activation program directly:

```console
previous_generation='/nix/store/...-home-manager-generation'
"$previous_generation/activate"
```

To return the source checkout as well, detach it at the previously reviewed
commit, verify it is clean, build it, and use the guarded switch script. Restore
an individual pre-Home-Manager file from its `.home-manager-backup` copy only
after verifying that Home Manager no longer owns the destination.
