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
    capture("maximum-today")
    tap("Open Upcoming")
    capture("maximum-upcoming")
    tap("Choose date")
    capture("maximum-date-list")
    choices = ET.fromstring(u.device.dump_hierarchy(root_in_active=True))
    options = [n for n in choices.iter("node") if re.fullmatch(r"[A-Za-z]+, [A-Za-z]+ [0-9]+, [0-9]{4}.*",n.get("content-desc","")) and n.get("clickable")=="true"]
    assert options, "No accessible dates"
    first = options[0]
    left,top,right,bottom = map(int,re.findall(r"[0-9]+",first.get("bounds")))
    assert bottom-top >= 96 and right-left >= 96
    shell("input","tap",(left+right)//2,(top+bottom)//2)
    find("All upcoming")
    capture("maximum-date-chosen")
    tap("Open Progress")
    capture("maximum-progress")
    tap("Open Inbox")
    capture("maximum-inbox")
    tap("Open Today")
    tap("Focus duration")
    capture("maximum-duration")
    """Execute in edge.py immediately after capture("maximum-duration")."""


    def check_maximum_duration():
        width, height = u.device.window_size()
        assert width == 640, (width, height)
        warning = "Enter 1 to 1,440 whole minutes."
        skip = "Skip breaks this session"
        start = "Start focus"

        def keyboard_top():
            tree = ET.fromstring(u.device.dump_hierarchy(root_in_active=False))
            tops = [int(re.findall(r"\d+", node.get("bounds"))[1]) for node in tree.iter("node")
                    if ".inputmethod." in node.get("package", "") and node.get("bounds")]
            assert tops, "Expected the numeric keyboard"
            return min(tops)

        def scroll_to_end(name, bottom):
            # Begin above the fixed action, even when Start moves into the scroll view.
            top = find("Focus duration", ("text",))[3] + 32
            y = bottom - 180
            assert y > top + 64, (top, y, bottom)
            for _ in range(3):
                shell("input", "swipe", width // 2, y, width // 2, top, 180)
                time.sleep(.6)
            capture(name)
            check = find(skip, ("text",), role="android.widget.CheckBox")
            button = find(start, ("content-desc",))
            assert check[3] - check[1] >= 96, (name, check)
            assert top - 32 <= check[1] < check[3] <= button[1] - 12, (name, check, button)
            assert button[3] <= bottom and button[3] - button[1] >= 96, (name, button, bottom)

        tap("Focus minutes")
        type_title("1441")
        wait_for_keyboard()
        capture("maximum-duration-invalid")
        field = find("1441", ("text",), focused=True)
        error = find(re.escape(warning), ("text",), role="android.widget.TextView")
        ime = keyboard_top()
        action = u.device(description=start, packageName=package)
        limit = min(ime, find(start)[1]) if action.exists else ime
        assert find("Focus duration", ("text",))[3] <= field[1] < field[3] <= error[1] < error[3] <= limit, (
            field, error, limit)
        if action.exists:
            assert not action.info["enabled"], "Invalid duration enabled Start focus"
        shell("input", "keyevent", "ENTER")
        find("1441", ("text",), focused=True)
        # Correct the value without dismissing or restarting the IME.
        type_title("1440")
        wait_for_keyboard()
        capture("maximum-duration-1440")
        assert not u.device(text=warning, packageName=package).exists
        field = find("1440", ("text",), focused=True)
        less = find("Subtract 5 minutes")
        more = find("Add 5 minutes")
        assert less[2] <= field[0] < field[2] <= more[0], (less, field, more)
        assert not u.device(description="Add 5 minutes", packageName=package).info["enabled"]
        scroll_to_end("maximum-duration-end-ime", keyboard_top())
        keyboard_top()
        assert action.info["enabled"]
        shell("input", "keyevent", "BACK")
        time.sleep(1)
        scroll_to_end("maximum-duration-end", height)
        tap(skip)
        assert u.device(text=skip, packageName=package).info["checked"]
        tap(skip)
        assert not u.device(text=skip, packageName=package).info["checked"]
        assert action.info["enabled"]
        capture("maximum-duration-recovered")


    check_maximum_duration()

except Exception:
    capture("failure")
    (out/"failure.xml").write_text(u.device.dump_hierarchy())
    raise
