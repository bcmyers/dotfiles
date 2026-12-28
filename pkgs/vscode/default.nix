{ pkgs, username }:
let
  inherit (pkgs) lib vscode-extensions;
  # Install original, hash-checked Marketplace archives with Microsoft's CLI.
  # This keeps VS Code's own extension registry and the user's additions intact.
  bundle =
    name: extensions:
    pkgs.writeText "vscode-${name}.json" (
      builtins.toJSON {
        inherit name username;
        extensions = map (extension: {
          id = lib.toLower extension.vscodeExtUniqueId;
          inherit (extension) version;
          vsix = extension.src;
        }) extensions;
        tools =
          if name == "mini" then
            pkgs.buildEnv {
              name = "vscode-mini-tools";
              paths = with pkgs; [
                nixd
                nixfmt
                shellcheck
                shfmt
              ];
              pathsToLink = [ "/bin" ];
            }
          else
            null;
      }
    );

  mini = bundle "mini" (
    with vscode-extensions;
    [
      jnoortheen.nix-ide
      timonwong.shellcheck
      mkhl.shfmt
      ms-pyright.pyright
      charliermarsh.ruff
      redhat.vscode-yaml
      tamasfe.even-better-toml
      sumneko.lua
      davidanson.vscode-markdownlint
      github.vscode-github-actions
    ]
  );

  # Install the two pack members first to avoid an unpinned marketplace lookup.
  macbook = bundle "macbook" (
    with vscode-extensions;
    [
      ms-vscode-remote.remote-ssh-edit
      ms-vscode.remote-explorer
      ms-vscode-remote.remote-ssh
    ]
  );

  setup =
    name: manifest:
    pkgs.writeShellApplication {
      name = "vscode-${name}";
      text = ''
        exec ${pkgs.python3}/bin/python3 -I ${./setup.py} ${manifest} "$@"
      '';
    };
in
{
  packages = {
    vscode-mini = setup "mini" mini;
    vscode-macbook = setup "macbook" macbook;
  };
  check = pkgs.runCommand "check-vscode-profiles" { } ''
    ${pkgs.python3}/bin/python3 -IB ${./test.py} ${./setup.py} ${mini} ${macbook}
    touch "$out"
  '';
}
