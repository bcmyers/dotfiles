# Roll back a Mac

Use this procedure on either personal Mac. Keep the current session open
and check which generation you want before switching. Never assume that
the previous generation also has your current remote access settings.

```console
nix profile history --profile /nix/var/nix/profiles/system
```

After verifying the preceding generation, run the following as an administrator.
The pinned tool uses the last action on its command line.

```console
sudo /run/current-system/sw/bin/darwin-rebuild switch --rollback
```

Verify `readlink -f /run/current-system` and
`readlink -f /nix/var/nix/profiles/system` agree and match the chosen generation.
Recheck account access, the login shell and remote connectivity before closing
the working session. Restore application data separately.

Open a new terminal after rollback. If the current system path is damaged, use
the corresponding `darwin-rebuild` executable from a retained generation under
`/nix/var/nix/profiles/system-*-link/sw/bin/`. Before switching forward again,
return the repository to a known-good reviewed commit. Individual
`.home-manager-backup` files can restore pre-activation content, but they do not
replace a complete nix-darwin generation rollback.
