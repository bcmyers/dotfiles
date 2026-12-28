{ pkgs, username, ... }:
let
  python = pkgs.python3.withPackages (p: [ p.websockets ]);
  src = ../../pkgs/mac-mini/codex;
  bundled = name: pkgs.writeShellScriptBin name (builtins.readFile (src + "/launcher.sh"));
  launcher = bundled "codex";
  monitor = pkgs.runCommand "mac-mini-codex" { } ''
    ${python}/bin/python -IB ${src}/test.py
    mkdir -p "$out/bin"
    cat > "$out/bin/mac-mini-codex" <<'SCRIPT'
    #!${pkgs.bash}/bin/bash
    export MINI_CLI=${launcher}/bin/codex MINI_TS=${pkgs.tailscale}/bin/tailscale
    exec ${python}/bin/python -IB ${src}/monitor.py "$@"
    SCRIPT
    chmod +x "$out/bin/mac-mini-codex"
  '';
in
{
  environment.systemPackages = [
    launcher
    (bundled "codex-code-mode-host")
    monitor
  ];
  # Independent of Aqua. The system job drops to the primary user before
  # accessing the account or launching ChatGPT's bundled CLI on its private socket.
  launchd.daemons.mac-mini-codex = {
    environment = {
      HOME = "/Users/${username}";
      USER = username;
      LOGNAME = username;
      SHELL = "/bin/zsh";
      PATH = "/run/current-system/sw/bin:/etc/profiles/per-user/${username}/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin";
    };
    serviceConfig = {
      Label = "org.nixos.mac-mini-codex";
      UserName = username;
      ProgramArguments = [
        "/bin/sh"
        "-c"
        "/bin/wait4path /nix/store && exec ${monitor}/bin/mac-mini-codex watch"
      ];
      RunAtLoad = true;
      StartInterval = 30;
      AbandonProcessGroup = true;
    };
  };
  # Keep GUI operations inside the desktop session. Reuse the original job.
  launchd.user.agents.mac-mini-chatgpt.serviceConfig = {
    Label = "org.nixos.mac-mini-chatgpt";
    ProgramArguments = [
      "${monitor}/bin/mac-mini-codex"
      "desktop"
    ];
    RunAtLoad = true;
    StartInterval = 30;
    LimitLoadToSessionType = "Aqua";
  };
}
