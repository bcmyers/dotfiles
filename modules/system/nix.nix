{ inputs, pkgs, ... }:
{
  nix = {
    # Use the latest released Nix rather than the older default or a prerelease.
    package = pkgs.nixVersions.latest;
    optimise.automatic = true;
    registry.nixpkgs.flake = inputs.nixpkgs;
    settings = import ../../lib/nix-settings.nix;
  };
}
