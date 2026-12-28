"""Inspect built activation programs and exercise only the pinned CLI parser."""
from pathlib import Path
import re
import shlex
import subprocess
import sys

mini, laptop = map(Path, sys.argv[1:])
script = (laptop / "activate").read_text()
timer = "defaults -currentHost write com.apple.screensaver idleTime -int "
mini_script = (mini / "activate").read_text()
timers = [line.partition(timer)[2] for line in mini_script.splitlines() if timer in line]
assert timers == ["0"], "the mini must disable the idle screen saver"
assert timer not in script, "the mini's screen saver policy must stay off the laptop"
assert "brew bundle" in script
assert "--force-cleanup" not in script, "first switch could remove an existing login shell"
assert "/bin/fish" in (laptop / "etc/shells").read_text()
guide = Path("docs/darwin-rollback.md").read_text()
commands = re.findall(r"^sudo /run/current-system/sw/bin/darwin-rebuild (.*)$", guide, re.M)
assert len(commands) == 1
for system in (mini, laptop):
    source = (system / "sw/bin/darwin-rebuild").read_text()
    parser = source.split("# Parse the command line.\n", 1)[1].split("\ndone\n", 1)[0]
    assert 'action="rollback"' in parser and 'while [ $# -gt 0 ]' in parser
    # Stop before darwin-rebuild examines or changes any system profile.
    result = subprocess.check_output(
        ["/bin/bash", "-ec", parser + '\ndone\necho "$action ${extraProfileFlags[*]}"',
         "parser", *shlex.split(commands[0])], text=True)
    assert result.strip() == "rollback --rollback", result
print("Verified non-destructive Homebrew activation, Fish and the documented rollback action.")
