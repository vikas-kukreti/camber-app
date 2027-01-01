import test_ui as u
from test_ui import *

assert shell("getprop","ro.kernel.qemu")=="1" or shell("getprop","ro.boot.qemu")=="1"
u.device=u2.connect()
u.device.jsonrpc.setConfigurator({"waitForIdleTimeout":100})
def snap(name,xml=True):
    time.sleep(.47 if xml else .22)
    (out/(name+".png")).write_bytes(adb("exec-out","screencap","-p"))
    if xml:(out/(name+".xml")).write_text(u.device.dump_hierarchy())
def start():
    shell("am","start","-W","-n",package+"/app.focuscore.planner.Agenda")
    find("Open Upcoming")
    time.sleep(.65)
def seed(daily=True,long=False,stretch=False):
    shell("pm","clear",package)
    shell("pm","grant",package,"android.permission.POST_NOTIFICATIONS")
    now=date.fromisoformat(shell("date","+%F"))
    tasks={}
    def put(name,delta=0,minutes=0,repeat="none"):
        id=f'task-{len(tasks):02}'
        tasks[id]=dict(id=id,title=name,day=(now+timedelta(days=delta)).isoformat() if delta!=None else "",repeat=repeat,minutes=minutes,version="1")
    put("Review presentation slides",11,25)
    put("Book tickets",76)
    if stretch:
        for i in range(18):put(f"Read chapter {i + 1:02d}")
    for name in ["Visit the library","Write project brief","Water the plants","Finish the report","Book train tickets","Check the mail","Get groceries","Lunch with Sam"] if long else []:
        put(name)
    if long:
        put("Read the brief",None)
        put("Call the print shop",None,60)
        put("Schedule a demo",1,45)
    put("System Design",0,60,"daily" if daily else "none")
    put("DSA" if not long else "Write the project brief",0,60,"daily" if daily else "none")
    plan=dict(device="emulator",board=dict(tasks=tasks,session=None),pending=[],seq=0,url="",token="",revision="",offset=0,rest=5)
    shell("run-as",package,"mkdir","-p","files")
    subprocess.run(["adb","shell","-T",f"run-as {package} sh -c 'cat > files/plan.json'"],input=json.dumps(plan).encode(),check=True)
    start()
def lift(name,steps):
    left,top,right,bottom=find("Expand timer")
    x,y=(left+right)//2,(top+bottom)//2
    snap(name+"-rest")
    shell("cmd","input","motionevent","DOWN",x,y)
    try:
        for p in steps:
            dy=round((top-12)*abs(p)/100)
            shell("cmd","input","motionevent","MOVE",x,y-dy)
            snap(name+"-"+str(p),False)
    finally:
        shell("cmd","input","motionevent","MOVE",x,y-1)
        shell("cmd","input","motionevent","UP",x,y-1)
    time.sleep(.6)
    find("Expand timer")
    snap(name+"-return")
def day_controls():
    return [v for v in ET.fromstring(u.device.dump_hierarchy()).iter("node") if v.get("class")=="android.widget.Button" and re.match(r"\w+day, \w+ \d+, \d{4}",v.get("content-desc",""))]
def dates(name):
    tap("Open Upcoming")
    find(".*, Show month")
    snap(name+"-week")
    assert "All upcoming" not in (out/(name+"-week.xml")).read_text()
    tap(".*, Show month")
    find(".*, Show week")
    snap(name+"-month")
    tap("Next month")
    snap(name+"-next")
    tap("Previous month")
    snap(name+"-back")
    dt=date.fromisoformat(shell("date","+%F"))+timedelta(days=6)
    label=dt.strftime("%A, %B %-d, %Y")
    if label not in [v.get("content-desc") for v in day_controls()]:tap("Next month")
    tap(label)
    snap(name+"-selected")
    if u.device(descriptionMatches=".*, Show week").exists:tap(".*, Show week")
    snap(name+"-collapse")
    tap(".*, Show month")
    snap(name+"-selected-month")
    tap("Previous month")
    snap(name+"-previous-month")
    tap("Next month")
    tap(".*, Show week")
    shell("input","swipe",340,1040,340,320,480)
    snap(name+"-scroll")
    tap("Open Upcoming")
    check_upcoming_list()
    tap("Open Today")
def size(w,h,scale):
    shell("wm","size",f"{w}x{h}")
    shell("wm","density",300 if w==720 else 320)
    shell("settings","put","system","font_scale",scale)
    time.sleep(1)
