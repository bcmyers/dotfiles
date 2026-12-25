{
  imports = [
    ../../profiles/work-identity.nix
    ../../profiles/work-devbox.nix
  ];

  home = {
    username = "root";

    # This controls compatibility defaults, not installed package versions.
    stateVersion = "26.05";
  };
}
