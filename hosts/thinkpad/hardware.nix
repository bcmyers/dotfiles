{ lib, ... }:
{
  # Explicit proprietary applications requested for this laptop.
  nixpkgs.config.allowUnfreePredicate =
    pkg:
    builtins.elem (lib.getName pkg) [
      "chatgpt"
      "google-chrome"
      "nvidia-kernel-modules"
      "nvidia-settings"
      "nvidia-x11"
    ];

  services.thermald.enable = true;
  services.xserver.videoDrivers = [ "nvidia" ];
  hardware = {
    bluetooth = {
      enable = true;
      powerOnBoot = true;
    };
    enableRedistributableFirmware = true;
    graphics.enable = true;
    nvidia = {
      branch = "legacy_580";
      modesetting.enable = true;
      nvidiaSettings = true;
      open = false;
      powerManagement.enable = true;
    };
  };

  services.fwupd.enable = true;
}
