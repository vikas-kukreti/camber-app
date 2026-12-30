import test_ui as ui
from test_ui import adb, shell, tap, find, type_title, set_minutes, capture, out
import time, subprocess, json, re
from xml.etree import ElementTree as ET
ui.device = ui.u2.connect()
ui.device.jsonrpc.setConfigurator({"waitForIdleTimeout": 100})
assert shell("getprop","ro.kernel.qemu")=="1" or shell("getprop","ro.boot.qemu")=="1"
shell("cmd","uimode","night","yes")
shell("settings","put","system","font_scale","1.2")
shell("am","start","-W","-n",ui.package+"/app.focuscore.planner.Agenda")
find("Add task")
time.sleep(2)
tap("Add task")
find("Save",role="android.widget.Button")
type_title("Review design notes")
tap("Today · No estimate")
ui.expect_field(False)
set_minutes(90)
time.sleep(.65)
tap("Save")
tap("Start Review design notes")
find(r"1:\d\d:\d\d")
capture("expanded")
events=[]
def record(state):
    now=time.monotonic()
    tree=ET.fromstring(ui.device.dump_hierarchy(root_in_active=True))
    texts=[e.get('text','') for e in tree.iter('node') if e.get('package')==ui.package]
    clocks=[s for s in texts if re.fullmatch(r"1:\d\d:\d\d",s)]
    events.append([now,state,clocks,texts])
    (out/"readings.json").write_text(json.dumps(events,indent=1))
    assert len(clocks)==1,events[-1]
    return sum(int(s)*factor for s,factor in zip(clocks[0].split(':'),[3600,60,1]))
def center(name):
    l,t,r,b=find(name)
    return (l+r)//2,(t+b)//2
rec=subprocess.Popen(["adb","shell","screenrecord","--size","576x1152","--bit-rate","4000000","--time-limit","30","/sdcard/playback.mp4"])
try:
    time.sleep(1)
    for mode in ["full","card"]:
        if mode=="card":
            tap("Back to plan")
            find("Expand timer")
        start=record("Focusing")
        time.sleep(1.15)
        tap("Pause")
        find("Resume")
        frozen=record("Paused")
        time.sleep(1.15)
        assert record("Still paused")==frozen
        tap("Resume")
        find("Pause")
        time.sleep(1.15)
        running=record("Focusing")
        assert start>frozen>running
        x,y=center("Pause")
        shell(f"cmd input tap {x} {y}\nsleep .11\ncmd input tap {x} {y}")
        time.sleep(.7)
        if ui.device(description="Resume",packageName=ui.package).exists or ui.device(text="Resume",packageName=ui.package).exists:
            tap("Resume")
        find("Pause")
        record("After rapid taps")
    tap("Pause")
    find("Resume")
    l,t,r,b=find("Expand timer")
    x,y=(l+r)//2,(t+b)//2
    cmds=[f"cmd input motionevent DOWN {x} {y}"]
    for p in (5,15,25,40,55,70,85,70,55,40,25,15,5):
        cmds.append(f"cmd input motionevent MOVE {x} {y-t*p//100}")
        cmds.append("sleep .055")
    cmds.append(f"cmd input motionevent UP {x} {y}")
    shell("\n".join(cmds))
    time.sleep(1)
    record("Returned")
    capture("returned")
finally:
    shell("pkill -INT screenrecord || true")
    rec.wait(timeout=35)
    adb("pull","/sdcard/playback.mp4",out/"playback.mp4")
