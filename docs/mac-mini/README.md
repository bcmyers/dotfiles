# Mac mini

The [root flake](../../flake.nix) builds `darwinConfigurations.mac-mini`
for Apple silicon. [The host module](../../hosts/mac-mini/default.nix) defines the host and imports
the service modules. [home.nix](../../hosts/mac-mini/home.nix) configures the primary user's
shell, Git, SSH and developer tools.

## Start here

Run commands from the repository root. A new Mac needs the
[first-boot checklist](recovery.md) before it can build the system.
Keep the deployment checkout outside `~/dev/`, where direnv automatically
runs `.envrc` files on entry.

| Task | Guide |
| --- | --- |
| Prepare replacement hardware, restore data or configure backups | [Recovery](recovery.md) |
| Set up signing, GitHub, SOPS and the Nix shell | [Developer access](developer.md) |
| Edit the remote checkout from a MacBook | [VS Code profiles](vscode.md) |
| Connect through Tailscale SSH and Screen Sharing | [Remote access](remote-access.md) |
| Approve an exact system revision from the paired iPhone | [Deployment](deploy.md) |
| Check or repair the selected generation | [Delegated administration](admin.md) |
| Check the app server, pause recovery or run a crash drill | [Codex](codex.md) |
| Inspect metrics, logs and traces on the mini or phone | [Observability](observability.md) |

## Build and test

```sh
just test-darwin
./scripts/mac-mini/bootstrap.sh --build
```

The first command runs the same checks as [GitHub Actions](../../.github/workflows/nix.yml)
on a clean Apple silicon checkout. It builds all Mac profiles and runs the mini tests. The second checks the target hardware and account, then prints
the system path for approval. Both commands leave the running system and
lockfile alone. For the offline provisioning tests alone, run
`bash tests/mac-mini/test-provisioning.sh`.

## Activation and rollback

For the first local switch, review [recovery](recovery.md) and run
`./scripts/mac-mini/bootstrap.sh --apply "$(scutil --get LocalHostName)"` on the
mini. Subsequent switches can use the [paired phone](deploy.md).
After activation, run `mac-mini-verify` in a fresh login shell. The check
reports a missing scheduled backup until a destination and restore test
are complete. Test remote access from another device before relying on it.

Keep the previous generation until the new one passes verification.
View system history without an administrator prompt by running
`nix profile history --profile /nix/var/nix/profiles/system`. An administrator
can run `sudo /run/current-system/sw/bin/darwin-rebuild --rollback switch`
to select the preceding generation. Restore application data separately and
recheck macOS preferences, account access and remote connectivity.

## Source layout

| Directory | Contents |
| --- | --- |
| [modules/darwin](../../modules/darwin) | nix-darwin settings, packages, permissions and launchd jobs by feature |
| [pkgs/mac-mini](../../pkgs/mac-mini) | Codex monitor, deployment service, Grafana phone gateway and telemetry code, each with its tests |
| [scripts/mac-mini](../../scripts/mac-mini) | Local commands and helpers for provisioning, Chrome and remote access |
| [pkgs/vscode](../../pkgs/vscode) | Pinned client and server extensions, setup and tests |
| [tests/mac-mini](../../tests/mac-mini) | Build checks, isolated integration tests and opt-in live diagnostics |

## Desktop and data

[Desktop settings](../../modules/darwin/desktop.nix) replace the pinned Dock apps and
clear Dock shortcuts. The wallpaper applies at GUI login. Run
`mac-mini-accessibility` as the primary user without sudo. If macOS blocks
the writes, open System Settings → Accessibility, enable Reduce Motion and
Reduce Transparency, keep the normal pointer size, and disable scroll-to-zoom
and zoom focus tracking.

Run `mac-mini-verify --icloud` to check Desktop and Documents using folder
metadata. To keep them local, turn off **Desktop & Documents Folders** under
System Settings → Apple Account → iCloud → Drive. Let uploads finish first.
Existing files stay in iCloud Drive. Copy the files you want into the local
folders. See [Apple’s folder sync guide](https://support.apple.com/en-us/126628).

The configuration enables the firewall and automatic restart after power
loss. FileVault, automatic login and Apple privacy consents remain separate
decisions. Homebrew installs Chrome, which updates independently. Keep
ChatGPT installed and signed in separately. Follow the
[Chrome extension steps](recovery.md#chrome-for-codex) after setup.

Keep private keys, credentials, session data and backup destinations
outside Git and the Nix store. The scheduled backup runs only after opt-in
while the user is logged in. See [backup and restore](recovery.md#3-data-secrets-and-opt-in-backups).
