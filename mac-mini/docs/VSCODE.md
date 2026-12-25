# VS Code over Tailscale

Use VS Code on the MacBook to edit `/Users/bcmyers/dotfiles` on the mini.
Both machines need Tailscale. The mini already provides
[private SSH](REMOTE-ACCESS.md). Leave macOS Remote Login off.

The two commands below use the [same pinned manifest](../../pkgs/vscode/default.nix)
and root lockfile. Run each as your regular user on the indicated machine.
They use the existing Microsoft VS Code installation and its default profile.
Microsoft supplies a matching server on first connection. The app and server
versions follow the desktop installation.

## MacBook

With Nix on Apple silicon, run this from a reviewed checkout. Replace
`HOST` with the mini’s MagicDNS name.

```sh
nix run .#vscode-macbook -- --open HOST
```

Without a local checkout, substitute the full reviewed commit ID in
`nix run github:bcmyers/dotfiles/REVISION#vscode-macbook -- --open HOST`.
The launcher finds Visual Studio Code in `/Applications` or `~/Applications`.
It installs Microsoft Remote - SSH, its SSH configuration editor and Remote
Explorer. Omit `--open HOST` to install without opening a window.

If the MacBook has no Nix, install [Remote - SSH](https://marketplace.visualstudio.com/items?itemName=ms-vscode-remote.remote-ssh)
directly. In the Command Palette, choose **Remote-SSH: Connect to Host…**,
enter `bcmyers@HOST` and choose macOS if prompted. Use **File → Open Folder**
to select `/Users/bcmyers/dotfiles`. This manual fallback uses Marketplace
versions. See [Microsoft’s SSH guide](https://code.visualstudio.com/docs/remote/ssh).

## Mini

After connecting once, use the remote VS Code terminal in the repository.

```sh
nix run .#vscode-mini
nix run .#vscode-mini -- --check
```

Run **Developer: Reload Window** and open `flake.nix`. Nix IDE starts
nixd, with nixfmt configured for formatting. The SSH indicator and
`git rev-parse --show-toplevel` identify the active remote checkout.
Reopen it with **File → Open Recent**.

| Files | Extensions on the mini |
| --- | --- |
| Nix | Nix IDE |
| Shell | ShellCheck and shfmt |
| Python | Pyright and Ruff |
| Configuration | YAML and Even Better TOML |
| Neovim | Lua Language Server |
| Documentation and workflows | markdownlint and GitHub Actions |

## Repeating and updating

Nix verifies the original VSIX archives against the pinned Nixpkgs hashes.
The [VS Code CLI](https://code.visualstudio.com/docs/configure/extensions/extension-marketplace#_install-from-a-vsix)
registers them in the editor. VSIX installs normally have automatic updates
disabled. Review updates to the lockfile and rerun the applicable command.
Use `--check` to report missing or changed versions and `--sync` to replace
different versions of listed extensions. Unlisted extensions stay installed.
Removing an entry from the manifest stops managing it. Uninstall it in VS Code
if desired.

The mini keeps a Nix garbage collection root at `~/.vscode-server/nix-tools`
for nixd, nixfmt, ShellCheck and shfmt. Setup creates remote settings under
`~/.vscode-server/data/Machine/settings.json` only if absent. If existing
settings conflict or include JSON comments, review the suggested keys and
merge them in **Preferences: Open Remote Settings (JSON)**. Run setup again.
The MacBook’s settings and other SSH hosts are unaffected. Reapply after
replacing the server’s data directory or restoring a new machine.
