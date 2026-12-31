"""Disposable emulator: test the installed app and switch via real saved launcher cards."""
import test_ui as u
from test_ui import *

assert any(shell("getprop", k) == "1" for k in ("ro.kernel.qemu", "ro.boot.qemu"))
u.device = dev = u2.connect()
dev.jsonrpc.setConfigurator({"waitForIdleTimeout": 100})
api = int(shell("getprop", "ro.build.version.sdk"))
width, height = dev.window_size()
assert (width, height) == (810, 1800)
today = date.fromisoformat(shell("date", "+%F"))
day = today + timedelta(days=5)
stamp = day.strftime("%b %-d" if today.year == day.year else "%b %-d, %Y")
heading = day.strftime("%a, ") + stamp
selected = day.strftime("%A, %B %-d, %Y")
add = "Add to " + stamp
topic = "Write project brief"
items = ["Book train tickets", "Call the print shop", "Check the mail", "Go for a walk",
         "Organize photos", "Pack for the weekend", "Pick up groceries", "Plan the team workshop",
         "Plan tomorrow", "Read a chapter", "Review design notes", "Send the invitations",
         "Sort receipts", "Take out recycling", "Update the calendar", "Visit the library"]
group = "Open " + day.strftime("%A, ") + stamp + f", {len(items)} tasks"
result = dict(api=api, day=str(day), heading=heading, capture=add, events=[])


def log(name, **fields):
    result["events"].append(dict(name=name, **fields))
    print(name, fields, flush=True)
    (out / "assertions.json").write_text(json.dumps(result, indent=2))


def seed():
    shell("pm", "clear", package)
    if api >= 33:
        shell("pm", "grant", package, "android.permission.POST_NOTIFICATIONS")
    tasks = {}
    def task(title, offset, minutes=0):
        key = f"row-{len(tasks):02}"
        tasks[key] = dict(id=key, title=title, day=str(today+timedelta(days=offset)),
                          minutes=minutes, repeat="none", version="1")
    task(topic, 0, 25)
    for offset, title in enumerate(["Print itinerary", "Send agenda", "Call Alex", "Collect samples"], 1):
        task(title, offset)
    for title in items:
        task(title, 5)
    plan = dict(device="emulator", board=dict(tasks=tasks, session=None), pending=[], seq=0,
                url="", token="", revision="", offset=0, rest=5)
    shell("run-as", package, "mkdir", "-p", "files")
    subprocess.run(["adb", "shell", "-T", f"run-as {package} sh -c 'cat > files/plan.json'"],
                   input=json.dumps(plan).encode(), timeout=15, check=True)
    shell("am", "start", "-W", "-a", "android.intent.action.MAIN", "-c",
          "android.intent.category.LAUNCHER", "-n", package + "/app.focuscore.planner.Agenda")
    find("Start " + topic)


def board():
    return json.loads(shell("run-as", package, "cat", "files/plan.json"))["board"]


def snapshot(name, active=True):
    capture(name)
    xml = dev.dump_hierarchy(root_in_active=active)
    (out / f"{name}.xml").write_text(xml)
    return list(ET.fromstring(xml).iter("node"))


def bounds(n):
    return list(map(int, re.findall(r"\d+", n.get("bounds"))))


def clock(nodes):
    return [n.get("text") for n in nodes if n.get("package") == package and
            re.fullmatch(r"\d{1,2}:\d\d(:\d\d)?", n.get("text", ""))]


def position(nodes):
    return {n.get("text"): bounds(n) for n in nodes if n.get("text") in items
            and bounds(n)[1] > 245 and bounds(n)[3] < 1410}


