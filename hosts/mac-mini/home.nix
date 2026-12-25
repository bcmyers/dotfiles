{
  config,
  lib,
  pkgs,
  ...
}:
{
  home.stateVersion = "26.11";
  home.activation.prepareDeveloperWorkspace = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if [[ -L "$HOME/dev" || ( -e "$HOME/dev" && ( ! -d "$HOME/dev" || ! -O "$HOME/dev" ) ) ]]; then
      echo "Expected a user-owned directory at ~/dev" >&2
      exit 1
    fi
    if [[ -d "$HOME/dev" ]] && (( 8#$(/usr/bin/stat -f %Lp "$HOME/dev") & 0022 )); then
      echo "Remove group/other write access to ~/dev before trusting it" >&2
      exit 1
    fi
    if [[ ! -d "$HOME/dev" ]]; then
      run /bin/mkdir -m 700 "$HOME/dev"
    fi
  '';

  programs.zsh.enable = true;
  programs.direnv = {
    enable = true;
    enableZshIntegration = true;
    nix-direnv.enable = true;
    # Delimit the prefix so sibling names such as dev-staging stay untrusted.
    config.whitelist.prefix = [ "${config.home.homeDirectory}/dev/" ];
  };

  programs.git = {
    enable = true;
    lfs.enable = true;
    settings = {
      user.useConfigOnly = true;
      gpg.ssh.allowedSignersFile = "~/.config/git/mini-signers";
    };
    includes = [ { path = "~/.config/git/mini-identity"; } ];
    signing = {
      format = "ssh";
      signer = "/usr/bin/ssh-keygen";
      key = "~/.ssh/github_signing";
      signByDefault = true;
    };
  };

  # The public server host key is published at https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints
  home.file.".ssh/config".text = ''
    Host github.com
      User git
      IdentityFile ~/.ssh/github_auth
      IdentitiesOnly yes
      StrictHostKeyChecking yes
      UserKnownHostsFile ~/.ssh/github_known_hosts
    Host *
      ForwardAgent no
  '';
  home.file.".ssh/github_known_hosts".text = ''
    github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl
  '';

  # Small baseline from the existing dotfiles; install project-specific
  # compilers and language runtimes through each project's own devShell.
  home.packages = with pkgs; [
    age
    sops
    (writeShellScriptBin "mac-mini-identity" (builtins.readFile ../../mac-mini/scripts/identity.sh))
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
