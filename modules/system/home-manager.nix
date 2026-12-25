{
  inputs,
  promptPackage,
  ...
}:
{
  home-manager = {
    backupFileExtension = "home-manager-backup";
    extraSpecialArgs = {
      inherit
        inputs
        promptPackage
        ;
    };
    useGlobalPkgs = true;
    useUserPackages = true;
  };
}
