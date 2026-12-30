from pathlib import Path
src=Path('clients/windows')
prog=src/'Program.cs'
fixture=Path('wpf-checks/followup.cs').read_text()
def between(start,end):
    a=fixture.index(start)
    return fixture[a:fixture.index(end,a)]
if Path('wpf-checks/engine-only').exists():
    fixture=(
        between('            void Log(', '            await Resize(750);')+
        '            await Resize(740);Accept(Call(new{op="rest",minutes=5}));\n'+
        between('            var item=state!', '            // Exercise fixed').replace('minutes=60','minutes=1')+
        '            var nativeSession=state!.DeepClone();\n'+
        between('            void PhaseFixture(', '            PhaseFixture(paused:false,rest:true,prep:true);')+
        between('            async Task PreparationChecks(', '            async Task TabChecks(')+
        Path('wpf-checks/break.cs').read_text()+
        fixture[fixture.index('            Log($"completed '):])
if Path('wpf-checks/note-only').exists():
    # Reuse the same session, layout and keyboard checks with the original
    # production bindings, avoiding another 60-second wait in each theme.
    fixture=(
        between('            void Log(', '            await Resize(750);')+
        between('            var item=state!', '            Button RowPhase()')+
        between('            void PhaseFixture(', '            PhaseFixture(paused:false,rest:true,prep:true);')+
        between('            void FocusFrame(', '            var finishButton=')+
        between('            await Resize(730,2.25);', '            PhaseFixture(300,paused:false,rest:true,retained:true);')+
        between('            string FocusLocation(){', '            async Task Privacy(')+
        fixture[fixture.index('            Log($"completed '):])
t=prog.read_text().replace('ThemeMode = ThemeMode.System','ThemeMode = Environment.GetEnvironmentVariable("C142DARK")=="1"?ThemeMode.Dark:ThemeMode.Light')
t=t.replace('using (var owner = new Mutex', '''AppDomain.CurrentDomain.UnhandledException+=(_,e)=>{File.AppendAllText("trace.txt",e.ExceptionObject.ToString());Environment.Exit(2);};
        using (var owner = new Mutex''')
t=t[:t.index('        var file = Path.Combine(Environment.GetFolderPath')] + '''
        WindowStartupLocation=WindowStartupLocation.Manual; Top=Left=20; ShowInTaskbar=false;
        Application.Current.DispatcherUnhandledException+=(_,e)=>{File.AppendAllText("trace.txt",e.Exception.ToString());Environment.Exit(2);};
        Loaded+=async (_,_)=>{
            fixtureOpaque=false;shell.Width=1100; shell.Height=680; Content=new Canvas{Children={shell}};
            Call(new{op="open",path=Path.GetFullPath("plan.json")});
            Call(new{op="sounds",value=false});Call(new{op="goal",minutes=60});
            Accept(Call(new{op="read"}));await Task.Delay(250);
''' + fixture+'''
            File.AppendAllText("trace.txt","PASS\\n");Environment.Exit(0);
        };
    }
    [StructLayout(LayoutKind.Sequential)]
    struct CheckContrast { public uint Size,Flags; public IntPtr DefaultScheme; }
    [DllImport("user32.dll",EntryPoint="SystemParametersInfoW",SetLastError=true)]
    static extern bool ContrastInfo(uint action,uint size,ref CheckContrast value,uint flags);
    [DllImport("user32.dll",EntryPoint="keybd_event")]
    static extern void NativeKey(byte vk,byte scan,uint flags,UIntPtr extra);
''' + t[t.index('    void NotifyUpdate'):]
prog.write_text(t)
p=src/'Components/Theme.cs'
t=p.read_text()
p.write_text(t[:t.index('    static bool SystemDark')] + '''    internal static bool fixtureMotion=true;
    static bool SystemDark()=>Environment.GetEnvironmentVariable("C142DARK")=="1";
''' + t[t.index('    internal static bool Dark'):].replace('static double ReadScale() =>','internal static double fixtureScale=1; static double ReadScale()=>fixtureScale; static double SystemScale()=>'))
p=src/'SlideWindow.cs'
p.write_text(p.read_text().replace('WindowState = WindowState.Maximized,','WindowState = WindowState.Normal, Width = 1000, Height = 720,').replace('if (Animate && SystemParameters.ClientAreaAnimation)','if (FullScreen && Animate && SystemParameters.ClientAreaAnimation)'))
p=src/'PlanBackdrop.cs'
t=p.read_text()
p.write_text((t[:t.index('            enabled = !')]+'''            enabled = !fixtureOpaque && !SystemParameters.HighContrast;
'''+t[t.index('            if (scroll == viewport) CaptureFill.Opacity'):]).replace('Action? refreshBackdrop;', 'bool fixtureOpaque; Action? refreshBackdrop;'))
for name in ['Program.cs','SlideWindow.cs','Components/Layout.cs','Components/Navigation.cs','ImmersiveWindow.cs']:
    p=src/name
    p.write_text(p.read_text().replace('SystemParameters.ClientAreaAnimation','Planner.Components.Theme.fixtureMotion'))
