# Common to the three managed operating systems. Standalone homes never
# import this module or configure the machine's Nix daemon.
{
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
  };
}
