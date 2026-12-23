{ pkgs, username, lib, ... }:
let
  rules = pkgs.writeText "mac-mini-desktop.pf" (builtins.readFile ./desktop.pf);
  guard = pkgs.writeShellScript "mac-mini-desktop-guard" (''
    cli=${pkgs.tailscale}/bin/tailscale
    json=${pkgs.jq}/bin/jq
    checkMembers() { ${members} check ${lib.escapeShellArg username} "$json"; }
    peerRules() { ${pkgs.python3}/bin/python3 -IB ${./desktop-peers.py} "$cli"; }
  '' + builtins.readFile ./desktop-guard.sh);
  members = pkgs.writeShellScript "mac-mini-sharing-members" (builtins.readFile ./sharing-members.sh);
  policy = pkgs.writeText "mac-mini-ssh-policy.jq" (builtins.readFile ./ssh-policy.jq);
  access = pkgs.writeShellScriptBin "mac-mini-access" (''
    export PATH=/usr/bin:/bin:/usr/sbin:/sbin
    cli=${pkgs.tailscale}/bin/tailscale
    json=${pkgs.jq}/bin/jq
    account=${lib.escapeShellArg username}
    rules=${rules}
    guardCmd=${guard}
    membersCmd=${members}
    policyFile=${policy}
  '' + builtins.readFile ./access.sh);
in
{
  imports = [ (import ./permissions.nix { inherit access guard members rules; }) ];
  environment.systemPackages = [ access ];
  # Only the stock admin-group default or the intended explicit membership is managed.
  # This does not grant Screen Sharing consent or turn on Remote Management.
  system.activationScripts.postActivation.text = lib.mkAfter ''
    ${members} apply ${lib.escapeShellArg username} ${pkgs.jq}/bin/jq
  '';
  # Start the independently installed app only inside the signed-in desktop.
  launchd.user.agents.mac-mini-chatgpt.serviceConfig = {
    Label = "org.nixos.mac-mini-chatgpt";
    ProgramArguments = [ "/usr/bin/open" "-g" "/Applications/ChatGPT.app" ];
    RunAtLoad = true;
    LimitLoadToSessionType = "Aqua";
  };
  # Independent of GUI login. Refresh exact peer addresses and the tunnel interface.
  # Keep the default deny rules even before Tailscale enrollment.
  launchd.daemons.mac-mini-desktop-guard = {
    serviceConfig = {
      Label = "org.nixos.mac-mini-desktop-guard";
      # The app rule persists across reboots but the PF anchor does not.
      # Close Screen Sharing on the first launch, even before the store mounts.
      ProgramArguments = [ "/bin/sh" "-c" ''
        if [ ! -s /var/run/org.nixos.mac-mini-desktop.token ]; then
          /usr/libexec/ApplicationFirewall/socketfilterfw --blockapp \
            /System/Library/CoreServices/RemoteManagement/screensharingd.bundle/Contents/MacOS/screensharingd
        fi
        /bin/wait4path /nix/store && exec ${guard} enforce ${rules}
      '' ];
      RunAtLoad = true;
      StartInterval = 60;
    };
  };
}
