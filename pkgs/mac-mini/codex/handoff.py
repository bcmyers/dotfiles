"""One requested transition, tied to the current user's exact local server."""
import os
import re
import signal
import time

LIFETIME = 3600


def eligible(path, bundled):
    return path == bundled or bool(re.fullmatch(r"/nix/store/[0-9a-z]{32}-codex-[^/]+/bin/codex", str(path)))


def idle(request):
    # Do not fetch turn history, persist thread IDs or assume an incomplete
    # list means the server is idle. Bound the whole check, including paging.
    end = time.monotonic() + 5
    def loaded():
        result = request("thread/loaded/list", {}, end)
        if result.get("nextCursor") is not None or not isinstance(result["data"], list):
            raise ValueError("Incomplete thread list")
        return set(result["data"])

    ids = loaded()
    for thread in ids:
        result = request("thread/read", {"threadId": thread, "includeTurns": False}, end)
        if result["thread"]["status"]["type"] != "idle":
            return False
    return loaded() == ids


def advance(pending, pid, path, bundled, request, confirm, now):
    """Return the next marker. Caller holds the maintenance lock."""
    if (pending.get("pid") != pid or pending.get("path") != str(path) or
            not eligible(path, bundled) or not 0 <= now - pending["requested"] < LIFETIME):
        return {}
    previous = pending.pop("idle", None)
    if not idle(request):
        return pending
    if previous is None or not 20 <= now - previous <= 90:
        return dict(pending, idle=now)
    # The connection remains open while process identity is rechecked.
    # No SIGKILL, PID lookup by name, or repeated signal on a slow exit.
    if confirm() == (pid, path):
        os.kill(pid, signal.SIGTERM)
    return {}
