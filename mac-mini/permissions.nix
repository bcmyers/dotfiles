{ access, guard, members, rules }:
{ lib, pkgs, username, ... }:
let
  actions = [ "check" "restart-guard" "repair-remote" "reapply" ];
  # Nothing in the user's checkout, shell initialization, or PATH is run as root.
  helper = pkgs.writeScript "mac-mini-admin-root" (''
    #!/usr/bin/env -i ${pkgs.bash}/bin/bash
    access=${access}/bin/mac-mini-access
    guard=${guard}
    members=${members}
    rules=${rules}
    account=${lib.escapeShellArg username}
    json=${pkgs.jq}/bin/jq
  '' + builtins.readFile ./admin-root.sh);
  client = pkgs.writeShellScriptBin "mac-mini-admin" ''
    set -euo pipefail
    if [[ $# == 1 ]]; then
      case "$1" in
        ${lib.concatStringsSep "|" actions})
          exec /usr/bin/sudo -n -k -- ${helper} "$1" </dev/null ;;
        --help) echo 'mac-mini-admin ${lib.concatStringsSep " | " actions}'; exit 0 ;;
      esac
    fi
    echo "Use mac-mini-admin --help for the allowed operations." >&2
    exit 2
  '';
in
{
  environment.systemPackages = [ client ];
  # Exact paths and literal arguments. Never grant an interpreter, rebuild
  # command, arbitrary launchctl label, or a path supplied by the caller.
  security.sudo.extraConfig = lib.mkAfter (lib.concatMapStrings (action:
    "${username} ALL=(root) NOPASSWD: NOSETENV: ${helper} ${action}\n"
  ) actions);

  # The pinned Homebrew activation prepends its user-writable bin directory
  # to PATH for brew. Always use Apple's sudo to drop privileges first.
  system.activationScripts.preActivation.text = lib.mkBefore ''
    sudo() { /usr/bin/sudo "$@"; }
  '';
}
