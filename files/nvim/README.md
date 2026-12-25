# Neovim package updates

[Home Manager](../../modules/home/programs/editor.nix) seeds a writable
`nvim-pack-lock.json` on activation. Neovim can fetch every plugin listed
in that file, even when the startup code never requests it.

The work and personal profiles share [init.lua](init.lua) and
[the common pins](nvim-pack-lock.json). Only the
[personal account](../../users/bcmyers/neovim.nix) adds the Windsurf pin
and appends [its configuration](windsurf.lua). Keep hosted editor
integrations out of the shared files.

To update shared plugins, copy this directory into a temporary Neovim
configuration, run `:lua vim.pack.update()` there, then review and commit
the new pins and matching Lua versions. Update Windsurf in the personal
module and its Lua file separately. Check both profiles with `just check`.
After activation, run [the editor smoke test](../../docs/workstation-checks.md#neovim).
