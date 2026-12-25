"""Check local links and shell examples without running the commands."""
from pathlib import Path
import re
import subprocess
from urllib.parse import urlsplit

root = Path(__file__).resolve().parents[1]
tracked = set(
    subprocess.check_output(["git", "-C", str(root), "ls-files", "-z"], text=True)
    .rstrip("\0")
    .split("\0")
)
guides = [root / path for path in sorted(tracked) if path.endswith(".md")]
commands = re.compile(
    r"\b(?:(?:scripts|tests|hosts|modules|pkgs|users|files)/[\w./-]+\.(?:sh|py|nix|lua)"
    r"|profiles/[\w-]+\.nix)\b"
)
recipes = set(subprocess.check_output(["just", "--summary"], cwd=root, text=True).split())


def check_paths(path, text):
    if re.search(r"(?<!scripts/)(?<!tests/)\bmac-mini/(?:scripts/|tests/|docs/|[\w-]+\.sh)", text):
        raise SystemExit(f"{path} references the old top-level mini directory")
    if str(path).endswith(".sh"):
        for doc in re.findall(r"[\w/-]+\.md\b", text):
            if doc not in tracked:
                raise SystemExit(f"{path} references missing documentation {doc}")
    for name in commands.findall(text):
        if name not in tracked or not (root / name).is_file():
            raise SystemExit(f"{path} references an untracked or missing file {name}")


for source in sorted(tracked):
    if source.endswith(".sh") or source in {"justfile", ".github/workflows/nix.yml"}:
        check_paths(source, (root / source).read_text())

for guide in guides:
    text = guide.read_text()
    for href in re.findall(r"\]\(([^)\s]+)\)", text):
        link = urlsplit(href)
        if link.scheme or link.netloc:
            continue
        target = (guide.parent / link.path).resolve() if link.path else guide
        if not target.is_relative_to(root) or not target.exists():
            raise SystemExit(f"{guide.name} has a broken link to {href}")
        if link.fragment:
            headings = re.findall(r"^#+ (.+)$", target.read_text(), re.MULTILINE)
            anchors = {re.sub(r"[^\w -]", "", h.lower()).replace(" ", "-") for h in headings}
            if link.fragment not in anchors:
                raise SystemExit(f"{guide.name} links to a missing heading in {href}")

    for script in re.findall(r"```(?:sh|bash)\n(.*?)```", text, re.DOTALL):
        subprocess.run(["/bin/bash", "-n"], input=script, text=True, check=True)
    check_paths(guide, text)
    for recipe in re.findall(r"(?:^|`)just ([a-z][a-z-]+)\b", text, re.MULTILINE):
        if recipe not in recipes:
            raise SystemExit(f"{guide} references missing recipe {recipe}")

print(f"Checked links, recipes, command paths and shell examples in {len(guides)} guides.")
