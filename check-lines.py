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
            time.sleep(.68)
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
def populate(preparing=False, timed=False):
    shell("pm","clear",package)
    shell("pm","grant",package,"android.permission.POST_NOTIFICATIONS")
    today=date.fromisoformat(shell("date","+%F"))
    yesterday=(today-timedelta(days=1)).isoformat()
    now=int(shell("date","+%s"))*1000
    tasks = {key:dict(id=key,title=title,day=yesterday if key!="walk" else today.isoformat(),
                    repeat="daily",minutes=25 if key=="walk" else 60,version="1")
             for key,title in [("dsa","DSA"),("system","System Design"),("walk","Walk")]}
    history=dict(spans={"walk-today":{"task":"walk","title":"Walk","from":now-14000,"to":now-2000}},completed={})
    session=None
    if preparing or timed:
        begins=now+4000 if preparing else now-1210000
        session=dict(id="paused",task="dsa",title="DSA",day=yesterday,today=today.isoformat(),
                     start=begins,since=begins,end=begins+3600000,pause=now,rest=5,resting=False,
                     preparing=preparing,countdown=True)
    plan=dict(device="emulator",board=dict(tasks=tasks,session=session,history=history),
              pending=[],seq=0,url="",token="",revision="",offset=0,rest=5)
    shell("run-as",package,"mkdir","-p","files")
    subprocess.run(["adb","shell","-T",f"run-as {package} sh -c 'cat > files/plan.json'"],
                   input=json.dumps(plan).encode(),check=True)
    start()

