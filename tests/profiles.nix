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
  workIdentity = import ../users/brian.myers/identity.nix;
  personal = config: config.home-manager.users.bcmyers;
  editorMatches =
    home: personalPlugins:
    let
      pins = home.dotfiles.neovim.pluginPins;
      lua = home.programs.neovim.initLua;
      inherit (pkgs.lib) all hasInfix;
    in
    (pins ? "windsurf.vim") == personalPlugins
    && hasInfix "windsurf.vim" lua == personalPlugins
    && all (pin: hasInfix pin.src lua && hasInfix pin.rev lua && pin.version == "'${pin.rev}'") (
      builtins.attrValues pins
    );
  hasSecrets = home: (home.sops.secrets or { }) != { };
in
assert !hasSecrets work;
assert work.programs.git.settings.user == workIdentity.programs.git.settings.user;
assert editorMatches work false;
assert work.programs.fish.enable && work.programs.neovim.enable;
assert
  if isDarwin then
    work.home.homeDirectory == "/Users/brian.myers"
    && work.home.username == "brian.myers"
    && mini.system.primaryUser == "bcmyers"
    && mini.services.tailscale.enable
    && mini.power.restartAfterPowerFailure
    && mini.power.sleep.computer == "never"
    && mini.power.sleep.display == "never"
    && mini.system.defaults.screensaver.askForPassword
    && mini.system.defaults.screensaver.askForPasswordDelay == 0
    && pkgs.lib.all (corner: mini.system.defaults.dock."wvous-${corner}-corner" == 1) [
      "tl"
      "tr"
      "bl"
      "br"
    ]
    && laptop.power.sleep.display != "never"
    && (personal mini).programs.zsh.enable
    && !hasSecrets (personal mini)
    && editorMatches (personal laptop) true
    && hasSecrets (personal laptop)
    && (personal laptop).programs.fish.enable
    && laptop.homebrew.onActivation.cleanup == "none"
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
    editorMatches (personal pad) true
    && hasSecrets (personal pad)
    && pad.boot.lanzaboote.enable
    && !pad.services.openssh.openFirewall
    && !pad.services.openssh.settings.PasswordAuthentication
    && pad.networking.firewall.interfaces.tailscale0.allowedTCPPorts == [ 22 ]
  );
pkgs.runCommand "check-profile-boundaries" { } ''touch "$out"''
