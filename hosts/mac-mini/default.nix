{ pkgs, username, ... }:
let
  verify = pkgs.writeShellScriptBin "mac-mini-verify" (
    builtins.readFile ../../mac-mini/scripts/verify.sh
  );
in
{
  imports = [
    ../../modules/darwin/backup.nix
    ../../modules/darwin/browser.nix
    ../../modules/darwin/remote.nix
    ../../modules/darwin/deploy.nix
    ../../modules/darwin/desktop.nix
    ../../modules/darwin/codex.nix
    ../../modules/darwin/observability.nix
    ../../modules/darwin/grafana-phone.nix
  ];

  nixpkgs.hostPlatform = "aarch64-darwin";
  system.primaryUser = username;
  users.users.${username}.home = "/Users/${username}";

  # State compatibility, not a version pin. Don't bump when updating inputs.
  system.stateVersion = 7;

  nix.settings = import ../../lib/nix-settings.nix;
  home-manager.users.${username} = import ./home.nix;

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
