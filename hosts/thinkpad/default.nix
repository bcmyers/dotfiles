{ pkgs, ... }:
{
  imports = [
    ./boot.nix
    ./availability.nix
    ../../modules/nixos/codex.nix
    ../../modules/nixos/cosmic.nix
    ./disko.nix
    ./hardware.nix
    ../../modules/nixos/networking.nix
    ./users.nix
    ./virtualization.nix
  ];

  home-manager.users.bcmyers = {
    imports = [
      ../../modules/home/apps/alacritty.nix
      ../../modules/home/apps/chatgpt.nix
      ../../modules/home/apps/linux-desktop.nix
      ../../modules/home/apps/rustdesk.nix
      ../../profiles/workstation.nix
      ../../users/bcmyers
    ];
    home.homeDirectory = "/home/bcmyers";
  };

  networking.hostName = "thinkpad";
  console.keyMap = "us";

  programs.fish = {
    package = pkgs.fish;
    generateCompletions = false;
  };

  environment.systemPackages = with pkgs; [
    cryptsetup
    efibootmgr
    git
    pciutils
    usbutils
    vim
  ];

  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };

  system.stateVersion = "26.05";
  time.timeZone = "America/New_York";
}
