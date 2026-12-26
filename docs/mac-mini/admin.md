# Delegated administration on the mini

The primary macOS user can run four operations through `mac-mini-admin`.
**Any process running as that user has these permissions.** Each request
uses noninteractive sudo with its credential cache ignored. There is no
stored password or general authorization for a shell.

| Command | Scope |
| --- | --- |
| `mac-mini-admin check` | Inspect the live PF rules, application firewall, SSH policy, device name, direct Tailscale desktop policy, local handshake and sharing permissions. |
| `mac-mini-admin restart-guard` | Run the system desktop protection job again and check its result. This does not restart Tailscale, the Nix daemon or the computer. |
| `mac-mini-admin repair-remote` | Verify that both firewalls block the desktop, narrow the stock Screen Sharing group to the primary user, then recheck the private allow rules. Unexpected members keep the desktop blocked. Remove only the matching legacy desktop proxy after firewall verification. No enrollment, SSH enablement or Apple consent. |
| `mac-mini-admin reapply` | Execute the immutable activation program only when the selected system profile and running output agree. May reload managed services and run Homebrew and Home Manager under the primary user. |

For a different system output, use [iPhone approval](deploy.md) after
pairing, or [the administrator activation process](recovery.md) for
bootstrap and recovery. The phone service is separate from sudoers.
The build checks the sudoers fragment before switching. Activation installs
a root-owned 0440 copy under /private/etc and links it through nix-darwin's
managed /etc/static. The copy is versioned by its source store name so
different generations cannot overwrite each other's rules. Only the linked
copy participates in sudoers. Activation also checks the complete sudoers
configuration. Do not edit the Nix store.

Once installed, the helper never takes a caller-supplied service, script,
path, host name or revision. `bootstrap.sh --ensure-approved` skips a matched
output and `--apply-approved` uses the helper to reapply that same output.
Neither operation grants passwordless selection of a different generation.
Privilege changes and switching to newly built code require a separate
verified phone approval or administrator authentication. A mismatch in the system profile or managed job requires
review and possibly an authenticated switch.

Run this from the checkout as the primary user, without sudo. The default live test
checks the current restrictions and confirms unrelated commands and extra
arguments are denied. It leaves the guard and desktop rules in place.

```sh
bash tests/mac-mini/verify-admin.sh --live </dev/null
```

Use `--live --repair` separately to restart the guard and exercise repair.
**Keep a second way in.** Repair temporarily blocks the desktop even when
the sharing group is correct. It can interrupt the session you are using.
Use `--live --reapply` to test current-generation activation only when a
service reload is acceptable. These tests cannot prove offsite connectivity. See the
[remote access tests](remote-access.md). Builds, user packages and configured
backups continue to run without additional root privileges. Configure the
backup destination and verify a restore before enabling the scheduled job.

To revoke delegation, remove the permissions module import from [the remote module](../../modules/darwin/remote.nix)
and its build and replay hooks from bootstrap.sh in a reviewed change.
Activate that generation with normal admin authorization. Check that the
old helper is absent from the active sudo policy and no longer works with
cached credentials ignored. An inactive copy outside sudoers.d does not
grant access. Avoid rolling back to an output with old permissions.
