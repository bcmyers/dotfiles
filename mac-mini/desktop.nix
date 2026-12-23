{
  system.defaults = {
    WindowManager = {
      StandardHideWidgets = true;
      StageManagerHideWidgets = true;
      # Only a wallpaper click in Stage Manager should reveal the desktop.
      EnableStandardClickToShowDesktop = false;
    };

    dock = {
      persistent-apps = [
        "/Applications/ChatGPT.app"
        "/Applications/Firefox.app"
        "/System/Applications/Utilities/Terminal.app"
        "/System/Applications/System Settings.app"
      ];
      persistent-others = [ ];
      show-recents = false;
      minimize-to-application = true;
      autohide = true;
      tilesize = 48;
    };
  };
}
