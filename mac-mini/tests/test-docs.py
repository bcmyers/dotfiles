"""Check local links and shell examples without running the commands."""
from pathlib import Path
import re
import subprocess
from urllib.parse import urlsplit

root = Path(__file__).resolve().parents[2]
guides = [root / path for path in subprocess.check_output(
    ["git", "-C", str(root), "ls-files", "-z", "--", "*.md"], text=True
).split("\0") if path]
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

    for script in re.findall(r"```sh\n(.*?)```", text, re.DOTALL):
        subprocess.run(["/bin/bash", "-n"], input=script, text=True, check=True)
    for command in re.findall(r"\bmac-mini/[\w/-]+\.(?:sh|py)\b", text):
        if not (root / command).is_file():
            raise SystemExit(f"{guide.name} references missing command {command}")

print(f"Checked local links and shell examples in {len(guides)} guides.")
