{ pkgs, username, lib, ... }:
let
  rules = pkgs.writeText "mac-mini-desktop.pf" (builtins.readFile ./desktop.pf);
  guard = pkgs.writeShellScript "mac-mini-desktop-guard" (builtins.readFile ./desktop-guard.sh);
  policy = pkgs.writeText "mac-mini-ssh-policy.jq" (builtins.readFile ./ssh-policy.jq);
  access = pkgs.writeShellScriptBin "mac-mini-access" (''
    export PATH=/usr/bin:/bin:/usr/sbin:/sbin
    cli=${pkgs.tailscale}/bin/tailscale
    json=${pkgs.jq}/bin/jq
    account=${lib.escapeShellArg username}
    rules=${rules}
    guardCmd=${guard}
    policyFile=${policy}
  '' + builtins.readFile ./access.sh);
in
{
  environment.systemPackages = [ access ];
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
