from pathlib import Path
src=Path('clients/windows')
p=src/'TimerTransition.cs'
p.write_text(p.read_text().replace('public void Settle(bool open)','public void Frame(double f){ ++generation; BeginAnimation(PositionProperty,null);SetValue(PositionProperty,f); } public void Settle(bool open)'))
prog=src/'Program.cs'
fixture=Path('wpf-checks/followup.cs').read_text()
t=prog.read_text().replace('ThemeMode = ThemeMode.System','ThemeMode = Environment.GetEnvironmentVariable("C142DARK")=="1"?ThemeMode.Dark:ThemeMode.Light')
t=t.replace('using (var owner = new Mutex', '''AppDomain.CurrentDomain.UnhandledException+=(_,e)=>{File.AppendAllText("trace.txt",e.ExceptionObject.ToString());Environment.Exit(2);};
        using (var owner = new Mutex''')
t=t[:t.index('        var file = Path.Combine(Environment.GetFolderPath')] + '''
        WindowStartupLocation=WindowStartupLocation.Manual; Top=Left=20; Width=800;Height=700; ShowInTaskbar=false;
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
    [DllImport("user32.dll",EntryPoint="mouse_event")]
    static extern void NativeMouse(uint flags,int x,int y,uint data,UIntPtr extra);
    [DllImport("user32.dll")]
    static extern bool SetCursorPos(int x,int y);
''' + t[t.index('    void NotifyUpdate'):]
prog.write_text(t)
p=src/'Components/Theme.cs'
t=p.read_text()
p.write_text(t[:t.index('    static bool SystemDark')] + '''    internal static bool fixtureMotion=true;
    static bool SystemDark()=>Environment.GetEnvironmentVariable("C142DARK")=="1";
''' + t[t.index('    internal static bool Dark'):].replace('static double ReadScale() =>','internal static double fixtureScale=1; static double ReadScale()=>fixtureScale; static double SystemScale()=>'))
p=src/'PlanBackdrop.cs'
t=p.read_text()
p.write_text((t[:t.index('            accelerated = RenderCapability')]+'''            accelerated = !fixtureSoftware;
            enabled = accelerated && !fixtureOpaque && !SystemParameters.HighContrast;
'''+t[t.index('            SidebarMaterial(enabled);'):]).replace('Action? refreshBackdrop;', 'bool fixtureOpaque,fixtureSoftware; Action? refreshBackdrop;'))
for name in ['Program.cs','SlideWindow.cs','TimerTransition.cs','Components/Layout.cs','Components/Navigation.cs','ImmersiveWindow.cs']:
    p=src/name
    p.write_text(p.read_text().replace('SystemParameters.ClientAreaAnimation','Planner.Components.Theme.fixtureMotion'))
