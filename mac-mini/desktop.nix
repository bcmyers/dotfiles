{
  lib,
  pkgs,
  username,
  ...
}:
let
  magicMouse = {
    MouseButtonMode = "TwoButton";
    MouseOneFingerDoubleTapGesture = 0; # Smart Zoom off
    MouseMomentumScroll = true;
    MouseTwoFingerHorizSwipeGesture = 0; # Switch Spaces off
    MouseTwoFingerDoubleTapGesture = 0; # Mission Control off
  };

  # macOS can deny writes to this domain from the deployment service.
  # Run separately as the primary user so a denial cannot abort activation.
  accessibility = pkgs.writeShellScriptBin "mac-mini-accessibility" ''
    set -eu
    if [[ $(/usr/bin/id -un) != ${lib.escapeShellArg username} ]]; then
      echo "Run as the mini's primary user without sudo." >&2
      exit 1
    fi

    status=0
    set_preference() {
      if ! /usr/bin/defaults write com.apple.universalaccess "$@"; then
        echo "Could not write Accessibility preference $1" >&2
        status=1
      fi
    }

    set_preference reduceMotion -bool true
    set_preference reduceTransparency -bool true
    set_preference mouseDriverCursorSize -float 1.0
    set_preference closeViewScrollWheelToggle -bool false
    set_preference closeViewZoomFollowsFocus -bool false
    exit "$status"
  '';

  wallpaper = pkgs.runCommand "mac-mini-charcoal.png" { } ''
    ${pkgs.imagemagick}/bin/magick -size 128x128 'xc:#1E1E1E' -strip "PNG24:$out"
  '';

  # Call AppKit directly in the user's session, without scripting Finder.
  setWallpaper = pkgs.writeText "mac-mini-wallpaper.js" ''
    ObjC.import("AppKit");

    function run(args) {
      const image = $.NSURL.fileURLWithPath(args[0]);
      const workspace = $.NSWorkspace.sharedWorkspace;
      // A headless mini can take a few seconds to expose a display at login.
      for (let i = 0; i < 10 && !Number($.NSScreen.screens.count); i++) {
        $.NSThread.sleepForTimeInterval(1);
      }
      const screens = $.NSScreen.screens;
      if (!Number(screens.count)) throw new Error("No display available at login");
      for (let i = 0; i < screens.count; i++) {
        const screen = screens.objectAtIndex(i);
        const error = Ref();
        if (!workspace.setDesktopImageURLForScreenOptionsError(
          image, screen, $.NSDictionary.dictionary, error
        )) {
          throw new Error(ObjC.unwrap(error[0].localizedDescription));
        }
      }
    }
  '';
