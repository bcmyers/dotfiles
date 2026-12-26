{
  pkgs,
  username,
  lib,
  ...
}:
let
  rules = pkgs.writeText "mac-mini-desktop.pf" (
    builtins.readFile ../../scripts/mac-mini/remote/desktop.pf
  );
  guard = pkgs.writeShellScript "mac-mini-desktop-guard" (
    ''
      cli=${pkgs.tailscale}/bin/tailscale
      json=${pkgs.jq}/bin/jq
      repairMembers() { ${members} apply ${lib.escapeShellArg username} "$json"; }
      checkMembers() { ${members} check ${lib.escapeShellArg username} "$json"; }
      peerRules() { ${pkgs.python3}/bin/python3 -IB ${../../scripts/mac-mini/remote/desktop-peers.py} "$cli"; }
    ''
    + builtins.readFile ../../scripts/mac-mini/remote/desktop-guard.sh
  );
  members = pkgs.writeShellScript "mac-mini-sharing-members" (
    builtins.readFile ../../scripts/mac-mini/remote/sharing-members.sh
  );
  policy = pkgs.writeText "mac-mini-ssh-policy.jq" (
    builtins.readFile ../../scripts/mac-mini/remote/ssh-policy.jq
  );
  access = pkgs.writeShellScriptBin "mac-mini-access" (
    ''
      export PATH=/usr/bin:/bin:/usr/sbin:/sbin
      cli=${pkgs.tailscale}/bin/tailscale
      json=${pkgs.jq}/bin/jq
      account=${lib.escapeShellArg username}
      rules=${rules}
      guardCmd=${guard}
      membersCmd=${members}
      policyFile=${policy}
    ''
    + builtins.readFile ../../scripts/mac-mini/remote/access.sh
  );
in
{
  imports = [
    (import ./permissions.nix {
      inherit
        access
        guard
        rules
        ;
    })
  ];
  environment.systemPackages = [ access ];

  # System LaunchDaemon, independent of the desktop session. The pinned
  # module adds only a ts.net resolver. Enroll interactively after activation.
  services.tailscale = {
    enable = true;
    overrideLocalDns = false;
  };
  launchd.daemons.tailscaled.serviceConfig.KeepAlive = true;

  # Only the stock admin-group default or the intended explicit membership is managed.
  # This does not grant Screen Sharing consent or turn on Remote Management.
  system.activationScripts.postActivation.text = lib.mkAfter ''
    ${members} apply ${lib.escapeShellArg username} ${pkgs.jq}/bin/jq
  '';
  # Independent of GUI login. Refresh exact peer addresses and the tunnel interface.
  # Keep the default deny rules even before Tailscale enrollment.
  launchd.daemons.mac-mini-desktop-guard = {
    serviceConfig = {
      Label = "org.nixos.mac-mini-desktop-guard";
      # The app rule persists across reboots but the PF anchor does not.
      # Close Screen Sharing on the first launch, even before the store mounts.
      ProgramArguments = [
        "/bin/sh"
        "-c"
        ''
          if [ ! -s /var/run/org.nixos.mac-mini-desktop.token ]; then
            /usr/libexec/ApplicationFirewall/socketfilterfw --blockapp \
              /System/Library/CoreServices/RemoteManagement/screensharingd.bundle/Contents/MacOS/screensharingd
          fi
          /bin/wait4path /nix/store && exec ${guard} enforce ${rules}
        ''
      ];
      RunAtLoad = true;
      StartInterval = 60;
    };
  };
}
