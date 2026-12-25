{
  inputs,
  build,
  pkgs,
  krfb,
}:
{
  cosmic-vnc = import ./cosmic-remote-desktop.nix {
    inherit pkgs krfb;
    vncClient = pkgs.vncdotool;
  };
  cosmic-remote-desktop = import ./cosmic-remote-desktop.nix { inherit pkgs; };
  thinkpad-boot = import ./thinkpad-boot.nix { inherit inputs pkgs; };
  disko-test = build.installTest;
  thinkpad = build.toplevel;
  inherit (build) vm;
}
