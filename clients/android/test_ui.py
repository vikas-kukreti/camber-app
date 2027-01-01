"""Exercise the installed debug APK on a disposable, empty Android emulator."""
import json
import re
import subprocess
import time
import xml.etree.ElementTree as ET
from datetime import date, timedelta
from pathlib import Path
from PIL import Image, ImageChops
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


def find(label, fields=("text", "content-desc"), owner=package, *, top=None, max_bottom=None, focused=None, role=None,
         search_result=False):
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        try:
            tree = device.dump_hierarchy(root_in_active=owner == package)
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
            # UiAutomator may include the dimmed agenda with the very same task title.
            if search_result:
                nodes = [item for view in nodes if view.get("class") == "android.widget.ListView"
                         and view.get("package") == owner for item in view.iter("node")]
            # A nested duration sheet also has Cancel on its parent task sheet.
            for elem in reversed(nodes) if label == "Cancel" else nodes:
                if elem.get("package") != owner:
                    continue
                if role is not None and elem.get("class") != role:
                    continue
                if focused is not None and (elem.get("focused") == "true") != focused:
                    continue
                if any(re.fullmatch(label, elem.get(field, ""), re.I) for field in fields):
                    bounds = [int(v) for v in re.findall(r"\d+", elem.get("bounds"))]
                    if (top is None or bounds[1] == top) and (max_bottom is None or bounds[3] <= max_bottom):
                        return bounds
        except ET.ParseError:
            pass
        time.sleep(.25)
    raise AssertionError("Missing control: " + label + (f" at y={top}" if top is not None else ""))


