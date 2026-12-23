{ pkgs, username, ... }:
let
  verify = pkgs.writeShellScriptBin "mac-mini-verify" (builtins.readFile ./verify.sh);
  backup = pkgs.writeShellScriptBin "mac-mini-backup" (builtins.readFile ./backup.sh);
in
{
  imports = [ ./remote.nix ./deploy.nix ./desktop.nix ];
  nixpkgs.hostPlatform = "aarch64-darwin";
  system.primaryUser = username;
  users.users.${username}.home = "/Users/${username}";

  # State compatibility, not a version pin. Don't bump when updating inputs.
  system.stateVersion = 7;

  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # Apply only to the dedicated server, never the laptop.
  networking.applicationFirewall.enable = true;
  power.restartAfterPowerFailure = true;
  power.restartAfterFreeze = true;
  power.sleep.allowSleepByPowerButton = false;
  power.sleep.computer = "never";
  power.sleep.display = 10;
  power.sleep.harddisk = 10;

  environment.systemPackages = with pkgs; [
    # SSH starts the app server from the login shell, independent of ChatGPT.app.
    codex
    git
    curl
    jq
    restic
    verify
    backup
  ];

  # System LaunchDaemon, independent of the desktop session. The pinned
  # module adds only a ts.net resolver. Enroll interactively after activation.
  services.tailscale = {
    enable = true;
    overrideLocalDns = false;
  };
  launchd.daemons.tailscaled.serviceConfig.KeepAlive = true;

  # Homebrew must be installed once, interactively, before activation. Casks
  # are a reproducible manifest, not immutable versions; vendor apps can update.
  homebrew = {
    enableZshIntegration = true;
    enable = true;
    # ChatGPT is the signed-in provisioning channel already present at first boot.
    casks = [ "firefox" ];
    onActivation = {
      autoUpdate = false;
      upgrade = false;
      cleanup = "none";
    };
  };

  # Scheduled while the dedicated account is logged in. The wrapper is inert
  # until the user chooses backup data/destination and creates its opt-in marker.
  launchd.user.agents.mac-mini-backup = {
    environment = {
      HOME = "/Users/${username}";
      PATH = "${pkgs.restic}/bin:/usr/bin:/bin:/usr/sbin:/sbin";
    };
    serviceConfig = {
      Label = "org.nixos.mac-mini-backup";
      ProgramArguments = [ "${backup}/bin/mac-mini-backup" "scheduled" ];
      StartCalendarInterval = { Hour = 2; Minute = 0; };
    };
  };

  # Do not configure automatic login, FileVault or privacy permissions
  # here. Review and provision access separately at the physical Mac.
}
