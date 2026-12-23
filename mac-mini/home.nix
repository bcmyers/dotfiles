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

  # Seed a fresh local browser profile once. Chrome owns the live profile.
  home.file."Library/Application Support/Google/Chrome/Google Chrome Initial Preferences".text =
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
    };

  programs.home-manager.enable = true;
}
