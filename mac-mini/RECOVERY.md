# Manual recovery and acceptance checklist

**Objective:** a replacement or erased Mac that can be brought online with
under an hour of active setup time. Record elapsed active setup separately
from network downloads, macOS installation and large data restoration. That
is a goal, not a measured baseline or a guarantee.

Use a fresh test machine or recoverable installation to exercise this guide.
Never erase a working machine just to test it. Keep this checklist, the
reviewed repository revision, and non-secret service inventory somewhere
accessible when the mini is offline. Keep recovery codes, keys and credentials
in a separate protected password manager / encrypted offline copy.

## 1. Interactive prerequisites

- [ ] Connect Ethernet, monitor, keyboard, mouse and a UPS; protect modem/router
  too. Verify the battery's runtime and any supported graceful shutdown feature.
- [ ] Complete macOS Setup Assistant, updates and the local admin account. The
  current flake expects the existing public short name `bcmyers`; if different,
  review/change the flake's username first. Choose and record the host name
  privately; confirm it with `scutil --get LocalHostName`, and check `uname -m`
  is `arm64`.
- [ ] Set up FileVault and store its recovery key separately. Enable screen
  lock and firewall. Do not enable automatic login or disable encryption.
- [ ] Install Xcode command-line tools (`xcode-select --install`, follow the
  Apple prompts; verify `xcode-select -p`), then one supported Nix installer
  using the current [nix-darwin prerequisites](https://github.com/nix-darwin/nix-darwin#prerequisites).
  Do not mix installers or reinstall a working daemon. Start a fresh terminal
  and confirm `nix --version`. Install Apple-silicon Homebrew once from
  [its official instructions](https://brew.sh/); verify `/opt/homebrew/bin/brew --version`.
  These privileged installer and setup consent steps are deliberately manual.
- [ ] Restore access to GitHub without writing private keys into the repo.
  Fetch the reviewed final branch/revision of the public dotfiles repo,
  verify its lockfile and run the build then explicit apply in
  [README.md](README.md). Do not run the old Stow install on this host.
- [ ] Run `mac-mini-verify` from a new login. Expected outstanding failures
  until the private access and backup steps below are complete.

## 2. Remote access and authorized applications

- [ ] Install the officially supported Tailscale macOS standalone client
  ([instructions](https://tailscale.com/docs/install/mac)), log into the
  existing tailnet, authorize its system extension, enable its documented CLI
  integration and review device approval, key-expiration and access policy.
  Never expose SSH or VNC directly to the public internet.
- [ ] In Sharing settings enable Remote Login and Screen Sharing only for the
  intended account if needed. Verify authorized SSH keys and host fingerprints;
  restrict the permitted users/network. Confirm connection from a second device.
  Keep an independent way to reach the network for pre-login recovery.
- [ ] Open installed Firefox and ChatGPT, confirm versions and sign in privately.
  Connect this Mac to the authorized Codex/Colette environment. Approve only
  required macOS privacy prompts in System Settings; never script around them.
  Review browser profile and session restoration, extension approvals and
  account MFA one by one. Re-authenticate rather than blindly copying cookies.
- [ ] Sign into Apple Messages and other desired apps only when needed; decide
  their separate data export/recovery plan. Verify session requirements (locked
  vs logged out). Install Xcode and relevant SDKs from Apple when needed; accept
  licensing and restore private signing materials via Apple's supported process.
- [ ] Record the actual versions, launchd service labels, private-data locations,
  dependency order, access requirements and how to verify each enabled service.
  As a new manual configuration repeats, move it into code or add exact
  instructions here. No real secrets or private network identifiers in Git.

## 3. Data, secrets and opt-in backups

Nix recreates configuration, not user data. For every database or persistent
service, choose its data directory, consistency strategy, credential owner,
restore order and acceptance test. Back up application-supported database
dumps or quiesced data, not just live database files. Keep at least one copy
separate from the machine and one independently recoverable key/password.

Restore credentials from a trusted encrypted password manager or offline
recovery bundle to owner-only paths. A future private encrypted SOPS/age
repository can automate suitable file-based secrets; keep its decryption key
independently recoverable, and validate how each app consumes secrets before
deploying. Apple account sessions/Keychain consent may still be manual.
Do not store private paths, secret plaintext, environment tokens or even
encrypted recovery bundles in this public repo; do not put plaintext in the
Nix store. Do not automatically enable any remote backup destination until
its access and scope have been reviewed.

The committed restic wrapper supports local and compatible remote repositories
with credentials supplied by the chosen backend. Set up one on a protected
separate disk or approved offsite target, following the
[restic repository instructions](https://restic.readthedocs.io/en/stable/030_preparing_a_new_repo.html).
For a noninteractive job, use a backend whose authentication is available to
the logged-in account without interactive prompts. Verify the server's
identity before granting access. For example, SFTP requires verified host keys
and an appropriately restricted account; a mounted disk must be available at
the expected location. No destination or backend credentials are committed.

Create the private configuration directory and files without putting values
in shell history (use a local editor or password manager):

```sh
umask 077
mkdir -p "$HOME/.config/mac-mini/backup"
chmod 700 "$HOME/.config/mac-mini/backup"
cd "$HOME/.config/mac-mini/backup"
touch repository password paths
chmod 600 repository password paths
```

- [ ] Write the approved repository locator to `repository`, the repository
  password to `password`, and one approved **absolute literal path per line**
  to `paths`. No comments, globs, blank lines or root filesystem; list only
  files/directories you intend to back up. The wrapper excludes the credentials directory; do not add it to the path list. Verify actual path ownership and consent.
- [ ] For a genuinely new empty repository only, initialize deliberately using
  `restic --repository-file "$HOME/.config/mac-mini/backup/repository" --password-file "$HOME/.config/mac-mini/backup/password" init`.
  For an existing repository do not initialize again; verify credentials and
  snapshots. The wrapper never initializes, forgets or prunes.
- [ ] Run `mac-mini-backup dry-run`, inspect the selected data, then explicitly
  run `mac-mini-backup backup`, `mac-mini-backup check` and
  `mac-mini-backup snapshots`. Set a retention policy separately; review it
  before any pruning.
- [ ] Restore a known snapshot to a new scratch directory, never over live
  data. Example (substitute a reviewed snapshot ID and select the required
  paths):

  ```sh
  restore_dir=$(mktemp -d)
  config="$HOME/.config/mac-mini/backup"
  restic --repository-file "$config/repository" --password-file "$config/password" \
    restore SNAPSHOT_ID --target "$restore_dir"
  ```

  Compare known file hashes, open restored documents, and test importing any
  database dump into a separate instance. A successful repository check alone
  is not a recovery test. Use a small known test snapshot to manage disk space.
- [ ] Only after scope, credentials and restore are verified, opt in to the
  nightly 02:00 local-time launchd backup:

  ```sh
  touch "$HOME/.config/mac-mini/backup/enabled"
  launchctl print "gui/$(id -u)/org.nixos.mac-mini-backup"
  launchctl kickstart "gui/$(id -u)/org.nixos.mac-mini-backup"
  ```

  Wait for the job to finish; `mac-mini-backup status` reports its timestamp
  and exit code and fails when stale (over 36 hours) or unsuccessful. The job
  is inert absent the opt-in file, and does not run without a logged-in user
  session. It records no backup file names or repository secrets in its
  status file. For errors, run the wrapper interactively. Remove the opt-in
  marker to suspend future scheduled runs; an in-flight run is not cancelled.
  Arrange independent freshness/failure monitoring when the machine is live;
  a local check is not an external alert. Review backup destination access,
  capacity and retention periodically.

## 4. Acceptance tests before relying on the mini remotely

- [ ] Run `mac-mini-verify`; investigate each FAIL. Verify firewall, FileVault,
  power restoration and no system sleep. Test `pmset -g custom`; display
  sleep is allowed. Inspect local backup status and check repository health.
- [ ] From another approved device on the tailnet, make an SSH and screen
  sharing connection. Test the authorized Codex device and browser workflow
  while the laptop is offline. Confirm secrets are not stored in Git or Nix.
- [ ] Lock the Mac and test again. Log out separately and record which apps
  and user agents stop; do not assume login-session dependent apps work
  before login. Reboot and verify secure access and service startup.
- [ ] Test recovery with encryption enabled from a fully restarted Mac.
  Based on the actual macOS release and network design, verify the
  supported remote unlock path before depending on it. If it requires an
  independent VPN/network route or physical assistance, document that
  explicitly; do not weaken FileVault or use unattended automatic login.
- [ ] With access to the machine and backup complete, test a controlled
  short UPS outage and recovery (follow the UPS's instructions and don't
  disconnect a running machine's storage abruptly). Verify the router and
  modem, restart, remote connectivity, signed-in apps and backup recovery.
- [ ] Before the hardware return window closes, run representative
  concurrent Codex, browser, Xcode and local-service workloads; inspect
  Activity Monitor memory pressure and swap, not just the number used.
- [ ] Record actual time and results of the clean provisioning and restoration
  drill. Fix gaps, document special permissions and repeat the drill on
  a recoverable environment. Keep a copy of the guide and credentials
  accessible away from the Mac.
