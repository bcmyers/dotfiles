# Manual recovery and acceptance checklist

Allow time for macOS installation, downloads and data restoration. Track
hands-on setup time separately against the one-hour target.

Use a fresh test machine or recoverable installation to exercise this guide.
Never erase a working machine just to test it. Keep this checklist, the
reviewed repository revision, and non-secret service inventory somewhere
accessible when the mini is offline. Keep recovery codes, keys and credentials
in a separate protected password manager / encrypted offline copy.

## 1. First boot

After Setup Assistant, install ChatGPT, sign in and connect Codex on the
mini. The public repository needs no GitHub login for preparation. Choose
the full commit ID of the reviewed release, inspect its installer pins and
flake lock, and substitute that ID below. Use an absolute path for the
downloaded script.

```sh
rev=REVIEWED_40_CHARACTER_COMMIT
stage=$(mktemp -d)
curl -fsSL "https://raw.githubusercontent.com/bcmyers/dotfiles/$rev/scripts/mac-mini/first-boot.sh" -o "$stage/first-boot.sh" &&
  bash "$stage/first-boot.sh" "$rev" --prepare
```

Preparation checks the account and hardware, caches checksum-verified
upstream Nix 2.36.1 and Homebrew installers when missing, and requests
Apple Command Line Tools with `xcode-select --install`. Approve Apple's
Install and license prompts locally if acceptable, then repeat preparation.
It clones the public repository into an absent `~/dotfiles`, checks out the
reviewed revision detached, compares the script, runs offline tests and
builds if Nix is available. It leaves existing checkouts in place. Inspect
any mismatch before switching revisions. A Git stub in /usr/bin alone is
insufficient. A macOS update requiring restart is a separate decision.

For an existing checkout, fetch the reviewed commit and verify its ID.
Keep any local changes intact for review.

```sh
rev=REVIEWED_40_CHARACTER_COMMIT
cd "$HOME/dotfiles" &&
  test -z "$(git status --porcelain)" &&
  git fetch origin "$rev" &&
  test "$(git rev-parse FETCH_HEAD)" = "$rev" &&
  git switch --detach "$rev"
```

**Unattended startup option** — keep automatic login off. Use the
following command only when leaving FileVault off is explicitly approved.
Protect physical access. Without FileVault, the startup volume lacks
the additional user-password protection and the pinned installer creates
the Nix Store without separate APFS password protection. Never put secrets
in the store. The flag below acknowledges this only for a new Nix volume.
It never disables encryption, changes login settings or accepts unknown
FileVault state. Omit it on a FileVault-enabled Mac. If enabling FileVault
later, separately verify protection for the existing Nix volume and plan
how to unlock the Mac before any system daemon can start.

Keep ChatGPT open and enter administrator credentials only at trusted
local prompts. Run this in an interactive Terminal on the mini, using
the same reviewed revision as above.

```sh
cd "$HOME/dotfiles" &&
  bash scripts/mac-mini/first-boot.sh "$rev" --install --allow-filevault-off
```

