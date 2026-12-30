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
    shell("cmd","uimode","night","yes")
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
    def read_dates(name):
        xml = u.device.dump_hierarchy(root_in_active=True)
        (out/(name+".xml")).write_text(xml)
        return [n for n in ET.fromstring(xml).iter("node") if n.get("clickable")=="true"
                and re.fullmatch(r"\w+, \w+ \d+, \d{4}.*",n.get("content-desc",""))]

    tap("Choose date")
    find("Done")
    capture("maximum-date-selected")
    assert any(n.get("selected")=="true" and n.get("content-desc")==first.get("content-desc")
               for n in read_dates("maximum-date-selected"))
    tap("Done")
    tap(".*, Show month")
    find(".*, Show week")
    capture("maximum-month")
    month = read_dates("maximum-month")
    assert len(month)==42,len(month)
    last = month[-1].get("content-desc")
    tap("Choose date")
    find("Done")
    capture("maximum-month-list")
    for _ in range(16):
        shell("input","swipe",335,1330,335,415,305)
        time.sleep(.55)
        dates=read_dates("maximum-month-end")
        if dates and dates[-1].get("content-desc","").startswith(last):
            shell("input","swipe",335,1330,335,415,305)
            time.sleep(.75)
            break
    capture("maximum-month-end")
    end = read_dates("maximum-month-end")[-1]
    assert end.get("content-desc","").startswith(last), (end.attrib,last)
    l,t,r,b=map(int,re.findall(r"\d+",end.get("bounds")))
    assert b-t>=96 and b<=1512,(t,b)
    shell("input","tap",(l+r)//2,(t+b)//2)
    time.sleep(1)
    find("All upcoming")
    capture("maximum-next-year")
    assert any(n.get("selected")=="true" and n.get("content-desc")==last for n in read_dates("maximum-next-year"))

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
            for _ in range(4):
                tree=ET.fromstring(u.device.dump_hierarchy(root_in_active=True))
                def bounds(node):
                    return list(map(int,re.findall(r"\d+",node.get("bounds"))))
                checks=[bounds(n) for n in tree.iter("node") if n.get("text")==skip]
                buttons=[bounds(n) for n in tree.iter("node") if n.get("content-desc")==start]
                if checks and buttons and checks[0][3]-checks[0][1]>=196 and checks[0][3]+12<=buttons[0][1]:
                    break
                # Deliver actual moves even when the simulator is too slow for
                # `input swipe` to supply intermediate samples before releasing.
                drag=[y+(top-y)*k//8 for k in range(9)]
                shell("\n".join(f"cmd input motionevent {action} {width//2} {pos}" for action,pos in
                                 [("DOWN",y)]+[("MOVE",v) for v in drag[1:]]+[("UP",top)]))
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
        capture("maximum-duration-no-breaks")
        paused_tree=u.device.dump_hierarchy(root_in_active=True)
        (out/"maximum-duration-no-breaks.xml").write_text(paused_tree)
        assert any(n.get("text")=="1440 min focus\nNo breaks" for n in ET.fromstring(paused_tree).iter("node"))
        tap(skip)
        assert not u.device(text=skip, packageName=package).info["checked"]
        assert action.info["enabled"]
        capture("maximum-duration-recovered")
        recovered=u.device.dump_hierarchy(root_in_active=True)
        (out/"maximum-duration-recovered.xml").write_text(recovered)
        assert any(n.get("text")=="1440 min focus\n5 min break after" for n in ET.fromstring(recovered).iter("node"))


    check_maximum_duration()
    order=["Cancel","Focus on: Without a task","Countdown","Count up","Subtract 5 minutes","Focus minutes",
           "5 min","15 min","25 min","45 min","Skip breaks this session","Start focus"]
    forward=[]
    reverse=[]
    for i in range(32):
        if i<16: shell("input","keyevent","TAB")
        else: u.device.press(61,1)
        time.sleep(.2)
        xml=u.device.dump_hierarchy(root_in_active=True)
        nodes=[n for n in ET.fromstring(xml).iter("node") if n.get("focused")=="true" and n.get("package")==package]
        labels=[(n.get('text'),n.get('content-desc')) for n in nodes]
        print("Duration focus",i,labels,flush=True)
        assert all(not n.get("content-desc","").startswith(("Open Today","Open Upcoming","Open Inbox","Open Progress","Add task","Start a ")) for n in nodes)
        (out/("duration-tab-%02d.xml"%i)).write_text(xml)
        assert len(labels)==1 and any(labels[0]),labels
        assert nodes[0].get("enabled")=="true"
        (forward if i<16 else reverse).append(labels[0][1] or labels[0][0])
        if i <= 12 or i in (19,20):capture("focus-order-%02d"%i)
        if i==10:
            for checked in [True,False]:
                shell("input","keyevent","SPACE")
                time.sleep(.45)
                check=u.device(text="Skip breaks this session",packageName=package)
                assert check.info["checked"]==checked and check.info["focused"]
                name="keyboard-skip-"+("checked" if checked else "unchecked")
                capture(name)
                (out/(name+".xml")).write_text(u.device.dump_hierarchy(root_in_active=True))
    assert forward==order+order[:4],forward
    assert reverse[:15]==forward[-2::-1],(forward,reverse)
    assert reverse[-1]=="Start focus",reverse
    for name in order[:2]:
        shell("input","keyevent","TAB")
        find(name, focused=True)
    shell("input","keyevent","ENTER")
    find("Focus on",("text",))
    capture("nested-picker")
    for j in range(8):
        if j<4:shell("input","keyevent","TAB")
        else:u.device.press(61,1)
        time.sleep(.25)
        xml=u.device.dump_hierarchy(root_in_active=True)
        (out/("nested-picker-%02d.xml"%j)).write_text(xml)
        items=list(ET.fromstring(xml).iter("node"))
        assert any(n.get("text")=="Focus on" for n in items)
        focused=[n for n in items if n.get("focused")=="true" and n.get("package")==package]
        assert len(focused)==1 and focused[0].get("enabled")=="true", [n.attrib for n in focused]
        n=focused[0]
        assert n.get("content-desc") not in order[1:] and n.get("text") not in order[1:]
        print("Picker",j,n.get("class"),n.get("text"),n.get("bounds"),flush=True)
        if j in range(8):capture("picker-keyboard-%02d"%j)
    shell("input","keyevent","BACK")
    find(order[1],focused=True)
    capture("nested-closed")
    (out/"nested-closed.xml").write_text(u.device.dump_hierarchy(root_in_active=True))
    def verify_mode(name,focused,selected):
        time.sleep(.7)
        capture("keyboard-mode-"+name)
        xml=u.device.dump_hierarchy(root_in_active=True)
        (out/("keyboard-mode-"+name+".xml")).write_text(xml)
        buttons=[n for n in ET.fromstring(xml).iter("node") if n.get("text") in ("Countdown","Count up")]
        assert [n.get("text") for n in buttons if n.get("focused")=="true"]==[focused]
        assert [n.get("text") for n in buttons if n.get("selected")=="true"]==[selected]
    for name in ("Countdown","Count up"):
        shell("input","keyevent","TAB")
        find(name,("text",),focused=True)
    shell("input","keyevent","ENTER")
    verify_mode("selected-count-up","Count up","Count up")
    u.device.press(61,1)
    verify_mode("unselected-countdown","Countdown","Count up")
    shell("input","keyevent","ENTER")
    verify_mode("selected-countdown","Countdown","Countdown")
    for name in ("Count up","Subtract 5 minutes","Focus minutes","Add 5 minutes"):
        shell("input","keyevent","TAB")
        find(name,focused=True)
        if name=="Subtract 5 minutes":
            shell("input","keyevent","ENTER")
            find("1435",("text",))
    capture("keyboard-add-enabled")
    (out/"keyboard-add-enabled.xml").write_text(u.device.dump_hierarchy(root_in_active=True))
    shell("input","keyevent","BACK")
    find("Open Today")
    capture("maximum-duration-dismissed")
    xml=u.device.dump_hierarchy(root_in_active=True)
    (out/"maximum-duration-dismissed.xml").write_text(xml)
    assert any(n.get("content-desc")=="Focus duration" and n.get("focused")=="true" for n in ET.fromstring(xml).iter("node"))
    shell("am","force-stop",package)
    shell("settings","put","system","font_scale","1.0")
    shell("am","start","-W","-n",package+"/app.focuscore.planner.Agenda")
    menu("Settings.*")
    tap_setting("Break every 30 min")
    tap("Back")
    shell("settings","put","system","font_scale","2.0")
    time.sleep(2)
    tap("Focus duration")
    tap("45 min")
    shell("input","swipe",320,1190,320,495,450)
    capture("maximum-duration-intervals")

except Exception:
    capture("failure")
    (out/"failure.xml").write_text(u.device.dump_hierarchy())
    raise
