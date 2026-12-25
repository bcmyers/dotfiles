{ pkgs, username, ... }:
let
  backup = pkgs.writeShellScriptBin "mac-mini-backup" (
    builtins.readFile ../../scripts/mac-mini/backup.sh
  );
in
{
  environment.systemPackages = [
    pkgs.restic
    backup
  ];

  # Scheduled while the dedicated account is logged in. The wrapper is inert
  # until the user chooses backup data/destination and creates its opt-in marker.
  launchd.user.agents.mac-mini-backup = {
    environment = {
      HOME = "/Users/${username}";
      PATH = "${pkgs.restic}/bin:/usr/bin:/bin:/usr/sbin:/sbin";
    };
    serviceConfig = {
      Label = "org.nixos.mac-mini-backup";
      ProgramArguments = [
        "${backup}/bin/mac-mini-backup"
        "scheduled"
      ];
      StartCalendarInterval = {
        Hour = 2;
        Minute = 0;
      };
    };
  };
}
