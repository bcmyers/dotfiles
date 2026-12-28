# Workstation checks after rebuilding

Nix and Home Manager install the editor, terminal configuration, and ThinkPad
keyboard mapping. Apply the host configuration before these checks. A build
alone does not update the running system or user configuration.

## Caps Lock and tmux

The ThinkPad maps Caps Lock to Control with `services.keyd`. This applies to
physical keyboards in COSMIC, the login screen, and Linux consoles. Firmware
and the early disk recovery prompt are outside this mapping.

After activating or rebooting, check `systemctl is-active keyd`, then test
Caps Lock+A in a terminal. The tmux prefix is **Ctrl+A**, so Caps Lock+A should
work as the prefix too. Follow it with `c` to create a tmux window.

Home Manager already owns tmux: the prefix is Ctrl+A, mouse support is on,
and the terminal type is `tmux-256color`. In a new tmux session, inspect them:

```sh
tmux show-option -g prefix
tmux show-option -g mouse
tmux show-option -g default-terminal
```

An existing tmux server may retain its previous configuration; finish its
sessions or reload the installed configuration when convenient.

## Neovim

After applying Home Manager, run this from the repository:

```sh
just test-nvim
```

This starts the installed Neovim configuration without opening a window,
checks for startup errors, waits for all configured syntax parsers, parses a
Lua buffer, and checks that completion uses its portable Lua matcher. The
first run requires internet access to download plugins and parsers.

Update shared plugin commits in [the tracked lockfile](../files/nvim/nvim-pack-lock.json)
and personal additions in [the account module](../users/bcmyers/neovim.nix).
Home Manager generates the complete plugin list and a writable lockfile from
those pins. [The loader](../files/nvim/plugins.lua) synchronizes cached
checkouts before loading any plugin, including after a rollback.

The pinned Tree-sitter plugin uses `require("nvim-treesitter").install`;
the removed `ensure_installed` function caused the initial startup error.
Blink uses its Lua matcher so a fresh install does not depend on downloading
or compiling a separate native fuzzy-matching library.