Review the Nix daemon, APFS volume, build users and shell changes,
then Homebrew’s /opt/homebrew installation prompts. The script invokes the extracted Nix installer with
`--daemon`, runs `bash scripts/mac-mini/bootstrap.sh --build` before Homebrew and
stops without activating. Inspect partial installs before retrying. The
installer pins cover initial downloads only. Homebrew packages can change.
The build checks the Tailscale binaries and the system LaunchDaemon's
label, RunAtLoad and KeepAlive settings. Inspect existing VPN clients
before proceeding. Activation enables the macOS application firewall and installs the [remote access protections](remote-access.md#before-switching), a system service and a scoped
ts.net resolver. It can interrupt an existing connection on subsequent
switches. Stay at the Mac, separately approve activation and confirm
the actual local hostname and sudo prompt in Terminal.

```sh
cd "$HOME/dotfiles" &&
  bash scripts/mac-mini/bootstrap.sh --apply "$(scutil --get LocalHostName)"
/bin/zsh -lic 'mac-mini-verify'
```

Keep [ChatGPT and its bundled Codex CLI](codex.md#updates-and-running-versions)
on the built-in update channel so Homebrew never replaces the live
connection. Do not log out or restart during remote provisioning. Treat
security changes, remote access, cloud credentials and backups as separate
decisions.

### Interrupted Nix installation

If the installer stops after creating the volume, leave it in place.
Check the last error, `ls -ld /nix/store/*-nix-2.36.1`, the default profile
and the daemon. A restrictive umask can prevent the build user from
reading the extracted packages. The extraction helper sets umask 022
inside a private staging directory. For a partial installation, compare
the affected paths with the checksum-verified archive before repairing
any permissions. Never change permissions across the entire store.
Once the daemon works, rerun preparation and then the install command
to finish missing prerequisites.

### Provisioning after explicit approval

To skip routine installer questions on a fresh machine, first review the
pinned Nix daemon installation (APFS store, users, shell profiles and
system daemon) and Homebrew prefix. Authorize the install separately from
activation. Use the reviewed revision from preparation. In a local admin
session, authenticate once when needed. Omit the FileVault flag unless
the unattended startup decision above is approved.

```sh
sudo -v &&
  bash scripts/mac-mini/first-boot.sh "$rev" --install-approved --allow-filevault-off
```

This uses the Nix installer's --yes and --no-channel-add options and
Homebrew's NONINTERACTIVE mode. Keep standard sudo timeouts. If authorization
expires during downloads, authenticate again and repeat after checking for
partial installs. Never supply a password in a script. With both prerequisites
installed the repeat path needs no sudo. A fresh install still needs testing
with the automated options on disposable hardware.

After reviewing the built system, verify the intended hostname independently
and set `host` to that local name. Only after explicit approval to switch,
use the following in the same local session.

```sh
sudo -v &&
  bash scripts/mac-mini/bootstrap.sh --apply-approved "$host" "$rev"
```

This checks the host and revision, repeats the build and uses sudo -n.
Enrollment, privacy prompts, remote login and restart require separate
decisions. Run the login-shell checks above after activation.

### Physical and account checklist

- [ ] Connect Ethernet, monitor, keyboard, mouse and a UPS; protect modem/router
  too. Verify the battery's runtime and any supported graceful shutdown feature.
- [ ] Complete macOS Setup Assistant, updates and the local admin account. The
  current flake expects the existing public short name `bcmyers`; if different,
  review/change the flake's username first. Choose and record the host name
  privately; confirm it with `scutil --get LocalHostName`, and check `uname -m`
  is `arm64`.
- [ ] Verify automatic login is off under Users & Groups. Keep the mini
  physically secure. After sign-in the desktop stays unlocked while idle.
  Anyone with physical access can use the signed-in account. Review the
  firewall and FileVault decision above. Keep any recovery key offline.
- [ ] Complete the first-boot commands above. Verify `xcode-select -p`,
  `nix --version` and `/opt/homebrew/bin/brew --version`. Never mix Nix
  installers. Home Manager owns the mini’s dotfiles.
- [ ] Run `mac-mini-verify` from a new login. Expected outstanding failures
  until the private access and backup steps below are complete.

## 2. Remote access and authorized applications

### Tailscale before desktop login

Use only the [command-line variant](https://tailscale.com/docs/concepts/macos-variants).
The pinned nix-darwin module installs `com.tailscale.tailscaled` in the
system launchd domain. It waits for the Nix store, starts at boot and
restarts on exit. Do not add a GUI client, Homebrew service or second
daemon. Check the job after activation. Only the state line is needed.

```sh
launchctl print system/com.tailscale.tailscaled | grep 'state ='
```

For first enrollment, review tailnet access policy and device approval.
Use the existing tailnet. Run the following only when ready to connect.
Scan the QR code privately on a trusted phone and approve the intended account. Keep the generated state on the
machine. Never put an auth key, sign-in link or daemon state in Git, Nix
or chat. Review the device key expiry before leaving it unattended.

```sh
sudo /run/current-system/sw/bin/tailscale --socket=/var/run/tailscaled.socket up --qr --timeout=10m --accept-dns=false --accept-routes=false
/bin/zsh -lic 'mac-mini-verify --tailscale'
```

Enrollment declines tailnet DNS and advertised routes. A scoped ts.net
resolver remains. For naming, device expiry, personal Tailscale SSH
(including root), private Screen Sharing, verification and rollback,
follow [the remote access runbook](remote-access.md). Do not disconnect
the only working remote path.

### Chrome for Codex

1. After activation, open Google Chrome on the mini and finish any macOS
   prompts. Use the local profile without a Google account or sync. Nix
   supplies [initial preferences](https://support.google.com/chrome/a/answer/187948)
   in `/Library/Google/Google Chrome Initial Preferences` for each new
   Chrome setup on this Mac. Existing profiles stay untouched. Confirm
   the browser is signed out in Chrome since automated checks only read
   the seed. Keep the primary profile on this dedicated Mac for Codex.
   Chrome may display a name such as Work even when the seed says Codex.
2. As the primary user, run `mac-mini-browser set-default` and confirm the
   macOS browser choice if asked. Alternatively choose Google Chrome in
   System Settings → Desktop & Dock → Default web browser. Both HTTP and
   HTTPS must open in Chrome. This consent stays outside system activation.
3. Open About Google Chrome and wait for the updater to finish registering.
   Run `mac-mini-browser check`. The nightly user agent checks the updater
   and the installed and running versions at 03:15 when signed in.
   [Google Updater](https://support.google.com/chrome/answer/95414) downloads
   releases independently of Nix. Chrome can apply pending security updates
   [with all windows closed](https://chromeenterprise.google/policies/update-on-zero-window-enabled/).
   If `mac-mini-browser updates` reports a pending relaunch, finish active work
   and relaunch Chrome. The agent never closes tabs or forces a quit.
4. When migrating from the old manifest, confirm the checks pass and quit
   Firefox. If `brew list --cask --versions firefox` shows the old cask, run
   `HOMEBREW_NO_AUTOREMOVE=1 HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 /opt/homebrew/bin/brew uninstall --cask firefox`.
   Leave the Firefox profile intact. Avoid `--zap` and general cleanup.
5. Nix registers [ChatGPT by OpenAI](https://chromewebstore.google.com/detail/chatgpt/hehggadaopoacecdllhhajmbjkdcmajg)
   using Google's [external extension mechanism](https://developer.chrome.com/docs/extensions/how-to/distribute/install-extensions).
   All users on this mini get the Web Store registration. Chrome downloads
   updates and each profile controls its own permissions. The browser
   check verifies the registration file only. If Chrome was running when
   you deployed, finish active work, quit Chrome fully and reopen it.
   Review the permissions and choose **Enable extension**. If the prompt
   is hidden, check Chrome's menu and `chrome://extensions`. A previous
   removal can suppress automatic installation. In that case, use the
   official store link above to add the extension again.
6. On the mini, open ChatGPT → Settings → Computer Use → Google Chrome.
   Install the required plugin if prompted. Confirm Chrome shows Manage
   and turn on its toggle. In a new Codex chat on this host, try
   `@Chrome open https://example.com and tell me the page title`. See
   [OpenAI's browser extension guide](https://learn.chatgpt.com/docs/chrome-extension).
   Review site permissions individually. Keep personal sign-ins out of Nix.

### Other applications

- [ ] Sign into Apple Messages and other desired apps only when needed; decide
  their separate data export/recovery plan. Verify session requirements (locked
  vs logged out). Install Xcode and relevant SDKs from Apple when needed; accept
  licensing and restore private signing materials via Apple's supported process.
- [ ] Record the actual versions, launchd service labels, private-data locations,
  dependency order, access requirements and how to verify each enabled service.
  As a new manual configuration repeats, move it into code or add exact
  instructions here. No real secrets or private network identifiers in Git.

## 3. Data, secrets and opt-in backups

Restore user data separately from the Nix configuration. For every database or persistent
service, choose its data directory, consistency strategy, credential owner,
restore order and acceptance test. Back up application-supported database
dumps or quiesced data, not just live database files. Keep at least one copy
separate from the machine and one independently recoverable key/password.

Restore credentials from a trusted encrypted password manager or offline
recovery bundle to owner-only paths. See [developer access](developer.md)
for GitHub keys, SSH signing and SOPS recipients. Keep a separate recovery
key and test decryption before using encrypted secrets in any service.
Apple account sessions and Keychain consent may still require sign-in.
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
  files and directories you intend to back up. The wrapper resolves aliases,
  rejects the filesystem root and private configuration, and gives restic
  the validated physical paths. It excludes the credentials directory even
  when backing up the whole home. Check the resolved paths before proceeding.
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
  mac-mini-backup enable-after-restore &&
  launchctl print "gui/$(id -u)/org.nixos.mac-mini-backup" &&
  launchctl kickstart "gui/$(id -u)/org.nixos.mac-mini-backup"
  ```

  This command confirms your manual restore drill. It requires a successful
  manual backup of the same physical paths and destination. Each scheduled
  run also checks the repository identity before sending data. Changing roots,
  redirecting a parent directory, changing repositories or migrating an old
  empty marker requires a fresh backup, restore drill and opt-in. Use absolute
  paths for local repositories. Status checks the current scope locally.

  Wait for the job to finish; `mac-mini-backup status` reports its timestamp
  and exit code and fails when stale (over 36 hours) or unsuccessful. The job
  is inert absent the opt-in file, and does not run without a logged-in user
  session. It records no backup file names or repository secrets in its
  status file. For errors, run the wrapper interactively. Run `mac-mini-backup disable`
  to suspend future scheduled runs; an in-flight run is not cancelled.
  Arrange independent freshness/failure monitoring when the machine is live;
  a local check is not an external alert. Review backup destination access,
  capacity and retention periodically.

## 4. Acceptance tests before relying on the mini remotely

- [ ] Run `mac-mini-verify` as the primary user and investigate each FAIL.
  Check the firewall, FileVault, power restoration and backup status.
  Verify that `pmset -g custom` shows zero for both `sleep` and `displaysleep`.
  Verify that `defaults -currentHost read com.apple.screensaver idleTime`
  returns zero. Check repository health.
- [ ] After sign-in, leave the desktop idle for more than ten minutes and
  ask Codex to read a known page in Chrome without touching the mini.
  The mini disables the idle screen saver, hot corners and display sleep.
  A connected monitor can stay on continuously. Control-Command-Q still
  locks the desktop. After a lock or restart, sign in locally or through
  private Screen Sharing before relying on desktop automation again.
- [ ] From a second authorized device on an outside network, run
  `tailscale ping MINI_TAILSCALE_IP` with the actual private address.
  Test any separately approved remote login or screen sharing method.
  Confirm the desktop workflow and check that secrets stayed out of Git.
- [ ] With explicit approval and someone present, test lock, logout and
  finally a controlled restart. Leave the mini at the login window.
  Repeat the offsite ping before anyone signs in, then test the authorized
  access method. Record network reachability and actual desktop recovery
  separately. Sign in and verify ChatGPT, backup agent and power settings.
  A successful local check alone does not pass this test.
- [ ] If FileVault is enabled later, test remote unlock separately.
  Tailscale on this Mac cannot provide a route to its own unlock screen.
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

For authenticated installation and passwordless maintenance of the selected system, see [delegated administration](admin.md).

### Phone approval after recovery

After recovering the initial generation and private remote access, follow
[the pairing and deployment procedure](deploy.md). Pairing is specific to
this installation and phone. A checkout alone cannot restore this trust.
Keep an independent Mac administrator recovery method available. Verify
one reviewed change from the phone before leaving the mini unattended.
