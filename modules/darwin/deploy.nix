{
  pkgs,
  username,
  lib,
  ...
}:
let
  python = pkgs.python3.withPackages (p: [
    p.webauthn
    p.waitress
  ]);
  src = ../../pkgs/mac-mini/deploy;
  app = pkgs.runCommand "mac-mini-deploy-service" { } ''
    ${python}/bin/python -IB ${src}/test.py
    mkdir -p "$out/bin"
    cat > "$out/bin/mac-mini-deploy" <<'SCRIPT'
    #!/usr/bin/env -i ${pkgs.bash}/bin/bash
    export PATH=/usr/bin:/bin:/usr/sbin:/sbin
    export MINI_ACCOUNT=${lib.escapeShellArg username}
    export MINI_TS=${pkgs.tailscale}/bin/tailscale
    export MINI_NIX=${pkgs.nix}/bin
    export MINI_BASH=${pkgs.bash}/bin/bash
    exec ${python}/bin/python -IB ${src}/deploy.py "$@"
    SCRIPT
    chmod +x "$out/bin/mac-mini-deploy"
  '';
in
{
  environment.systemPackages = [ app ];
  launchd.daemons.mac-mini-deploy.serviceConfig = {
    Label = "org.nixos.mac-mini-deploy";
    ProgramArguments = [
      "/bin/sh"
      "-c"
      "/bin/wait4path /nix/store && exec ${app}/bin/mac-mini-deploy serve"
    ];
    RunAtLoad = true;
    KeepAlive = true;
    ThrottleInterval = 15;
    StandardErrorPath = "/var/log/mac-mini-deploy.log";
  };

  # Keep this plist stable across generations. nix-darwin can reload the web
  # daemon in the middle of a switch. This separate job finishes the switch.
  # Only the privileged broker kicks it off. It consumes one short-lived ticket.
  launchd.daemons.mac-mini-switch.serviceConfig = {
    Label = "org.nixos.mac-mini-switch";
    ProgramArguments = [
      "/run/current-system/sw/bin/mac-mini-deploy"
      "switch"
    ];
    StandardErrorPath = "/var/log/mac-mini-switch.log";
  };
}
