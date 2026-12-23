{ pkgs, ... }:
{
  home.stateVersion = "26.11";

  # Small baseline from the existing dotfiles; install project-specific
  # compilers and language runtimes through each project's own devShell.
  home.packages = with pkgs; [
    gh
    htop
    ripgrep
    fd
    fzf
    tmux
    neovim
    shellcheck
    shfmt
    wget
  ];

  programs.home-manager.enable = true;
}