def check_day(name, hidden=False):
    check_tab("Upcoming")
    find("Resume")
    find("Complete " + topic)
    find("All upcoming")
    nodes = snapshot(name)
    assert any(n.get("content-desc") == heading for n in nodes), heading
    assert any(n.get("content-desc") == selected and n.get("selected") == "true" for n in nodes), selected
    assert position(nodes) == rows, (name, position(nodes), rows)
    assert clock(nodes) == ([] if hidden else [reading]), (name, clock(nodes), reading)
    assert board()["session"] == paused, name
    if hidden:
        assert not any("remaining" in n.get("content-desc", "") for n in nodes)
    log(name, date=heading, rows=position(nodes), clock=clock(nodes), sessionUnchanged=True)


def options(name, hidden=False):
    tap("Timer options")
    find(add)
    find("Show time" if hidden else "Hide time")
    snapshot(name)
    log(name, destination=add, hidden=hidden)


def centered(nodes, name):
    if api >= 33:
        return any(n.get("content-desc") == "Camber Preview" and bounds(n)[0] < width/2 < bounds(n)[2]
                   for n in nodes)
    # Quickstep 12 can return an empty tree. Distinguish the green Camber
    # icon above the middle thumbnail from the blue system Settings icon.
    with Image.open(out / f"{name}.png") as image:
        crop = image.convert("RGB").crop((355, 80, 455, 230))
        return sum(g-r > 10 and g-b > 5 for r, g, b in crop.getdata()) > 500


