# Private Mac mini recovery

The goal is a Mac that can reach the login window without someone at home.
Automatic login stays off. FileVault must be considered separately. A locked
startup volume prevents the local Tailscale daemon from coming online.
Physical access to a FileVault-off Mac needs protection.

## Before switching

Keep another copy of this guide, the chosen hostname, private Tailscale
address, account recovery method and verified SSH host fingerprints off
the mini. Keep private values out of the public checkout and Nix store.
Use Ethernet if possible. Until a cold boot proves Wi-Fi reconnects without
desktop login, assume it may require local assistance. The router, modem
and mini must all regain power and network access.

[Prepare and activate the pinned configuration](RECOVERY.md) locally.
Inspect existing sharing services and PF rules first. This generation
blocks direct inbound TCP 22 and TCP/UDP 5900 and 3283 on non-loopback
interfaces, including the LAN. A system launchd job checks a dedicated
child of the macOS PF anchor at load and every minute, holds one PF enable
reference and blocks the Screen Sharing server in the application firewall.
It does not replace the main ruleset. Activation can interrupt any existing
desktop connections. Keep Remote Management and Remote Login off.
Activation narrows the standard Screen Sharing service access group from
all administrators to the explicit primary account. Unexpected membership
stops setup for review. This never changes who is a Mac administrator.
The Tailscale daemon handles authenticated SSH separately from macOS SSH.

## After enrollment on a replacement

