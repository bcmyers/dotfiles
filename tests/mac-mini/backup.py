"""A complete backup and restore in a private, temporary local restic repository."""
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
print("Verified physical path exclusions and a local restic restore.")
