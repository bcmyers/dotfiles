# Neovim package updates

[Home Manager](../../modules/home/programs/editor.nix) seeds a writable
`nvim-pack-lock.json` on activation. Neovim can fetch every plugin listed
in that file, even when the startup code never requests it.

The work and personal profiles share [init.lua](init.lua) and
[the common pins](nvim-pack-lock.json). Only the
[personal account](../../users/bcmyers/neovim.nix) adds the Windsurf pin
and appends [its configuration](windsurf.lua). Keep hosted editor
integrations out of the shared files.

Follow the [pin update procedure](../../docs/workstation-checks.md#neovim).
Home Manager generates the specs and lockfile together. The loader verifies
the actual Git commits before making plugins available. If a fetch fails,
restore access to the upstream and restart Neovim. Run `just check` and
`just test-darwin` to check both profiles and the offline update fixture.
After activation, run [the editor smoke test](../../docs/workstation-checks.md#neovim).