def tap(label, owner=package, *, search_result=False):
    left, top, right, bottom = find(label, owner=owner, search_result=search_result)
    print("Tap:", label, left, top, right, bottom, flush=True)
    shell("input", "tap", (left + right) // 2, (top + bottom) // 2)
    time.sleep(.45)


def tap_setting(label):
    if not device(text=label, packageName=package).exists(timeout=2):
        device(scrollable=True, packageName=package).scroll.to(text=label)
    tap(label)


def enter_immersive():
    tap("Immersive mode")
    # Android can explain the swipe gesture on first use of fullscreen.
    device(packageNameMatches=r"(android|com\.android\.systemui)",
           textMatches="(?i)got it").click_exists(timeout=1.5)
    return find("Exit immersive mode", role="android.widget.Button")


def spoken_duration(reading, elapsed=False):
    # Compare speech with the clock in this same hierarchy, even across a tick.
    parts = [int(value) for value in reading.split(":")]
    units = ("hour", "minute", "second")[-len(parts):]
    words = [f"{n} {unit}" + ("" if n == 1 else "s") for n, unit in zip(parts, units) if n]
    return (", ".join(words) or "0 seconds") + (" elapsed" if elapsed else " remaining")


def capture_immersive(name, topic, hidden, *, spoken_topic=None, elapsed=False):
    capture(name)
    tree = device.dump_hierarchy(root_in_active=True)
    (out / f"{name}.xml").write_text(tree)
    root = ET.fromstring(tree).find("node")
    assert root is not None and root.get("package") == package, name
    nodes = list(root.iter("node"))
    controls = [n for n in nodes if n.get("clickable") == "true"]
    assert [n.get("content-desc") for n in controls] == ["Exit immersive mode"]
    assert controls[0].get("class") == "android.widget.Button"
    assert controls[0].get("bounds") == root.get("bounds"), (name, controls[0].get("bounds"), root.get("bounds"))
    labels = [n for n in nodes if n.get("text")]
    texts = [n.get("text") for n in labels]
    boxes = [tuple(map(int, re.findall(r"-?\d+", n.get("bounds")))) for n in labels]
    expected = [spoken_topic or f"Focusing · {topic}"]
    if hidden:
        assert texts == [topic], texts
    else:
        timer = r"\d{1,2}:\d{2}(:\d{2})?"
        assert len(texts) == 2 and texts[0] == topic and re.fullmatch(timer, texts[1]), texts
        expected.append(spoken_duration(texts[1], elapsed))
        title, digits = boxes
        assert title[3] < digits[1] and digits[3] - digits[1] > title[3] - title[1], boxes
    # Phase belongs to the topic, duration to the visible clock. A hidden timer
    # must leave no duration on a parent, the exit button or a spare node.
    descriptions = [n.get("content-desc") for n in nodes if n.get("content-desc")]
    assert descriptions == ["Exit immersive mode", *expected], (name, descriptions, expected)
    assert [n.get("content-desc") for n in labels] == expected, (name, texts, expected)
    with Image.open(out / f"{name}.png") as capture_image:
        image = capture_image.convert("RGB")
        w, h = image.size
        # API 34 may report the last pixel rather than the exclusive right/bottom.
        x, y, right, bottom = map(int, re.findall(r"-?\d+", root.get("bounds")))
        assert (x, y) == (0, 0) and w - 1 <= right <= w and h - 1 <= bottom <= h, \
            (name, root.get("bounds"), image.size)
        # Always inspect the full screenshot, including the final row and column.
        for box in boxes:
            assert 0 < box[0] < box[2] < w and 0 < box[1] < box[3] < h, (name, box)
            assert image.crop(box).getbbox(), (name, box)
            image.paste("black", box)
        assert not image.getbbox(), (name, image.getbbox())
    return (w, h), texts, boxes


def immersive(name, topic, *, hidden=False, compact=False, paused=False, exit_key=None):
    if compact:
        tap("Timer options")
    enter_immersive()
    entered = time.monotonic()
    spoken_topic = f"{'Paused' if paused else 'Focusing'} · {topic}"
    (w, h), texts, boxes = capture_immersive(name, topic, hidden, spoken_topic=spoken_topic)
    if paused:
        # The first shift is from center to upper left. Capture after the motion
        # settles and use the new label bounds for the full-screen black check.
        assert abs(boxes[0][0] + boxes[0][2] - w) <= 2, boxes
        time.sleep(max(0, entered + 60 - time.monotonic()))
        size, later, shifted = capture_immersive(name + "-shifted", topic, hidden, spoken_topic=spoken_topic)
        assert size == (w, h) and later == texts, (size, texts, later)
        dx = shifted[0][0] - boxes[0][0]
        dy = shifted[0][1] - boxes[0][1]
        assert dx < 0 and dy < 0, (boxes, shifted)
        for before, after in zip(boxes, shifted):
            assert all(abs(b - a - delta) <= 1 for a, b, delta in zip(before, after, (dx, dy, dx, dy))), \
                (boxes, shifted)
    if exit_key:
        shell("input", "keyevent", exit_key)
    else:
        shell("input", "tap", w // 5, h // 4)
    find("Expand timer" if compact else "Back to plan")
    find("Timer options")
    find("Resume" if paused else "Pause")
    capture(name + "-return")


def menu(label):
    tap("More options")
    tap(label)


def wait_for_keyboard():
    # UiAutomator's set_text taps the field first. A tap at the pre-IME
    # coordinates can land on the page background and clear focus.
    deadline = time.monotonic() + 18
    previous = None
    while time.monotonic() < deadline:
        tree = ET.fromstring(device.dump_hierarchy(root_in_active=False))
        keyboard = any(".inputmethod." in node.get("package", "") for node in tree.iter("node"))
        bounds = next((node.get("bounds") for node in tree.iter("node")
                       if node.get("package") == package and node.get("class") == "android.widget.EditText"
                       and node.get("focused") == "true"), None)
        if keyboard and bounds and bounds == previous:
            return [int(v) for v in re.findall(r"\d+", bounds)]
        previous = bounds if keyboard else None
        time.sleep(.25)
    raise AssertionError("Focused input did not settle above the keyboard")


def type_title(title):
    wait_for_keyboard()
    device(packageName=package, className="android.widget.EditText", focused=True).set_text(title)
    find(re.escape(title), ("text",), focused=True)


def expect_field(focused):
    # Read the current window, not a cached selector from before the IME moved.
    find(".*", role="android.widget.EditText", focused=focused)


def set_minutes(value, screenshot=None):
    tap("Custom duration, .*")
    find("Set")
    find("Time estimate", ("text",))
    # set_text clicks the old field bounds as the number pad rises. Type
    # into the selected minutes instead, exercising select-all on entry.
    find("25", focused=True)
    shell("input", "keyevent", *(f"KEYCODE_{n}" for n in str(value)))
    find(str(value), focused=True)
    if screenshot:
        capture(screenshot)
    shell("input", "keyevent", "ENTER")
    find(f"{value}m")


def check_editor_choices():
    tap("Date: Today")
    tap("Choose date.*")
    find("OK")
    capture("calendar")
    tap("Cancel")
    find("Date: Today")
    tap("Time: Anytime")
    find("OK")
    capture("time-picker")
    tap("Cancel")
    find("Time: Anytime")
    tap("Custom duration, 45 minutes")
    find("Time estimate", ("text",))
    find("45", focused=True)
    shell("input", "keyevent", "KEYCODE_0")
    find("0", focused=True)
    before = wait_for_keyboard()
    tap("Set")
    warning = "Enter 1 to 1,440 whole minutes."
    find(re.escape(warning), ("text",), role="android.widget.TextView")
    capture("invalid-minutes")
    field = find("0", focused=True)
    hint = find(re.escape(warning), ("text",))
    assert field[3] <= hint[1] < hint[3] <= before[3] + 1, "Error must fit between input and keyboard"
    shell("input", "keyevent", "KEYCODE_DEL", "KEYCODE_4", "KEYCODE_2")
    find("42", focused=True)
    assert not device(text=warning).exists, "Corrected value kept the old error"
    tap("Cancel")
    find("Custom duration, 45 minutes")
    assert device(text="45m", selected=True).exists
    capture("minutes-restored")


def back_dispatches(include_fallback=False):
    # During a window transition Android can deliver ordinary Back without
    # startBackNavigation. Repeating it would close the destination as well.
    return [line for line in shell("logcat", "-d", "-s", "CoreBackPreview").splitlines()
            if "startBackNavigation" in line or (include_fallback and
                ("A transition is happening." in line or "onBackNavigationDone" in line))]


def edge_back():
    # A completed input command doesn't mean System UI recognized a gesture.
    # The caller checks the destination in both the predictive and fallback paths.
    for attempt in range(4):
        previous = set(back_dispatches(include_fallback=True))
        shell("input", "swipe", 1, 950, 635, 950, 320)
        time.sleep(.7)
        events = [line for line in back_dispatches(include_fallback=True) if line not in previous]
        dispatched = [line for line in events if "onBackNavigationDone" not in line]
        # A predictive swipe can start but be cancelled by System UI. Only retry
        # an explicit cancellation, never a slow or missing destination change.
        if (len(events) == 2 and "startBackNavigation" in events[0]
                and "onBackNavigationDone" in events[1] and "triggerBack=false" in events[1]):
            with (out / "back-cancelled.txt").open("a") as log:
                print(f"Swipe {attempt + 1}:", *events, file=log)
            time.sleep(.7)
            continue
        with (out / "back-dispatch.txt").open("a") as log:
            print(f"Swipe {attempt + 1}:", *dispatched or ["not dispatched"], file=log)
        if dispatched:
            return
        print("No Back dispatch for swipe", attempt + 1, flush=True)
    raise AssertionError("System UI did not recognize the edge gesture")


def cancel_back(label, axis, name, direction=1, *, stationary=()):
    # Hold a real gesture open. A plain Back key or an on-release animation cannot pass.
    before = find(label)
    anchors = {item: find(item) for item in stationary}
    # On a busy emulator System UI can time out before the first MOVE arrives.
    # Retry only gestures that never reached Android's Back dispatcher.
    for attempt in range(4):
        previous = set(back_dispatches())
        # Submit the drag on the emulator. Separate host round trips for DOWN
        # and the first MOVE can exceed System UI's gesture recognition window.
        try:
            shell("""cmd input motionevent DOWN 1 950
                for x in 72 108 144 180 216 252 288 324 360 396 432 468; do
                    cmd input motionevent MOVE "$x" 950
                done""")
            # System UI may defer the callback until an in-flight window
            # transition settles. Keep the drag moving through that handoff.
            time.sleep(.25)
            shell("cmd", "input", "motionevent", "MOVE", 504, 950)
            time.sleep(.2)
            during = find(label)
            moved = (during[axis] - before[axis]) * direction > 10
            print("Back progress:", label, before, during, flush=True)
            shot = name if moved else f"{name}-miss-{attempt}"
            (out / f"{shot}.png").write_bytes(adb("exec-out", "screencap", "-p"))
            for item, bounds in anchors.items():
                assert find(item) == bounds, f"{item} moved during Back"
            if not moved:
                log = shell("logcat", "-d", "-s", "CoreBackPreview", "WindowOnBackDispatcher",
                            "BackAnimationController", "EdgeBackGestureHandler", "ShellBackPreview")
                (out / f"{shot}.txt").write_text(log)
                if any("startBackNavigation" in line and line not in previous for line in log.splitlines()):
                    raise AssertionError(f"Android dispatched Back but {label} did not move")
        finally:
            shell("""for x in 456 408 360 312 264 216 168 120 72 24 1; do
                    cmd input motionevent MOVE "$x" 950
                done
                cmd input motionevent UP 1 950""")
        time.sleep(.7)
        assert find(label, top=before[1]) == before, "Cancelled swipe did not restore the original layout"
        if moved:
            return
    raise AssertionError("System UI did not recognize the edge gesture")


def check_tab(title):
    assert device(packageName=package, description="Open " + title, selected=True).exists(timeout=5), title
    assert not device(packageName=package, description="Back").exists, f"Redundant Back on {title}"
    return find(title, ("text",), role="android.widget.TextView")


def swipe_tab(destination, *, reverse=False, y=None):
    width, height = device.window_size()
    # Stay clear of System UI's edge gestures, the date strip and the dock.
    start, end = width * 4 // 5, width // 5
    if reverse:
        start, end = end, start
    if y is None:
        y = height // 2
    shell("input", "swipe", start, y, end, y, 350)
    time.sleep(.55)  # Also wait when the expected destination is the current tab.
    check_tab(destination)


def tab_back():
    play = find("Start Write project brief")
    swipe_tab("Inbox", y=(play[1] + play[3]) // 2)
    find("Your inbox is clear")
    # Progress has a different immediate predecessor and adjacent tab. Back
    # should preview the agenda even here, bypassing both of them.
    tap("Open Progress")
    check_tab("Progress")
    cancel_back("This week", 0, "back-progress", stationary=("Search open tasks", "More options"))
    check_tab("Progress")
    find("This week")
    # The preview is deliberately hidden from accessibility. Look for Today's
    # green featured task in the revealed strip at its original vertical position.
    with Image.open(out / "back-progress.png") as image:
        strip = image.crop((0, play[1], image.width // 4, play[3])).convert("RGB")
        green = sum(n for n, rgb in strip.getcolors(strip.width * strip.height) if rgb == (241, 248, 243))
        assert green > strip.width * strip.height // 8, "Back did not reveal Today's task"
    edge_back()
    check_tab("Today")
    assert find("Start Write project brief") == play


def keyboard_and_back():
    tap("Add task")
    find("Save")
    expect_field(True)
    type_title("Temporary draft")
    capture("keyboard-open")
    raised = find("Save")[1]
    edge_back()
    expect_field(False)
    find("Temporary draft")
    lowered = find("Save")[1]
    assert lowered > raised + 100, "Task sheet did not follow the keyboard"
    capture("keyboard-closed")
    cancel_back("Save", 1, "back-editor")
    edge_back()
    find("Keep editing")
    capture("discard-draft")
    tap("Keep editing")
    tap("Temporary draft")
    expect_field(True)
    wait_for_keyboard()
    find("Save", top=raised)
    tap("Today · No estimate")
    expect_field(False)
    tap("45m")
    expect_field(False)
    find("Temporary draft")
    assert device(text="45m", selected=True).exists
    edge_back()
    tap("Discard")
    find("Add task")
    # A clean editor follows the same drag through dismissal without a discard prompt.
    tap("Write project brief")
    find("Edit task")
    edge_back()
    find("Add task")
    tap("Search open tasks")
    expect_field(True)
    type_title("project")
    time.sleep(.7)
    edge_back()
    expect_field(False)
    find("project", ("text",), focused=False, role="android.widget.EditText")
    find("Write project brief", search_result=True)
    capture("search-keyboard-closed")
    check_sheet("search-keyboard-closed", "Search open tasks", "Cancel")
    cancel_back("Cancel", 1, "back-search")
    find("project", ("text",), focused=False, role="android.widget.EditText")
    edge_back()
    tab_back()


def sync_keyboard():
    # Match the password input independently of its persistent label.
    def password(**kwargs):
        return find("true", ("password",), role="android.widget.EditText", **kwargs)

    find("Server URL", role="android.widget.TextView")
    find("Pairing token", role="android.widget.TextView")
    lowered = password(focused=False)[1]
    tap(r"https://sync\.example\.com")
    find(r"https://sync\.example\.com", ("hint",), focused=True)
    wait_for_keyboard()
    capture("sync-url")
    left, top, right, bottom = password()
    shell("input", "tap", (left + right) // 2, (top + bottom) // 2)
    assert password(focused=True)[1] == lowered
    find("Server URL", role="android.widget.TextView")
    find("Pairing token", role="android.widget.TextView")
    capture("sync-token")
    # The one-second capture delay spans the IME restart and deferred blur.
    # Recheck before Back: a visible keyboard alone can hide a lost focus.
    assert password(focused=True)[1] == lowered
    edge_back()
    password(top=lowered, focused=False)
    find(r"https://sync\.example\.com", ("hint",), focused=False)
    tap(r"https://sync\.example\.com")
    type_title("https://sync.example.org")
    edge_back()
    password(top=lowered, focused=False)
    capture("sync-filled")
    tap("Save")
    find(r"Enter the pairing token\.")
    password(focused=True)
    wait_for_keyboard()
    edge_back()
    find(r"https://sync\.example\.org")
    assert device(text="Save", enabled=True).exists
    capture("sync-error")
    tap("Back")
    find("Keep editing")
    capture("discard-sync")
    tap("Keep editing")
    find(r"https://sync\.example\.org")
    tap("Back")
    find("Keep editing")
    # The confirmation is present in the accessibility tree before the
    # system finishes its entrance and starts accepting taps.
    capture("discard-sync-confirm")
    tap("Discard")
    find("Break after focus")


def timer_record():
    data = shell("dumpsys", "notification", "--noredact")
    records = data.split("NotificationRecord(")
    return next((r for r in records if f"pkg={package} " in r.splitlines()[0]
                 and "channel=timer" in r.splitlines()[0]), "")


def timer_notification(name, paused=False, text=False):
    # Check the actual foreground notification, not the timer inside Camber.
    record = timer_record()
    (out / f"{name}.txt").write_text(record.split("publicNotification=")[0])
    assert "Write project brief" in record, "Missing live task title"
    flags = re.search(r"\bflags=(\S+)", record.splitlines()[0])[1]
    # Android 14 dumps a bit mask; Android 16 prints symbolic flag names.
    def has(name, mask):
        if flags.startswith("0x"):
            return bool(int(flags, 16) & mask)
        return name in flags.split("|")

    assert has("ONGOING_EVENT", 0x2) and has("NO_CLEAR", 0x20) and has("FOREGROUND_SERVICE", 0x40)
    assert ("Resume" if paused else "Pause") in record and "Finish task" in record and "End session" in record
    if paused:
        assert "Paused · " in record and "android.showChronometer=Boolean (true)" not in record
    else:
        assert "android.showChronometer=Boolean (true)" in record
        assert "android.chronometerCountDown=Boolean (true)" in record
        assert "45 min focus" in record and "5 min break at " in record
    if int(shell("getprop", "ro.build.version.sdk")) >= 36:
        assert has("PROMOTED_ONGOING", 0x40000), "Android did not promote the Live Update"
        assert "ProgressStyle" in record
        assert "android.progressTrackerIcon=Icon" in record
        chip = re.search(r"android.shortCriticalText=String \(([^)]+)\)", record)
        if paused:
            assert chip and f"Paused · {chip[1]} left" in record
            return chip[1]
        if text:
            assert chip and re.fullmatch(r"\d+m", chip[1]), "Missing remaining minutes"
            return int(chip[1][:-1])
        assert not chip, "Native countdown should be driven by System UI"


def standard_notification(name):
    device.open_notification()
    try:
        find("Write project brief", owner="com.android.systemui")
        capture(name)
    finally:
        shell("cmd", "statusbar", "collapse")


def swipe_paused_timer():
    # A paused timer has no visual ticks that could accidentally repost the card.
    owner = "com.android.systemui"
    _, top, _, bottom = find("Write project brief", owner=owner)
    before = timer_record()
    width = int(shell("wm", "size").split()[-1].split("x")[0])
    y = (top + bottom) // 2
    # Cross the distance threshold even if the emulator drops velocity samples.
    shell("input", "swipe", width // 8, y, width * 19 // 20, y, 300)
    time.sleep(2)
    restored = timer_record()
    # System UI can pin an ongoing notification, even while unlocked. The
    # service test exercises actual removal and delivery of its delete intent.
    assert restored, "Paused timer missing after swipe"
    print("After swipe:", "pinned" if restored.split(":")[0] == before.split(":")[0] else "restored")
    assert re.search(r"Paused · [\d:]+ left", before)[0] in restored
    timer_notification("06-restored", paused=True)
    capture("06-restored")
    find("Resume", owner=owner)


def live_update(prefix="", text=False):
    tap("Start Write project brief")
    find("Focusing")
    shell("input", "keyevent", "HOME")
    capture(prefix + "initial")
    for action in ("Pause", "Resume", "Finish task"):
        name = prefix + action
        paused = action == "Resume"
        before = timer_notification(name, paused, text)
        time.sleep(3)
        capture(name + "-chip")
        if paused:
            time.sleep(2)
            assert before == timer_notification(name + "-later", paused, text)
        elif text and action == "Pause":
            # Observe an actual minute boundary in the compatibility mode.
            assert before == 45
            deadline = time.monotonic() + 70
            while time.monotonic() < deadline:
                time.sleep(3)
                if timer_notification(name + "-later", text=True) == 44:
                    break
            else:
                raise AssertionError("Text countdown did not advance")
            capture(name + "-later")
        device.open_notification()
        find(action, owner="com.android.systemui")
        capture(name + "-shade")
        # Verify Resume works in the shade after a swipe without reopening Camber.
        if paused and prefix == "second-":
            swipe_paused_timer()
        left, top, right, bottom = find(action, owner="com.android.systemui")
        print("Notification tap:", name, left, top, right, bottom, flush=True)
        device.click((left + right) // 2, (top + bottom) // 2)
        # Wait for the transition, never retry a missed tap.
        expected = "Pause" if paused else "Resume"
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline:
            time.sleep(.5)
            record = timer_record()
            if action == "Finish task" and not record:
                break
            if action != "Finish task" and f'"{expected}" ->' in record:
                break
        else:
            capture("action-not-applied")
            (out / "action-record.txt").write_text(record)
            (out / "action-plan.json").write_text(shell("run-as", package, "cat", "files/plan.json"))
            raise AssertionError("Notification action failed on first tap: " + name)
        shell("cmd", "statusbar", "collapse")
    shell("am", "start", "-W", "-n", package + "/app.focuscore.planner.Agenda")
    find("All done")
    find("Hide completed tasks")
    find("Reopen Write project brief")
    capture(prefix + "finished")
    assert not any(f"pkg={package} " in line and "channel=timer" in line
                   for line in shell("dumpsys", "notification").splitlines() if "NotificationRecord(" in line)


def choose_daily():
    tap("Today · No estimate")
    expect_field(False)
    tap("Repeat: .*")
    # The accessibility tree can publish the picker before the editor's
    # keyboard has left the display. Tap once at the settled coordinates.
    deadline = time.monotonic() + 15
    previous = None
    while time.monotonic() < deadline:
        bounds = find("Daily")
        if bounds == previous and not device(packageNameMatches=r".*\.inputmethod\..*").exists:
            tap("Daily")
            find("Repeat: Daily")
            return
        previous = bounds
        time.sleep(.25)
    raise AssertionError("Repeat picker did not settle after keyboard dismissal")


def check_gesture_backdrop():
    # The daily series supplies enough rows to pass behind the entire player
    # and dock. Sample left of the system gesture handle, at two scroll offsets.
    timer = find("Expand timer")
    tap("Open Upcoming")
    find(".*Idle deadline.*Daily preview.*", ("content-desc",), role="android.widget.Button")
    later = find("Open .*: Idle deadline")
    width, height = device.window_size()
    _, top, _, bottom = find("Open Progress")
    # The dock has 5dp padding, then a 10dp gap to the system inset.
    dp = (bottom - top) / 48
    sample_top = bottom + round(7 * dp)
    inset = height - bottom - round(15 * dp)
    assert inset > 12
    positions = []
    samples = []
    for name in ("safe-area", "safe-area-scrolled"):
        if positions:
            shell("input", "swipe", width // 2, height // 2, width // 2, height * 42 // 100, 700)
        capture(name)
        assert find("Expand timer") == timer
        positions.append(find("Open .*: Idle deadline")[1])
        with Image.open(out / f"{name}.png") as image:
            band = image.crop((width // 5, sample_top, width * 3 // 10, height)).convert("L")
            samples.append(band)
            # Even the strongest stroke approaches canvas through the system inset.
            canvas = 255 if image.convert("L").getpixel((2, height // 2)) > 128 else 0
            for d in range(inset):
                line = band.crop((0, band.height - d - 1, band.width, band.height - d))
                limit = 255 * d / (inset - 2) + 2
                assert max(abs(value - canvas) for value in line.getextrema()) <= limit, (name, d)
            if name == "safe-area":
                left, top, right, bottom = later
                assert abs(bottom - top - 66 * dp) <= 1
                middle = (top + bottom) // 2
                clear = image.crop((right - (right - left) // 4, middle - 2, right - round(16 * dp), middle + 2))
                fill = (246, 246, 247) if canvas else (20, 20, 20)
                assert clear.convert("RGB").getextrema() == tuple((c, c) for c in fill), name
    assert positions[0] - positions[1] > 12 * dp, positions
    delta = ImageChops.difference(*samples)
    edge = delta.crop((0, delta.height - inset, delta.width, delta.height))
    assert sum(edge.histogram()[32:]) >= round(dp * dp), "No scrolling text in gesture inset"
    # Move the first task behind the heading as well as the bottom controls.
    shell("input", "swipe", width // 2, height // 2, width // 2, height // 4, 950)
    capture("safe-area-header")
    assert find("Expand timer") == timer
    tap("Open Today")
    check_tab("Today")


def idle_expiry():
    tap("Add task")
    find("Save")
    type_title("Idle deadline")
    choose_daily()
    set_minutes(1)
    expect_field(False)
    time.sleep(.65)
    tap("Save")
    tap("Start Idle deadline")
    find("Focusing")
    tap("Back to plan")
    find("Pause")
    check_gesture_backdrop()
    shell("input", "keyevent", "HOME")
    assert "1 min focus" in timer_record()
    (out / "alarms.txt").write_text(shell("dumpsys", "alarm"))
    try:
        shell("dumpsys", "battery", "unplug")
        shell("input", "keyevent", "SLEEP")
        assert "idle" in shell("dumpsys", "deviceidle", "force-idle").lower()
        # Verify the foreground card *before* waking the screen or opening Camber.
        time.sleep(67)
        record = timer_record()
        (out / "idle-break.txt").write_text(record.split("publicNotification=")[0])
        assert "5 min break" in record and "Pause" in record
        assert not any(value in record for value in ("Idle deadline", "Finish task", "Skip break"))
    finally:
        shell("dumpsys", "deviceidle", "unforce")
        shell("dumpsys", "battery", "reset")
        shell("input", "keyevent", "WAKEUP")
        shell("wm", "dismiss-keyguard")
    time.sleep(3)
    capture("break-chip")
    device.open_notification()
    find("Skip break", owner="com.android.systemui")
    capture("break-shade")
    tap(r"5 min break · Ends .*", owner="com.android.systemui")
    find("Back to plan")
    tap("Skip break")
    find("Start Idle deadline")
    find("Focused 01:00")
    tap("Complete Idle deadline")
    find("All done")
    find(r"\d+ min focused")
    find("Hide completed tasks")
    find("Reopen Idle deadline")
    find("Focused 01:00")
    capture("after-break")
    assert not timer_record(), "Stale timer still visible after the break"


def daily_history():
    # Reproduce a day with just one recurring task, then do untitled work.
    shell("pm", "clear", package)
    shell("pm", "grant", package, "android.permission.POST_NOTIFICATIONS")
    launch = package + "/app.focuscore.planner.Agenda"
    shell("am", "start", "-W", "-n", launch)
    # The cold-start frame can expose Add before the system accepts input.
    find("Add task")
    time.sleep(2)
    tap("Add task")
    find("Save")
    type_title("DSA")
    choose_daily()
    tap("Save")
    tap("Start DSA")
    find("Focusing")
    time.sleep(2)
    tap("Back to plan")
    tap("Complete DSA")
    title = find("All done")
    section = find("Hide completed tasks")
    task = find("Reopen DSA")
    assert title[3] <= section[1] and section[3] <= task[1], (title, section, task)
    find(r"Focused \d\d:\d\d")
    capture("14-finished")
    tap("DSA")
    find("Repeat: Daily")
    tap("Cancel")
    tap("Reopen DSA")
    find(r"Undo completion\?")
    tap("Cancel")
    find("Reopen DSA")
    tap("Hide completed tasks")
    find("Show completed tasks")
    find("All done")
    assert not device(text="DSA").exists
    capture("14-collapsed")
    tap("Show completed tasks")
    find("Reopen DSA")
    capture("14-expanded")
    tap("Start a 25-minute Pomodoro")
    find("Focusing")
    capture("15-pomodoro")
    tap("End session")
    find(r"Pomodoro ended\. Time saved\.")
    find("Reopen DSA")
    shell("am", "force-stop", package)
    shell("am", "start", "-W", "-n", launch)
    find("All done")
    find("Hide completed tasks")
    find("Other")
    find("Reopen DSA")
    shell("cmd", "uimode", "night", "yes")
    find("All done")
    find("Hide completed tasks")
    find("Reopen DSA")
    find("Other")
    assert device(text="DSA").count == 1
    labels = [node.get("text", "") for node in ET.fromstring(device.dump_hierarchy()).iter("node")
              if node.get("package") == package]
    durations = [s for s in labels if re.fullmatch(r"Focused \d\d:\d\d", s)]
    assert len(durations) == 2 and "Focused 00:00" not in durations, durations
    assert "All caught up" not in labels and "Focus time" not in labels
    capture("16-focus-history")
    tap("Reopen DSA")
    tap("Undo")
    find("Start DSA")
    find(r"Focused \d\d:\d\d")


def restore_break(seconds, title):
    # Restore a real persisted break near its deadline instead of waiting five
    # minutes on every emulator run. No test-only commands in the installed app.
    shell("am", "force-stop", package)
    plan = json.loads(shell("run-as", package, "cat", "files/plan.json"))
    task = next(t for t in plan["board"]["tasks"].values() if t["title"] == title)
    end = int(shell("date", "+%s")) * 1000 + seconds * 1000
    plan["board"]["session"] = dict(id="test-rest", task=task["id"], title=task["title"],
                                    day=task["day"], today=task["day"], start=end - 300000,
                                    end=end, pause=None, rest=5, resting=True)
    subprocess.run(["adb", "shell", "-T", f"run-as {package} sh -c 'cat > files/plan.json'"],
                   input=json.dumps(plan).encode(), timeout=15, check=True)
    shell("am", "start", "-W", "-n", package + "/app.focuscore.planner.Agenda")
    find("Skip break", role="android.widget.ImageButton")
    tap("Expand timer")
    # The compact player and fullscreen timer both show the break title.
    find("Back to plan", role="android.widget.ImageButton")
    find("Time for a break")


def anytime_reminder():
    # Use the re-opened daily task. Set its device's reminder close to now,
    # then let the real AlarmManager deliver it with the app backgrounded.
    menu("Settings.*")
    tap_setting("Anytime reminder")
    tap("Off")
    find("Anytime reminder")
    shell("am", "force-stop", package)
    plan = json.loads(shell("run-as", package, "cat", "files/plan.json"))
    assert plan["reminder"] == -1
    hour, minute, second = map(int, shell("date", "+%H:%M:%S").split(":"))
    target = hour * 60 + minute + (2 if second > 39 else 1)
    if target >= 1440:
        return  # Midnight would move this task out of Today.
    plan["reminder"] = target
    subprocess.run(["adb", "shell", "-T", f"run-as {package} sh -c 'cat > files/plan.json'"],
                   input=json.dumps(plan).encode(), timeout=15, check=True)
    shell("am", "start", "-W", "-n", package + "/app.focuscore.planner.Agenda")
    find("Start DSA")
    shell("input", "keyevent", "HOME")
    shell("am", "kill", package)
    deadline = time.monotonic() + 105
    while time.monotonic() < deadline:
        records = shell("dumpsys", "notification", "--noredact").split("NotificationRecord(")
        alert = next((r for r in records if f"pkg={package} " in r.splitlines()[0]
                      and "channel=anytime" in r.splitlines()[0]), None)
        if alert:
            assert "1 Anytime task today" in alert and "View plan" in alert and "DSA" not in alert
            return
        time.sleep(2)
    raise AssertionError("No background Anytime reminder")


def break_picker():
    restore_break(12, "Water the plants")
    capture("break-running")
    tap("Pause")
    find("Paused")
    capture("break-paused")
    enter_immersive()
    capture_immersive("break-immersive-paused", "Break", False, spoken_topic="Paused · Break")
    tap("Exit immersive mode")
    tap("Resume")
    find("What’s next\\?")
    find("Back to plan")
    suggested = r"Suggested\. Start (Review design notes|Write project brief|Water the plants), (25|45) min"
    assert find(suggested)[1] < find("Focus 25 min without a task")[1]
    capture("next-task")
    assert not any(f"pkg={package} " in line and "channel=phase" in line
                   for line in shell("dumpsys", "notification").splitlines() if "NotificationRecord(" in line), \
        "A duplicate notification can cover Back to plan while What's next is visible"
    tap(suggested)
    find("Focusing")
    tap("Timer options")
    tap("End session, keep task open")
    find("Start Review design notes")


def focus_options():
    shell("pm", "clear", package)
    shell("pm", "grant", package, "android.permission.POST_NOTIFICATIONS")
    shell("cmd", "notification", "allow_dnd", package)
    shell("am", "start", "-W", "-n", package + "/app.focuscore.planner.Agenda")
    menu("Settings.*")
    tap("Break every 30 min")
    tap("Keep tasks open")
    tap_setting("Do Not Disturb during focus")
    tap_setting("Daily focus goal")
    tap("60 min")
    capture("focus-options")
    tap("Back")
    tap("Daily goal: 0 of 60 minutes focused")
    find("0 / 60 min focused")
    capture("goal-details")
    tap("Done")
    tap("Focus duration")
    tap("45 min")
    find(r"45 min focus[\s\S]+Final break: 5 min\.")
    tap("Add 5 minutes")
    tap("Skip breaks this session")
    find(r"50 min focus(?: · |\s+)No breaks")
    tap("Skip breaks this session")
    tap("Subtract 5 minutes")
    capture("duration-picker")
    check_timer_action("duration-picker", "Start focus")
    tap("Start focus")
    find("Focusing")

    def check_quiet(active):
        deadline = time.monotonic() + 6
        while time.monotonic() < deadline:
            mode = shell("settings", "get", "global", "zen_mode")
            if mode == ("1" if active else "0"):
                return
            time.sleep(.2)
        raise AssertionError(f"Expected focus rule active={active}, got zen_mode={mode}")

    check_quiet(True)
    tap("Pause")
    check_quiet(False)
    tap("Resume")
    check_quiet(True)
    tap("End session")
    check_quiet(False)
    tap("Focus duration")
    tap("Count up")
    tap("Start focus")
    find("Counting up")
    enter_immersive()
    capture_immersive("stopwatch-immersive", "Focus", False, spoken_topic="Counting up · Focus", elapsed=True)
    tap("Exit immersive mode")
    tap("End session")
    check_quiet(False)
    menu("Settings.*")
    tap("Do Not Disturb during focus")
    shell("cmd", "notification", "disallow_dnd", package)


def locked_timer():
    # On a disposable emulator, a secure keyguard must stay between the
    # timer and the plan, even if the user presses Back or the timer expires.
    shell("pm", "clear", package)
    shell("pm", "grant", package, "android.permission.POST_NOTIFICATIONS")
    shell("am", "start", "-W", "-n", package + "/app.focuscore.planner.Agenda")
    find("Add task")
    capture("before-lock")
    tap("Add task")
    find("Save")
    type_title("Private task")
    tap("Add subtask")
    type_title("Private step")
    tap("Save")
    tap("Start Private task")
    find("Complete step: Private step")
    find("Focusing")
    pin = "493765"
    assert "set to" in shell("locksettings", "set-pin", pin).lower()

    def lock():
        shell("input", "keyevent", "SLEEP")
        # The emulators can spend several seconds in the doze transition before
        # the display actually powers down and Android applies the secure lock.
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            power = shell("dumpsys", "power")
            if "mWakefulness=Asleep" in power and "mWakefulnessChanging=false" in power:
                break
            time.sleep(.5)
        assert re.search(r"mWakefulness=(Asleep|Dozing)", power)
        (out / "asleep.txt").write_text(shell("dumpsys", "activity", "activities"))
        shell("input", "keyevent", "WAKEUP")
        initial_hide = find("Hide timer")
        assert initial_hide[1] > 20, initial_hide
        find("Unlock")
        find("Pause")
        tree = device.dump_hierarchy(root_in_active=True)
        card = timer_record()
        assert "Pause" in card
        assert all(s not in tree and s not in card for s in
                   ("Private task", "Private step", "Back to plan", "Finish task", "End session", "Skip break",
                    "Immersive mode", "Exit immersive mode", "Timer options"))
        return initial_hide

    def unlock():
        shell("locksettings", "clear", "--old", pin)
        # The display can power down again while the lock-screen timer exits.
        # A visible accessibility tree alone doesn't mean taps will reach Agenda.
        deadline = time.monotonic() + 25
        while time.monotonic() < deadline:
            shell("input", "keyevent", "WAKEUP")
            power = shell("dumpsys", "power")
            if "mWakefulness=Awake" in power and "mWakefulnessChanging=false" in power:
                windows = shell("dumpsys", "window", "displays")
                if any("mCurrentFocus=" in line and package in line and "Agenda" in line
                       for line in windows.splitlines()):
                    return
                shell("wm", "dismiss-keyguard")
                shell("cmd", "statusbar", "collapse")
            time.sleep(.5)
        (out / "unlock-power.txt").write_text(power)
        (out / "unlock-windows.txt").write_text(shell("dumpsys", "window", "displays"))
        raise AssertionError("Agenda did not regain input focus after unlock")

    try:
        enter_immersive()
        find("Private task", ("text",))
        hide = lock()
        tap("Pause")
        find("Resume")
        capture("locked-focus")
        check_timer_action("locked-focus", "Resume")
        tap("Resume")
        find("Pause")
        assert find("Hide timer") == hide, "Lock screen controls moved after Resume"
        tap("Hide timer")
        assert device(packageName=package).wait_gone(timeout=8)
        time.sleep(1)
        assert not device(packageName=package).exists
        assert "Pause" in timer_record()
    finally:
        unlock()
    find("Complete step: Private step")
    find("Immersive mode")
    capture("unlocked-checklist")
    tap("Complete step: Private step")
    assert device(description="Complete step: Private step").wait_gone(timeout=6)
    tap("Timer options")
    tap("End session, keep task open")
    find("Start Private task")
    find(".*1/1 subtask.*")
    restore_break(36, "Private task")
    assert "set to" in shell("locksettings", "set-pin", pin).lower()
    try:
        lock()
        capture("locked-break")
        deadline = time.monotonic() + 42
        while time.monotonic() < deadline and timer_record():
            time.sleep(.5)
        time.sleep(1)
        assert not timer_record()
        assert not device(packageName=package).exists
        alerts = shell("dumpsys", "notification", "--noredact").split("NotificationRecord(")
        alert = next(r for r in alerts if f"pkg={package} " in r.splitlines()[0] and "channel=phase" in r.splitlines()[0])
        assert "Break complete" in alert and "Choose next" in alert and "Private task" not in alert
    finally:
        unlock()
    find("What’s next\\?")


def long_agenda():
    # Seed only the disposable preview after the session/lock tests have finished.
    shell("pm", "clear", package)
    shell("pm", "grant", package, "android.permission.POST_NOTIFICATIONS")
    shell("wm", "size", "810x1800")
    shell("wm", "density", "315")
    shell("settings", "put", "system", "font_scale", "1.0")
    titles = ("Book train tickets", "Call the print shop", "Check the mail", "Go for a walk",
              "Organize photos", "Pack for the weekend", "Pick up groceries", "Plan the team workshop",
              "Plan tomorrow", "Read a chapter", "Review design notes", "Send the invitations",
              "Sort receipts", "Take out recycling", "Update the calendar", "Visit the library",
              "Write project brief", "Water the plants")
    day = shell("date", "+%F")
    # The last ID wins the engine's tie-break for equal unscheduled tasks.
    tasks = {f"row-{i:02}": dict(id=f"row-{i:02}", title=title, day=day, repeat="none", version="1")
             for i, title in enumerate(titles)}
    plan = dict(device="emulator", board=dict(tasks=tasks, session=None), pending=[], seq=0,
                url="", token="", revision="", offset=0, rest=5)
    shell("run-as", package, "mkdir", "-p", "files")
    subprocess.run(["adb", "shell", "-T", f"run-as {package} sh -c 'cat > files/plan.json'"],
                   input=json.dumps(plan).encode(), timeout=15, check=True)

    def settled_row_top():
        # This title stays between the bars even at the bottom of the list
        # on both the gesture and three-button emulators.
        deadline = time.monotonic() + 6
        previous = None
        while time.monotonic() < deadline:
            top = find("Plan the team workshop", ("text",))[1]
            if top != previous:
                previous, since = top, time.monotonic()
            elif time.monotonic() - since >= .25:
                return top
            time.sleep(.1)
        raise AssertionError(f"Agenda did not settle in {theme}: last row position {previous}")

    def scroll_to(offset):
        shift = anchor - settled_row_top()
        for _ in range(5):
            distance = offset - shift
            if abs(distance) <= 8 * dp:
                return
            # A fling can reach the end. Correct in either direction without
            # dragging into the system bars, even after a full overshoot.
            distance = max(-height // 4, min(height // 4, distance))
            x, y = width // 2, height // 2
            shell("cmd", "input", "motionevent", "DOWN", x, y)
            try:
                y -= round(12 * dp) * (1 if distance > 0 else -1)
                shell("cmd", "input", "motionevent", "MOVE", x, y)
                y -= distance
                shell("cmd", "input", "motionevent", "MOVE", x, y)
            finally:
                # ScrollView keeps the drag distance and discards release velocity.
                shell("cmd", "input", "motionevent", "CANCEL", x, y)
            shift = anchor - settled_row_top()
        assert abs(shift - offset) <= 8 * dp, (theme, offset, shift)

    saved = {key: shell("settings", "get", "secure", key)
             for key in ("high_text_contrast_enabled", "contrast_level")}
    try:
        for theme, mode, high in (("dark", "yes", False), ("contrast", "yes", True), ("light", "no", False)):
            shell("am", "force-stop", package)
            shell("cmd", "uimode", "night", mode)
            for key in saved:
                shell("settings", "put", "secure", key, int(high))
            shell("am", "start", "-W", "-n", package + "/app.focuscore.planner.Agenda")
            play = find("Start Water the plants")
            anchor = settled_row_top()
            heading = check_tab("Today")
            dock = find("Open Progress")
            add = find("Add task", role="android.widget.ImageButton")
            width, height = device.window_size()
            dp = (dock[3] - dock[1]) / 48
            assert play[1] < anchor and play[3] - play[1] > 60 * dp
            center = (play[1] + play[3]) // 2
            if not high:
                scroll_to(round(34 * dp))
                capture(f"agenda-{theme}-under-header")
            scroll_to(center)
            name = f"agenda-{theme}-half-green"
            capture(name)
            shift = anchor - settled_row_top()
            assert abs(shift - center) <= 8 * dp, (name, center, shift)
            assert check_tab("Today") == heading and find("Open Progress") == dock
            with Image.open(out / f"{name}.png") as image:
                if high:
                    # Keep the status area and each floating plate opaque, but
                    # allow the list to show through the gap between controls.
                    assert image.getpixel((width // 3, 3))[:3] == (0, 0, 0), name
                    gap = image.crop((width // 4, add[3] + 2, width // 2, dock[1] - round(5 * dp) - 2))
                    assert gap.convert("L").getextrema()[1] >= 19, "High contrast masked the control gap"
                    plate = image.crop((width * 2 // 5, add[1] + 8, width * 3 // 5, add[3] - 8)).convert("L")
                    low, high_value = plate.getextrema()
                    assert 16 <= low <= high_value <= 19, (name, low, high_value)
                else:
                    # Sample away from status icons, the camera and the gesture handle.
                    pixels = image.convert("RGB")
                    r, g, b = pixels.getpixel((width // 3, 3))
                    assert g > r and g > b, (name, r, g, b)
                    edge = pixels.getpixel((width // 4, height - 1))
                    assert edge == ((0, 0, 0) if mode == "yes" else (255, 255, 255)), (name, edge)
                for bounds in (heading, dock, add):
                    # A blurred foreground loses the steep edges of the symbols.
                    ink = image.crop(bounds).convert("L")
                    edge = ImageChops.difference(ink.crop((0, 0, ink.width - 1, ink.height)),
                                                 ink.crop((1, 0, ink.width, ink.height)))
                    assert edge.getextrema()[1] > 55, (name, bounds)
            if not high:
                # A swipe can leave the last task visible before the list reaches
                # its limit. Confirm that another swipe leaves both rows in place.
                previous = None
                confirmed = False
                for _ in range(5):
                    shell("input", "swipe", width // 2, height * 7 // 10, width // 2, height // 5, 480)
                    top = settled_row_top()
                    if not device(packageName=package, description="Start Write project brief").exists:
                        continue
                    last = find("Start Write project brief")
                    if (top, last) == previous and last[3] + 16 * dp <= add[1]:
                        confirmed = True
                        break
                    previous = top, last
                capture(f"agenda-{theme}-end")
                assert confirmed, (theme, "Agenda did not reach a stable end", previous)
                # The final nine ordinary rows are fully clear of both overlays.
                check_task_group(f"agenda-{theme}-end", titles[8:-1], night=theme == "dark")
                last = find("Start Write project brief")
                assert last == previous[1], (theme, previous, last)
                assert last[3] + 16 * dp <= add[1] and find("Open Progress") == dock
                # Compare the same letters of "Sort receipts" in the gap and
                # in plain view. Measure the actual scroll delta, including slop.
                end_shift = anchor - settled_row_top()
                left, top, right, bottom = find("Sort receipts", ("text",))
                # Gesture and three-button navigation put the dock at different heights.
                target = add[3] + round(5 * dp)
                scroll_to(end_shift + (top + bottom) // 2 - target)
                name = f"agenda-{theme}-gap"
                capture(name)
                dy = end_shift - (anchor - settled_row_top())
                y1 = max(add[3] + 2, top + dy)
                y2 = min(dock[1] - round(5 * dp) - 2, bottom + dy)
                assert y2 > y1, (name, top, bottom, dy, y1, y2)
                with Image.open(out / f"{name}.png") as live, Image.open(out / f"agenda-{theme}-end.png") as end:
                    gap = live.crop((left, y1, right, y2)).convert("L")
                    clear = end.crop((left, y1 - dy, right, y2 - dy)).convert("L")
                    low, high = clear.getextrema()
                    assert high - low > 100, (name, low, high)
                    # Text rasterization can round edge coverage differently
                    # at a new scroll position. A tint would shift the whole crop.
                    delta = ImageChops.difference(gap, clear)
                    error = sum(i * n for i, n in enumerate(delta.histogram()))
                    assert delta.getextrema()[1] <= 6 and error < gap.width * gap.height, (name, delta.getextrema())
                    # The last 15dp after the tab hit target are dock padding
                    # and a clear gap. Only the actual system inset fades.
                    start = dock[3] + round(15 * dp)
                    canvas = 0 if theme == "dark" else 255
                    for y in range(start - 8, height):
                        fraction = max(0, (y + .5 - start) / (height - start - .5))
                        for x in range(width * 30 // 100, width * 35 // 100, 3):
                            raw = end.getpixel((x, y - dy))[0]
                            expected = raw + (canvas - raw) * fraction
                            actual = live.getpixel((x, y))[0]
                            assert abs(actual - expected) < 4, (name, x, y, raw, actual, expected)
    finally:
        for key, value in saved.items():
            if value == "null":
                shell("settings", "delete", "secure", key)
            else:
                shell("settings", "put", "secure", key, value)


def date_label(offset):
    day = date.fromisoformat(shell("date", "+%F")) + timedelta(days=offset)
    return day.strftime("%A, %B %-d, %Y")


def check_upcoming_list():
    find(".*, Show month", ("content-desc",))
    tree = ET.fromstring(device.dump_hierarchy())
    days = [node for node in tree.iter("node") if node.get("class") == "android.widget.Button"
            and re.fullmatch(r"\w+, \w+ \d+, \d{4}", node.get("content-desc", ""))]
    assert len(days) == 7
    assert [node.get("content-desc") for node in days if node.get("selected") == "true"] == [date_label(1)]
    assert not any(node.get("text") == "All upcoming" or node.get("content-desc") == "Choose date"
                   for node in tree.iter("node"))


def open_date_picker():
    check_upcoming_list()
    tap(".*, Show month")
    find(".*, Show week", ("content-desc",))
    find(date_label(1))
    tree = ET.fromstring(device.dump_hierarchy())
    days = [node for node in tree.iter("node") if node.get("class") == "android.widget.Button"
            and re.fullmatch(r"\w+, \w+ \d+, \d{4}", node.get("content-desc", ""))]
    assert len(days) == 42 and sum(node.get("selected") == "true" for node in days) == 1


def calendar_pull(predictive=False):
    def check(name, count):
        if predictive:
            name = "back-" + name
        capture(name)
        tree = ET.fromstring(device.dump_hierarchy())
        assert not any(node.get("text") in ("Show week", "Show month") for node in tree.iter("node"))
        hint = "Show month" if count == 7 else "Show week"
        assert any(node.get("content-desc", "").endswith(", " + hint) for node in tree.iter("node")), name
        # Across New Year the selected-date heading also includes a year.
        # Only the calendar cells expose the button role.
        days = [node for node in tree.iter("node")
                if node.get("package") == package and node.get("class") == "android.widget.Button"
                and re.fullmatch(r"\w+, \w+ \d+, \d{4}", node.get("content-desc", ""))]
        assert len(days) == count, (name, len(days))
        assert all(node.get("clickable") == "true" for node in days), name
        chosen, = [node for node in days if node.get("selected") == "true"]
        bounds = [int(v) for v in re.findall(r"\d+", chosen.get("bounds"))]
        # The selected date always uses the standard green action color.
        with Image.open(out / f"{name}.png") as image:
            colors = image.crop(bounds).convert("RGB").getcolors(10000)
        assert any(color == (17, 107, 70) and n > 500 for n, color in colors), name
        return chosen.get("content-desc"), bounds

    tap("Open Upcoming")
    check_tab("Upcoming")
    find("Add to tomorrow")
    open_date_picker()
    capture("date-picker-month" if not predictive else "back-date-picker-month")
    tap(date_label(1))
    find("Tomorrow, .*")
    chosen, bounds = check("date-week", 7)
    tap(".*, Show month")
    assert check("date-header-month", 42)[0] == chosen
    tap(".*, Show week")
    assert check("date-header-week", 7) == (chosen, bounds)
    x, y = (bounds[0] + bounds[2]) // 2, (bounds[1] + bounds[3]) // 2
    travel = (bounds[3] - bounds[1]) * 5
    shell("input", "swipe", x, y, x, y + travel, 400)
    month = check("date-month", 42)
    assert month[0] == chosen
    if predictive:
        cancel_back("Tomorrow, .*", 1, "back-month", direction=-1, stationary=("Search open tasks",))
        assert check("date-restored", 42) == month
        edge_back()
    else:
        shell("input", "swipe", x, y + travel, x, y, 350)
    assert check("date-collapsed", 7) == (chosen, bounds)
    if predictive:
        # Paging changes only the range. Capture follows an explicit selection.
        width = int(shell("wm", "size").split()[-1].split("x")[0])
        shell("input", "swipe", 3 * width // 4, y, width // 4, y, 350)
        find(date_label(8))
        assert not device(className="android.widget.Button", descriptionMatches=r"\w+, \w+ \d+, \d{4}",
                          selected=True).exists
        tap(date_label(8))
        future = check("date-future", 7)
        assert future[0] != chosen and future[1][1::2] == bounds[1::2]
        find("No tasks scheduled")
        tap("Open Upcoming")
        find("Add to tomorrow")
        check_upcoming_list()
        check_tab("Upcoming")
        edge_back()
        check_tab("Today")
        # Back at the root belongs to Android.
        edge_back()
        assert device(packageName=package).wait_gone(timeout=15), "Back did not leave the plan"
        shell("am", "start", "-W", "-n", package + "/app.focuscore.planner.Agenda")
    else:
        tap("Open Upcoming")
        find("Add to tomorrow")
        check_upcoming_list()
        tap("Open Today")
    check_tab("Today")
    find("Start Write project brief")
    assert not device(descriptionMatches=r"\w+, \w+ \d+, \d{4}").exists


def check_bars(image, night):
    image = image.convert("RGB")
    sample = image.width // 3
    canvas = (0, 0, 0) if night else (255, 255, 255)
    # Sample between the status icons and clear of the gesture handle. The
    # system clock can reach the left edge on the three-button emulator.
    inset = min(image.width // 16, image.height // 24)
    for y in (0, image.height - inset):
        assert image.crop((sample, y, sample + 1, y + inset)).getcolors(1) == [(inset, canvas)], (y, canvas)
    for x in (0, image.width - 1):
        assert image.getpixel((x, 0)) == canvas and image.getpixel((x, image.height - 1)) == canvas


def check_canvas(name, channel):
    with Image.open(out / f"{name}.png") as image:
        if name in ("01-empty", "10-night"):
            check_bars(image, channel == 0)
            # No rows behind the bars. Only the rounded controls tint the canvas.
            left, top, right, bottom = find("Open Progress")
            inset = (bottom - top) // 8
            x = (left + right) // 2
            plate = image.crop((x - inset, top + 2, x + inset, top + inset)).convert("RGB")
            surface = (29, 29, 30) if channel == 0 else (246, 246, 247)
            for fill, (low, high) in zip(surface, plate.getextrema()):
                expected = round(.6 * fill + .4 * channel)
                assert max(abs(low - expected), abs(high - expected)) <= 1, (name, low, high)
            for area in [(2, top, 10, bottom),
                         (2, image.height // 12, 10, image.height // 10)]:
                for low, high in image.crop(area).convert("RGB").getextrema():
                    assert max(abs(low - channel), abs(high - channel)) <= 2, (name, area, low, high)
        # The left gutter remains clear when the calendar and task list are visible.
        gutter = image.crop((0, image.height // 4, 8, image.height * 3 // 4)).convert("RGB")
        assert gutter.getextrema() == ((channel, channel),) * 3, (name, gutter.getextrema())


def check_inbox(name, channel):
    heading = check_tab("Inbox")
    with Image.open(out / f"{name}.png") as image:
        for x in (0, image.width - 8):
            edge = image.crop((x, image.height // 5, x + 8, image.height // 3)).convert("RGB")
            assert edge.getextrema() == ((channel, channel),) * 3, (name, edge.getextrema())
        check_bars(image, channel == 0)
    return heading


def check_timer_action(name, action):
    bounds = find(action)
    with Image.open(out / f"{name}.png") as image:
        pixels = image.convert("RGB")
        button = pixels.crop(bounds)
        w, h = button.size
        night = pixels.getpixel((2, image.height // 2))[0] < 128
        signal = (131, 213, 166) if night else (17, 92, 59)
        canvas = (0, 0, 0) if night else (255, 255, 255)
        colors = {color: count for count, color in button.getcolors(w * h)}
        assert colors.get(signal, 0) > w * h * .25, (name, bounds, signal)
        # Ignore the corners outside the capsule when checking the symbol.
        center = button.crop((w // 4, h // 4, w * 3 // 4, h * 3 // 4))
        assert any(color == canvas for _, color in center.getcolors(w * h)), (name, bounds, canvas)


def check_sheet(name, title, action, night=False):
    heading = find(title, ("text",))
    timer = action == "Back to plan"
    button = find(action, role="android.widget.ImageButton" if timer else "android.widget.Button")
    if timer:
        assert heading[1] >= button[3] and not device(description="Timer view").exists
    else:
        assert heading[2] <= button[0] and heading[1] < button[3] and button[1] < heading[3], (heading, button)
    with Image.open(out / f"{name}.png") as image:
        image = image.convert("RGB")
        surface = (29, 29, 30) if night else (246, 246, 247)
        # Expanded search now extends under the status bar. Keep controls below it.
        x = image.width // 3
        if timer:
            assert button[1] > 20
            check_bars(image, night)
            assert image.getpixel((x, heading[1] - 2)) == ((0, 0, 0) if night else (255, 255, 255))
            return
        assert button[1] > 20 and heading[1] > 20
        assert image.getpixel((x, 4)) == surface, (name, image.getpixel((x, 4)))
        for edge in (1, image.width - 2):
            assert image.getpixel((edge, button[3])) == surface, (name, "sheet edge")


def check_add_alignment(name, inbox=False):
    bounds = find("Add to Inbox" if inbox else "Add task", role="android.widget.ImageButton")
    entry = find(".*", role="android.widget.EditText")
    assert entry[0] >= bounds[2] and entry[2] - entry[0] > bounds[2] - bounds[0]
    focus = find("Start a 25-minute Pomodoro", role="android.widget.ImageButton")
    choose = find("Focus duration", role="android.widget.ImageButton")
    assert focus[1::2] == bounds[1::2] == choose[1::2], (focus, bounds, choose)
    assert entry[2] <= focus[0] and focus[2] <= choose[0]
    with Image.open(out / f"{name}.png") as image:
        button = image.crop(bounds).convert("RGB")
        # The plus should be centered inside its touch target.
        w, h = button.size
        fill = button.getpixel((3, h // 2))[0]
        xs = [x for x in range(3, w - 3)
              if any(abs(button.getpixel((x, y))[0] - fill) > 55 for y in range(h // 2 - 3, h // 2 + 4))]
        assert xs, name
        left, right = xs[0], w - 1 - xs[-1]
        assert min(left, right) >= w * .06 and abs(left - right) < w * .04, (name, left, right, w)


def check_capture_submit():
    """Check the focused inline composer separately from the New task sheet."""
    save = find("Save task", role="android.widget.ImageButton")
    field = find(".*", role="android.widget.EditText", focused=True)
    assert field[2] <= save[0], (field, save)
    scale = int(shell("wm", "density").split()[-1]) / 160
    capture("quick-capture")
    with Image.open(out / "quick-capture.png") as image:
        button = image.crop(save).convert("RGB")
        # The focused entry spans the full height of the submit target. Check
        # the straight edges away from its rounded ends and from the caret.
        x = (field[0] + field[2]) // 2
        stroke = int(scale + .5)
        border = (77, 133, 108)
        for d in range(stroke + 1):
            for y in (save[1] + d, save[3] - 1 - d):
                color = image.getpixel((x, y))[:3]
                assert (color == border) == (d < stroke), (x, y, color, stroke)
    w, h = button.size
    assert min(w, h) >= round(48 * scale), (save, scale)
    # Sample the green disk at the cardinal points, outside the white arrow.
    # The old 48dp disk reached the target edges and crossed the focus outline.
    fill = (17, 107, 70)
    xs = [x for x in range(w) if button.getpixel((x, h // 2)) == fill]
    ys = [y for y in range(h) if button.getpixel((w // 2, y)) == fill]
    assert xs and ys, save
    for pixels, length in ((xs, w), (ys, h)):
        diameter = pixels[-1] - pixels[0] + 1
        assert 34 * scale <= diameter <= 39 * scale, (save, diameter)
        assert min(pixels[0], length - 1 - pixels[-1]) >= 4 * scale, save


def inbox_focus():
    title = "Plan summer trip"
    schedule = f"Schedule {title} for Today"

    def check_duration_sheet():
        tree = ET.fromstring(device.dump_hierarchy(root_in_active=True))
        nodes = [n for n in tree.iter("node") if n.get("package") == package]
        actions = {n.get("content-desc") for n in nodes}
        assert {"Focus minutes", "Start focus"} <= actions, actions
        assert actions.isdisjoint({"Search open tasks", "Open Today", "Open Progress", schedule}), actions
        assert not any(n.get("class") == "android.widget.ImageButton" and
                       n.get("content-desc") == "Focus duration" for n in nodes), actions

    tap("Focus duration")
    find("Focus duration", ("text",))
    tap("Focus on: Without a task")
    tap(f"{title} · Inbox")
    find(f"Focus on: {title}")
    tap("Focus minutes")
    type_title("1441")
    find("Focus minutes", ("content-desc",), focused=True)
    shell("input", "keyevent", "BACK")
    warning = "Enter 1 to 1,440 whole minutes."
    find(re.escape(warning), ("text",))
    assert device(description="Start focus", enabled=False, packageName=package).exists(timeout=3)
    capture("inbox-invalid-focus")
    check_duration_sheet()
    tap("15 min")
    find(r"15 min focus(?: · |\s+)5 min break after")
    assert not device(text=warning, packageName=package).exists
    assert device(description="Start focus", enabled=True, packageName=package).exists(timeout=3)
    check_duration_sheet()
    tap("Cancel")
    find(schedule)
    find("Focus duration", role="android.widget.ImageButton")
    assert not device(description="Focus minutes", packageName=package).exists
    tap("Start a 25-minute Pomodoro")
    find("Pomodoro", ("text",))
    tap("End session")
    find(schedule)
    tap("Start " + title)
    find("Finish task")
    tap("Back to plan")
    find("Expand timer")
    assert device(description="Open Inbox, 1 open", selected=True, packageName=package).exists(timeout=5)
    assert not device(text="Your inbox is clear", packageName=package).exists
    assert not device(description="Start a 25-minute Pomodoro", packageName=package).exists
    capture("inbox-active")
    tap("Timer options")
    tap("End session, keep task open")
    find(schedule)
    find("Start " + title)
    tap(title)
    find("Date: Inbox")
    assert device(description="No estimate", selected=True, packageName=package).exists(timeout=3)
    tap("Cancel")
    find(schedule)


def inbox_details():
    tap("Add to Inbox")
    type_title("Pack a bag")
    tap("Add notes")
    type_title("Bring spare headphones")
    tap("Add subtask")
    type_title("Charge phone")
    shell("input", "keyevent", "ENTER")
    find("Subtask", ("hint",), focused=True)
    type_title("Find passport")
    capture("inbox-checklist-typing")
    shell("input", "keyevent", "BACK")
    tap("Subtask: Charge phone")
    find("1 of 2 done")
    capture("inbox-checklist")
    tap("Save")
    find("1/2 subtasks · Notes")
    capture("inbox-two")
    check_task_group("inbox-two", ("Pack a bag", "Plan summer trip"))
    for title in ("Pack a bag", "Plan summer trip"):
        toggle = find("Complete " + title)
        schedule = find("Schedule " + title + " for Today")
        play = find("Start " + title, role="android.widget.ImageButton")
        assert abs(sum(toggle[1::2]) - sum(schedule[1::2])) <= 2, (toggle, schedule)
        assert toggle[2] < find(title)[0] < schedule[0] and schedule[2] <= play[0]
    tap("Search open tasks")
    type_title("headphones")
    find("All dates and Inbox · 1")
    find("Pack a bag", search_result=True)
    type_title("passport")
    find("All dates and Inbox · 1")
    tap("Pack a bag", search_result=True)
    tap("Schedule Pack a bag for Today")
    find("Added to Today")
    find("Complete Plan summer trip")
    tap("Undo")
    tap("Pack a bag")
    find("Bring spare headphones")
    find("1 of 2 done")
    capture("inbox-details-restored")
    tap("Remove Find passport")
    find("1 of 1 done")
    tap("Save")
    find("1/1 subtask · Notes")
    tap("Pack a bag")
    tap("Delete task")
    tap("Delete")
    find("Complete Plan summer trip")


def check_repeat_preview():
    """The repeat, title and disclosure share a single accessible row action."""
    pattern = ".*Plan summer trip.*45 min.*Weekly preview.*"
    row = find(pattern, ("content-desc",), role="android.widget.Button")
    tree = ET.fromstring(device.dump_hierarchy(root_in_active=True))
    left, top, right, bottom = row
    targets = []
    for node in tree.iter("node"):
        if node.get("package") != package or node.get("clickable") != "true":
            continue
        x, y, r, b = map(int, re.findall(r"-?\d+", node.get("bounds")))
        if left <= x < r <= right and top <= y < b <= bottom:
            targets.append(node)
    assert len(targets) == 1 and targets[0].get("focusable") == "true", row
    scale = int(shell("wm", "density").split()[-1]) / 160
    capture("09-repeat-preview")
    with Image.open(out / "09-repeat-preview.png") as screen:
        assert left == screen.width - right == round(18 * scale), row
        assert abs(bottom - top - 66 * scale) <= 2, row
        image = screen.crop(row).convert("RGB")
    # Check separate ink for the repeat symbol, title and disclosure without
    # relying on decorative children being present in the accessibility tree.
    field = (246, 246, 247)
    inset = round(4 * scale)
    edge = inset + round(48 * scale)
    mid = image.height // 2
    assert image.getpixel((inset * 2, mid)) == field
    ink = image.convert("L").point(lambda c: 255 if c < 180 else 0)
    icon = ink.crop((0, 0, edge, image.height)).getbbox()
    title = ink.crop((edge, 0, image.width - edge, mid)).getbbox()
    arrow = ink.crop((image.width - edge, 0, image.width, image.height)).getbbox()
    assert icon and title and arrow and title[0] >= 3 * scale, (icon, title, arrow)
    assert edge + title[0] - icon[2] >= 8 * scale, (icon, title)
    shell("input", "tap", right - round(28 * scale), top + mid)


def check_task_group(name, tasks, *, night=False, featured=None):
    """Check a complete group or a visible suffix ending at its last task."""
    tree = ET.fromstring(device.dump_hierarchy(root_in_active=True))
    actions = {"Complete " + task: task for task in tasks}
    rows = {actions[child.get("content-desc")]: row for row in tree.iter("node") for child in row
            if child.get("content-desc") in actions}
    assert rows.keys() == set(tasks), (name, rows.keys(), tasks)
    density = int(shell("wm", "density").split()[-1]) / 160

    def px(dp):
        return int(dp * density + .5)

    def bounds(node):
        return tuple(map(int, re.findall(r"-?\d+", node.get("bounds"))))

    # Allow one RGB level for compositor rounding. The position, width
    # and density-rounded gap must still match exactly.
    def check_pixels(task, box, expected=None):
        actual = image.crop(box)
        if expected is None:
            expected = Image.new("RGB", actual.size, canvas)
        delta = ImageChops.difference(actual, expected)
        mismatch = delta.point(lambda value: max(0, value - 1)).getbbox()
        assert mismatch is None, (name, task, box, mismatch, delta.getextrema())

    canvas = (0, 0, 0) if night else (255, 255, 255)
    field = (20, 20, 20) if night else (246, 246, 247)
    with Image.open(out / f"{name}.png") as screen:
        image = screen.convert("RGB")
    previous = None
    for i, task in enumerate(sorted(rows, key=lambda t: bounds(rows[t])[1])):
        row = rows[task]
        left, top, right, bottom = bounds(row)
        body = next(child for child in row if any(n.get("text") == task for n in child))
        label = next(n for n in body if n.get("text") == task)
        start, _, text_end, _ = bounds(label)
        assert left == image.width - right == px(18), (name, task, bounds(row))
        assert start == left + px(4) + px(48) + px(4), (name, task, start)
        if task == featured:
            assert i == 0 and bottom - top >= px(108)
            assert image.getpixel((image.width // 2, bottom - 1)) == ((3, 24, 12) if night else (241, 248, 243))
            previous = bottom
            continue
        if previous is not None:
            assert top - previous == px(12 if featured and i == 1 else 2), (name, task, previous, top)
            if featured and i == 1:
                check_pixels(task, (left, previous, right, top))
        minimum = px(66 if len(body) > 1 else 58)
        assert bottom - top == max(minimum, bounds(body)[3] - bounds(body)[1] + 2 * px(4)), (name, task, bounds(row))
        # The fill reaches the straight edge. Only the 2dp canvas gap divides rows.
        check_pixels(task, (text_end + 1, top, text_end + 2, bottom),
                     Image.new("RGB", (1, bottom - top), field))
        pad = px(4)
        radius = px(16 if i == len(rows) - 1 else 3)
        x1, x2 = left + radius, right - radius
        check_pixels(task, (x1, bottom - pad, x2, bottom), Image.new("RGB", (x2 - x1, pad), field))
        check_pixels(task, (left, bottom, right, bottom + px(2)))
        previous = bottom


def check_agenda(name):
    title = check_tab("Today")
    settings = find("More options", ("content-desc",), role="android.widget.ImageButton")
    with Image.open(out / f"{name}.png") as image:
        canvas = image.getpixel((0, image.height // 2))
        # Compare the visible menu dots to the title, excluding touch padding.
        icon = image.crop(settings).convert("L")
        ink = icon.point(lambda v: 255 if abs(v - canvas[0]) > 100 else 0).getbbox()
        assert ink, name
        right = image.width - settings[0] - ink[2]
        assert abs(title[0] - right) <= 3, (name, title[0], right)
        night = name == "10-night"
        surface = (20, 20, 20) if night else (246, 246, 247)
        controls = [find("Open " + label, ("content-desc",)) for label in ("Today", "Inbox.*", "Upcoming", "Progress")]
        inset = (controls[0][3] - controls[0][1]) * 5 / 48
        assert abs(controls[0][0] - title[0] - inset) <= 2, (controls, title)
        assert all(a[2] <= b[0] and a[1::2] == b[1::2] for a, b in zip(controls, controls[1:]))
        tasks = ("Review design notes", "Water the plants", "Write project brief")
        rows = sorted(((find("Start " + task, role="android.widget.ImageButton"), task)
                       for task in tasks), key=lambda row: row[0][1])
        plus = find("Add task", role="android.widget.ImageButton")
        dp = (plus[3] - plus[1]) / 48
        assert abs((plus[0] + plus[2]) / 2 - title[0] - 28 * dp) <= 2, (name, plus, title)
        duration = "45 min" if rows[0][1] == "Write project brief" else "25 min timer"
        find(r"Up next\s+·\s+" + duration, ("text",))
        check_task_group(name, tasks, night=night, featured=rows[0][1])
        for index, (bounds, task) in enumerate(rows):
            check = find("Complete " + task)
            assert abs(sum(check[::2]) - sum(plus[::2])) <= 2, (name, check, plus)
            assert abs(image.width - title[0] - sum(bounds[::2]) / 2 - 32 * dp) <= 2, (name, bounds)
            play = image.crop(bounds).convert("RGB")
            colors = dict((rgb, n) for n, rgb in play.getcolors(play.width * play.height))
            if index == 0:
                assert title[3] < bounds[1] < title[3] + play.height
                assert play.width > controls[0][3] - controls[0][1]
                fill = (131, 213, 166) if night else (17, 92, 59)
                field = (3, 24, 12) if night else (241, 248, 243)
                assert colors.get(fill, 0) > play.width * play.height * .25, (name, task, colors.get(fill, 0))
                # Only the filled circle belongs here, with clear space around it.
                for x in range(play.width):
                    for y in range(play.height):
                        # The hit area reaches the banner's rounded trailing edge.
                        # Exclude only the antialiased ends of its outermost column.
                        if x == play.width - 1 and min(y, play.height - 1 - y) < 4 * dp:
                            continue
                        if (x - play.width / 2) ** 2 + (y - play.height / 2) ** 2 > (play.height * .37) ** 2:
                            r, g, b = play.getpixel((x, y))
                            assert (r, g, b) == field, (name, task, x, y, (r, g, b))
            else:
                assert play.width == play.height == controls[0][3] - controls[0][1]
                assert .35 < colors.get(surface, 0) / (play.width * play.height) < .65


def timer_tabs():
    timer = find("Expand timer")
    resume = find("Resume")
    more = find("Timer options", role="android.widget.ImageButton")
    finish = find("Complete Write project brief", role="android.widget.ImageButton")

    def check_player():
        assert find("Expand timer") == timer and find("Resume") == resume, "Paused timer moved"
        assert find("Timer options") == more and find("Complete Write project brief") == finish

    swipe_tab("Today", reverse=True)  # No wrap from the first tab.
    swipe_tab("Inbox")
    check_player()
    assert not device(description="Add to Inbox", packageName=package).exists
    tap("Timer options")
    find("Add to Inbox")
    find("End session, keep task open")
    capture("06-timer-options")
    tap("Done")
    check_player()
    inbox = find("Your inbox is clear")
    dock = find("Open Inbox")
    # Hold a short drag above touch slop. A slow release must snap back,
    # with the controls anchored even while the body is moving.
    width, height = device.window_size()
    x, y = width // 2, height // 2
    try:
        shell(f"""cmd input motionevent DOWN {x} {y}
            for dx in {width // 30} {width // 15} {width // 10}; do
                cmd input motionevent MOVE $(({x} + dx)) {y}
            done""")
        time.sleep(.3)
        assert find("Your inbox is clear")[0] > inbox[0] + 10
        assert find("Open Inbox") == dock
        check_player()
    finally:
        shell("cmd", "input", "motionevent", "UP", x + width // 10, y)
    time.sleep(.55)
    check_tab("Inbox")
    assert find("Your inbox is clear") == inbox
    swipe_tab("Upcoming")
    find("No tasks scheduled")
    check_upcoming_list()
    check_player()
    tap("Timer options")
    tap("Add to tomorrow")
    find("Tomorrow · No estimate")
    tap("Cancel")
    check_player()
    capture("06-upcoming")
    swipe_tab("Progress")
    find("This week")
    find("Focus by task")
    check_player()
    capture("06-progress")
    swipe_tab("Progress")  # No wrap from the last tab.
    tap("Previous week")
    find("Next week")
    bar = r"\w+day, \w+ \d+, \d{4}, .* focused"
    tap(bar)
    find("Open day")
    check_player()
    tap("Show week")
    assert not device(text="Open day", packageName=package).exists
    tap(bar)
    tap("Open day")
    find(".*, Show month")
    check_tab("Upcoming")
    check_player()
    shell("input", "keyevent", "BACK")
    check_tab("Progress")
    find("Last week")
    tap("Show week")
    swipe_tab("Upcoming", reverse=True)
    swipe_tab("Inbox", reverse=True)
    swipe_tab("Today", reverse=True)
    find("Switch focus to Water the plants")
    check_player()
    tap("Open Inbox")
    check_tab("Inbox")
    tap("Open Upcoming")
    check_tab("Upcoming")
    shell("input", "keyevent", "BACK")
    check_tab("Today")
    find("Switch focus to Water the plants")
    tap("Open Progress")
    tap("Next week")
    find("This week")
    tap("Open Today")
    check_tab("Today")
    check_player()


def scenario():
    shell("cmd", "uimode", "night", "no")
    shell("am", "start", "-W", "-n", package + "/app.focuscore.planner.Agenda")
    find("Add task")
    # Let the launcher settle after the emulator's initial display resize.
    time.sleep(3)
    find("Add task", role="android.widget.ImageButton")
    date_bounds = check_tab("Today")
    assert not device(descriptionMatches=r"\w+, \w+ \d+, \d{4}").exists
    find("Start a 25-minute Pomodoro", role="android.widget.ImageButton")
    find("Start 25 min", role="android.widget.Button")
    assert not device(text="Show month").exists
    capture("01-empty")
    check_canvas("01-empty", 255)
    check_add_alignment("01-empty")
    if int(shell("getprop", "ro.build.version.sdk")) == 34:
        tap("Search open tasks")
        find("No open tasks.*")
        capture("search-empty")
        check_sheet("search-empty", "Search open tasks", "Cancel")
        type_title("Write project")
    # Empty Search offers the same quick capture as the agenda.
    tap("Add task")
    find("Save", role="android.widget.Button")
    find("Today · No estimate")
    assert not device(text="45m").exists
    capture("02-editor")
    assert find("Save")[1] > date_bounds[3], "Task editor covered the date"
    if int(shell("getprop", "ro.build.version.sdk")) == 34:
        find("Write project", ("text",), focused=True, role="android.widget.EditText")
    type_title("Write project brief")
    capture("03-keyboard")
    tap("Today · No estimate")
    expect_field(False)
    tap("45m")
    expect_field(False)
    time.sleep(.5)
    tap("Save")
    find("Start Write project brief")
    assert not device(text="1 task").exists
    if int(shell("getprop", "ro.build.version.sdk")) >= 36:
        calendar_pull(predictive=True)
        keyboard_and_back()
        tap("Start Write project brief")
        find("Focusing")
        find("Back to plan")
        cancel_back("Back to plan", 1, "back-focus")
        edge_back()
        find("Expand timer")
        menu("Settings.*")
        find("Break after focus")
        capture("settings-during-focus")
        tap("Back")
        find("Expand timer")
        timer_notification("back-preserved")
        tap("Expand timer")
        tap("Timer options")
        tap("End session, keep task open")
        find("Start Write project brief")
        live_update()
        tap("Reopen Write project brief")
        tap("Undo")
        live_update("second-")
        tap("Reopen Write project brief")
        tap("Undo")
        menu("Settings.*")
        find("Back")
        capture("settings")
        check_canvas("settings", 255)
        tap_setting("Sync devices")
        sync_keyboard()
        tap_setting("Timer notifications")
        find("Text countdown")
        capture("notification-options")
        # Both pages have a Back arrow during the interactive preview.
        cancel_back("Text countdown", 0, "back-notifications")
        tap("Text countdown")
        tap("Back")
        find("Break after focus")
        cancel_back("Back", 0, "back-settings")
        edge_back()
        find("Start Write project brief")
        live_update("text-", text=True)
        return idle_expiry()
    for title in ["Review design notes", "Water the plants"]:
        time.sleep(1)  # Let the previous keyboard finish closing.
        left, top, right, bottom = find(".*", role="android.widget.EditText")
        device.click((left + right) // 2, (top + bottom) // 2)
        type_title(title)
        if title == "Review design notes":
            check_capture_submit()
            shell("input", "keyevent", "BACK")
            expect_field(False)
            check_tab("Today")
            swipe_tab("Inbox")
            find("Add to Inbox", ("hint",), role="android.widget.EditText")
            assert not device(text=title, packageName=package).exists, "Day draft leaked into Inbox"
            swipe_tab("Today", reverse=True)
            find(title, ("text",), focused=False, role="android.widget.EditText")
            tap("Save task")
        else:
            shell("input", "keyevent", "ENTER")
        find("Start " + title)
    tap("More options")
    find("3 tasks · 45m estimated")
    capture("day-menu")
    tap("Done")
    capture("04-plan")
    check_add_alignment("04-plan")
    check_agenda("04-plan")
    calendar_pull()
    tap("Focus duration")
    tap("Focus on: Without a task")
    tap("Write project brief · .*45 min.*")
    find("Focus on: Write project brief")
    find(r"45 min focus(?: · |\s+)5 min break after")
    capture("focus-with-task")
    check_timer_action("focus-with-task", "Start focus")
    tap("Cancel")
    tap("Start Write project brief")
    find("Focusing")
    capture("06-fullscreen")
    check_timer_action("06-fullscreen", "Pause")
    check_sheet("06-fullscreen", "Write project brief", "Back to plan")
    immersive("06-immersive-light", "Write project brief")
    tap("Timer options")
    tap("Hide time")
    find("Immersive mode")
    find("Write project brief")
    capture("06-hidden")
    immersive("06-immersive-hidden", "Write project brief", hidden=True, exit_key="ESCAPE")
    tap("Back to plan")
    find("Expand timer")
    assert not device(textMatches=r"\d{1,2}:\d{2}(:\d{2})?", packageName=package).exists
    capture("06-hidden-compact")
    tap("Expand timer")
    tap("Timer options")
    tap("Show time")
    find(r"\d{2}:\d{2}")
    tap("Back to plan")
    find("Expand timer")
    capture("05-timer")
    check_timer_action("05-timer", "Pause")
    with Image.open(out / "05-timer.png") as image:
        check_bars(image, False)
    timer_notification("05-notification")
    standard_notification("05-shade")
    left, top, right, bottom = find("Expand timer")
    x = (left + right) // 2
    y = (top + bottom) // 2
    try:
        shell(f"""cmd input motionevent DOWN {x} {y}
            for dy in {y // 30} {y // 18} {y // 9}; do
                cmd input motionevent MOVE {x} $(({y} - dy))
            done""")
        (out / "timer-lift-start.png").write_bytes(adb("exec-out", "screencap", "-p"))
        shell(f"""for dy in {y // 4} {y // 2}; do
                cmd input motionevent MOVE {x} $(({y} - dy))
            done""")
        time.sleep(.25)
        (out / "timer-lift.png").write_bytes(adb("exec-out", "screencap", "-p"))
        held = find("Back to plan")
        assert y // 4 < held[1] < y * 3 // 4, held
    finally:
        shell("cmd", "input", "motionevent", "UP", x, y // 2)
    time.sleep(.45)
    find("Back to plan")
    tap("Pause")
    find("Resume")
    capture("06-paused")
    check_timer_action("06-paused", "Resume")
    check_sheet("06-paused", "Write project brief", "Back to plan")
    timer_notification("06-notification", paused=True)
    standard_notification("06-paused-shade")
    # The system shade collapses asynchronously and can steal the first pull.
    find("Back to plan")
    shell("input", "swipe", 380, 530, 380, 620, 250)
    time.sleep(.5)
    find("Back to plan")
    shell("input", "swipe", 380, 530, 380, 1180, 400)
    find("Expand timer")
    find("Resume")
    find("Paused · Write project brief", role="android.widget.TextView")
    find("Paused", ("text",))
    assert device(text="Write project brief").count == 1
    capture("06-paused-card")
    check_timer_action("06-paused-card", "Resume")
    timer_tabs()
    find("Paused · Write project brief")
    tap("Resume")
    find("Pause")
    tap("Switch focus to Water the plants")
    tap("Cancel")
    find("Focusing · Write project brief")
    tap("Switch focus to Water the plants")
    capture("06-switch")
    tap("Switch focus")
    find("Back to plan")
    find("Water the plants")
    tap("Timer options")
    tap("End session, keep task open")
    find(r"Session ended\. Task left open\.")
    find("Start Water the plants")
    tap("Start Write project brief")
    tap("Back to plan")
    assert not device(description="Finish task").exists
    tap("Complete Write project brief")
    tap("Show completed tasks")
    find("Reopen Write project brief")
    capture("07-done")
    tap("Undo")
    find("Start Write project brief")
    tap("Start Write project brief")
    tap("Finish task")
    find("Task completed")
    tap("Undo")
    find("Start Write project brief")
    # Browsing changes only the visible range.
    tap("Open Upcoming")
    open_date_picker()
    tap("Next month")
    find("Add to tomorrow")
    tap("Previous month")
    tap(".*, Show week")
    check_upcoming_list()
    open_date_picker()
    shell("input", "keyevent", "BACK")
    open_date_picker()
    tap(".*, Show week")
    find(".*, Show month")
    day = find(r"(Mon|Tues|Wednes|Thurs|Fri|Satur|Sun)day, .*", ("content-desc",))
    width = int(shell("wm", "size").split()[-1].split("x")[0])
    y = (day[1] + day[3]) // 2
    shell("input", "swipe", 3 * width // 4, y, width // 4, y, 350)
    find(date_label(8))
    find("Add to tomorrow")
    capture("08-week")
    check_tab("Upcoming")
    # Swipe back a week using real day-cell bounds, so the test also works at other densities.
    day = find(r"(Mon|Tues|Wednes|Thurs|Fri|Satur|Sun)day, .*", ("content-desc",))
    assert (day[1] + day[3]) // 2 == y
    width = int(shell("wm", "size").split()[-1].split("x")[0])
    y = (day[1] + day[3]) // 2
    shell("input", "swipe", width // 4, y, 3 * width // 4, y, 350)
    find(date_label(1))
    find("Add to tomorrow")
    check_upcoming_list()
    tap("Open Inbox")
    find("Your inbox is clear")
    capture("09-inbox")
    inbox_heading = check_inbox("09-inbox", 255)
    check_add_alignment("09-inbox", inbox=True)
    tap("Add to Inbox")
    find("Inbox · No estimate")
    capture("09-new-inbox")
    type_title("Plan summer trip")
    tap("Save")
    find("Complete Plan summer trip")
    capture("09-inbox-task")
    inbox_focus()
    inbox_details()
    tap("Open Today")
    check_tab("Today")
    find("Open Inbox, 1 open")
    capture("09-inbox-count")
    menu("Suggestions")
    find("Add to today: Plan summer trip, .*")
    capture("today-suggestions")
    tap("Add to today: Plan summer trip, .*")
    tap("Added to Today · Undo")
    find("Add to today: Plan summer trip, .*")
    tap("Done")
    find("Open Inbox, 1 open")
    tap("Search open tasks")
    find("All dates and Inbox.*")
    empty_field = wait_for_keyboard()
    type_title("unknown")
    find("No matches.*")
    assert wait_for_keyboard() == empty_field, "Clear shifted the search field"
    capture("search-no-matches")
    tap("Clear search")
    expect_field(True)
    find("All dates and Inbox.*")
    capture("09-search-all")
    check_sheet("09-search-all", "Search open tasks", "Cancel")
    type_title("TRIP")
    find("Inbox", search_result=True)
    capture("09-search")
    tap("Plan summer trip", search_result=True)
    find("Complete Plan summer trip")
    capture("09-search-result")
    tap("Schedule Plan summer trip for Today")
    find("Added to Today")
    find("Start Write project brief")
    capture("09-scheduled")
    tap("Undo")
    find("Schedule Plan summer trip for Today")
    tap("Plan summer trip")
    find("Date: Inbox")
    tap("45m")
    capture("09-edit-inbox")
    tap("Save")
    find("Schedule Plan summer trip for Today")
    tap("Plan summer trip")
    tap("Date: Inbox")
    find("Choose date.*")
    capture("schedule-choices")
    tap("Today")
    find("Date: Today")
    check_editor_choices()
    tap("Repeat: .*")
    find("Weekly")
    capture("repeat-choices")
    tap("Weekly")
    find("Repeat: Weekly")
    capture("09-edit")
    assert find("Save")[1] > date_bounds[3], "Edit sheet covered the date"
    tap("Save")
    tap("View")
    find("Complete Plan summer trip")
    find("Start Write project brief")
    tap("Open Upcoming")
    open_date_picker()
    tap(".*, Show week")
    find(".*, Show month")
    if not device(description=date_label(7)).exists:
        tap("Next week")
    tap(date_label(7))
    find("Add to .*", role="android.widget.ImageButton")
    check_repeat_preview()
    find("Complete Plan summer trip")
    tap("Plan summer trip")
    find("Repeat: Weekly")
    tap("Delete task")
    find("Delete repeating task.*")
    find("This removes the open task.*")
    capture("09-delete-repeat")
    tap("Cancel")
    find("Save")
    time.sleep(.5)
    tap("Cancel")
    find("Complete Plan summer trip")
    tap("Complete Plan summer trip")
    find("Next: .*")
    capture("09-repeat-undo")
    tap("Undo")
    find("Complete Plan summer trip")
    tap("Complete Plan summer trip")
    find("Next: .*")
    tap("View")
    find("Complete Plan summer trip")
    tap("Open Upcoming")
    tap("Open Today")
    find("Start Write project brief")
    tap("Open Upcoming")
    check_tab("Upcoming")
    assert not device(description="Plan tomorrow").exists
    find("Open .*: Plan summer trip")
    find("Add to tomorrow", role="android.widget.ImageButton")
    check_upcoming_list()
    capture("upcoming-filled")
    tap("Open .*?, .*?, 1 task.*")
    find(".*, Show month")
    find("Complete Plan summer trip")
    capture("upcoming-day")
    tap("Open Upcoming")
    check_upcoming_list()
    tap("Open .*: Plan summer trip")
    find("Complete Plan summer trip")
    tap("Open Today")
    find("Start Write project brief")
    break_picker()
    shell("cmd", "uimode", "night", "yes")
    find("Add task")
    capture("10-night")
    check_canvas("10-night", 0)
    check_add_alignment("10-night")
    check_agenda("10-night")
    tap("Open Inbox")
    find("Your inbox is clear")
    capture("inbox-night")
    assert check_inbox("inbox-night", 0) == inbox_heading
    tap("Search open tasks")
    wait_for_keyboard()
    capture("search-night")
    check_sheet("search-night", "Search open tasks", "Cancel", night=True)
    tap("Cancel")
    find("Your inbox is clear")
    shell("input", "keyevent", "BACK")
    check_tab("Today")
    find("Start Review design notes")
    shell("wm", "size", "864x1728")
    shell("wm", "density", "420")
    shell("settings", "put", "system", "font_scale", "1.2")
    # Wait for the narrow layout, not the old window behind the density transition.
    check_tab("Today")
    find("Start a 25-minute Pomodoro", role="android.widget.ImageButton")
    # The API 34 emulator can apply the 48dp navigation inset a frame later.
    find("Add task", role="android.widget.ImageButton", max_bottom=1728 - round(48 * 420 / 160))
    capture("11-small")
    check_add_alignment("11-small")
    tap("Review design notes")
    expect_field(False)
    set_minutes(90, "11-small-minutes")
    time.sleep(.65)
    tap("Save")
    tap("Start Review design notes")
    find(r"1:\d\d:\d\d")
    capture("11-small-long-focus")
    check_timer_action("11-small-long-focus", "Pause")
    check_sheet("11-small-long-focus", "Review design notes", "Back to plan", night=True)
    immersive("11-immersive-dark", "Review design notes", exit_key="BACK")
    tap("Back to plan")
    find("Expand timer")
    tap("Pause")
    find("Resume")
    find("Paused · Review design notes", role="android.widget.TextView")
    find(r"1:\d\d:\d\d")
    capture("11-small-long-pause")
    check_timer_action("11-small-long-pause", "Resume")
    immersive("11-immersive-paused", "Review design notes", compact=True, paused=True)
    # A paused timer keeps the digits still while the action labels stack.
    # Retrace the same gesture to check the reverse path too.
    left, top, right, bottom = find("Expand timer")
    x, y = (left + right) // 2, (top + bottom) // 2
    try:
        shell("cmd", "input", "motionevent", "DOWN", x, y)
        for percent, name in [(5, None), (15, "early"), (50, "middle"), (80, "late"), (50, "return")]:
            shell("cmd", "input", "motionevent", "MOVE", x, y - top * percent // 100)
            if name:
                time.sleep(.2)
                (out / f"11-small-lift-{name}.png").write_bytes(adb("exec-out", "screencap", "-p"))
        shell("cmd", "input", "motionevent", "MOVE", x, y - top * 9 // 10)
    finally:
        shell("cmd", "input", "motionevent", "UP", x, y - top * 9 // 10)
    find("Back to plan")
    tap("Timer options")
    tap("End session, keep task open")
    find("Add task")
    menu("Settings.*")
    find("Back")
    capture("12-settings")
    check_canvas("12-settings", 0)
    tap_setting("10 min")
    tap_setting("Sync devices")
    find("Listen for sessions in the background")
    capture("13-sync")
    tap("Back")
    find("Break after focus")
    # With larger text the next settings group can straddle the navigation
    # bar. UiAutomator reports that switch even when its center is occluded.
    if not device(text="Timer sounds").exists or find("Timer sounds")[3] > 1728 - round(48 * 420 / 160):
        shell("input", "swipe", 432, 1360, 432, 935, 650)
        find("Timer sounds", max_bottom=1728 - round(48 * 420 / 160))
    tap_setting("Timer sounds")
    assert device(text="Timer sounds", checked=False).exists(timeout=3), "Timer mute did not toggle"
    tap("Back")
    find("Add task")
    time.sleep(.6)
    menu("Settings.*")
    find("Break after focus")
    assert device(text="10 min", selected=True).exists, "Break length was not saved"
    if not device(text="Timer sounds").exists:
        device(scrollable=True, packageName=package).scroll.to(text="Timer sounds")
    assert device(text="Timer sounds", checked=False).exists, "Timer mute was not saved"


if __name__ == "__main__":
    if shell("getprop", "ro.kernel.qemu") != "1" and shell("getprop", "ro.boot.qemu") != "1":
        raise RuntimeError("Use a disposable emulator")
    device = u2.connect()
    if int(shell("getprop", "ro.build.version.sdk")) >= 36:
        shell("cmd", "overlay", "enable-exclusive", "--category",
              "com.android.internal.systemui.navbar.gestural")
        # Drain broadcasts already queued for the navigation change. Waiting
        # for global idle also waits for unrelated first-boot services forever.
        subprocess.run(["adb", "shell", "am", "wait-for-broadcast-barrier"], check=True, timeout=90)
    # A running Chronometer emits accessibility changes every second. Never wait
    # for a completely idle window; instead wait for each specific control.
    device.jsonrpc.setConfigurator({"waitForIdleTimeout": 100})
    try:
        scenario()
        if int(shell("getprop", "ro.build.version.sdk")) == 34:
            shell("cmd", "uimode", "night", "no")
            shell("wm", "size", "reset")
            shell("wm", "density", "reset")
            shell("settings", "put", "system", "font_scale", "1.0")
            daily_history()
            anytime_reminder()
            focus_options()
        locked_timer()
        long_agenda()
    except Exception:
        capture("failure")
        (out / "failure.xml").write_text(device.dump_hierarchy())
        # First-boot services can fill the last 1,200 log lines in seconds.
        (out / "back-failure.txt").write_text(shell(
            "logcat", "-d", "-s", "CoreBackPreview", "WindowOnBackDispatcher",
            "BackAnimationController", "EdgeBackGestureHandler", "ImeTracker"))
        (out / "crashes.txt").write_text(shell("logcat", "-b", "crash", "-d"))
        (out / "actions.txt").write_text(shell("logcat", "-d", "-t", "1200"))
        (out / "lock.txt").write_text(shell("logcat", "-d", "-s", "ActivityTaskManager", "WindowManager", "PowerManagerService"))
        raise
    finally:
        (out / "memory.txt").write_text(shell("dumpsys", "meminfo", package))
        (out / "frames.txt").write_text(shell("dumpsys", "gfxinfo", package))
        shell("wm", "size", "reset")
        shell("wm", "density", "reset")
        shell("settings", "put", "system", "font_scale", "1.0")
        shell("cmd", "uimode", "night", "no")
