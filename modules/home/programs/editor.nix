{
  config,
  lib,
  pkgs,
  ...
}:
let
  shared = builtins.fromJSON (builtins.readFile ../../../files/nvim/nvim-pack-lock.json);
  lockfile = pkgs.writeText "nvim-pack-lock.json" (
    builtins.toJSON { plugins = config.dotfiles.neovim.pluginPins; }
  );
in
{
  options.dotfiles.neovim.pluginPins = lib.mkOption {
    type = lib.types.attrsOf (lib.types.attrsOf lib.types.str);
    description = "vim.pack entries to seed for this account. Neovim fetches even inactive locked plugins.";
  };

  config = {
    dotfiles.neovim.pluginPins = shared.plugins;

    programs.neovim = {
      enable = true;
      defaultEditor = true;
      initLua = builtins.readFile ../../../files/nvim/init.lua;
      package = pkgs.neovim-unwrapped;
      viAlias = true;
      vimAlias = true;
      withNodeJs = true;
      withPython3 = true;
    };

    xdg.configFile = {
      "nvim/after".source = ../../../files/nvim/after;
    };

    # vim.pack rewrites its lockfile when synchronizing cached plugin checkouts.
    # Seed a writable copy of the tracked pins instead of a Nix-store symlink.
    home.activation.nvimLockfile = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      run ${pkgs.coreutils}/bin/install -Dm644 \
        ${lockfile} \
        ${lib.escapeShellArg "${config.xdg.configHome}/nvim/nvim-pack-lock.json"}
    '';
  };
}
