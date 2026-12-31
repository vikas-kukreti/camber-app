import test_ui as u
from test_ui import *
assert shell("getprop", "ro.kernel.qemu") == "1" or shell("getprop", "ro.boot.qemu") == "1"
u.device = u2.connect()
u.device.jsonrpc.setConfigurator({"waitForIdleTimeout":100})
def start():
    shell("am","start","-W","-n",package+"/app.focuscore.planner.Agenda")
    find("Open Upcoming")
def page(name):
    capture(name)
    (out/(name+".xml")).write_text(u.device.dump_hierarchy())
def add(title,button="Add task"):
    tap(button)
    find("Save")
    type_title(title)
    tap("Save")
    find(button)
try:
    shell("cmd","uimode","night","no")
    start()
    for title in ["Read a chapter","Call the print shop","Plan the workshop","Pack a bag","Pick up groceries","Read the draft and send notes to the team"]:
        add(title)
    page("light-today")
    tap("Open Inbox")
    for title in ["Read the terms","Review expenses","Write the brief"]:
        add(title,"Add to Inbox")
    page("light-inbox")
    tap("Open Today")
    shell("cmd","uimode","night","yes")
    time.sleep(1.5)
    page("dark-today")
    tap("Open Inbox.*")
    page("dark-inbox")
    tap("Open Today")
    tap("Complete Call the print shop.*")
    page("done")
    tap("Undo")
    page("undo")
    tap("Start Read a chapter")
    find("Focusing")
    tap("Pause")
    tap("Back to plan")
    find("Resume")
    page("dark-paused")
    shell("am","force-stop",package)
    shell("wm","size","640x1560")
    shell("wm","density","320")
    shell("settings","put","system","font_scale","2.0")
    start()
    for mode,night in [("dark","yes"),("light","no")]:
        shell("cmd","uimode","night",night)
        time.sleep(1.5)
        page(mode+"-narrow")
        tap("Open Inbox.*")
        page(mode+"-narrow-inbox")
        tap("Open Today")
    shell("input","swipe",320,840,320,330,480)
    page("light-narrow-scroll")
except Exception:
    page("failure")
    raise
