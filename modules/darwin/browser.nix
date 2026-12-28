{ pkgs, username, ... }:
let
  # Chrome reads this at first launch. No deployment process needs access
  # to a user's protected Chrome directory or existing profile.
  chromeInitial = pkgs.writeText "chrome-initial-preferences.json" (
    builtins.toJSON {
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
    }
  );
  # OpenAI's ChatGPT browser control extension. Chrome downloads and updates
  # it from the Web Store and prompts each user before granting permissions.
  extensionId = "hehggadaopoacecdllhhajmbjkdcmajg";
  extensionManifest = pkgs.writeText "${extensionId}.json" (
    builtins.toJSON {
      external_update_url = "https://clients2.google.com/service/update2/crx";
    }
  );
  chromeExtension = pkgs.writeShellScript "mac-mini-chrome-extension" (
    ''
      export PATH=/usr/bin:/bin:/usr/sbin:/sbin
      library=/Library
      extensionId=${extensionId}
      manifest=${extensionManifest}
    ''
    + builtins.readFile ../../scripts/mac-mini/browser/chrome-extension.sh
  );
  browser = pkgs.writeShellScriptBin "mac-mini-browser" (
    ''
      export PATH=/usr/bin:/bin:/usr/sbin:/sbin
      account=${pkgs.lib.escapeShellArg username}
      handlers=${../../scripts/mac-mini/browser/browser-default.swift}
      json=${pkgs.jq}/bin/jq
      extension=${chromeExtension}
    ''
    + builtins.readFile ../../scripts/mac-mini/browser/browser.sh
  );
in
{
  environment.systemPackages = [ browser ];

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
    ProgramArguments = [
      "${browser}/bin/mac-mini-browser"
      "updates"
    ];
    StartCalendarInterval = {
      Hour = 3;
      Minute = 15;
    };
    LimitLoadToSessionType = "Aqua";
  };
}
