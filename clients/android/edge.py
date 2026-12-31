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
    long_agenda()
    for theme,mode in [("dark","yes"),("light","no")]:
        shell("cmd","uimode","night",mode)
        time.sleep(1)
        menu("Settings.*")
        find("Back")
        shell("input","swipe",400,1133,400,860,700)
        capture("settings-"+theme)
        tap("Back")
    shell("am","force-stop",package)
    shell("wm","size","640x1560")
    shell("wm","density","320")
    shell("settings","put","system","font_scale","2.0")
    shell("am","start","-W","-n",package+"/app.focuscore.planner.Agenda")
    find("Open Upcoming")
    time.sleep(2)
    for theme,mode in [("light","no"),("dark","yes")]:
        shell("am","force-stop",package)
        shell("cmd","uimode","night",mode)
        shell("am","start","-W","-n",package+"/app.focuscore.planner.Agenda")
        find("Open Today")
        time.sleep(2)
        capture("maximum-"+theme+"-today")
        shell("input","swipe",320,965,320,577,900)
        capture("maximum-"+theme+"-scroll")
        tap("Open Upcoming")
        capture("maximum-"+theme+"-upcoming")
        tap("Open Today")
except Exception:
    capture("failure")
    (out/"failure.xml").write_text(u.device.dump_hierarchy())
    raise
