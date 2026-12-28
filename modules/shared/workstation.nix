# Personal MacBook and ThinkPad only. The mini uses the system login shell
# and provisions its own credentials outside Home Manager.
{
  inputs,
  pkgs,
  promptPackage,
  ...
}:
{
  imports = [ ./default.nix ];

  programs.fish.enable = true;
  nix = {
    package = pkgs.nixVersions.latest;
    optimise.automatic = true;
    registry.nixpkgs.flake = inputs.nixpkgs;
  };
  home-manager = {
    backupFileExtension = "home-manager-backup";
    extraSpecialArgs = { inherit inputs promptPackage; };
  };
}