def switch(name, control, private=False):
    before = snapshot(name + "-before")
    assert board()["session"] == paused
    windows = shell("dumpsys", "window", "windows")
    (out / f"{name}-windows.txt").write_text(windows)
    (out / f"{name}-activity.txt").write_text(shell("dumpsys", "activity", "activities"))
    shell("am", "start", "-W", "-a", "android.settings.SETTINGS")
    time.sleep(1.5)
    assert dev.app_current()["package"] == "com.android.settings"
    snapshot(name + "-other")
    # Never use a live Camber tile. Its task is already in the background.
    for attempt in range(3):
        shell("input", "keyevent", "KEYCODE_APP_SWITCH")
        time.sleep(1.5)
        first = name + f"-overview-{attempt}"
        nodes = snapshot(first, False)
        if centered(nodes, first):
            break
        if api >= 33 and not any(n.get("content-desc") == "Camber Preview" for n in nodes):
            if dev.app_current()["package"] == "com.android.settings":
                continue
        # Allow the live Settings tile to finish attaching, then verify the
        # launcher accepted the swipe before trying to interact with a card.
        for i in range(4):
            shell("input", "swipe", 165, 730, 707, 730, 400)
            time.sleep(.8)
            key = name + f"-swipe-{i}"
            nodes = snapshot(key, False)
            if centered(nodes, key):
                break
        break
    nodes = snapshot(name + "-recent", False)
    assert centered(nodes, name + "-recent"), "Camber card not centered: " + name
    nodes = snapshot(name + "-settled", False)
    assert centered(nodes, name + "-settled")
    with Image.open(out / (name+"-settled.png")) as image:
        band = image.convert("L").crop((195, 445, 615, 1325))
        low, high = band.getextrema()
    # Always return by tapping that card. A fresh launcher intent could hide a bug.
    shell("input", "tap", width//2, height//2)
    time.sleep(1.5)
    assert dev.app_current()["package"] == package, dev.app_current()
    find(control)
    after = snapshot(name + "-returned")
    assert board()["session"] == paused
    assert clock(before) == clock(after), (name, clock(before), clock(after))
    log(name, savedCardRange=[low, high], private=private, returnedByCard=True,
        clockBefore=clock(before), clockAfter=clock(after), sessionUnchanged=True)
    # Collect the remaining journeys even if the system substituted a blank card.
    if (high-low <= 2 if private else high-low > 80) is False:
        errors.append((name, low, high))
    return after


def scrolled_day(name):
    tap(group)
    find("All upcoming")
    nodes = snapshot(name + "-top")
    start = position(nodes)
    shell("input", "swipe", 407, 1070, 407, 966, 800)
    nodes = snapshot(name + "-scroll")
    after = position(nodes)
    delta = {start[k][1]-after[k][1] for k in start.keys() & after.keys()}
    assert len(after) >= 4 and len(delta) == 1 and min(delta) > 30, (start, after)
    log(name, dayScrolledPx=min(delta), rows=after)
    return after


def overview_return(name):
    tap("All upcoming")
    find("Choose date")
    nodes = snapshot(name)
    assert find(group) == group_bounds, (group_bounds, find(group))
    assert clock(nodes) == [reading] and board()["session"] == paused
    log(name, overviewGroup=group_bounds, clock=clock(nodes))


errors = []
try:
    shell("cmd", "uimode", "night", "yes" if api == 36 else "no")
    shell("wm", "dismiss-keyguard")
    shell("input", "keyevent", "HOME")
    time.sleep(5)
    seed()
    tap("Start " + topic)
    find("Focusing")
    tap("Back to plan")
    find("Pause")
    tap("Open Upcoming")
    check_tab("Upcoming")
    snapshot("00-list")
    start = find(group)
    shell("input", "swipe", 410, 1140, 410, 655, 950)
    snapshot("01-list-scrolled")
    group_bounds = find(group)
    assert 245 < group_bounds[1] < start[1]-100, (start, group_bounds)
    log("overview", group=group, initial=start, scrolled=group_bounds)
    rows = scrolled_day("02-day")
    tap("Pause")
    find("Resume")
    nodes = snapshot("03-paused")
    paused = board()["session"]
    assert paused["pause"] is not None and paused["task"] == "row-00"
    (reading,) = clock(nodes)
    log("paused", clock=reading, session=paused)
    check_day("04-day")
    options("05-destination")
    tap("Done")
    menu("Settings.*")
    find("Settings")
    switch("06-settings", "Settings")
    tap("Back")
    check_day("07-after-settings")
    switch("08-visible", "Resume")
    check_day("09-visible-return")
    options("10-visible-destination")
    switch("11-capture", add)
    tap("Done")
    overview_return("12-list-return")
    rows = scrolled_day("13-private-day")
    options("14-private-destination")
    tap("Hide time")
    check_day("15-hidden", True)
    menu("Settings.*")
    find("Settings")
    snapshot("16-settings")
    tap("Back")
    check_day("17-hidden-after-settings", True)
    switch("18-hidden", "Resume", private=True)
    check_day("19-hidden-return", True)
    options("20-hidden-destination", True)
    tap("Show time")
    check_day("21-revealed")
    switch("22-revealed", "Resume")
    check_day("23-after-reveal")
    menu("Settings.*")
    tap_setting("Sync devices")
    find("Pairing token")
    tap(r"https://sync\.example\.com")
    type_title("https://journey.example.invalid")
    fields = dev(packageName=package, className="android.widget.EditText")
    assert fields.count == 2
    fields[1].click()
    fields[1].set_text("sample-only-043")
    time.sleep(1)
    shell("input", "keyevent", "BACK")
    time.sleep(1)
    find("Pairing token")
    returned = switch("24-sync", "Pairing token", private=True)
    assert any(n.get("text") == "https://journey.example.invalid" for n in returned)
    assert any(n.get("password") == "true" for n in returned)
    tap("Back")
    tap("Discard")
    tap("Back")
    check_day("25-after-sync")
    switch("26-restored", "Resume")
    check_day("27-restored-return")
    options("28-restored-destination")
    tap(add)
    find("Save")
    type_title("Confirm itinerary")
    snapshot("29-new-task")
    tap("Save")
    find("Resume")
    snapshot("30-saved")
    saved = [t["day"] for t in board()["tasks"].values() if t["title"] == "Confirm itinerary"]
    assert saved == [str(day)] and board()["session"] == paused
    log("saved", day=saved, sessionUnchanged=True)
    group = group.replace("16 tasks", "17 tasks")
    overview_return("31-final-list")
    assert not errors, errors
except Exception:
    snapshot("failure", False)
    (out / "failure-window.txt").write_text(shell("dumpsys", "window", "displays"))
    raise
