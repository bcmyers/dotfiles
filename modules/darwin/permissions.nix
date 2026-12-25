{
  access,
  guard,
  members,
  rules,
}:
{
  config,
  lib,
  pkgs,
  username,
  ...
}:
let
  # Store files have canonical mode 0444. visudo on macOS expects 0440.
  # Keep the managed symlink and switch it together with /etc/static.
  fragment = pkgs.writeText "mac-mini-sudoers" config.security.sudo.extraConfig;
  installed = "/private/etc/.${builtins.baseNameOf (toString fragment)}";
  actions = [
    "check"
    "restart-guard"
    "repair-remote"
    "reapply"
  ];
  # Nothing in the user's checkout, shell initialization, or PATH is run as root.
  helper = pkgs.writeScript "mac-mini-admin-root" (
    ''
      #!/usr/bin/env -i ${pkgs.bash}/bin/bash
      access=${access}/bin/mac-mini-access
      guard=${guard}
      members=${members}
      rules=${rules}
      account=${lib.escapeShellArg username}
      json=${pkgs.jq}/bin/jq
    ''
    + builtins.readFile ../../scripts/mac-mini/remote/admin-root.sh
  );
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
  security.sudo.extraConfig = lib.mkAfter (
    lib.concatMapStrings (
      action: "${username} ALL=(root) NOPASSWD: NOSETENV: ${helper} ${action}\n"
    ) actions
  );

  environment.etc."sudoers.d/10-nix-darwin-extra-config".source = lib.mkForce installed;
  system.systemBuilderCommands = ''
    ln -s ${fragment} "$out/mac-mini-sudoers"
  '';
  system.activationScripts.etc.text = lib.mkMerge [
    (lib.mkBefore ''
      /usr/sbin/visudo -qcsf ${fragment}
      /usr/bin/install -CS -o root -g wheel -m 0440 ${fragment} ${installed}
      /usr/bin/cmp -s ${fragment} ${installed}
      test "$(/usr/bin/stat -f '%u:%g:%Lp' ${installed})" = 0:0:440
    '')
    (lib.mkAfter ''
      /usr/sbin/visudo -c
    '')
  ];

  # The pinned Homebrew activation prepends its user-writable bin directory
  # to PATH for brew. Always use Apple's sudo to drop privileges first.
  system.activationScripts.preActivation.text = lib.mkBefore ''
    sudo() { /usr/bin/sudo "$@"; }
  '';
}