1. Follow [the enrollment instructions](RECOVERY.md#tailscale-before-desktop-login).
   Enroll as your personal user, with no tag, in the same tailnet. Do not
   transfer device state. Check that the intended name is available before
   reusing it. Choose a lowercase DNS label when prompted.
2. Review the current tailnet's effective SSH rules and who owns each
   authorized device. This setup trusts the existing personal-device
   policy, **including direct root and other local users without an
   additional sign-in check**. Losing an authorized phone can mean losing
   administrative control of this Mac. Protect that account and promptly
   revoke lost devices. No ACL, tag, SSH key or local root password is set
   by these commands.
3. From the checkout as the local admin user, run the following after
   authorizing those settings. The name is a runtime input to keep it
   out of the public repository. Future switches use the new hostname.

```sh
printf 'Chosen DNS label > '
read -r label
bash mac-mini/enable-remote.sh --approved "$label"
```

The check inspects the daemon's current effective rules locally. It
requires personal source devices and the expected account and root mappings.
On a mismatch inspect the tailnet before proceeding. This is a preflight,
not an ongoing replacement for access control. Changes in the admin
console can change who can log in later. A reactivation does not re-enable
access after manual revocation. The SSH and background Serve preferences
persist in the enrolled daemon's state.

4. Leave expiry unchanged. Check the mini's expiry in
   [Tailscale Machines](https://login.tailscale.com/admin/machines) and
   arrange reauthentication before it expires, with local access available.
   Remove or revoke retired hardware after verifying the replacement.
   Never commit an API key.
5. Only after the guard succeeds, use System Settings → General → Sharing
   and turn on **Screen Sharing**. Leave **Remote Login** and **Remote
   Management** off. The service access list is preconfigured. Verify
   that only the primary account is present, with permission requests
   and legacy VNC password access off. This one-time Apple consent is
   for each new installation, not each restart. Do not open router ports
   or enable Funnel. Verify settings again after OS updates.
6. Run `mac-mini-admin check` and
   `mac-mini-verify`. Confirm the Mac and MagicDNS names agree. In case
   of a collision, review the Machines page before changing a name. A
   separate backup failure is expected until backups are configured.

## Codex over SSH

The mini installs the Codex CLI in the system profile from the locked
Nixpkgs input. ChatGPT can update independently. After switching, log in
over SSH and run `mac-mini-verify` and `codex login status`. Authentication
stays in the user's account. Sign in with `codex login` if needed.

The desktop SSH client checks `~/.local/bin` before the system profile by
default. For a mini that used the old manual link, run this once as the
primary user **after** the switch. It leaves other installations untouched.

```sh
link="$HOME/.local/bin/codex"
if [ -x /run/current-system/sw/bin/codex ] &&
   [ "$(readlink "$link")" = /Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex ]; then
    unlink "$link"
fi
```

Reconnect from **Settings → Connections → SSH** and check that the mini's
chats load. An existing app server can keep its previous version until
it restarts. Finish any active work before restarting it.

## Repeat runs without a password

The standard boot path needs no interactive shell. Power restoration, the
Tailscale daemon and the firewall guard operate before desktop login.
ChatGPT launches only after the user signs in. No local password or deploy key is provisioned. The
[admin helper](ADMIN.md) has four narrowly scoped sudo permissions.

From the clean checkout on an already provisioned machine, set `rev` to
the reviewed commit and `label` to the approved hostname. To check the
selected generation and repeat an already authorized setup without prompts:

```sh
bash mac-mini/bootstrap.sh --ensure-approved "$label" "$rev" </dev/null &&
  bash mac-mini/enable-remote.sh --approved "$label" </dev/null
```

If the built output is already active and selected, no system switch runs.
An unchanged remote setup needs no sudo. For a strictly read-only remote
check run `bash mac-mini/remote-status.sh "$label"`. This reports the most
recent guard result. Use `mac-mini-admin check` for a live PF inspection without a password.
The first install, a different system generation or a settings repair can
still require local admin authentication. Missing authorization fails closed.
After a partial activation use the explicit `--apply-approved` flow instead
of assuming that a matching profile proves every activation step finished.

## Prove both recovery paths

- From an authorized device on cellular or an outside network, first
  check the mini appears online in Tailscale. Use its private address if
  the short name fails. From a Tailscale CLI client use `tailscale ssh`
  to verify host identity through Tailscale. For a separate SSH app,
  verify its first host fingerprint independently. The macOS Remote
  Login host keys are different from the Tailscale server keys.
- Connect as the normal local user and run `id -un`, then separately
  as root and run `id -u` (expect 0). Exit both. Native macOS privacy
  protections still apply. An SSH shell cannot restore the desktop session.
- Use a Mac's Screen Sharing app or an iPhone client with Mac account
  authentication. Connect to the private name or address on TCP 5900
  using standard screen sharing. Sign in as the local Mac user. The
  Tailscale Serve TCP proxy dials 127.0.0.1:5900 on the Mac. A local
  handshake alone cannot prove remote control or keyboard input works.
- From a separate LAN device with Tailscale disconnected, verify direct
  TCP 22 and 5900 on the mini's LAN addresses are closed or filtered.
  Check both address families. A test from the mini to itself uses
  loopback and cannot validate the LAN block. Disable sharing and
  investigate immediately if the direct connection works.
- With someone present and separate approval, test lock, logout and then
  a restart. Stay at the login window. Repeat the private SSH, desktop and
  negative LAN tests **before local login**. Verify that ChatGPT opens
  after remote desktop login and the phone can resume the thread. A
  launch agent requests the installed app in the GUI session only.
- Test real power restoration separately with working backups and a safe
  outage procedure. No service on the mini can recover a failed boot,
  disconnected router, lost power or an expired Tailscale identity by itself.

## Disable access from the local console

Turn off Screen Sharing in System Settings first. Remove only this relay
after checking it still points to the expected backend. Disable SSH with
the following commands. Never disable the only working remote path while away.

```sh
ts=/run/current-system/sw/bin/tailscale
sudo "$ts" --socket=/var/run/tailscaled.socket serve status
sudo "$ts" --socket=/var/run/tailscaled.socket serve --tcp=5900 off
sudo "$ts" --socket=/var/run/tailscaled.socket set --ssh=false
```

A Nix rollback does not clear daemon preferences, macOS sharing consent,
machine identity, firewall state or key-expiry changes. If retiring the
guard, first turn sharing off, switch to a generation without the job
and verify the job is unloaded. A subsequent controlled restart clears
the transient PF rules and reference. Keep the application firewall on.
