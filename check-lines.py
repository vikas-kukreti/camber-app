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
def record(name, sequence):
    path='/sdcard/'+name+'.mp4'
    recorder=subprocess.Popen(['adb','shell','screenrecord','--bit-rate','6500000','--time-limit','18',path])
    try:
        time.sleep(.9)
        shell(sequence)
        assert recorder.wait(timeout=24)==0
        subprocess.run(['adb','pull',path,str(out/(name+'.mp4'))],check=True)
    finally:
        if recorder.poll() is None:recorder.terminate()
try:
    shell("cmd","overlay","enable-exclusive","--category","com.android.internal.systemui.navbar.gestural")
    size(720,1568,1)
    shell("wm","density",307)
    shell("cmd","uimode","night","yes")
    seed()
    tap('Start DSA')
    find('Focusing')
    tap('Back to plan')
    find('Pause')
    for k in ('Upcoming','Inbox.*','Progress','Today'):
        tap('Open '+k)
        snap('dock-'+k[:3])
    def center(label):
        a,b,c,d=find(label)
        return f'{(a+c)//2} {(b+d)//2}'
    first,last=center('Open Today'),center('Open Progress')
    toggle=center('Pause')
    shell('settings','put','global','animator_duration_scale','5')
    record('route-tabs', f'''input tap {last}
sleep 2.7
input tap {first}
sleep 2.7
input tap {last}
sleep .5
input tap {first}
sleep 2.6
input tap {toggle}
sleep 2
input tap {toggle}''')
    snap('route-rest')
    shell('settings','put','global','animator_duration_scale','1')
    seed()
    a,b,c,d=find('.*',role='android.widget.EditText')
    shell("input","tap",(a+c)//2,(b+d)//2)
    wait_for_keyboard()
    shell('settings','put','global','animator_duration_scale','5')
    record('entry', '''input text H
sleep 2.4
input keyevent DEL
sleep 2.4
input text H
sleep .25
input keyevent DEL
sleep 2.4
input text Hh''')
    snap('entry-settled')
    shell('settings','put','global','animator_duration_scale','1')
    tap('Save task')
    find('Complete Hh')
    tap('Open Upcoming')
    tap('.*DSA.*Daily preview.*')
    find('Complete DSA')
    snap('actual-repeat')
    tap('Open Today')
    tap('Open Upcoming')
    snap('returned')
    shell('settings','put','secure','high_text_contrast_enabled','1')
    shell('settings','put','secure','contrast_level','1')
    shell('am','force-stop',package)
    start()
    tap('Open Upcoming')
    shell('input','swipe',360,990,360,420,500)
    snap('contrast-scroll')
except Exception:
    snap('failure')
    raise
