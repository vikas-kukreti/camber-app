from pathlib import Path
p=Path("clients/windows/Program.cs")
src=Path("../integration-042/clients/windows")
import shutil
for pat in ('*.cs','*.xaml','*.csproj','Components/*.cs','tests/*.cs'):
    for source in src.glob(pat):
        shutil.copyfile(source, p.parent/source.relative_to(src))
theme=p.parent/'Components/Theme.cs'
theme_source=theme.read_text()
theme.write_text(theme_source[:theme_source.index("    static bool SystemDark()")] +
    '    static bool SystemDark() => Environment.GetEnvironmentVariable("MODE") == "dark";\n' +
    theme_source[theme_source.index("    internal static bool Dark"):])
s=(src/p.name).read_text().replace("ThemeMode = ThemeMode.System","ThemeMode = Dark ? ThemeMode.Dark : ThemeMode.Light")
s=s[:s.index("            var thread = new Thread")] + '''
            try { await CaptureImmersive(); }
            catch (Exception e) { File.AppendAllText("evidence/checks.txt",e.ToString()); Environment.Exit(1); }
            Environment.Exit(0);
        }
''' + s[s.index("        Loaded += (_, _) =>"):]
s=s.replace('        if (immersive != null || session?', '''        File.AppendAllText("evidence/checks.txt",$"EnterImmersive ownerActive={Window.GetWindow(opener)?.IsActive}, enabled={opener.IsEnabled}, old={shown["id"]}, now={session?["id"]}\\\\n");
        if (immersive != null || session?''')
s=s.replace('        window.Present();','''        window.Activated += (_, _) => File.AppendAllText("evidence/checks.txt","Activated\\\\n");
        window.Deactivated += (_, _) => File.AppendAllText("evidence/checks.txt","Deactivated\\\\n");
        window.Closed += (_, _) => File.AppendAllText("evidence/checks.txt","Closed\\\\n");
        window.Present();
        File.AppendAllText("evidence/checks.txt",$"Shown active={window.IsActive}\\\\n");''')
s=s.replace('"app.focuscore.planner");','"app.focuscore.planner"+(Dark?"D":"L"));')
p.write_text(s.replace('\\\\n','\\n'))
p=Path("clients/windows/ImmersiveWindow.cs")
s=(src/p.name).read_text().replace('    void Position(bool animate)','''    internal Viewbox Group => group;
    internal string Digits => digits.Text;
    internal string Topic => topic.Text;
    internal TextBlock TitleBlock => topic;
    internal TextBlock NumberBlock => digits;
    internal Grid ClockBox => clock;
    internal void TestMove(int index,bool animated) { step=index; Position(animated); }
    void Position(bool animate)''')
s=s.replace('            if (!IsActive)', '''            System.IO.File.AppendAllText("evidence/checks.txt",$"Loaded active={IsActive}\\\\n");
            if (!IsActive)''')
s=s.replace('        SetThreadExecutionState(Continuous | DisplayRequired);','''        System.IO.File.AppendAllText("evidence/checks.txt",$"Display acquired: previous {SetThreadExecutionState(Continuous | DisplayRequired):x}\\\\n");''')
s=s.replace('            SetThreadExecutionState(Continuous);','''            System.IO.File.AppendAllText("evidence/checks.txt",$"Display released: previous {SetThreadExecutionState(Continuous):x}\\\\n");''')
p.write_text(s.replace('\\\\n','\\n'))
