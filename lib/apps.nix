{
  inputs,
  build,
  pkgs,
}:
let
  inherit (pkgs.stdenv.hostPlatform) system isDarwin;
  app = package: name: description: {
    type = "app";
    program = "${package}/bin/${name}";
    meta = { inherit description; };
  };
in
{
  age-keygen = app pkgs.age "age-keygen" "Generate an age identity";
  home-manager =
    app inputs.home-manager.packages.${system}.home-manager "home-manager"
      "Manage a standalone home";
  sops = app pkgs.sops "sops" "Edit encrypted secrets";
}
// pkgs.lib.optionalAttrs isDarwin {
  darwin-rebuild =
    app inputs.nix-darwin.packages.${system}.darwin-rebuild "darwin-rebuild"
      "Build or switch a named Mac configuration";
}
// pkgs.lib.optionalAttrs (system == "x86_64-linux") {
  sbctl = app pkgs.sbctl "sbctl" "Manage Secure Boot keys";
  nixos-install = app build.nixos-install "nixos-install" "Install the ThinkPad system";
  nixos-rebuild = app build.nixos-rebuild "nixos-rebuild" "Build or switch the ThinkPad system";
}
