{ pkgs, username, ... }:
{
  nixpkgs.hostPlatform = "aarch64-darwin";
  system.primaryUser = username;
  users.users.${username}.home = "/Users/${username}";

  # State compatibility, not a version pin. Don't bump when updating inputs.
  system.stateVersion = 7;

  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # Apply only to the dedicated server, never the laptop.
  power.restartAfterPowerFailure = true;
  power.sleep.computer = "never";
  power.sleep.display = 10;

  environment.systemPackages = with pkgs; [
    git
    curl
    jq
  ];

  # Do not configure login, firewall, FileVault, SSH, or privacy permissions
  # here. Review and provision access separately at the physical Mac.
}
