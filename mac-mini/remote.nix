{ pkgs, username, lib, ... }:
let
  rules = pkgs.writeText "mac-mini-desktop.pf" (builtins.readFile ./desktop.pf);
  guard = pkgs.writeShellScript "mac-mini-desktop-guard" (builtins.readFile ./desktop-guard.sh);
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
  # Independent of GUI login. This job only blocks direct network access.
  # Consent, enrollment and access policy remain explicit setup steps.
  launchd.daemons.mac-mini-desktop-guard = {
    command = "${guard} enforce ${rules}";
    serviceConfig = {
      Label = "org.nixos.mac-mini-desktop-guard";
      RunAtLoad = true;
      StartInterval = 60;
    };
  };
}
