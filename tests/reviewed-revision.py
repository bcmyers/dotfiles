"""Drive the actual Just tasks with local Git and inert Linux commands."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp).resolve()
    repo = root / "source"
    checkout = root / "checkout"
    tools = root / "bin"
    tools.mkdir()
    log = root / "operations"
    env = dict(PATH=f"{tools}:{os.environ['PATH']}", HOME="/root", LOG=str(log),
               GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull, GIT_ALLOW_PROTOCOL="file")
    for name, command in {
        "uname": 'if [[ $1 == -s ]]; then echo Linux; else echo x86_64; fi',
        "hostname": "echo thinkpad",
        "id": 'if [[ $1 == -u ]]; then echo 0; else echo "$LOGIN"; fi',
        "sudo": 'echo "$*" >> "$LOG"',
        "nix": r'''echo "$*" >> "$LOG"
if [[ $1 == build ]]; then
    case "$FAIL" in
        build) exit 27 ;;
        changed) git switch --detach HEAD^ ;;
    esac
fi''',
    }.items():
        tool = tools / name
        tool.write_text("#!/bin/bash\n" + command + "\n")
        tool.chmod(0o755)

    def git(*args, cwd=repo):
        return subprocess.check_output(["git", *args], env=env, cwd=cwd, text=True,
                                       stderr=subprocess.DEVNULL).strip()

    for name in ("reviewed-revision.sh", "thinkpad/switch.sh", "work-devbox/switch.sh", "nix-flake.sh"):
        target = repo / "scripts" / name
        target.parent.mkdir(exist_ok=True, parents=True)
        shutil.copy2(Path("scripts") / name, target)
    thinkpad = repo / "scripts/thinkpad/switch.sh"
    thinkpad.write_text(thinkpad.read_text().replace("/etc/NIXOS", "NIXOS"))
    (repo / "NIXOS").touch()
    recipes = Path("justfile").read_text()
    (repo / "justfile").write_text(recipes.replace("check: check-secrets", "check:\n    test \"$FAIL\" != check\n\nunused: check-secrets"))
    git("init", "-q")
    git("config", "user.name", "Fixture")
    git("config", "user.email", "fixture@example.invalid")
    git("add", ".")
    git("commit", "-qm", "first")
    old = git("rev-parse", "HEAD")
    git("clone", "-q", str(repo), str(checkout))
    git("switch", "--detach", old, cwd=checkout)
    git("commit", "--allow-empty", "-qm", "second")
    new = git("rev-parse", "HEAD")

    for host in ("work-devbox", "thinkpad"):
        def run(task, revision, fail="", success=False):
            log.write_text("")
            result = subprocess.run(["just", f"{task}-{host}", revision], cwd=checkout,
                                    env=dict(env, FAIL=fail, LOGIN="root" if host == "work-devbox" else "bcmyers"),
                                    text=True, capture_output=True, timeout=30)
            calls = log.read_text()
            assert (result.returncode == 0) == success, (result, calls)
            assert (" switch" in calls) == success, calls
            if success:
                assert git("rev-parse", "HEAD", cwd=checkout) == revision
                assert calls.count(f"?rev={revision}&shallow=1#") == 3, calls

        git("switch", "--detach", old, cwd=checkout)
        run("update", "bad")
        run("update", "0" * 40)
        run("switch", new)
        (checkout / "unreviewed").touch()
        run("update", new)
        (checkout / "unreviewed").unlink()
        if host == "thinkpad":
            run("update", new, "check")
        run("update", new, "build")
        run("update", new, "changed")
        run("update", new, success=True)
        run("switch", new, success=True)
print("Verified reviewed Linux updates and refusal after failed fetch, check, build or checkout drift.")