def routes():
    def center(label):
        a,b,c,d=find(label)
        return f'{(a+c)//2} {(b+d)//2}'
    first,last=center('Open Today'),center('Open Progress')
    toggle=center('Pause')
    recording='/sdcard/ui-camber.mp4'
    recorder=subprocess.Popen(['adb','shell','screenrecord','--bit-rate','3500000','--time-limit','9',recording])
    try:
        time.sleep(1)
        shell(f'''input tap {last}
sleep .8
input tap {first}
sleep .8
input tap {last}
sleep .07
input swipe 140 800 668 800 420
sleep .9
input tap {first}
sleep .7
input tap {toggle}
sleep .6
input tap {toggle}
sleep .65
input tap {toggle}
sleep .08
input tap {toggle}''')
        if recorder.wait(timeout=15)==0:
            subprocess.run(['adb','pull',recording,str(out/'route-tabs.mp4')],check=True)
    finally:
        if recorder.poll() is None:recorder.terminate()
    snap("route-tabs-end")
    time.sleep(1)
    snap('route-tabs-settled')
    def check_no_toast(name):
        # System UI toasts aren't included in the app's accessibility tree.
        with Image.open(out/(name+'.png')) as screen:
            dock=screen.crop((70,1370,650,1490)).convert('L')
            white=sum(dock.histogram()[200:])
            print(name,'bright pixels over dark dock',white,flush=True)
            assert white<5000,(name,white)
    check_no_toast('route-tabs-end')
    check_no_toast('route-tabs-settled')
    # With a slow frame the duplicate press can hit the old Pause button.
    # Once the opposite action appears it must work on the first press.
    if u.device(description='Resume').exists:
        tap('Resume')
        find('Pause')
    tap('Pause')
    find('Resume')
    snap('route-paused')
    tap('Resume')
    find('Pause')
    snap('route-running')
    check_no_toast('route-paused')
    check_no_toast('route-running')
try:
    shell("cmd","overlay","enable-exclusive","--category","com.android.internal.systemui.navbar.gestural")
    size(720,1560,1)
    for mode,night in [("dark","yes"),("light","no")]:
        shell("cmd","uimode","night",night)
        seed()
        snap(mode+"-today")
        tap("Start DSA.*")
        find("Focusing")
        snap(mode+"-full")
        tap("Back to plan")
        lift(mode+"-today",[4,8,12,18,25,33,42,50,57,62,67,70,75,80,88,96,-75,-50,-25,-12])
        tap("Open Inbox.*")
        lift(mode+"-inbox",[12,25,40,50,75,-50,-25])
        tap("Open Today")
        tap("Pause")
        lift(mode+"-paused",[12,25,50,75,-50,-25])
        tap("Resume")
        tap("Expand timer")
        find("Back to plan")
        shell("input","keyevent","BACK")
        find("Expand timer")
        if mode=="dark":routes()
        seed()
        dates(mode)
        seed(False,True)
        snap(mode+"-rows")
        tap("Open Inbox.*")
        snap(mode+"-list")
        tap("Open Progress")
        snap(mode+"-progress")
        tap("Open Upcoming")
        snap(mode+"-later")
        tap("Open .*: Review presentation slides")
        find("Complete Review presentation slides")
        snap(mode+"-later-selected")
        tap("Next week")
        snap(mode+"-browse")
        find("Complete Review presentation slides")
        tap("Open Upcoming")
        if not u.device(description=date_label(2)).exists:tap("Next week")
        tap(date_label(2))
        find("No tasks scheduled")
        snap(mode+"-empty")
        tap("Open Today")
        tap("Add task")
        find("Save")
        time.sleep(1.5)
        snap(mode+"-editor")
        tap("Cancel")
        tap("Focus duration")
        find("Focus minutes")
        snap(mode+"-duration")
        tap("Focus minutes")
        type_title("1441")
        time.sleep(.8)
        snap(mode+"-duration-invalid")
        type_title("1440")
        snap(mode+"-duration-correct")
        shell("input","keyevent","BACK")
        tap("Cancel")
    size(640,1420,2)
    shell("cmd","uimode","night","yes")
    seed(True,True)
    snap("large-today")
    tap("Start Lunch with Sam")
    find("Focusing")
    tap("Pause")
    tap("Back to plan")
    lift("large-lift",[5,12,25,50,65,70,75,79,82,85,88,91,94,96,98,99,-96,-88,-82,-75,-50,-25])
    tap("Open Upcoming")
    snap("large-week")
    tap(".*, Show month")
    snap("large-month")
    start_y=find("Expand timer")[1]-108
    shell("input","swipe",320,start_y,320,290,400)
    snap("large-scroll")
    shell("input","swipe",320,start_y,320,310,300)
    snap("large-end")
    find("Expand timer")
except Exception:
    snap("failure")
    (out/"crash.txt").write_text(shell("logcat","-b","crash","-d"))
    raise
