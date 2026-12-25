{
  imports = [
    ../../modules/home/apps/alacritty.nix
    ../../modules/home/apps/darwin.nix
    ../../profiles/workstation.nix
    ../../users/brian.myers
  ];

  home.homeDirectory = "/Users/brian.myers";
}
