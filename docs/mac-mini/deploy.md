# Approve a deployment on an iPhone

The mini builds from the pinned public GitHub repository. The phone reviews
the exact system and authorizes one activation. Routine maintenance still
uses the [four fixed admin operations](admin.md). No GitHub token, password,
private key or tailnet identifier belongs in this checkout.

## Bootstrap on a new mini

1. Follow [recovery](recovery.md), including the first authenticated switch.
   Finish Tailscale enrollment and [remote setup](remote-access.md) first.
   Connect the owner's iPhone to the same tailnet. Tailscale HTTPS must be
   enabled. Issuing a certificate publishes the full MagicDNS hostname in
   [certificate transparency logs](https://tailscale.com/docs/how-to/set-up-https-certificates).
   The service uses private Serve, with no public Funnel or TCP web listener.
2. After verifying the selected device, run the following locally as the
   primary administrator. With multiple iOS devices add the intended
   Tailscale IP after `pair`. The command pins the stable node ID and owner.
   Check for any unexpected HTTPS routes before proceeding.

   ```sh
   sudo /run/current-system/sw/bin/mac-mini-deploy pair
   ```

3. Open the printed HTTPS URL in Safari on the pinned iPhone within 30
   minutes. Choose **Create passkey** and authenticate. Save the URL.
   Registration is separate from deployment approval. If the window closes
   before registration, run the pairing command again. Once registered,
   new pairing requires explicit administrator revocation.
4. Check `mac-mini-deploy status` for paired status. Test a different
   reviewed commit on cellular before relying on offsite operation.

The paired iPhone can also open [Grafana](observability.md#grafana-on-the-paired-iphone)
from the health card. This separate Viewer origin follows the same device
binding. Revoking the pairing also disconnects the dashboard gateway.

## Normal deployment

Use a clean checkout of a reviewed, published commit on the mini. The
operator can run this without sudo.

```sh
./scripts/mac-mini/bootstrap.sh --request
```

The build command retains the tested system until the broker takes over.
For the first upgrade from an older broker, leave the command running
through approval if prompted. The updated broker holds a Nix garbage
collection root through approval and activation, then releases it on
completion, cancellation, expiry or failure. A crashed worker needs the
interrupted-deployment recovery procedure below.

The broker evaluates one published commit at a time while continuing to
serve health checks. `mac-mini-deploy cancel` during evaluation discards
the result. Wait for the evaluation to finish before trying another request.
A change to the paired phone or active system invalidates an in-flight request.

Open the returned private URL in Safari. Review the GitHub changes, full
commit ID and Nix paths against the build. Tap **Approve with Face ID**.
The system runs the switch automatically. To decline, dismiss the prompt
and ask the operator to run `mac-mini-deploy cancel` or let it expire.
There is only one pending request. It expires in 20 minutes. The approval
itself must be consumed within 90 seconds and before the request expires.
Refresh if a daemon reload interrupts the response.

The operator verifies the result locally without a password.

```sh
mac-mini-deploy status
readlink -f /run/current-system
readlink -f /nix/var/nix/profiles/system
cat /run/current-system/darwin-version.json
mac-mini-admin check
```

Both paths must be the reviewed output. Verify the reported revision and
the deployment result. Check services affected by the change. A successful
activation does not establish offsite or cold-boot recovery.

## Trust and recovery

- The HTTP frontend runs as the built-in _www service user behind a
  root-owned Unix socket. The broker checks Tailscale identity, source
  device, host and origin. The local control socket checks the peer UID.
  Only the primary account requests or cancels builds. It cannot enroll a
  phone, issue an approval or choose a privileged script through that socket.
- An unprivileged Nix evaluation with a fresh home independently resolves
  the full commit from GitHub and checks the prebuilt output and its embedded
  revision. GitHub and the Nix cache must be reachable. A local branch move
  after approval cannot change the target. The WebAuthn challenge binds a
  random nonce, revision, host, old and new paths and expiry. The root worker
  consumes authorization once, checks for drift and uses the exact store
  activation program. No shell evaluates the checkout as root.
- WebAuthn requires user verification. iOS controls Face ID and passcode
  fallback. Passkeys may sync, so the independent Tailscale device check
  matters. This protects the deployment path. Existing root access, including
  the approved Tailscale SSH policy, can still administer the Mac directly.
  Approved system code runs as root and can change future approval rules.
  Review changes to the service carefully. Some Apple privacy consents may
  still require the desktop.
- Pairing records and the public key live outside Nix in the root-only
  state file under /private/var/db/mac-mini-deploy. For a lost phone revoke
  the device in Tailscale first. Run `sudo /run/current-system/sw/bin/mac-mini-deploy unpair`
  to forget the key and remove only the managed HTTPS route. Pair again on
  a replacement. Unpair before removing the module or renaming the mini.
- Diagnose with the status command, /var/log/mac-mini-deploy.log and the
  root-only activation.log in the state directory. A failed activation may
  leave the selected profile ahead of the live system. Recover with the
  authenticated switch or rollback described in [the README](README.md).
  For a crash with a stuck ticket or running state, verify the worker has
  stopped and the generation is healthy. Then use
  `sudo /run/current-system/sw/bin/mac-mini-deploy clear-interrupted`.
  A new approval is required. Never replay a ticket manually.
