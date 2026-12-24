# NixOS guest

This directory is reserved for the ARM64 guest module in the root flake.
The macOS host remains in `mac-mini/`. The guest has no active configuration
yet. Generate its own SSH and age identities when provisioning the VM.
Only encrypted deployment configuration and public recipients belong in the
private infrastructure repository. Keep machine credentials outside both
Git and the Nix store.
