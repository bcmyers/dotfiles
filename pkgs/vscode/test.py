"""Validate the real VSIX files, then exercise both launchers without a GUI."""
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
from unittest.mock import patch
import zipfile

script, mini_path, macbook_path = map(Path, sys.argv[1:])
spec = importlib.util.spec_from_file_location("setup", script)
setup = importlib.util.module_from_spec(spec)
spec.loader.exec_module(setup)
mini, macbook = (json.loads(p.read_text()) for p in (mini_path, macbook_path))


def rejects(call):
    try:
        call()
    except SystemExit as error:
        assert error.code
        return
    raise AssertionError("Expected the command to refuse this request")


def validate(profile):
    ids = set()
    for item in profile["extensions"]:
        with zipfile.ZipFile(item["vsix"]) as archive:
            manifest = json.loads(archive.read("extension/package.json").decode("utf-8-sig"))
        name = f"{manifest['publisher']}.{manifest['name']}".lower()
        assert name == item["id"] and name not in ids
        assert item["version"] == manifest["version"]
        assert (manifest.get("extensionKind") == ["ui"]) == (profile["name"] == "macbook")
        for dependency in ("extensionPack", "extensionDependencies"):
            assert set(manifest.get(dependency, [])) <= ids, (name, dependency)
        ids.add(name)
    return ids


remote, local = validate(mini), validate(macbook)
assert remote and not remote & local
assert "ms-vscode-remote.remote-ssh" in local
assert "jnoortheen.nix-ide" in remote
tools = Path(mini["tools"])
for name in ("nixd", "nixfmt", "shellcheck", "shfmt"):
    subprocess.run([tools / "bin" / name, "--version"], check=True)

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    rejects(lambda: setup.server_cli(root))
    for commit, version in [("aaa", "1.99.1"), ("bbb", "1.100.0")]:
        server = root / "cli/servers" / f"Stable-{commit}" / "server"
        (server / "bin").mkdir(parents=True)
        cli = server / "bin/code-server"
        cli.touch(mode=0o700)
        (server / "product.json").write_text(json.dumps({"commit": commit, "version": version}))
    assert setup.server_cli(root)[0] == cli

    (root / "nix-tools").symlink_to(tools)
    rejects(lambda: setup.configure_tools(root, tools, True))
    setup.configure_tools(root, tools, False)
    settings = root / "data/Machine/settings.json"
    data = json.loads(settings.read_text())
    assert data["nix.enableLanguageServer"]
    assert Path(data["nix.serverPath"]).resolve() == (tools / "bin/nixd").resolve()
    settings.write_text(json.dumps({**data, "editor.tabSize": 3}))
    before = settings.read_bytes()
    setup.configure_tools(root, tools, False)
    setup.configure_tools(root, tools, True)
    assert settings.read_bytes() == before
    settings.write_text("// existing custom settings\n{}")
    rejects(lambda: setup.configure_tools(root, tools, False))
    assert settings.read_text().startswith("// existing")

extensions = mini["extensions"]
present = {e["id"]: e["version"] for e in extensions}
present["unrelated.extension"] = "1.0.0"
missing = extensions[0]
partial = present.copy()
del partial[missing["id"]]
with patch.object(setup, "installed", return_value=present), patch.object(subprocess, "run") as run:
    setup.sync_extensions(["code"], extensions, False, False)
    run.assert_not_called()
with patch.object(setup, "installed", side_effect=[partial, partial, present]), patch.object(subprocess, "run") as run:
    rejects(lambda: setup.sync_extensions(["code"], extensions, True, False))
    setup.sync_extensions(["code"], extensions, False, False)
    run.assert_called_once_with(["code", "--install-extension", missing["vsix"]], check=True)
wrong = {**present, missing["id"]: "0.0.0"}
with patch.object(setup, "installed", side_effect=[wrong, wrong, present]), patch.object(subprocess, "run") as run:
    rejects(lambda: setup.sync_extensions(["code"], extensions, False, False))
    setup.sync_extensions(["code"], extensions, False, True)
    run.assert_called_once_with(["code", "--install-extension", missing["vsix"], "--force"], check=True)
with patch.object(setup, "desktop_cli", return_value=["code"]), patch.object(setup, "installed",
        return_value={e["id"]: e["version"] for e in macbook["extensions"]}), patch.object(subprocess, "run") as run:
    setup.main(macbook, ["--open", "example-mini"])
    user = macbook["username"]
    run.assert_called_once_with(["code", "--new-window", "--remote", f"ssh-remote+{user}@example-mini",
                                 f"/Users/{user}/dotfiles"], check=True)
print("VS Code archive, platform, settings, drift and launcher tests passed.")
