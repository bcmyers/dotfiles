# Always-on Mac mini

A dedicated Apple-silicon nix-darwin + Home Manager configuration using the
root flake and its committed lockfile. The MacBook and ThinkPad retain their
existing Stow-based setup.

## Repeatable provisioning

Use the first-boot script in [RECOVERY.md](RECOVERY.md) to prepare the
reviewed revision and install prerequisites. Run the following commands
from that clean checkout on the mini after reviewing the activation plan.

```sh
./mac-mini/bootstrap.sh --build
./mac-mini/bootstrap.sh --apply "$(scutil --get LocalHostName)"
```

The first command evaluates and builds without activation; the second repeats
the pinned build, requests an explicit hostname confirmation and activates
using nix-darwin's normal system generation mechanism. It refuses other
hardware, root invocation, the wrong local account or dirty tracked changes.
Neither command changes the flake lockfile. After the first authenticated
switch and remote setup, follow [iPhone deployment approval](DEPLOY.md).
The phone can approve a new published revision while the operator runs
the build and checks the result without a local password prompt.

If activation fails, inspect the error before retrying. Keep the previous
system generation until recovery tests pass. View generations with
`darwin-rebuild --list-generations` and, if appropriate,
`sudo darwin-rebuild --rollback switch`. Rollback does not undo every macOS
preference or restore application data.

## Keep Desktop and Documents local

Nix generates `/etc/mac-mini/local-folders.mobileconfig`. Activation only
places the file. Install it once in the primary user's GUI session on a
fresh Mac, and reinstall if the profile changes. Routine rebuilds leave the
installed profile alone.

1. Let iCloud finish uploading and check that important files are backed up.
   Apple manages both folders together. Existing files stay in iCloud Drive
   when sync is turned off. The new local folders can be empty.
2. In Terminal on the mini, run `open /etc/mac-mini/local-folders.mobileconfig`.
3. Go to System Settings → General → Device Management → Downloaded.
   Double-click **Mac mini – Local Desktop and Documents**. The locally
   generated profile is unsigned. Review the single restriction that disables
   Desktop and Documents sync, then install it for this user. Leave the main
   iCloud Drive switch on.
4. Run `mac-mini-verify --icloud` as the same user without sudo. It checks
   the installed profile, the active restriction and both folders. Copy any
   files you want locally from iCloud Drive. Moving or deleting originals
   can affect other devices.

To remove the restriction, remove the profile in Device Management and
review the Desktop and Documents switch under iCloud → Drive. Switching
Nix generations alone does not remove an installed profile.

See Apple's [profile installation guide](https://support.apple.com/guide/mac-help/configuration-profiles-standardize-settings-mh35561/mac)
and [folder sync guide](https://support.apple.com/en-us/126628).

## What the configuration manages

[desktop.nix](desktop.nix) manages the primary user's desktop, Dock, Finder,
input, screen saver and other preferences. Activation replaces pinned apps
and clears Dock file and folder shortcuts. The wallpaper applies at GUI login.

After deployment, run `mac-mini-accessibility` as the primary user without
sudo to apply the five Accessibility choices. macOS can refuse writes to
`com.apple.universalaccess` from the deployment service. The separate command
reports each failed write and exits nonzero if any fail. If blocked, use
System Settings → Accessibility to enable Reduce Motion and Reduce Transparency,
keep the pointer at normal size, and disable scroll-to-zoom and zoom focus
tracking. The rest of the deployment is independent of this step.

- macOS application firewall enabled and Homebrew available in interactive Zsh.
- Pinned Nixpkgs, Home Manager and nix-darwin; developer tools, power settings
  and the `mac-mini-verify` / `mac-mini-backup` commands.
- Command-line `tailscaled` as a system LaunchDaemon. Enrollment is
  separate. No desktop login is required once macOS boots. FileVault
  unlock, if enabled, must happen first. Neither login nor encryption
  settings are changed. See [REMOTE-ACCESS.md](REMOTE-ACCESS.md) for the
  explicit SSH and desktop setup, direct-port restrictions, GUI app
  launch and pre-login acceptance tests.
- Firefox via nix-darwin's Homebrew manifest. Homebrew
  itself is a one-time prerequisite. ChatGPT stays under its own updater to protect the live session. App versions are not pinned by Nix,
  and vendor apps can update independently. Activation will not intentionally
  upgrade or remove existing Homebrew packages.
- Nightly encrypted restic backups using a launchd **user** agent, inert until
  a repository, credentials and explicit paths have been configured, a restore
  tested, and the user creates the opt-in marker. It runs while that account
  is logged in, not before FileVault unlock, and records a local outcome.
- A read-only local readiness check: `mac-mini-verify`. It checks power,
  security, installed tools and apps, Tailscale connection and local schedule
  status. It is not proof of external reachability, authorized app access,
  repository integrity or a successful restore.

Run the offline scripted behavior tests with
`bash mac-mini/test-scripts.sh`. Native builds and activation passed on the mini. Physical
recovery tests remain pending. See RECOVERY.md for approved automated runs.

## What is not in Git

[RECOVERY.md](RECOVERY.md) is the version-controlled checklist for restoring
machine identity, authorization, real data and service recovery. Never commit
credentials, sessions, private data or network details; never place secrets
in Nix expressions, derivations or the Nix store. Use per-project devShells
for Rust, Go, Node, containers and build tools. Add real services as independent
modules once their data, permissions, start conditions and health checks are
known, rather than creating speculative daemons.

See [delegated administration](ADMIN.md) for the four passwordless operations, testing and revocation.
