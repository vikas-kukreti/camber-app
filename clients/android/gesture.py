import test_ui as u
from test_ui import *
assert shell("getprop", "ro.kernel.qemu") == "1" or shell("getprop", "ro.boot.qemu") == "1"
u.device = u2.connect()
if int(shell("getprop","ro.build.version.sdk")) >= 36:
    shell("cmd","overlay","enable-exclusive","--category","com.android.internal.systemui.navbar.gestural")
u.device.jsonrpc.setConfigurator({"waitForIdleTimeout":100})
try:
    shell("cmd","uimode","night","no")
    shell("am","start","-W","-n",package+"/app.focuscore.planner.Agenda")
    find("Add task")
    time.sleep(3)
    capture("01-empty")
    check_canvas("01-empty",255)
    tap("Add task")
    find("Save")
    type_title("Idle deadline")
    choose_daily()
    set_minutes(25)
    expect_field(False)
    time.sleep(.65)
    tap("Save")
    tap("Start Idle deadline")
    find("Focusing")
    tap("Back to plan")
    find("Pause")
    check_gesture_backdrop()
    for p in out.glob("safe-area*.png"):
        p.rename(p.with_name("light-"+p.name))
    shell("cmd","uimode","night","yes")
    time.sleep(1)
    find("Expand timer")
    check_gesture_backdrop()
except Exception:
    capture("failure")
    (out/"failure.xml").write_text(u.device.dump_hierarchy())
    raise
