{
  description = "NixOS, nix-darwin and Home Manager configurations";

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

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    prompt-src = {
      url = "github:bcmyers/prompt/v0.1.0";
      flake = false;
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.2.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-hardware = {
      url = "github:NixOS/nixos-hardware";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{
      self,
      nixpkgs,
      home-manager,
      nix-darwin,
      ...
    }:
    let
      mac = "aarch64-darwin";
      linux = "x86_64-linux";
      linuxSystems = [
        linux
        "aarch64-linux"
      ];
      eachSystem = nixpkgs.lib.genAttrs ([ mac ] ++ linuxSystems);
      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          config.allowUnfree = false;
        };
      promptFor = system: (pkgsFor system).callPackage ./pkgs/prompt { src = inputs.prompt-src; };
      homeArgs = system: {
        inherit inputs;
        promptPackage = promptFor system;
      };
      standalone =
        system: module:
        home-manager.lib.homeManagerConfiguration {
          pkgs = pkgsFor system;
          extraSpecialArgs = homeArgs system;
          modules = [ module ];
        };

      username = "bcmyers";
      mini = nix-darwin.lib.darwinSystem {
        specialArgs = { inherit username; };
        modules = [
          home-manager.darwinModules.home-manager
          ./hosts/mac-mini
          {
            system.configurationRevision = self.rev or null;
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
          }
        ];
      };
      personalMac = nix-darwin.lib.darwinSystem {
        specialArgs = homeArgs mac;
        modules = [
          home-manager.darwinModules.home-manager
          ./modules/system
          ./hosts/personal-mac
        ];
      };
      thinkpad = nixpkgs.lib.nixosSystem {
        system = linux;
        specialArgs = homeArgs linux;
        modules = [
          inputs.disko.nixosModules.disko
          inputs.lanzaboote.nixosModules.lanzaboote
          inputs.nixos-hardware.nixosModules.lenovo-thinkpad-x1-extreme
          home-manager.nixosModules.home-manager
          ./modules/system
          ./hosts/thinkpad
        ];
      };
      workMac = standalone mac ./hosts/work-mac/home.nix;
      devboxes = nixpkgs.lib.genAttrs linuxSystems (
        system: standalone system ./hosts/work-devbox/home.nix
      );
      vscode = import ./pkgs/vscode {
        inherit (mini) pkgs;
        inherit username;
      };
      inherit (thinkpad.config.system) build;
    in
    {
      darwinConfigurations = {
        mac-mini = mini;
        personal-mac = personalMac;
      };
      nixosConfigurations.thinkpad = thinkpad;
      homeConfigurations = {
        "brian.myers@work-mac" = workMac;
      }
      // nixpkgs.lib.mapAttrs' (system: nixpkgs.lib.nameValuePair "root@work-devbox-${system}") devboxes;

      checks = eachSystem (
        system:
        {
          prompt = promptFor system;
          profiles = import ./tests/profiles.nix {
            inherit self;
            pkgs = pkgsFor system;
          };
        }
        // nixpkgs.lib.optionalAttrs (system == mac) {
          mac-mini = mini.system;
          mac-mini-home = mini.config.home-manager.users.${username}.home.activationPackage;
          vscode = vscode.check;
          personal-mac = personalMac.system;
          work-mac = workMac.activationPackage;
        }
        // nixpkgs.lib.optionalAttrs (builtins.elem system linuxSystems) {
          work-devbox = devboxes.${system}.activationPackage;
        }
        // nixpkgs.lib.optionalAttrs (system == linux) (
          import ./tests/thinkpad.nix {
            inherit inputs build;
            pkgs = pkgsFor linux;
            krfb = self.packages.${linux}.thinkpad-vnc-trial;
          }
        )
      );

      packages = eachSystem (
        system:
        {
          prompt = promptFor system;
        }
        // nixpkgs.lib.optionalAttrs (system == mac) vscode.packages
        // nixpkgs.lib.optionalAttrs (system == linux) {
          default = build.toplevel;
          disko = inputs.disko.packages.${linux}.disko;
          disko-test = build.installTest;
          thinkpad-boot-test = self.checks.${linux}.thinkpad-boot;
          thinkpad-vnc-trial = (pkgsFor linux).callPackage ./pkgs/krfb-cosmic { };
          inherit (build) vm;
        }
      );
      apps = eachSystem (
        system:
        import ./lib/apps.nix {
          inherit inputs build;
          pkgs = pkgsFor system;
        }
      );

      formatter = eachSystem (system: (pkgsFor system).nixfmt-tree);
      # Work on this repository without activating it or installing user keys.
      devShells = eachSystem (system: {
        default = (pkgsFor system).mkShellNoCC {
          packages = with pkgsFor system; [
            actionlint
            age
            direnv
            gh
            git
            git-lfs
            jq
            just
            nixfmt
            python3
            shellcheck
            shfmt
            sops
          ];
          DOTFILES_DEV_SHELL = "1";
        };
      });
    };
}
