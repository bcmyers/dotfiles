# Evaluate account and service boundaries before building or switching a host.
{ self, pkgs }:
let
  inherit (pkgs.stdenv.hostPlatform) system isDarwin;
  mini = self.darwinConfigurations.mac-mini.config;
  laptop = self.darwinConfigurations.personal-mac.config;
  pad = self.nixosConfigurations.thinkpad.config;
  work =
    if isDarwin then
      self.homeConfigurations."brian.myers@work-mac".config
    else
      self.homeConfigurations."root@work-devbox-${system}".config;
  personal = config: config.home-manager.users.bcmyers;
  hasSecrets = home: (home.sops.secrets or { }) != { };
in
assert !hasSecrets work;
assert work.programs.fish.enable && work.programs.neovim.enable;
assert
  if isDarwin then
    work.home.homeDirectory == "/Users/brian.myers"
    && work.home.username == "brian.myers"
    && mini.system.primaryUser == "bcmyers"
    && mini.services.tailscale.enable
    && mini.power.restartAfterPowerFailure
    && (personal mini).programs.zsh.enable
    && !hasSecrets (personal mini)
    && hasSecrets (personal laptop)
    && (personal laptop).programs.fish.enable
    && !laptop.services.tailscale.enable
  else
    work.home.homeDirectory == "/root"
    && work.home.username == "root"
    && !work.programs.bash.enable
    && !work.programs.gpg.enable
    && !work.programs.alacritty.enable;
assert
  system != "x86_64-linux"
  || (
    hasSecrets (personal pad)
    && pad.boot.lanzaboote.enable
    && !pad.services.openssh.openFirewall
    && !pad.services.openssh.settings.PasswordAuthentication
    && pad.networking.firewall.interfaces.tailscale0.allowedTCPPorts == [ 22 ]
  );
pkgs.runCommand "check-profile-boundaries" { } ''touch "$out"''
