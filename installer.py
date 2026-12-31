import threading,subprocess,json,sys,time,re
import uiautomator2 as u2
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from pathlib import Path
out=Path('screenshots')
out.mkdir(exist_ok=True)
scenario=sys.argv[1]
pkg='app.focuscore.planner.preview'
title='Book train tickets'
device=u2.connect()
def adb(*args): return subprocess.check_output(['adb',*args],timeout=45)
def sh(*args): return adb('shell',*map(str,args)).decode().strip()
def snap(name):
    time.sleep(.6)
    (out/(name+'.png')).write_bytes(adb('exec-out','screencap','-p'))
    tree=device.dump_hierarchy()
    (out/(name+'.xml')).write_text(tree)
    print(name,device.app_current(),re.findall('text="([^"]+)"',tree)[:24],flush=True)
def launch():
    sh('am','start','-W','-n',pkg+'/app.focuscore.planner.Agenda')
def stop(): sh('am','force-stop',pkg)
def back(): device.press('back'); time.sleep(.8)
def text(s):return device(textMatches='(?i)'+s)
def tap(s):print('tap',s,flush=True); text(s).click(timeout=12);time.sleep(.6)
def check(s): assert text(s).exists(timeout=15),s
def settings():
    device(description='More options').click(timeout=9)
    tap('Settings')
    scroll()
def scroll():
    for _ in range(4):
        w,h=device.window_size()
        device.swipe(w//2,h*3//4,w//2,h//3,.3)
        time.sleep(.4)
def grant():
    snap('permission-access')
    assert device.app_current()['package']=='com.android.settings'
    device(textMatches='(?i).*allow from this source.*').click(timeout=8)
    time.sleep(.9)
    snap('permission-enabled')
    back()
def installer(name,approve=False):
    check("Update")
    snap(name)
    assert 'packageinstaller' in device.app_current()['package']
    tap("Update" if approve else "Cancel")
def idle(name,expect=title):
    time.sleep(3)
    snap(name)
    assert device.app_current()['package']==pkg
    if expect:check(expect)
def prefs():
    return sh('run-as',pkg,'cat','shared_prefs/updates.xml')
mode='78'
req=[]
release=threading.Event()
class Server(BaseHTTPRequestHandler):
    def do_GET(self):
        req.append([mode,self.path])
        if mode=='offline':return self.send_error(503)
        if self.path.endswith('.apk'):
            assert release.wait(timeout=18)
            data=Path(self.path.split('/')[2][1:]+'.apk').read_bytes()
        else:data=Path(mode+'.json').read_bytes()
        self.send_response(200)
        self.send_header('Content-Length',str(len(data)))
        self.end_headers()
        for offset in range(0,len(data),65536):
            self.wfile.write(data[offset:offset+65536])
            if mode=='79':time.sleep(.08)
srv=ThreadingHTTPServer(('127.0.0.1',8351),Server)
threading.Thread(target=srv.serve_forever,daemon=True).start()
adb('reverse','tcp:8351','tcp:8351')
sh('settings','put','system','screen_off_timeout','1800000')
plan=dict(device='emulator',board=dict(tasks={'row':dict(id='row',title=title,day=sh('date','+%F'),repeat='none',version='1')},session=None),pending=[],seq=0,url="",token="",revision="",offset=0,rest=5)
sh('run-as',pkg,'mkdir','-p','files')
subprocess.run(['adb','shell','-T',f"run-as {pkg} sh -c 'cat > files/plan.json'"],input=json.dumps(plan).encode(),check=True)
adb('logcat','-c')
try:
    from datetime import date, timedelta
    def control(label):return device(descriptionMatches=label)
    def click(label):
        control(label).click(timeout=8)
        time.sleep(.55)
    sh('am','start','-W','-a','android.settings.MANAGE_UNKNOWN_APP_SOURCES','-d','package:'+pkg)
    grant()
    launch()
    click('Open Upcoming')
    click('Choose date')
    if scenario=='expanded':
        day=date.fromisoformat(sh('date','+%F')) + timedelta(days=1)
        click(day.strftime('%A, %B %-d, %Y'))
        click('.*, Show month')
    assert control('.*, Show week').exists(timeout=4)
    assert (text('All upcoming') if scenario=='expanded' else control('Cancel')).exists
    click('Next month')
    snap('01-browsing')
    release.set()
    for _ in range(20):
        if 'update.apk' in sh('run-as',pkg,'ls','cache'):break
        time.sleep(.5)
    assert int(sh('run-as',pkg,'stat','-c','%s','cache/update.apk'))==Path('0.10.43.apk').stat().st_size
    idle('02-downloaded',None)
    assert 'release' in prefs() and 'offered' not in prefs()
    assert control('.*, Show week').exists
    click('Previous month')
    idle('03-browsing-again',None)
    assert control('.*, Show week').exists and 'offered' not in prefs()
    back()
    assert control('.*, Show month' if scenario=='expanded' else 'Choose date').exists(timeout=1)
    installer('04-automatic')
    idle('05-canceled',None)
    assert 'offered' in prefs()
    if scenario=='expanded':tap('All upcoming')
    idle('06-returned',None)
    assert len(req)==2,req

    snap('complete')
finally:
    snap('last')
    (out/'traffic.json').write_text(json.dumps(req,indent=2))
    (out/'events.txt').write_text('\n'.join(x for x in adb('logcat','-d').decode(errors='replace').splitlines() if any(k in x for k in ['ActivityTaskManager','installer','AndroidRuntime','planner.preview'])))
    print(req,flush=True)
