# Always-on Mac mini

An Apple-silicon nix-darwin + Home Manager configuration using the root flake.
The three inputs use matching 26.11 release revisions, one Nixpkgs input,
and a committed root flake.lock. The MacBook and ThinkPad retain their
existing Stow-based setup.

## Bootstrap on the new Mac

1. Set up macOS physically, with an existing local administrator account. The
   example expects the same `bcmyers` short username as the root dotfiles. If the
   new account has a different short name, change the flake's `username` first.
   Confirm the intended host with `scutil --get LocalHostName` and `uname -m`.
2. Install Nix following the current
   [nix-darwin installation guide](https://github.com/nix-darwin/nix-darwin#prerequisites).
   Choose one supported installer; don't mix daemon installations.
3. Clone this repository and enter the repository root:

   ```sh
   git clone https://github.com/bcmyers/dotfiles.git
   cd dotfiles
   ```

   Use the reviewed branch until merged. The root lockfile is committed.
   Check the configuration as the non-root user before activation:

   ```sh
   nix --extra-experimental-features "nix-command flakes" flake check --no-build --no-update-lock-file
   nix --extra-experimental-features "nix-command flakes" build --no-update-lock-file .#darwinConfigurations.mac-mini.system
   ```

   The pins identify immutable Git revisions; the lockfile records their
   content hashes. The build is a non-activating test, and may download
   dependencies. It does not change system settings. Run this on the new Mac;
   evaluation on a Linux host is not proof that the macOS system builds or boots.
4. Review the build and confirm you are on the new Mac, not the laptop. From
   the repository root, activate the exact system you built:

   ```sh
   sudo ./result/sw/bin/darwin-rebuild switch --flake .#mac-mini
   ```

   Subsequent changes: run the build, inspect the diff, then
   `sudo darwin-rebuild switch --flake .#mac-mini`. Keep the previous system
   generation until recovery tests pass. Use `darwin-rebuild --list-generations`
   and `sudo darwin-rebuild --rollback switch` if a later activation fails.
   Nix rollback does not undo every macOS preference or restore application data.

## Manual provisioning (intentionally outside Nix)

- Connect Ethernet and a UPS; protect the router and modem too if practical.
- Verify automatic restart after a power outage and no computer sleep with
  `pmset -g custom`. Display sleep is allowed independently.
- Keep FileVault, firewall and screen lock enabled. Provide recovery credentials
  privately. Do not enable automatic login or expose SSH/VNC to the internet.
- Install and authorize Tailscale through its supported macOS client; review
  access rules and login expiration. Enable Remote Login and Screen Sharing
  only for the intended account and network. Test from a second device.
  Prefer a reachable independent network path for recovery before user login.
- Install ChatGPT/Codex and the supported browser from their official sources.
  Sign in privately. Review each OS permission prompt individually; grant
  only necessary permissions. Install Xcode/SDKs and accept licensing/signing
  prompts manually as needed. No tokens or cookies in Git or the Nix store.
- Arrange encrypted backups of application data, local databases, and important
  documents separately; test restoration, not only backup creation.
- Verify after screen lock, logout, reboot, and a controlled simulated short
  outage. Check Tailscale reachability, the desktop connection, signed-in
  browser and user-session-dependent apps. If FileVault blocks access before
  login, verify supported recovery on the actual macOS version; never disable
  encryption to work around it.
- Before the return window closes, run the real concurrent Codex/Xcode and
  local-service workload and check Activity Monitor memory pressure and swap.

## Next increments

Use per-project devShells for Rust, Go, Node, containers and build tools rather
than installing every runtime globally. Once the base is verified, add
independent launchd modules for real services with least-privilege users,
local-only listeners where possible, logs and explicit data backup/restore.
A pinned package set alone does not pin Apple applications or their data:
document application versions and review updates separately.

Never commit credentials, session data, personal documents, private network
addresses or secret-bearing machine configuration to this public repository.
