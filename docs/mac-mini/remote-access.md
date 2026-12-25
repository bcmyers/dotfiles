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

[Prepare and activate the pinned configuration](recovery.md) locally.
Inspect existing sharing services and packet filter (PF) rules first.
Keep Remote Management and Remote Login off. Keep a working Tailscale
SSH session open during migration. Activation can interrupt Screen Sharing.

1. The launchd guard updates a dedicated PF anchor at startup and every
   minute. It keeps the application firewall enabled. On its first run
   after boot, it requests a block on Screen Sharing before waiting for
   the Nix store. PF blocks inbound TCP 22, TCP/UDP 3283,
   TCP 5900 and UDP 5900–5902 outside loopback by default.
2. For Screen Sharing only, PF allows TCP 5900 and UDP 5900–5902 through
   the mini's verified Tailscale tunnel to its own Tailscale addresses.
   The guard derives exact peer addresses from untagged, unexpired devices
   belonging to the same owner, excluding shared nodes. If it cannot
   verify the tunnel and peers, it installs only the default blocks.
   Tailnet permissions still apply. LAN connections remain blocked.
3. Once the rules are verified, the guard removes the old Tailscale Serve
   TCP 5900 forward to `127.0.0.1:5900`. The proxy hid the viewer's address
   from the mini's media streams. The guard stops for review if Funnel is
   enabled or the route differs. It checks that other routes, including
   the [iPhone approval service](deploy.md) on HTTPS 443, stay unchanged.
4. Only after verifying PF, the listener and the local account restriction
   does the guard allow `screensharingd` in the application firewall. Failed
   enforcement restores its block. PF enforces the network boundary. The
   app permission persists across reboots, so verify protection at startup
   separately and keep the mini on a trusted LAN. A missing or disabled PF
   can leave a gap until the guard runs.

Activation narrows the standard Screen Sharing service access group from
all administrators to the explicit primary account. Unexpected membership
stops setup for review. This never changes who is a Mac administrator.
The Tailscale daemon handles authenticated SSH separately from macOS SSH.

## After enrollment on a replacement

1. Follow [the enrollment instructions](recovery.md#tailscale-before-desktop-login).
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
bash scripts/mac-mini/remote/enable-remote.sh --approved "$label"
```

The setup checks the effective SSH rules for personal source devices
and the expected account and root mappings. Changes in the admin console
can change who can log in later. SSH preferences persist in the enrolled
daemon's state. After enrollment, allow up to a minute for the guard to
refresh or run `mac-mini-admin restart-guard`. Review any policy mismatch
before proceeding.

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

A [Codex watchdog](codex.md) checks the private app server before and after desktop login. It leaves an existing server in place. Pause recovery for planned downtime.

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
[admin helper](admin.md) has four narrowly scoped sudo permissions.

From the clean checkout on an already provisioned machine, set `rev` to
the reviewed commit and `label` to the approved hostname. These commands check
the selected generation and repeat an authorized setup without prompts.

```sh
bash scripts/mac-mini/bootstrap.sh --ensure-approved "$label" "$rev" </dev/null &&
  bash scripts/mac-mini/remote/enable-remote.sh --approved "$label" </dev/null
```

If the built output is already active and selected, no system switch runs.
An unchanged remote setup needs no sudo. For a strictly read-only remote
check run `bash scripts/mac-mini/remote/remote-status.sh "$label"`. This reports the most
recent guard result. Use `mac-mini-admin check` for a live PF inspection without a password.
The first install, a different system generation or a settings repair can
still require local admin authentication. Missing authorization fails closed.
After a partial activation use the explicit `--apply-approved` flow instead
of assuming that a matching profile proves every activation step finished.

## Prove both recovery paths

1. From an authorized device on cellular or an outside network, check the
   mini appears online in Tailscale. Use its private address if the short
   name fails. Use `tailscale ssh` to verify host identity. For a separate
   SSH app, verify its first host fingerprint independently. The macOS
   Remote Login host keys differ from the Tailscale server keys.
2. Connect as the normal local user and run `id -un`, then separately as
   root and run `id -u` (expect 0). Exit both. Native macOS privacy
   protections still apply. An SSH shell cannot restore the desktop session.
3. Connect to the mini's private name or address on TCP 5900 with Standard
   Screen Sharing. Sign in as the primary Mac user and verify keyboard and
   pointer input. A local handshake alone cannot prove remote access.
4. Disconnect and reconnect from a supported Mac using **High Performance**
   and **one virtual display**. [Apple requires UDP 5900–5902 in both directions](https://support.apple.com/guide/mac-help/screen-sharing-type-options-on-mac-mchl1883115d/27/mac/27).
   Verify a responsive desktop and one virtual display. If media times out,
   check that the mini sees the viewer's Tailscale address and review both
   Macs' firewall and tailnet rules. Leave router ports closed.
5. From a separate LAN device with Tailscale disconnected, verify direct
   TCP 22 and 5900 on the mini's LAN addresses are closed or filtered.
   Check both address families. Traffic from the mini to itself uses
   loopback. Disable sharing and investigate if direct LAN access works.
6. With someone present and separate approval, test lock, logout and then
   a restart. Repeat SSH, Standard Screen Sharing and negative LAN tests
   **before local login**. After remote login, verify that ChatGPT opens
   and the phone can resume the thread.
7. Test real power restoration separately with working backups and a safe
   outage procedure. No service on the mini can recover a failed boot,
   disconnected router, lost power or an expired Tailscale identity by itself.

## Roll back to the previous Standard-only setup

1. Keep Tailscale SSH available. [Restore the previous generation](README.md#activation-and-rollback)
   with the original proxy-only guard. Run `mac-mini-admin restart-guard` and confirm
   `sudo /run/current-system/sw/bin/mac-mini-access guard` succeeds.
2. Inspect `sudo /run/current-system/sw/bin/tailscale --socket=/var/run/tailscaled.socket serve status`.
   A rollback does not restore the removed forward. If TCP 5900 is absent
   and Funnel is off, restore just the legacy route.

   ```sh
   sudo /run/current-system/sw/bin/tailscale --socket=/var/run/tailscaled.socket \
     serve --bg --yes --tcp=5900 tcp://127.0.0.1:5900
   ```

3. Confirm the other Serve routes are unchanged. Run `mac-mini-admin check`,
   test Standard Screen Sharing and confirm the paired phone's approval
   page still opens. Never reset Serve to repair one route.

## Disable access from the local console

Turn off Screen Sharing in System Settings first. To disable Tailscale SSH,
run the following locally. Never disable the only working remote path while away.

```sh
sudo /run/current-system/sw/bin/tailscale --socket=/var/run/tailscaled.socket set --ssh=false
```

A Nix rollback does not clear daemon preferences, macOS sharing consent,
machine identity, firewall state or key-expiry changes. If retiring the
guard, first turn sharing off, switch to a generation without the job
and verify the job is unloaded. A subsequent controlled restart clears
the transient PF rules and reference. Keep the application firewall on.
