"""Exercise the installed debug APK on a disposable, empty Android emulator."""
import re
import subprocess
import time
import xml.etree.ElementTree as ET
from pathlib import Path
import uiautomator2 as u2

package = "app.focuscore.planner.preview"
out = Path("screenshots")
out.mkdir(exist_ok=True)


def adb(*args):
    return subprocess.check_output(["adb", *map(str, args)], timeout=30)


def shell(*args):
    return adb("shell", *args).decode().strip()


def capture(name):
    time.sleep(1)  # Include the end of the window/keyboard transition.
    (out / f"{name}.png").write_bytes(adb("exec-out", "screencap", "-p"))


def find(label, fields=("text", "content-desc")):
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        try:
            tree = device.dump_hierarchy(root_in_active=True)
            (out / "latest.xml").write_text(tree)
            nodes = list(ET.fromstring(tree).iter("node"))
            # The emulator's launcher can time out during its first boot. Only
            # dismiss launcher ANRs; any app or system failure must fail the run.
            if any(el.get("package") == "android" and
                   el.get("text", "").startswith(("Pixel Launcher isn", "Quickstep isn"))
                   for el in nodes):
                print("Dismissing launcher timeout", flush=True)
                device(resourceId="android:id/aerr_close").click(timeout=3)
                time.sleep(1)
                continue
            for elem in nodes:
                if elem.get("package") != package:
                    continue
                if any(re.fullmatch(label, elem.get(field, ""), re.I) for field in fields):
                    return [int(v) for v in re.findall(r"\d+", elem.get("bounds"))]
        except ET.ParseError:
            pass
        time.sleep(.25)
    raise AssertionError("Missing control: " + label)


def tap(label):
    left, top, right, bottom = find(label)
    print("Tap:", label, left, top, right, bottom, flush=True)
    shell("input", "tap", (left + right) // 2, (top + bottom) // 2)
    time.sleep(.45)


def type_title(title):
    shell("input", "text", title.replace(" ", "%s"))


def scenario():
    shell("am", "start", "-W", "-n", package + "/app.focuscore.planner.Agenda")
    find("Add task")
    # Let the launcher settle after the emulator's initial display resize.
    time.sleep(3)
    find("Add task")
    capture("01-empty")
    tap("Add task")
    find("Save")
    capture("02-editor")
    type_title("Write project brief")
    tap("45m")
    capture("03-keyboard")
    tap("Save")
    find("Start Write project brief")
    for title in ["Review design notes", "Water the plants"]:
        time.sleep(1)  # Let the previous keyboard finish closing.
        tap("Add task")
        find("Save")
        time.sleep(1)
        type_title(title)
        shell("input", "keyevent", "ENTER")
        find("Start " + title)
    find("1 hr 35 min left")
    capture("04-plan")
    tap("Start Write project brief")
    find("Pause")
    capture("05-timer")
    tap("Expand timer")
    find("Back to plan")
    capture("06-fullscreen")
    tap("Pause")
    find("Resume")
    capture("06-paused")
    tap("Back to plan")
    tap("Resume")
    find("Pause")
    tap("Stop")
    tap("Complete Write project brief")
    find("Reopen Write project brief")
    capture("07-done")
    tap("Undo")
    find("Start Write project brief")
    tap("Start Write project brief")
    tap("Expand timer")
    tap("Finish task")
    find("Task completed")
    tap("Undo")
    find("Start Write project brief")
    # Date changes and Inbox both operate on this agenda, without a Plan tab.
    day = find(r"(Mon|Tues|Wednes|Thurs|Fri|Satur|Sun)day, .*", ("content-desc",))
    width = int(shell("wm", "size").split()[-1].split("x")[0])
    y = (day[1] + day[3]) // 2
    shell("input", "swipe", 3 * width // 4, y, width // 4, y, 350)
    find("Your day is open")
    capture("08-week")
    # Swipe back a week using real day-cell bounds, so the test also works at other densities.
    day = find(r"(Mon|Tues|Wednes|Thurs|Fri|Satur|Sun)day, .*", ("content-desc",))
    width = int(shell("wm", "size").split()[-1].split("x")[0])
    y = (day[1] + day[3]) // 2
    shell("input", "swipe", width // 4, y, 3 * width // 4, y, 350)
    find("Start Write project brief")
    tap("Inbox")
    find("Your inbox is clear")
    capture("09-inbox")
    tap("Add to Inbox")
    find("Date: Inbox")
    type_title("Plan summer trip")
    tap("Save")
    find("Complete Plan summer trip")
    capture("09-inbox-task")
    tap("Schedule Plan summer trip for Today")
    find("Added to Today")
    find("Start Write project brief")
    tap("Undo")
    find("Schedule Plan summer trip for Today")
    tap("Plan summer trip")
    tap("Date: Inbox")
    tap("Today")
    find("Date: Today")
    tap("Repeat: .*")
    tap("Weekly")
    find("Repeat: Weekly")
    capture("09-edit")
    tap("Save")
    tap("View")
    find("Complete Plan summer trip")
    find("Start Write project brief")
    tap("Complete Plan summer trip")
    find("Next: .*")
    tap("View")
    find("Complete Plan summer trip")
    tap("Today")
    find("Start Write project brief")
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
    device = u2.connect()
    # A running Chronometer emits accessibility changes every second. Never wait
    # for a completely idle window; instead wait for each specific control.
    device.jsonrpc.setConfigurator({"waitForIdleTimeout": 100})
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
