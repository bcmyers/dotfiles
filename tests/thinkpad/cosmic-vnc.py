"""Disposable COSMIC VM only: real VNC capture, authentication and consent persistence."""
import shlex
import time
from typing import Any, cast
from PIL import Image, ImageChops, ImageStat


def desktop_command(command):
    env = "XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus "
    return "su - alice -c " + shlex.quote(env + command)


def desktop(command):
    return machine.succeed(desktop_command(command))


def wait_for_screencast(active):
    # This VM has no webcam. Its only video source is the COSMIC portal.
    count = 'map(select(.info.props["media.class"] == "Video/Source")) | length'
    expected = "== 1" if active else "== 0"
    query = f"{pw_dump} | {jq} -e " + shlex.quote(count + " " + expected)
    machine.wait_until_succeeds(desktop_command(query), timeout=45)


def select_vm_display():
    # QMP accepts nested JSON; the driver incorrectly annotates values as str.
    qmp = cast(Any, machine.qmp_client)
    assert qmp is not None
    # The single output thumbnail is centered in the 1280x800 VM dialog.
    x, y = 640, 460
    qmp.send("input-send-event", {"events": [
        {"type": "abs", "data": {"axis": "x", "value": round(x * 32767 / 1280)}},
        {"type": "abs", "data": {"axis": "y", "value": round(y * 32767 / 800)}},
    ]})
    # Give the software compositor separate motion, press and release events.
    time.sleep(0.5)
    for down in (True, False):
        qmp.send("input-send-event", {"events": [
            {"type": "btn", "data": {"button": "left", "down": down}},
        ]})
        time.sleep(0.25)


def start_sharing():
    # Software rendering is confined to the VM, which has no physical GPU.
    desktop("systemd-run --user --unit=krfb-test --collect --property=Type=exec "
            "--setenv=QT_QPA_PLATFORM=wayland --setenv=LIBGL_ALWAYS_SOFTWARE=1 "
            "--setenv=GALLIUM_DRIVER=llvmpipe --setenv=QT_LOGGING_RULES='krfb.*=true' "
            + krfb + " --nodialog")


def capture_command(path, password="vmtest42"):
    # Public disposable-test credential; never used on the physical ThinkPad.
    return shlex.join([vncdo, "-t", "15", "-s", "127.0.0.1", "-p", password,
                       "capture", path, "pause", "1"])


def capture(name):
    path = "/tmp/" + name + ".png"
    # The VNC listener can accept connections before PipeWire delivers a frame.
    # A successful client exit alone does not establish that a capture was made.
    machine.wait_until_succeeds(
        f"rm -f {path} && {capture_command(path)} && test -s {path}", timeout=60
    )
    machine.copy_from_machine(path)


with subtest("Approve COSMIC once in the disposable VM"):
    # Initial setup may start after the panel; it is irrelevant to this test.
    machine.sleep(5)
    machine.execute("pkill -u alice -f '(^|/)cosmic-initial-setup( |$)'")
    obscured = "".join(chr(0x1001F - ord(c)) for c in "vmtest42")
    config = ("[TCP]\nuseDefaultPort=true\npublishService=false\n"
              "[Security]\nnoWallet=true\nallowDesktopControl=true\n"
              "allowUnattendedAccess=true\nunattendedPassword=" + obscured
              + "\n[FrameBuffer]\npreferredFrameBufferPlugin=pw\n")
    desktop("install -d -m 700 ~/.config")
    desktop("umask 077; printf %s " + shlex.quote(config) + " > ~/.config/krfbrc")
    start_sharing()
    machine.wait_for_text("Allow remote control", timeout=60)
    machine.screenshot("first-consent")
    select_vm_display()
    # COSMIC binds Enter to the primary action once a source is selected.
    # The dialog moves as the preview loads, so avoid a fixed button position.
    machine.send_key("ret")
    grant = "/home/alice/.local/state/krfbstaterc"
    try:
        machine.wait_until_succeeds(f"test -s {grant} && grep -q '^RestoreToken=.' {grant}", timeout=60)
    except Exception:
        machine.log(f"Initial VM dialog after selection: {machine.get_screen_text_variants()}")
        raise
    wait_for_screencast(True)

with subtest("Password authentication and complete framebuffer"):
    machine.succeed(capture_command("/tmp/wrong-password.png", password="wrongpwd"), timeout=25)
    machine.succeed("test ! -e /tmp/wrong-password.png")
    assert "password check failed" in desktop("journalctl --user -u krfb-test --no-pager")
    capture("vnc-desktop")
    machine.screenshot("local-desktop")
    # Exclude the moving cursor, clock, and transient notification area.
    crop = (80, 80, 450, 650)
    local = Image.open(machine.out_dir / "local-desktop.png").convert("RGB")
    remote = Image.open(machine.out_dir / "vnc-desktop.png").convert("RGB")
    assert local.size == remote.size == (1280, 800)
    assert max(ImageStat.Stat(remote.crop(crop)).stddev) > 10, "blank capture"
    difference = ImageChops.difference(local.crop(crop), remote.crop(crop))
    assert max(ImageStat.Stat(difference).mean) < 3, "VNC pixels differ from desktop"

# A fast restored session must work repeatedly without another portal click.
for attempt in (1, 2):
    with subtest(f"Reconnect after app restart {attempt} without another approval"):
        desktop("systemctl --user stop krfb-test")
        wait_for_screencast(False)
        start_sharing()
        try:
            wait_for_screencast(True)
        except Exception:
            prompt = any("Allow remote control" in text for text in machine.get_screen_text_variants())
            machine.log(f"Portal requested consent again: {prompt}")
            raise
        name = f"vnc-after-restart-{attempt}"
        capture(name)
        restored = Image.open(machine.out_dir / (name + ".png")).convert("RGB")
        assert restored.size == remote.size
        difference = ImageChops.difference(remote.crop(crop), restored.crop(crop))
        assert max(ImageStat.Stat(difference).mean) < 3, "capture did not recover"
with subtest("Control a Wayland window over VNC after reconnection"):
    desktop("systemd-run --user --unit=vnc-input --setenv=GDK_BACKEND=wayland "
            "--property=StandardOutput=journal " + input_target)
    events = "journalctl --user -u vnc-input -o cat --no-pager"
    machine.wait_until_succeeds(desktop_command(events + " | grep -Fx ready"), timeout=20)
    machine.sleep(2)
    # All input after the consent dialog must travel through the VNC client.
    machine.succeed(shlex.join([vncdo, "-t", "20", "-s", "127.0.0.1", "-p", "vmtest42",
                                "move", "640", "400", "pause", "1", "click", "1",
                                "pause", "1", "type", "hello", "pause", "1"]), timeout=30)
    received = desktop(events).splitlines()
    assert "click" in received, received
    keys = [line for line in received if line.startswith("key ")]
    assert keys == ["key " + c for c in "hello"], received
    desktop("systemctl --user stop vnc-input")
desktop("systemctl --user stop krfb-test")
