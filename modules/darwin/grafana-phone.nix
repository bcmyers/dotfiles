{ pkgs, ... }:
let
  src = ../../pkgs/mac-mini/grafana-phone;
  python = pkgs.python3.withPackages (p: [ p.aiohttp ]);
  gateway = pkgs.runCommand "mac-mini-grafana-phone" { } ''
    ${python}/bin/python -IB ${src}/test.py
    mkdir -p "$out/bin"
    cat > "$out/bin/mac-mini-grafana-phone" <<'SCRIPT'
    #!/usr/bin/env -i ${pkgs.bash}/bin/bash
    export PATH=/usr/bin:/bin:/usr/sbin:/sbin
    export MINI_TS=${pkgs.tailscale}/bin/tailscale
    exec ${python}/bin/python -IB ${src}/service.py "$@"
    SCRIPT
    chmod +x "$out/bin/mac-mini-grafana-phone"
  '';
in
{
  environment.systemPackages = [ gateway ];
  # The supervisor reads only the existing binding and starts foreground
  # Serve. Its HTTP child runs as _www with an inherited Unix socket.
  launchd.daemons.mini-grafana-phone.serviceConfig = {
    Label = "org.nixos.mini-grafana-phone";
    ProgramArguments = [
      "/bin/sh"
      "-c"
      "/bin/wait4path /nix/store && exec ${gateway}/bin/mac-mini-grafana-phone run"
    ];
    RunAtLoad = true;
    KeepAlive = true;
    ThrottleInterval = 20;
    StandardErrorPath = "/var/log/mac-mini-grafana-phone.log";
  };
}