def fixed_drag(distance):
    shell("cmd","input","motionevent","DOWN",360,965)
    try:
        for d in (20, distance//2, distance):
            shell("cmd","input","motionevent","MOVE",360,965-d)
    finally:
        shell("cmd","input","motionevent","CANCEL",360,965-distance)

def quick(name):
    left,top,right,bottom=find(".*",role="android.widget.EditText")
    u.device.click((left+right)//2,(top+bottom)//2)
    try:wait_for_keyboard()
    except AssertionError:
        snap(name+"-first-ime")
        wait_for_keyboard()
    snap(name+"-entry")
    shell("input","text","H")
    find("Save task")
    snap(name+"-one")
    shell("input","keyevent","DEL")
    snap(name+"-clear")
    type_title("Hh")
    snap(name+"-typed")
    tap("Save task")
    if name=="large":
        find("Open Today")
        find("Add task",role="android.widget.ImageButton")
        time.sleep(.9)
        saved=json.loads(shell("run-as",package,"cat","files/plan.json"))
        assert any(t['title']=='Hh' for t in saved['board']['tasks'].values()),'Missing saved task'
        snap('large-after-save')
        for i in range(3):
            shell("input","swipe",288,974,288,330,460)
            snap('large-after-scroll'+str(i))
            if u.device(description="Complete Hh").exists and find('Complete Hh')[3]<find('Add task')[1]:break
        assert find('Complete Hh')[3] < find('Add task')[1]
    find("Complete Hh")
    snap(name+"-saved")

def previews():
    seed(stretch=True)
    find('Open Today',max_bottom=1500)
    snap("preview-before")
    assert not u.device(description="Complete System Design").exists
    tap("Open Upcoming")
    label=".*DSA.*Daily preview.*"
    box=find(label,role="android.widget.Button")
    snap("preview-unfocused")
    tree=ET.fromstring(u.device.dump_hierarchy())
    for task in ['DSA','System Design']:
        entries=[v for v in tree.iter("node") if re.fullmatch(".*"+task+".*Daily preview.*",v.get("content-desc",""))]
        assert len(entries)==1 and entries[0].get("clickable")=="true" and entries[0].get("focusable")=="true",task
        assert not any(v.get("focusable")=="true" or v.get("clickable")=="true" for v in entries[0] if v.get("package")==package)
    # Touch the physical gap where the next Later row is occluded.
    add=find("Add to tomorrow")
    dock=find("Open Today")
    shell("input","tap",300,add[3]+6)
    time.sleep(.5)
    assert box==find(label)
    snap("preview-gap-tap")
    for i in range(36):
        shell("input","keyevent","TAB")
        tree=ET.fromstring(u.device.dump_hierarchy())
        current=next((v for v in tree.iter('node') if v.get('focused')=='true'),None)
        if current is None:continue
        print("Focus",current.get('content-desc'),current.get('text'),flush=True)
        if re.fullmatch(label,current.get('content-desc','')):break
    else:raise AssertionError('Did not reach DSA with Tab')
    snap('preview-keyboard')
    shell("input","keyevent","ENTER")
    find("Complete DSA")
    # Await the destination's keyboard focus after the outgoing pane leaves.
    find('.*',role='android.widget.Button',focused=True)
    time.sleep(.35)
    snap("preview-activated")
    def revealed(task,keyboard):
        tree=ET.fromstring(u.device.dump_hierarchy())
        target=next(v for v in tree.iter("node") if v.get('class')=='android.widget.Button' and
            any(n.get('text')==task for n in v.iter('node')))
        print("revealed",task,target.get("bounds"),target.get("focused"),flush=True)
        if keyboard:assert target.get("focused")=="true"
        left,top,right,bottom=find("Complete "+task)
        assert top>find("Search open tasks")[3] and bottom<find("Add task")[1]
        y=find(task,("text",))
        assert y[1]>find("Search open tasks")[3] and y[3]<find("Add task")[1]
    revealed("DSA",True)
    shell("input","keyevent","ENTER")
    find("DSA",role="android.widget.EditText")
    snap('preview-keyboard-editor')
    tap('Cancel')
    find("Complete DSA")
    time.sleep(.3)
    tap("Open Upcoming")
    tap(".*System Design.*Daily preview.*")
    find("Complete System Design")
    time.sleep(.4)
    snap("preview-touch")
    revealed("System Design",False)
    shell("input","keyevent","BACK")
    find(label,role="android.widget.Button")
    snap('preview-back')
    seed(True,True)
    tap("Open Upcoming")
    find("Complete Schedule a demo")
    find(".*System Design.*Daily preview.*")
    snap("mixed-previews")

def swipe_back(name):
    shell('cmd','input','motionevent','DOWN',607,810)
    try:
        for k in (22,51,79,-51,-22):
            shell('cmd','input','motionevent','MOVE',607-15-round(720*abs(k)/100),810)
            time.sleep(.55)
            snap(name+'-'+str(k),False)
    finally:
        shell('cmd','input','motionevent','CANCEL',500,810)
    snap(name+'-return')

def scrolled(name):
    tap("Open Upcoming")
    find(".*, Show month")
    time.sleep(.5)
    snap(name+'-start')
    for k,dist in enumerate([205,365,183,103,284,430]):
        fixed_drag(dist)
        snap(name+'-drag'+str(k))
    swipe_back(name+'-tabs')

try:
    shell("cmd","overlay","enable-exclusive","--category","com.android.internal.systemui.navbar.gestural")
    size(720,1568,1)
    shell("wm","density",307)
    for mode,night in [('dark','yes'),('light','no')]:
        shell("cmd","uimode","night",night)
        populate()
        find("Open Today",max_bottom=1500)
        scrolled(mode)
        populate(timed=True)
        find("Resume")
        scrolled(mode+'-timer')
        lift(mode+'-lift',[10,25,50,75,94,-75,-50,-25,-10])
        tap("Resume")
        find("Pause")
        snap(mode+'-resume')
        tap("Pause")
        find("Resume")
        snap(mode+'-pause')
    shell('cmd','uimode','night','yes')
    seed(stretch=True)
    find("Open Today",max_bottom=1500)
    snap('long-day')
    fixed_drag(404)
    snap('long-scroll')
    scale=shell("settings","get","global","animator_duration_scale")
    shell('settings','put','global','animator_duration_scale','6')
    try:
        def center(label):
            l,t,r,b=find(label)
            return (l+r)//2,(t+b)//2
        first,last=center('Open Today'),center('Open Progress')
        for name,target in [('last',last),('first',first)]:
            shell('input','tap',*target)
            for i in range(5): snap(name+str(i),False)
            time.sleep(1.2)
            snap(name+'-end')
        shell('input','tap',*last)
        snap('outgoing',False)
        snap('interrupted',False)
        shell('input','tap',*first)
        snap('reversing',False)
        time.sleep(1.5)
        snap('return')
    finally:
        shell('settings','put','global','animator_duration_scale',scale if scale!='null' else '1')
    for k in ('contrast_level','high_text_contrast_enabled'):
        shell('settings','put','secure',k,'1')
    shell('am','force-stop',package)
    start()
    snap('contrast-day')
    tap('Open Upcoming')
    find('Add to tomorrow')
    fixed_drag(505)
    snap('contrast-upcoming')
except Exception:
    snap('failure')
    (out/'crash.txt').write_text(shell('logcat','-b','crash','-d'))
    raise
