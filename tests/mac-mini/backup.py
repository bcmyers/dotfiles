"""A complete backup and restore in a private, temporary local restic repository."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp).resolve()
    home = root / "home"
    config = home / ".config/mac-mini/backup"
    config.mkdir(mode=0o700, parents=True)
    paths = config / "paths"
    for name, content in (("password", "fixture only"), ("repository", str(root / "repo")),
                          ("paths", "")):
        file = config / name
        file.write_text(content + "\n")
        file.chmod(0o600)
    env = dict(HOME=str(home), PATH=sys.argv[1] + ":/usr/bin:/bin:/usr/sbin:/sbin",
               RESTIC_CACHE_DIR=str(root / "cache"), TMPDIR=str(root))
    restic = ["restic", "--repository-file", str(config / "repository"),
              "--password-file", str(config / "password")]

    def run(*args):
        subprocess.run(args, env=env, check=True, timeout=90, stdout=subprocess.DEVNULL)

    run(*restic, "init")
    alias = root / "alias"
    alias.symlink_to(home / ".config")
    for private in (alias / "mac-mini/backup/password", config, config / "../backup/paths"):
        paths.write_text(str(private) + "\n")
        result = subprocess.run(["mac-mini-backup", "dry-run"], env=env, capture_output=True,
                                text=True, timeout=20)
        assert result.returncode and "Private backup configuration" in result.stderr, result
    data = home / "a file with spaces"
    data.write_text("preserved")
    paths.write_text(str(home) + "\n")
    run("mac-mini-backup", "dry-run")
    run("mac-mini-backup", "backup")
    run("mac-mini-backup", "check")
    target = root / "restored"
    run(*restic, "restore", "latest", "--target", str(target))
    restored = target / home.relative_to("/")
    assert (restored / data.name).read_text() == "preserved"
    assert not (restored / ".config/mac-mini/backup").exists()

    def refused(action):
        result = subprocess.run(["mac-mini-backup", action], env=env, capture_output=True, timeout=30)
        assert result.returncode, (action, result.stdout)

    def snapshots():
        return json.loads(subprocess.check_output([*restic, "snapshots", "--json"], env=env, timeout=30))

    run("mac-mini-backup", "enable-after-restore")
    refused("status")
    data.write_text("updated")
    run("mac-mini-backup", "scheduled")
    run("mac-mini-backup", "status")
    assert len(snapshots()) == 2
    other = root / "unrelated"
    other.mkdir()
    (other / "private").write_text("outside the reviewed scope")
    paths.write_text(str(data) + "\n")
    for action in ("scheduled", "status", "enable-after-restore"):
        refused(action)
    paths.write_text(str(home) + "\n")
    repository = config / "repository"
    repository.write_text(str(root / "elsewhere") + "\n")
    refused("scheduled")
    refused("status")
    repository.write_text(str(root / "repo") + "\n")
    # The private config remains in the same place while a selected root or
    # its parent is redirected between the manual drill and the next run.
    parent = home / "Projects"
    project = parent / "example"
    project.mkdir(parents=True)
    (project / "file").write_text("approved")
    paths.write_text(str(project) + "\n")
    run("mac-mini-backup", "backup")
    run("mac-mini-backup", "enable-after-restore")
    project.rename(home / "original")
    project.symlink_to(other)
    refused("scheduled")
    refused("status")
    project.unlink()
    (other / "example").mkdir()
    parent.rename(home / "moved")
    parent.symlink_to(other)
    refused("scheduled")
    assert len(snapshots()) == 3
    parent.unlink()
    (home / "moved").rename(parent)
    (home / "original").rename(project)
    (root / "repo").rename(root / "saved")
    run(*restic, "init")
    refused("scheduled")
    refused("status")
    assert not snapshots()
    run("mac-mini-backup", "disable")
    run("mac-mini-backup", "scheduled")
    refused("status")
print("Verified restore, exclusions, stable scope, redirects, destination changes and opt-out.")
