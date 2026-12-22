{
  description = "Home Manager flake";

  inputs = {
    home-manager = {
      url = "github:nix-community/home-manager/77f1c7636a92973be913ec21be5203edba017100";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixpkgs.url = "github:nixos/nixpkgs/22.05";
  };

  # No active Home Manager hosts. The former Intel profile's reusable\n  # settings are retained in home/legacy-macbook.nix for migration.\n  outputs = _: { };\n}\n