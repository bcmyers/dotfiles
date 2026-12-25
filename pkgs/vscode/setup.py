"""Apply one pinned VS Code extension set to an existing desktop or SSH server."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys


def server_cli(root):
    # Remote - SSH can keep several client-matched server builds side by side.
    candidates = []
    for cli in root.glob("cli/servers/Stable-*/server/bin/code-server"):
        product = cli.parents[1] / "product.json"
        if not product.is_file() or not os.access(cli, os.X_OK):
            continue
        data = json.loads(product.read_text())
        if cli.parents[2].name == f"Stable-{data['commit']}":
            candidates.append((tuple(map(int, data["version"].split("."))), cli))
    if not candidates:
        raise SystemExit("Connect with Remote - SSH once to install VS Code Server on the mini.")
    return [max(candidates)[1], "--server-data-dir", root,
            "--extensions-dir", root / "extensions", "--telemetry-level", "off"]


def desktop_cli():
    app = Path("Visual Studio Code.app/Contents/Resources/app/bin/code")
    for directory in (Path("/Applications"), Path.home() / "Applications"):
        if os.access(directory / app, os.X_OK):
            return [directory / app]
    raise SystemExit("Install Visual Studio Code in Applications on the MacBook first.")


def installed(cli):
    output = subprocess.check_output([*cli, "--list-extensions", "--show-versions"], text=True)
    versions = {}
    for line in output.splitlines():
        name, separator, version = line.strip().rpartition("@")
        if separator:
            versions[name.lower()] = version
    return versions


def sync_extensions(cli, extensions, check, sync):
    current = installed(cli)
    pending = [e for e in extensions if current.get(e["id"]) != e["version"]]
    drift = [e for e in pending if e["id"] in current]
    if (check and pending) or (drift and not sync):
        for e in pending:
            print(f"{e['id']}: {current.get(e['id'], 'missing')} -> {e['version']}", file=sys.stderr)
        raise SystemExit("Run setup to install missing extensions. Use --sync to replace differing versions.")
    for e in pending:
        args = ["--force"] if e["id"] in current else []
        subprocess.run([*cli, "--install-extension", e["vsix"], *args], check=True)
    if pending:
        current = installed(cli)
    for e in extensions:
        if current.get(e["id"]) != e["version"]:
            raise SystemExit(f"VS Code did not register {e['id']}@{e['version']}")
    print(f"Verified {len(extensions)} pinned extensions, {len(pending)} installed or updated.")


def configure_tools(root, tools, check):
    # Keep the tools alive across Nix garbage collection without replacing the
    # user's default profile. Only the link changes when nixpkgs is updated.
    link = root / "nix-tools"
    settings = root / "data/Machine/settings.json"
    desired = {
        "nix.enableLanguageServer": True,
        "nix.serverPath": str(link / "bin/nixd"),
        "nix.serverSettings": {"nixd": {"formatting": {"command": [str(link / "bin/nixfmt")]}}},
        "shellcheck.executablePath": str(link / "bin/shellcheck"),
        "shfmt.executablePath": str(link / "bin/shfmt"),
    }
    if link.exists() and not link.is_symlink():
        raise SystemExit(f"Refusing to replace {link}")
    if settings.exists() or settings.is_symlink():
        try:
            existing = json.loads(settings.read_text())
        except (OSError, ValueError):
            existing = None
        if not isinstance(existing, dict) or any(existing.get(k) != v for k, v in desired.items()):
            raise SystemExit(f"Preserved {settings}. Merge these remote settings manually:\n"
                             + json.dumps(desired, indent=2))
    elif check:
        raise SystemExit(f"Missing {settings}")
    if link.resolve() != Path(tools):
        if check:
            raise SystemExit("Nix tools need setup.")
        subprocess.run(["nix", "--extra-experimental-features", "nix-command", "build",
                        "--offline", "--out-link", link, tools], check=True)
    for tool in ("nixd", "nixfmt", "shellcheck", "shfmt"):
        if not os.access(link / "bin" / tool, os.X_OK):
            raise SystemExit(f"Missing {tool} in {link}")
    if not settings.exists():
        settings.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        with settings.open("x") as handle:
            json.dump(desired, handle, indent=2)
            handle.write("\n")
    print("Verified remote Nix and shell tooling.")


def main(profile, argv):
    remote = profile["name"] == "mini"
    parser = argparse.ArgumentParser(prog=f"vscode-{profile['name']}", description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="Report drift without installing anything")
    mode.add_argument("--sync", action="store_true", help="Also replace different versions of managed extensions")
    if not remote:
        parser.add_argument("--open", metavar="HOST", help="Open the mini's dotfiles over Remote - SSH")
    args = parser.parse_args(argv)
    if os.geteuid() == 0:
        parser.error("Run as your normal user.")
    os.umask(0o077)
    if remote:
        root = Path.home() / ".vscode-server"
        cli = server_cli(root)
        configure_tools(root, profile["tools"], args.check)
    else:
        if args.open is not None and (args.check or not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9.-]*", args.open)):
            parser.error("Use --open with a hostname and without --check.")
        cli = desktop_cli()
    sync_extensions(cli, profile["extensions"], args.check, args.sync)
    if not remote and args.open:
        user = profile["username"]
        subprocess.run([*cli, "--new-window", "--remote", f"ssh-remote+{user}@{args.open}",
                        f"/Users/{user}/dotfiles"], check=True)


if __name__ == "__main__":
    main(json.loads(Path(sys.argv[1]).read_text()), sys.argv[2:])
