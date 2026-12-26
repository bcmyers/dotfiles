# Developer access on the mini

The primary user's Home Manager profile supplies Git, Git LFS, direnv,
nix-direnv, SOPS and age. Personal identities are provisioned as that user
after activation. A rebuild never regenerates credentials.

For remote editing, see [VS Code over Tailscale](vscode.md). The MacBook
launcher and mini tools can be installed independently of system activation.

## Onboarding

1. In the signed-in desktop run `gh auth login --hostname github.com --git-protocol ssh --skip-ssh-key --web`.
   Check `gh auth status` for keyring storage and the intended account. An SSH session
   may lack access to that login keychain. Use SSH Git remotes for unattended
   fetch and push. Do not export a session token or use plaintext fallback.
2. Run `mac-mini-identity init "Your Name" verified-email` with your verified Git
   author address. The command creates missing
   passphrase-free Ed25519 credentials for this dedicated machine. It preserves
   existing pairs and refuses mismatches. Both private files must stay mode 600.
   FileVault is currently off. Protect physical access and revoke both keys if
   the machine is lost.
3. Register `~/.ssh/github_auth.pub` as an authentication key and
   `~/.ssh/github_signing.pub` as a signing key on GitHub. Compare displayed
   fingerprints. Never upload the files without the `.pub` suffix. Run
   `mac-mini-identity configure-push` and then `mac-mini-identity check`.
   The first command verifies SSH access before configuring `~/dotfiles` to
   push over SSH. The bootstrap HTTPS fetch URL stays in place. It preserves
   custom remotes and explicit push URLs for manual review. Create and verify
   a disposable signed commit using `git verify-commit HEAD`. Review the pinned
   GitHub host key against [GitHub's fingerprints](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints)
   if the server key changes.
4. Record the printed **public** age recipient in the private infrastructure
   repository alongside an independent recovery recipient. The private identity
   stays under `~/Library/Application Support/sops/age/keys.txt`. Test both
   recipients independently and reject an unrelated identity before using
   real secrets. When rotating a machine, retain recovery access and re-key
   existing documents before revoking old keys.

## Trust boundary

Everything in `~/dev/` is automatically trusted by direnv, including later
edits. Keep unreviewed branches, external links and untrusted repositories
outside it. Inspect the checkout before entering from an interactive shell.
Use `direnv exec "$HOME/dev/project" command` for noninteractive SSH jobs.
Keep the deployment checkout outside the trusted tree.

## Build and test

The root flake defines the system, the Home Manager generation and the default
development shell from one lockfile. On Apple silicon, enter the pinned shell
with `nix develop --no-update-lock-file`. To use it in a reviewed project under
`~/dev/`, put `use flake /Users/bcmyers/dotfiles --no-write-lock-file` in
that project's `.envrc`. Projects with their own flake can use `use flake`.
Never put credentials in a flake, shell hook or tracked environment file.

Format Nix files with `nix fmt`.
Run `bash scripts/ci/darwin.sh` from a clean commit. The [GitHub Actions workflow](../../.github/workflows/nix.yml)
runs the same checks on an Apple silicon runner for relevant pull requests
and pushes to `master`. It needs no deployment secrets
and never activates the configuration. It checks the workflow and shell
scripts, exercises the offline provisioning tests and runs `nix flake check`
to build the mini, personal Mac and work Mac profiles. CI and bootstrap share the checks for the revision,
launchd jobs, access controls and generated commands. Tests use a temporary
home for automatic direnv loading, signed commits, an LFS round trip and
two independent SOPS recipients. A third key must fail to decrypt.

Before deploying, use the clean checkout on the real mini to run
`bash scripts/mac-mini/bootstrap.sh --build` and compare its output with the build
of the published commit. Follow [phone approval](deploy.md) for activation.
The hardware, primary account and live credentials are checked on the mini.
Run `mac-mini-identity check` after onboarding to verify identity reuse.

## Isolated profile test

To exercise the generated Home Manager files without touching real keys, run

```sh
hm=$(nix build --no-link --print-out-paths --no-update-lock-file \
  .#checks.aarch64-darwin.mac-mini-home)
bash tests/mac-mini/test-developer.sh "$hm"
```

Rolling back Home Manager does not revoke GitHub keys or remove credentials.
Preserve the private identity and signing records independently of Git.

## Sharing code with a future guest

Add a future ARM64 guest under `hosts/mini-k8s/` and give it separate
SSH and age identities. Keep reusable NixOS features in
[modules/nixos](../../modules/nixos) and platform-independent features in
[modules/shared](../../modules/shared). Use the same root lockfile and keep
user identity, trust decisions and activation steps specific to each host.
Keep encrypted deployment configuration and public recipients in the
private infrastructure repository. See [portable observability configuration](observability.md#reuse-in-a-guest).
