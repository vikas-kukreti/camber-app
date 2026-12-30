import test_ui as u
from test_ui import *

assert shell("getprop", "ro.kernel.qemu") == "1" or shell("getprop", "ro.boot.qemu") == "1"
u.device = u2.connect()
u.device.jsonrpc.setConfigurator({"waitForIdleTimeout": 100})
try:
    shell("am", "start", "-W", "-n", package + "/app.focuscore.planner.Agenda")
    find("Open Inbox")
    time.sleep(3)
    tap("Open Inbox")
    find("Your inbox is clear")
    tap("Add to Inbox")
    find("Inbox · No estimate")
    type_title("Break")
    tap("Save")
    tap("Start Break")
    find("Focusing")
    find("Finish task")
    for name, action, hidden, phase in [
        ("focus", "Pause", False, "Focusing"),
        ("paused", "Resume", False, "Paused"),
        ("hidden", "Resume", True, "Paused"),
    ]:
        if name == "paused":
            tap("Pause")
        if hidden:
            tap("Timer options")
            tap("Hide time")
        find(action)
        enter_immersive()
        capture_immersive("task-break-immersive-" + name, "Break", hidden, spoken_topic=phase + " · Task: Break")
        shell("input", "keyevent", "BACK")
        find(action)
        find("Finish task")
    capture("restored")
except Exception:
    capture("failure")
    (out / "failure.xml").write_text(u.device.dump_hierarchy(root_in_active=True))
    raise
