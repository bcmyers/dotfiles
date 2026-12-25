{ lib, ... }:
{
  # Windsurf is a personal opt-in because it sends editor context to a hosted
  # service. It is deliberately absent from the work profile.
  dotfiles.neovim.pluginPins."windsurf.vim" = rec {
    src = "https://github.com/Exafunction/windsurf.vim";
    rev = "3c0a4f8a7be75113a6e19be13b7cc37210d6e26a";
    version = "'${rev}'";
  };
  programs.neovim.initLua = lib.mkAfter (builtins.readFile ../../files/nvim/windsurf.lua);
}
