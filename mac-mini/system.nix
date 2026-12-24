{ pkgs, username, ... }:
let
  # Chrome reads this at first launch. No deployment process needs access
  # to a user's protected Chrome directory or existing profile.
  chromeInitial = pkgs.writeText "chrome-initial-preferences.json" (builtins.toJSON {
    profile.name = "Codex";
    signin = {
      allowed = false;
      allowed_on_next_startup = false;
    };
    distribution = {
      import_bookmarks = false;
      import_history = false;
      import_saved_passwords = false;
      import_search_engine = false;
    };
  });
  # OpenAI's ChatGPT browser control extension. Chrome downloads and updates
  # it from the Web Store and prompts each user before granting permissions.
  extensionId = "hehggadaopoacecdllhhajmbjkdcmajg";
  extensionManifest = pkgs.writeText "${extensionId}.json" (builtins.toJSON {
    external_update_url = "https://clients2.google.com/service/update2/crx";
  });
  chromeExtension = pkgs.writeShellScript "mac-mini-chrome-extension" (''
    export PATH=/usr/bin:/bin:/usr/sbin:/sbin
    library=/Library
    extensionId=${extensionId}
    manifest=${extensionManifest}
  '' + builtins.readFile ./chrome-extension.sh);
  browser = pkgs.writeShellScriptBin "mac-mini-browser" (''
    export PATH=/usr/bin:/bin:/usr/sbin:/sbin
    account=${pkgs.lib.escapeShellArg username}
    handlers=${./browser-default.swift}
    json=${pkgs.jq}/bin/jq
    extension=${chromeExtension}
  '' + builtins.readFile ./browser.sh);
  verify = pkgs.writeShellScriptBin "mac-mini-verify" (builtins.readFile ./verify.sh);
  backup = pkgs.writeShellScriptBin "mac-mini-backup" (builtins.readFile ./backup.sh);
in
{
  imports = [ ./remote.nix ./deploy.nix ./desktop.nix ./codex.nix ./observability.nix ./grafana-phone.nix ];
  nixpkgs.hostPlatform = "aarch64-darwin";
  system.primaryUser = username;
  users.users.${username}.home = "/Users/${username}";

  # State compatibility, not a version pin. Don't bump when updating inputs.
  system.stateVersion = 7;

  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # Apply only to the dedicated server, never the laptop.
  networking.applicationFirewall.enable = true;
  power.restartAfterPowerFailure = true;
  power.restartAfterFreeze = true;
  power.sleep.allowSleepByPowerButton = false;
  power.sleep.computer = "never";
  power.sleep.display = 10;
  power.sleep.harddisk = 10;

  environment.systemPackages = with pkgs; [
    # SSH starts the app server from the login shell, independent of ChatGPT.app.
    codex
    git
    curl
    jq
    restic
    browser
    verify
    backup
  ];

  # System LaunchDaemon, independent of the desktop session. The pinned
  # module adds only a ts.net resolver. Enroll interactively after activation.
  services.tailscale = {
    enable = true;
    overrideLocalDns = false;
  };
  launchd.daemons.tailscaled.serviceConfig.KeepAlive = true;

  # Homebrew must be installed once, interactively, before activation. Casks
  # are a reproducible manifest, not immutable versions; vendor apps can update.
  homebrew = {
    enableZshIntegration = true;
    enable = true;
    # ChatGPT is the signed-in provisioning channel already present at first boot.
    casks = [ "google-chrome" ];
    onActivation = {
      autoUpdate = false;
      upgrade = false;
      cleanup = "none";
      extraEnv = {
        HOMEBREW_NO_INSTALL_CLEANUP = "1";
        HOMEBREW_NO_AUTOREMOVE = "1";
      };
    };
  };

  # Keep the seed separate from live browser data and app updates.
  system.activationScripts.postActivation.text = pkgs.lib.mkBefore ''
    (
      dir=/Library/Google
      target="$dir/Google Chrome Initial Preferences"
      if [[ ! -e "$dir" ]]; then /usr/bin/install -d -o root -g wheel -m 0755 "$dir"; fi
      [[ ! -L "$dir" && "$(/usr/bin/stat -f %u "$dir")" = 0 &&
         ! -L "$target" && ( ! -e "$target" || -f "$target" ) ]] ||
        { echo "Review Chrome initial preferences location" >&2; exit 1; }
      /usr/bin/install -C -o root -g wheel -m 0644 ${chromeInitial} "$target"
      /usr/bin/cmp -s ${chromeInitial} "$target"
    )
    ${chromeExtension} install
  '';

  # Google Updater installs releases. Chrome can relaunch with no open
  # windows. Audit updater registration and pending relaunches overnight.
  launchd.user.agents.mac-mini-chrome-updates.serviceConfig = {
    Label = "org.nixos.mac-mini-chrome-updates";
    ProgramArguments = [ "${browser}/bin/mac-mini-browser" "updates" ];
    StartCalendarInterval = { Hour = 3; Minute = 15; };
    LimitLoadToSessionType = "Aqua";
  };

  # Scheduled while the dedicated account is logged in. The wrapper is inert
  # until the user chooses backup data/destination and creates its opt-in marker.
  launchd.user.agents.mac-mini-backup = {
    environment = {
      HOME = "/Users/${username}";
      PATH = "${pkgs.restic}/bin:/usr/bin:/bin:/usr/sbin:/sbin";
    };
    serviceConfig = {
      Label = "org.nixos.mac-mini-backup";
      ProgramArguments = [ "${backup}/bin/mac-mini-backup" "scheduled" ];
      StartCalendarInterval = { Hour = 2; Minute = 0; };
    };
  };

  # Do not configure automatic login, FileVault or privacy permissions
  # here. Review and provision access separately at the physical Mac.
}
