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
    if scenario=='permission':
        launch()
        device(description='Open Upcoming').click(timeout=9)
        time.sleep(.6)
        device(description='Choose date').click(timeout=8)
        assert device(description='Next month').exists(timeout=3)
        release.set()
        for _ in range(20):
            if 'update.apk' in sh('run-as',pkg,'ls','cache'):break
            time.sleep(.5)
        idle('00-picker',None)
        assert 'release' in prefs() and not text('Allow installs').exists
        assert device(description='Next month').exists
        back()
        snap('00-overview')
        assert device(description='Choose date').exists and not text('Allow installs').exists
        device(description='Open Today').click(timeout=8)
        check('Allow installs')
        time.sleep(3)
        snap('01-allow')
        sh('cmd','uimode','night','yes')
        sh('wm','size','640x1344')
        sh('wm','density','320')
        sh('settings','put','system','font_scale','1.8')
        time.sleep(2)
        snap('02-allow-narrow')
        tap('Allow installs')
        time.sleep(1)
        snap('03-denied')
        assert device.app_current()['package']=='com.android.settings'
        back()
        idle('04-after-denial')
        stop()
        launch()
        idle('05-restart-denied')
        settings()
        snap('06-settings-denied')
        tap('Allow installs')
        grant()
        installer('07-system-return')
        idle('08-cancel',None)
        stop()
        launch()
        idle('09-restart-cancel')
        settings()
        snap('10-retry-narrow')
        tap('Install update.*')
        installer('11-system-retry',True)
        assert len(req)==2,req
        for _ in range(30):
            if 'versionCode=78 ' in sh('dumpsys','package',pkg):break
            time.sleep(1)
        assert 'versionCode=78 ' in sh('dumpsys','package',pkg)
        tap('Done')
        sh('settings','put','system','font_scale','1.0')
        sh('wm','size','810x1800')
        sh('wm','density','315')
        launch()
        idle('12-preserved')
        settings()
        mode='79'
        tap('Check for updates')
        back()
        device(description='Add task').click(timeout=4)
        check('Save')
        time.sleep(12)
        idle('13-deferred-editor','Save')
        tap('Cancel')
        installer('14-after-editor')
    else:
        sh('am','start','-W','-a','android.settings.MANAGE_UNKNOWN_APP_SOURCES','-d','package:'+pkg)
        grant()
        for mode in ('offline','tampered','wrongbuild','wronghash'):
            launch()
            idle('failed-'+mode)
            assert sh('run-as',pkg,'ls','cache').find('update.apk')==-1
            stop()
        mode='78'
        launch()
        installer('01-automatic')
        idle('02-cancel')
        stop()
        launch()
        idle('03-restart')
        assert 'offered' in prefs()
        stop()
        sh('run-as',pkg,'truncate','-s','12','cache/update.apk')
        launch()
        idle('04-cache-repaired')
        assert int(sh('run-as',pkg,'stat','-c','%s','cache/update.apk'))==Path('0.10.43.apk').stat().st_size
        settings()
        snap('05-retry')
        tap('Install update.*')
        installer('06-system-retry',True)
        for _ in range(30):
            if 'versionCode=78 ' in sh('dumpsys','package',pkg):break
            time.sleep(1)
        assert 'versionCode=78 ' in sh('dumpsys','package',pkg)
        snap('07-upgraded')
        tap('Open')
        idle('08-preserved')
        settings()
        snap('09-manual')
        mode='79'
        tap('Check for updates')
        snap('10-downloading')
        installer('11-manual-check')
        time.sleep(1.5)
        retry=text('Install update.*').info['bounds']
        assert retry['bottom'] < device.window_size()[1]-50, retry
    snap('complete')
finally:
    snap('last')
    (out/'traffic.json').write_text(json.dumps(req,indent=2))
    (out/'events.txt').write_text('\n'.join(x for x in adb('logcat','-d').decode(errors='replace').splitlines() if any(k in x for k in ['ActivityTaskManager','installer','AndroidRuntime','planner.preview'])))
    print(req,flush=True)
