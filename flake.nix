{
  description = "Personal dotfiles";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/5cad52ae6d6826c2a749ba4285e2fbfa8dd8fc01";
    home-manager = {
      url = "github:nix-community/home-manager/9119e111003c5f7bacaf5c51e554f93d8c32f1f1";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-darwin = {
      url = "github:nix-darwin/nix-darwin/3b80bdb26e9ddd3fdf7490a9f5c6df329ab326b0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nix-darwin, home-manager, ... }:
  let
    mini = nix-darwin.lib.darwinSystem {
      specialArgs = { username = "bcmyers"; };
      modules = [
        ./mac-mini/system.nix
        home-manager.darwinModules.home-manager
        ({ username, ... }: {
          system.configurationRevision = self.rev or null;
          home-manager.useGlobalPkgs = true;
          home-manager.useUserPackages = true;
          home-manager.users.${username} = import ./mac-mini/home.nix;
        })
      ];
    };
    inherit (mini) pkgs;
    host = pkgs.stdenv.hostPlatform.system;
  in {
    darwinConfigurations.mac-mini = mini;

    checks.${host} = {
      system = mini.system;
      developer = mini.config.home-manager.users.bcmyers.home.activationPackage;
    };

    # Work on this repository without activating it or installing user keys.
    devShells.${host}.default = pkgs.mkShellNoCC {
      packages = with pkgs; [
        git git-lfs gh direnv age sops jq python3 shellcheck shfmt actionlint
      ];
      MINI_DEV_SHELL = "1";
    };
  };
}