in
{
  environment.systemPackages = [ accessibility ];

  # macOS requires interactive installation. Keep the identifiers stable so
  # reinstalling the profile updates the same user-scoped restriction.
  environment.etc."mac-mini/local-folders.mobileconfig".text =
    lib.generators.toPlist { escape = true; }
      {
        PayloadType = "Configuration";
        PayloadVersion = 1;
        PayloadScope = "User";
        PayloadIdentifier = "com.bcmyers.mac-mini.local-folders";
        PayloadUUID = "B5614952-30F4-4608-88D3-CC4246207765";
        PayloadDisplayName = "Mac mini – Local Desktop and Documents";
        PayloadDescription = "Keep Desktop and Documents local to this account. Other iCloud Drive folders remain available.";
        PayloadContent = [
          {
            PayloadType = "com.apple.applicationaccess";
            PayloadVersion = 1;
            PayloadIdentifier = "com.bcmyers.mac-mini.local-folders.restrictions";
            PayloadUUID = "EADD59BD-6B9E-4385-8E0B-67E9EA38685F";
            PayloadDisplayName = "Disable iCloud Desktop and Documents sync";
            allowCloudDesktopAndDocuments = false;
          }
        ];
      };

  launchd.user.agents.mac-mini-wallpaper.serviceConfig = {
    Label = "org.nixos.mac-mini-wallpaper";
    ProgramArguments = [
      "/usr/bin/osascript"
      "-l"
      "JavaScript"
      "${setWallpaper}"
      "${wallpaper}"
    ];
    RunAtLoad = true;
    LimitLoadToSessionType = "Aqua";
  };

  system.keyboard = {
    enableKeyMapping = true;
    remapCapsLockToControl = true;
    swapLeftCtrlAndFn = false;
    swapLeftCommandAndLeftAlt = false;
    swapRightCommandAndRightOption = false;
  };

  # The screen saver timer is per host. Write only idleTime to preserve
  # the user's selected screen saver and its options.
  system.activationScripts.userDefaults.text = lib.mkAfter ''
    launchctl asuser "$(id -u -- ${lib.escapeShellArg username})" \
      sudo --user=${lib.escapeShellArg username} -- \
      /usr/bin/defaults -currentHost write com.apple.screensaver idleTime -int 300
  '';

  system.defaults = {
    screensaver = {
      askForPassword = true;
      askForPasswordDelay = 0;
    };

    WindowManager = {
      GloballyEnabled = false; # Stage Manager
      AutoHide = false; # Show recent apps in Stage Manager
      AppWindowGroupingBehavior = true; # Show all windows at once
      HideDesktop = false; # Show desktop items in Stage Manager
      StandardHideDesktopIcons = false;
      StandardHideWidgets = true;
      StageManagerHideWidgets = true;
      # Only a wallpaper click in Stage Manager should reveal the desktop.
      EnableStandardClickToShowDesktop = false;

      EnableTilingByEdgeDrag = true;
      EnableTopTilingByEdgeDrag = true;
      EnableTiledWindowMargins = false;
      EnableTilingOptionAccelerator = true;
    };

    ".GlobalPreferences"."com.apple.mouse.scaling" = 3.0;

    NSGlobalDomain = {
      AppleMetricUnits = 1;
      AppleMeasurementUnits = "Centimeters";
      AppleTemperatureUnit = "Celsius";
      AppleICUForce24HourTime = true;

      AppleInterfaceStyle = "Dark";
      AppleInterfaceStyleSwitchesAutomatically = false;
      _HIHideMenuBar = false;
      NSMenuEnableActionImages = true;
      AppleIconAppearanceTheme = "RegularAutomatic";
      AppleReduceDesktopTinting = true;
      NSTableViewDefaultSizeMode = 2; # Medium sidebar icons
      AppleShowScrollBars = "Always";
      AppleScrollerPagingBehavior = false; # Move one page per click
      "com.apple.swipescrolldirection" = true;
      "com.apple.trackpad.scaling" = 3.0;
      "com.apple.springing.enabled" = true;
      "com.apple.springing.delay" = 0.5;
      AppleEnableSwipeNavigateWithScrolls = true;
      AppleEnableMouseSwipeNavigateWithScrolls = false;
      NSScrollAnimationEnabled = false;
      NSAutomaticWindowAnimationsEnabled = false;
      NSUseAnimatedFocusRing = false;
      NSWindowResizeTime = 0.0;
      NSWindowShouldDragOnGesture = true;
      AppleWindowTabbingMode = "always";
      AppleSpacesSwitchOnActivate = true;
      NSDisableAutomaticTermination = false;

      NSTextShowsControlCharacters = false;
      NSAutomaticCapitalizationEnabled = false;
      NSAutomaticSpellingCorrectionEnabled = false;
      NSAutomaticPeriodSubstitutionEnabled = false;
      NSAutomaticQuoteSubstitutionEnabled = false;
      NSAutomaticDashSubstitutionEnabled = false;
      NSAutomaticInlinePredictionEnabled = false;

      ApplePressAndHoldEnabled = true;
      KeyRepeat = 2;
      InitialKeyRepeat = 15;
      AppleKeyboardUIMode = 2; # Keyboard navigation on macOS Sonoma and later
      "com.apple.keyboard.fnState" = true;

      # Keep the system alert tone and mute alerts independently of media.
      "com.apple.sound.beep.volume" = 0.0;
      "com.apple.sound.beep.feedback" = 0;

      NSNavPanelExpandedStateForSaveMode = true;
      NSNavPanelExpandedStateForSaveMode2 = true;
      PMPrintingExpandedStateForPrint = true;
      PMPrintingExpandedStateForPrint2 = true;
      NSDocumentSaveNewDocumentsToCloud = false;
    };

    hitoolbox.AppleFnUsageType = "Do Nothing";

    SoftwareUpdate.AutomaticallyInstallMacOSUpdates = true;
    LaunchServices.LSQuarantine = true;

    loginwindow = {
      GuestEnabled = false;
      SHOWFULLNAME = false; # Show the user list
      HideUserAvatarAndName = false;
      LoginwindowText = "";
      SleepDisabled = true;
      RestartDisabled = false;
      ShutDownDisabled = true;
      RestartDisabledWhileLoggedIn = false;
      ShutDownDisabledWhileLoggedIn = true;
      PowerOffDisabledWhileLoggedIn = true;
    };

    ActivityMonitor = {
      IconType = 0; # Standard application icon
      OpenMainWindow = true;
      ShowCategory = 100; # All processes
      SortColumn = "CPUUsage";
      SortDirection = 0; # Descending
    };

    iCal = {
      CalendarSidebarShown = true;
      "TimeZone support enabled" = true;
      "first day of week" = "System Setting";
    };

    # Use the two mouse domains macOS writes on the mini. The pinned
    # nix-darwin mouse module targets a different Bluetooth domain.
    CustomUserPreferences = {
      "com.apple.AppleMultitouchMouse" = magicMouse;
      "com.apple.driver.AppleBluetoothMultitouch.mouse" = magicMouse;
    };

    trackpad = {
      Clicking = false;
      FirstClickThreshold = 1; # Medium
      ForceSuppressed = true;
      ActuateDetents = true;
      ActuationStrength = 1; # Silent clicking off
      TrackpadRightClick = true;
      TrackpadCornerSecondaryClick = 0; # Two-finger right-click only
      Dragging = false;
      DragLock = false;
      TrackpadThreeFingerDrag = false;
      TrackpadThreeFingerTapGesture = 0; # Look Up off
      TrackpadPinch = true;
      TrackpadRotate = true;
      TrackpadTwoFingerDoubleTapGesture = true;
      TrackpadTwoFingerFromRightEdgeSwipeGesture = 3; # Notification Center
      TrackpadMomentumScroll = true;
      TrackpadThreeFingerHorizSwipeGesture = 2; # Switch Spaces
      TrackpadFourFingerHorizSwipeGesture = 0;
      TrackpadThreeFingerVertSwipeGesture = 2; # Mission Control and App Exposé
      TrackpadFourFingerVertSwipeGesture = 0;
    };

    screencapture = {
      target = "file";
      type = "png";
      location = "/Users/${username}/Desktop";
      include-date = true;
      show-thumbnail = false;
      disable-shadow = true;
      save-selections = true;
    };

    menuExtraClock = {
      IsAnalog = false;
      Show24Hour = true;
      ShowAMPM = false;
      ShowSeconds = true;
      ShowDate = 1; # Always
      ShowDayOfMonth = true;
      ShowDayOfWeek = true;
      FlashDateSeparators = false;
    };

    controlcenter = {
      Bluetooth = false;
      Sound = false;
      Display = false;
      AirDrop = false;
      FocusModes = false;
      NowPlaying = false;
    };

    desktopservices = {
      DSDontWriteNetworkStores = true;
      DSDontWriteUSBStores = true;
    };

    finder = {
      AppleShowAllExtensions = true;
      AppleShowAllFiles = true;
      FXEnableExtensionChangeWarning = false;
      FXPreferredViewStyle = "Nlsv"; # List view
      ShowPathbar = true;
      ShowStatusBar = true;
      _FXShowPosixPathInTitle = true;
      QuitMenuItem = false;
      _FXEnableColumnAutoSizing = true;
      _FXSortFoldersFirst = false;
      FXDefaultSearchScope = "SCev"; # This Mac
      NewWindowTarget = "Home";
      FXRemoveOldTrashItems = false;

      CreateDesktop = true;
      ShowHardDrivesOnDesktop = true;
      ShowExternalHardDrivesOnDesktop = true;
      ShowMountedServersOnDesktop = true;
      ShowRemovableMediaOnDesktop = true;
      _FXSortFoldersFirstOnDesktop = false;
    };

    dock = {
      persistent-apps = [
        "/Applications/ChatGPT.app"
        "/Applications/Firefox.app"
        "/System/Applications/Utilities/Terminal.app"
        "/System/Applications/System Settings.app"
      ];
      persistent-others = [ ];
      static-only = false; # Keep pinned apps visible when closed
      show-recents = false;
      show-process-indicators = true;
      launchanim = false;
      showhidden = true;
      scroll-to-open = false;
      enable-spring-load-actions-on-all-items = false;
      mouse-over-hilite-stack = false;
      slow-motion-allowed = false;
      minimize-to-application = true;
      mineffect = "scale";
      autohide = false;
      orientation = "bottom";
      tilesize = 48;
      magnification = false;

      # Mission Control
      appswitcher-all-displays = true;
      mru-spaces = false;
      expose-animation-duration = 0.0;
      expose-group-apps = true;
      showMissionControlGestureEnabled = true;
      showAppExposeGestureEnabled = true;
      showDesktopGestureEnabled = false;

      # Hot corners: 1 disables the action, 5 starts the screen saver.
      wvous-tl-corner = 1;
      wvous-tr-corner = 1;
      wvous-bl-corner = 1;
      wvous-br-corner = 5;
    };

    # Give each display its own Spaces.
    spaces.spans-displays = false;
  };
}
