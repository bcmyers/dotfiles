# dotfiles

The [Mac mini](mac-mini/README.md) uses the root [flake](flake.nix) and
[lockfile](flake.lock) for nix-darwin, Home Manager and its development shell.
The other machines keep their existing configurations.

On Apple silicon with Nix and flakes enabled, run `nix develop` to enter the
pinned shell. Run `bash mac-mini/ci.sh` from a clean commit to build and test
without activation. See [developer access](mac-mini/DEVELOPER.md) for the
trusted workspace and per-machine credentials, [recovery](mac-mini/RECOVERY.md)
for replacement hardware and [phone approval](mac-mini/DEPLOY.md) for releases.
