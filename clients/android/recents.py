import test_ui as u
from test_ui import *
assert shell("getprop", "ro.kernel.qemu") == "1" or shell("getprop", "ro.boot.qemu") == "1"
u.device = u2.connect()
u.device.jsonrpc.setConfigurator({"waitForIdleTimeout":100})
api = int(shell("getprop","ro.build.version.sdk"))
activity = package + "/app.focuscore.planner.Agenda"
def launch():
    shell("am","start","-W","-a","android.intent.action.MAIN","-c","android.intent.category.LAUNCHER","-n",activity)
    time.sleep(1)
def seed(private=False):
    shell("pm", "clear", package)
    if api >= 33:
        shell("pm","grant",package,"android.permission.POST_NOTIFICATIONS")
    titles = ["Book train tickets", "Call the print shop", "Check the mail", "Go for a walk",
              "Organize photos", "Pack for the weekend", "Pick up groceries", "Plan the team workshop",
              "Plan tomorrow", "Read a chapter", "Review design notes", "Send the invitations",
              "Sort receipts", "Take out recycling", "Update the calendar", "Visit the library",
              "Write project brief", "Water the plants"]
    day = shell("date", "+%F")
    tasks = {f"row-{i:02}": dict(id=f"row-{i:02}", title=title, day=day, repeat="none", version="1")
             for i, title in enumerate(titles)}
    if private:
        tasks["row-17"]["resumeNote"] = "Sample private note"
        tasks["row-17"]["subtasks"] = [dict(title="Sample private step",done=False)]
    plan = dict(device="emulator", board=dict(tasks=tasks, session=None), pending=[], seq=0,
                url="", token="", revision="", offset=0, rest=5)
    shell("run-as", package, "mkdir", "-p", "files")
    subprocess.run(["adb", "shell", "-T", f"run-as {package} sh -c 'cat > files/plan.json'"],
                   input=json.dumps(plan).encode(), timeout=15, check=True)
    launch()
    find("Start Water the plants")
def tree(name):
    xml=u.device.dump_hierarchy(root_in_active=True)
    (out/f"{name}.xml").write_text(xml)
    return list(ET.fromstring(xml).iter("node"))
def overview(name, control):
    print(name,flush=True)
    capture(name+"-before")
    prev = tree(name+"-before")
    (out/(name+"-activities.txt")).write_text(shell("dumpsys","activity","activities"))
    w,h=u.device.window_size()
    shell("am","start","-W","-a","android.settings.SETTINGS")
    time.sleep(2)
    shell("input","keyevent","KEYCODE_APP_SWITCH")
    time.sleep(2)
    if api==36 and not u.device(packageName="com.google.android.apps.nexuslauncher",descriptionContains="Camber").exists(timeout=3):
        if u.device.app_current()["package"]=="com.android.settings":
            shell("input","keyevent","KEYCODE_APP_SWITCH")
            time.sleep(2)
    capture(name+"-settings")
    nodes=tree(name+"-settings")
    def centered(nodes):
        for n in nodes:
            if "Camber" not in n.get("content-desc","") + n.get("text",""):continue
            x,t,r,b=map(int,re.findall(r"\d+",n.get("bounds")))
            if x<w*.5<r: return True
    if not centered(nodes):
        shell("input","swipe",int(w*.16),int(h*.53),int(w*.78),int(h*.53),550)
    time.sleep(.65)
    capture(name+"-recent")
    nodes=tree(name+"-recent")
    if name.startswith("01") or "after" in name:
        time.sleep(2)
        capture(name+"-settled")
    shell("input","tap",w//2,h//2)
    time.sleep(1.4)
    actual=u.device.app_current()
    print(name,"selected task:",actual,flush=True)
    if actual.get("package")!=package:launch()
    find(control)
    capture(name+"-returned")
    curr = tree(name+"-returned")
    def seconds(ts):
        for n in ts:
            if re.fullmatch(r"\d\d:\d\d",n.get("text","")):
                mm,ss=n.get("text").split(":")
                return int(mm)*60+int(ss)
    if seconds(prev) is not None:
        print("Clocks",seconds(prev),seconds(curr),flush=True)
        if any(n.get("content-desc")=="Resume" or n.get("content-desc","").startswith("Paused") for n in prev):
            assert seconds(prev)==seconds(curr)
        else: assert 0<seconds(curr)<seconds(prev)
def lock_and_return():
    pin="493765"
    assert "set to" in shell("locksettings","set-pin",pin).lower()
    try:
        shell("input","keyevent","SLEEP")
        deadline=time.monotonic()+18
        while time.monotonic()<deadline:
            power=shell("dumpsys","power")
            if "mWakefulness=Asleep" in power and "mWakefulnessChanging=false" in power: break
            time.sleep(.5)
        assert re.search(r"mWakefulness=(Asleep|Dozing)",power)
        shell("input","keyevent","WAKEUP")
        find("Hide timer")
        find("Unlock")
        find("Pause")
        capture("locked-timer")
        labels=tree("locked-timer")
        assert not any("Water the plants" in str(x.attrib) for x in labels)
        windows=shell("dumpsys","window","windows")
        (out/"locked-windows.txt").write_text(windows)
        if api<33:
            print("Legacy secure window",any("SECURE" in win and "LockedTimer" in win.splitlines()[0] for win in windows.split("Window #") if win))
        shell("input","keyevent","KEYCODE_APP_SWITCH")
        time.sleep(2)
        capture("locked-switch")
        labels=tree("locked-switch")
        assert not any("Water the plants" in str(x.attrib) for x in labels)
    finally:
        shell("locksettings","clear","--old",pin)
        deadline=time.monotonic()+25
        while time.monotonic()<deadline:
            shell("input","keyevent","WAKEUP")
            windows=shell("dumpsys","window","displays")
            if any("mCurrentFocus=" in line and package in line and "Agenda" in line for line in windows.splitlines()):break
            shell("wm","dismiss-keyguard")
            shell("cmd","statusbar","collapse")
            time.sleep(.7)
    find("Back to plan")
    find("Water the plants")
    find("Pause")
try:
    dark=api == 36
    shell("cmd","uimode","night","yes" if dark else "no")
    if dark:
        shell("wm","size","640x1560")
        shell("wm","density","320")
        shell("settings","put","system","font_scale","1.3")
    shell("wm","dismiss-keyguard")
    shell("input","keyevent","HOME")
    time.sleep(5)
    seed()
    time.sleep(4)
    overview("01-plan","Start Water the plants")
    overview("01b-plan","Start Water the plants")
    tap("Start Water the plants")
    find("Focusing")
    lock_and_return()
    overview("02-after-unlock","Back to plan")
    tap("Timer options")
    tap("End session, keep task open")
    find("Start Water the plants")
    overview("03-plan-after-unlock","Start Water the plants")
    try:
        menu("Settings.*")
        tap_setting("Sync devices")
        find("Pairing token")
        tap(r"https://sync\.example\.com")
        type_title("https://sample.example.org")
        shell("input","keyevent","BACK")
        time.sleep(1)
        overview("09-sync","Pairing token")
        tap("Back")
        tap("Discard")
        tap("Back")
        overview("10-after-sync","More options")
    except Exception:
        import traceback
        traceback.print_exc()
        capture("sync-failed")
        tree("sync-failed")
    assert not (out/"sync-failed.png").exists()
except Exception:
    capture("failure")
    tree("failure")
    (out/"failure-window.txt").write_text(shell("dumpsys","window","displays"))
    raise
