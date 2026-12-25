{ pkgs, username, ... }:
let
  verify = pkgs.writeShellScriptBin "mac-mini-verify" (builtins.readFile ./scripts/verify.sh);
in
{
  imports = [
    ./modules/backup.nix
    ./modules/browser.nix
    ./modules/remote.nix
    ./modules/deploy.nix
    ./modules/desktop.nix
    ./modules/codex.nix
    ./modules/observability.nix
    ./modules/grafana-phone.nix
  ];

  nixpkgs.hostPlatform = "aarch64-darwin";
  system.primaryUser = username;
  users.users.${username}.home = "/Users/${username}";

  # State compatibility, not a version pin. Don't bump when updating inputs.
  system.stateVersion = 7;

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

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
    verify
  ];

  # Do not configure automatic login, FileVault or privacy permissions
  # here. Review and provision access separately at the physical Mac.
}
