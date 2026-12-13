"""Exercise the installed debug APK on a disposable, empty Android emulator."""
import re
import subprocess
import time
import xml.etree.ElementTree as ET
from pathlib import Path

package = "app.focuscore.planner"
out = Path("screenshots")
out.mkdir(exist_ok=True)


def adb(*args):
    return subprocess.check_output(["adb", *map(str, args)], timeout=30)


def shell(*args):
    return adb("shell", *args).decode().strip()


def capture(name):
    time.sleep(0.45)  # Include the end of the window/keyboard transition.
    (out / f"{name}.png").write_bytes(adb("exec-out", "screencap", "-p"))


def find(label):
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        try:
            shell("uiautomator", "dump", "/sdcard/camber.xml")
            tree = shell("cat", "/sdcard/camber.xml")
            (out / "latest.xml").write_text(tree)
            for elem in ET.fromstring(tree).iter("node"):
                if elem.get("package") != package:
                    continue
                if any(re.fullmatch(label, elem.get(field, ""), re.I)
                       for field in ("text", "content-desc")):
                    return [int(v) for v in re.findall(r"\d+", elem.get("bounds"))]
        except (ET.ParseError, subprocess.CalledProcessError):
            continue
    raise AssertionError("Missing control: " + label)


def tap(label):
    print("Tap:", label, flush=True)
    left, top, right, bottom = find(label)
    shell("input", "tap", (left + right) // 2, (top + bottom) // 2)


def type_title(title):
    shell("input", "text", title.replace(" ", "%s"))


def scenario():
    shell("am", "start", "-W", "-n", package + "/.Agenda")
    find("Add task")
    capture("01-empty")
    tap("Add task")
    find("Save")
    capture("02-editor")
    tap("What needs doing.*")
    type_title("Write project brief")
    capture("03-keyboard")
    tap("Save")
    find("Start Write project brief")
    for title in ["Review design notes", "Water the plants"]:
        tap("Quick add.*")
        type_title(title)
        tap("Save task")
        if "mInputShown=true" in shell("dumpsys", "input_method"):
            shell("input", "keyevent", "BACK")
    capture("04-plan")
    tap("Start Write project brief")
    find("Pause")
    capture("05-timer")
    tap("Expand timer")
    find("Back to plan")
    capture("06-fullscreen")
    tap("Pause")
    tap("Back to plan")
    tap("Resume")
    tap("Stop")
    tap("Complete Write project brief")
    find("Reopen Write project brief")
    capture("07-done")
    tap("Reopen Write project brief")
    tap("Plan")
    tap("Next week")
    capture("08-week")
    tap("Inbox")
    capture("09-inbox")
    tap("Today")
    shell("cmd", "uimode", "night", "yes")
    find("Add task")
    capture("10-night")
    shell("wm", "size", "864x1728")
    shell("wm", "density", "420")
    shell("settings", "put", "system", "font_scale", "1.2")
    find("Add task")
    capture("11-small")
    tap("Settings.*")
    find("Save")
    capture("12-settings")


if __name__ == "__main__":
    if shell("getprop", "ro.kernel.qemu") != "1" and shell("getprop", "ro.boot.qemu") != "1":
        raise RuntimeError("Use a disposable emulator")
    try:
        scenario()
    except Exception:
        capture("failure")
        (out / "crashes.txt").write_text(shell("logcat", "-b", "crash", "-d"))
        raise
    finally:
        (out / "memory.txt").write_text(shell("dumpsys", "meminfo", package))
        (out / "frames.txt").write_text(shell("dumpsys", "gfxinfo", package))
        shell("wm", "size", "reset")
        shell("wm", "density", "reset")
        shell("settings", "put", "system", "font_scale", "1.0")
        shell("cmd", "uimode", "night", "no")
