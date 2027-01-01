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
    recording='/sdcard/ui-slow.mp4'
    scale=shell("settings","get","global","animator_duration_scale")
    shell("settings","put","global","animator_duration_scale","5")
    recorder=subprocess.Popen(['adb','shell','screenrecord','--bit-rate','4500000','--time-limit','20',recording])
    try:
        time.sleep(1)
        shell(f'''input tap {last}
sleep 2
input tap {first}
sleep 2
input tap {last}
sleep .47
input swipe 140 800 668 800 600
sleep 2
input tap {first}
sleep 2
input tap {toggle}
sleep 1.6
input tap {toggle}
sleep 1.6
input tap {toggle}
sleep .38
input tap {toggle}''')
        if recorder.wait(timeout=25)==0:
            subprocess.run(['adb','pull',recording,str(out/'route-tabs.mp4')],check=True)
    finally:
        if recorder.poll() is None:recorder.terminate()
        shell('settings','put','global','animator_duration_scale',scale if scale!='null' else '1')
    snap("route-tabs-end")
try:
    shell("cmd","overlay","enable-exclusive","--category","com.android.internal.systemui.navbar.gestural")
    size(720,1560,1)
    shell("cmd","uimode","night","yes")
    seed()
    tap("Start DSA.*")
    find("Focusing")
    tap("Back to plan")
    routes()
    tap("Timer options")
    tap("Hide time")
    find("Expand timer")
    lift("hidden",[12,25,50,75,96,-50,-25])
    tap("Timer options")
    tap("Show time")
    find("Expand timer")
    scale=shell("settings","get","global","animator_duration_scale")
    shell('settings','put','global','animator_duration_scale','0')
    try:
        tap("Expand timer")
        find("Back to plan")
        snap("reduced-full")
        tap("Back to plan")
        find("Expand timer")
        tap("Open Progress")
        snap("reduced-tab")
    finally:shell('settings','put','global','animator_duration_scale',scale if scale!='null' else '1')
    size(640,1420,2)
    seed(True,True)
    tap("Start Lunch with Sam")
    tap("Pause")
    tap("Back to plan")
    tap("Open Upcoming")
    tap(".*, Show month")
    snap("large-month")
    start_y=find("Expand timer")[1]-108
    shell("input","swipe",320,start_y,320,start_y-390,1050)
    snap("large-scroll")
    target=find("Show dates as a list")
    assert target[3] < find("Expand timer")[1]
    tap("Show dates as a list")
    snap("date-list")
    shell("input","keyevent","BACK")
    snap("date-list-return")
    for i in range(6):
        shell("input","swipe",320,start_y,320,250,320)
        time.sleep(.5)
    snap("large-end")
    find("Expand timer")
    size(720,1568,1)
    shell('wm','density',307)
    shell('cmd','overlay','enable-exclusive','--category','com.android.internal.systemui.navbar.threebutton')
    for theme,mode in [('dark','yes'),('light','no')]:
        shell('cmd','uimode','night',mode)
        seed(stretch=True)
        find('Open Today',max_bottom=1470)
        snap(theme+'-buttons')
        shell('input','swipe',360,955,360,535,720)
        snap(theme+'-three')
        a,b,c,d=find(".*",role="android.widget.EditText")
        u.device.click((a+c)//2,(b+d)//2)
        wait_for_keyboard()
        snap(theme+'-capture')
        type_title('Research')
        snap(theme+'-three-typed')
        seed(stretch=True)
        tap('Add task')
        find('Save')
        wait_for_keyboard()
        snap(theme+'-edit')
        seed(stretch=True)
        tap('Search open tasks')
        type_title('System')
        find('System Design',search_result=True)
        snap(theme+'-search')
        a,b,c,d=find('System Design',search_result=True)
        u.device.click((a+c)//2,(b+d)//2)
        find('Complete System Design')
        snap(theme+'-found')
        time.sleep(2.9)
        snap(theme+'-found-end')
    for k in ('contrast_level','high_text_contrast_enabled'):
        shell('settings','put','secure',k,'1')
    shell('cmd','uimode','night','yes')
    seed(stretch=True)
    a,b,c,d=find(".*",role="android.widget.EditText")
    u.device.click((a+c)//2,(b+d)//2)
    wait_for_keyboard()
    snap('contrast-entry')
    type_title('Research')
    snap('contrast-typed')

except Exception:
    snap("failure")
    (out/"crash.txt").write_text(shell("logcat","-b","crash","-d"))
    raise
