using System;
using System.IO;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading.Tasks;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Automation.Provider;
using System.Windows.Media;
using System.Windows.Interop;
using System.Windows.Controls;
using System.Windows.Input;
using static Planner.Components.Theme;

namespace Planner;
sealed partial class Agenda
{
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags,uint x,uint y,uint data,nuint extra);
    [DllImport("user32.dll")] static extern void keybd_event(byte key,byte scan,uint flags,nuint extra);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h,out Box r);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr SendMessageTimeout(IntPtr window, uint msg, IntPtr wparam, string section, uint flags, uint timeout, out IntPtr result);
    struct Box { public int x,y,r,b; public override string ToString()=>$"{x},{y} {r-x}x{b-y}"; }

    async Task CaptureImmersive()
    {
        if(Environment.GetEnvironmentVariable("GITHUB_ACTIONS")!="true") throw new InvalidOperationException();
        var prefix=Dark?"dark-":"light-";
        void Log(string s) => File.AppendAllText("evidence/checks.txt",$"{prefix} {DateTime.UtcNow:O}: {s}\n");
        int failed=0;
        void Check(bool passed,string s){Log((passed?"PASS ":"FAIL ")+s);if(!passed)failed++;}
        void CheckStatus(string expected)
        {
            var w=immersive!;
            var button=(Button)w.Content;
            var p=UIElementAutomationPeer.CreatePeerForElement(button)!;
            Check(p.GetName()==Design.ExitImmersive && p.GetItemStatus()==expected && p.GetPattern(PatternInterface.Invoke)!=null,
                $"UIA name={p.GetName()} status={p.GetItemStatus()} expected={expected}");
            if(hideTime)Check(w.Digits=="" && AutomationProperties.GetName(w.NumberBlock)=="" && !w.NumberBlock.IsVisible,"Hidden digits have no name, value or rendered pixels");
        }
        async Task Scale(int percent,string name)
        {
            var w=immersive!;
            var hwnd=Hwnd(w);
            var oldSession=state!.ToJsonString();
            var oldSize=w.RenderSize;
            Microsoft.Win32.Registry.SetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Accessibility","TextScaleFactor",percent);
            await Task.Run(()=>SendMessageTimeout((IntPtr)0xffff,0x1a,IntPtr.Zero,"Accessibility",2,400,out _));
            await Task.Delay(500);
            w.UpdateLayout();
            var width=w.ActualWidth-2*Design.ImmersiveInset;
            var height=w.ActualHeight-2*Design.ImmersiveInset;
            var title=Math.Min(Design.TimerTitle*percent/100d,Math.Min(width*.06,height*.08));
            var font=Design.TimerDigits*2*percent/100d;
            bool Near(double a,double b)=>Math.Abs(a-b)<.01;
            Check(w==immersive && w.RenderSize==oldSize && hwnd==Hwnd(w) && w.IsActive && oldSession==state!.ToJsonString(),
                $"{percent}% retained HWND, bounds, session and activation");
            Check(Near(w.TitleBlock.FontSize,title) && Near(w.TitleBlock.LineHeight,Math.Ceiling(title*1.32)) &&
                Near(w.TitleBlock.MaxHeight,3*Math.Ceiling(title*1.32)) && Near(w.NumberBlock.FontSize,font) &&
                Near(w.ClockBox.Width,Math.Min(width*.7,font*4.5)) && Near(w.ClockBox.Height,Math.Min(height*.36,font*1.33)),
                $"Live {percent}% topic={w.TitleBlock.FontSize} line={w.TitleBlock.LineHeight} clock={w.NumberBlock.FontSize} slot={w.ClockBox.Width}x{w.ClockBox.Height}");
            Snap(name);
        }
        IntPtr Hwnd(Window w)=>new WindowInteropHelper(w).Handle;
        Box Bounds(Window w){GetWindowRect(Hwnd(w),out var box);return box;}
        var monitor=System.Windows.Forms.Screen.FromHandle(Hwnd(this)).Bounds;
        Log($"Monitor {monitor}, working area {System.Windows.Forms.Screen.FromHandle(Hwnd(this)).WorkingArea}, motion {SystemParameters.ClientAreaAnimation}");
        void Snap(string name)
        {
            using var bmp=new System.Drawing.Bitmap(monitor.Width,monitor.Height);
            using(var g=System.Drawing.Graphics.FromImage(bmp))
                g.CopyFromScreen(monitor.Location,System.Drawing.Point.Empty,bmp.Size);
            bmp.Save($"evidence/{prefix}{name}.png",System.Drawing.Imaging.ImageFormat.Png);
            if(immersive is {} w)
            {
                var b=Bounds(w);
                var g=w.Group.TransformToAncestor(w).TransformBounds(new Rect(w.Group.RenderSize));
                var exit=(Button)w.Content;
                Log($"{name} HWND {b} group {g} active {w.IsActive} focused {exit.IsKeyboardFocused}, status {AutomationProperties.GetItemStatus(exit)}");
                Check(g.X>=23.99 && g.Y>=23.99 && g.Right<=w.ActualWidth-23.99 && g.Bottom<=w.ActualHeight-23.99 && w.IsActive,"Group safe "+name);
                Check(exit.ActualWidth==w.ActualWidth && exit.ActualHeight==w.ActualHeight,"Full exit target");
                if(name=="center" || name=="large" || name=="hidden")Check(Math.Abs(g.X+g.Width/2-w.ActualWidth/2)<.1 && Math.Abs(g.Y+g.Height/2-w.ActualHeight/2)<.1,"Measured center");
                Check(b.x==monitor.X && b.y==monitor.Y && b.r==monitor.Right && b.b==monitor.Bottom,"Full native bounds "+name);
            }
        }
        static IEnumerable<T> Desc<T>(DependencyObject root) where T: DependencyObject
        {
            if(root is T c)yield return c;
            for(int i=0;i<VisualTreeHelper.GetChildrenCount(root);i++)
                foreach(var child in Desc<T>(VisualTreeHelper.GetChild(root,i)))yield return child;
        }
        Button Find(DependencyObject w,string name)=>Desc<Button>(w).Single(b=>AutomationProperties.GetName(b)==name);
        void Click(Button b){b.Focus();b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));}
        void Esc(){keybd_event(27,0,0,0);keybd_event(27,0,2,0);}
        async Task Menu(string caption, bool save=false)
        {
            var more=Find(timerRow,"Timer options");
            Click(more);
            await Task.Delay(230);
            if(save)Snap("menu");
            var item=more.ContextMenu!.Items.OfType<MenuItem>().Single(i=>i.Header.ToString()==caption);
            item.Click += (_,_)=>Log($"MENU CLICK {caption}");
            ((IInvokeProvider)new MenuItemAutomationPeer(item).GetPattern(PatternInterface.Invoke)!).Invoke();
            await Task.Delay(720);
            Log($"Entered {caption}, active {IsActive}, foreground {GetForegroundWindow()}, planner {Hwnd(this)}, immersive {immersive?.IsActive}");
            if(caption==Design.ImmersiveMode && immersive==null)
            {
                Check(false,"Unable to enter from menu");
                EnterImmersive(session!,more);
                await Task.Delay(350);
            }
        }
        Activate();
        await Task.Delay(300);
        var saved=Call(new {op="save",task=new {title="Write the project brief",repeat="none",day=Today,minutes=25}});
        var task=saved["tasks"]!.AsArray().Last()!;
        var running=Call(new {op="start",target=task["id"],version=task["version"],today=Today});
        running["session"]!["preparing"]=false;
        running["session"]!["start"]=DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()-200000;
        running["session"]!["end"]=DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()+1300000;
        Accept(running);
        void Change(Action<JsonNode> edit)
        {
            var next=state!.DeepClone();
            next["serial"]=(long)next["serial"]!+1;
            edit(next["session"]!);
            Accept(next);
        }
        captureTitle.Text="Keep this draft";
        await Task.Delay(350);
        var bounds=Bounds(this);
        var snapshot=state!.ToJsonString();
        Snap("before");
        await Menu(Design.ImmersiveMode,true);
        Snap("center");
        var w=immersive!;
        var exit=(Button)w.Content;
        var peer=new ButtonAutomationPeer(exit);
        Check(peer.GetName()==Design.ExitImmersive && exit.IsKeyboardFocused && peer.GetPattern(PatternInterface.Invoke)!=null,"Accessible exit button");
        var first=w.Digits;
        var startGroup=w.Group.TranslatePoint(new Point(w.Group.ActualWidth/2,w.Group.ActualHeight/2),w);
        await Task.Delay(1150);
        var nowGroup=w.Group.TranslatePoint(new Point(w.Group.ActualWidth/2,w.Group.ActualHeight/2),w);
        Snap("tick");
        Check(first!=w.Digits && w.Digits==clockDigits.Text && Math.Abs(startGroup.X-nowGroup.X)<.1 && Math.Abs(startGroup.Y-nowGroup.Y)<.1,"Live tick agrees with compact and center is stationary");
        Esc();
        await Task.Delay(350);
        Check(immersive==null && IsActive && Bounds(this).Equals(bounds) && snapshot==state.ToJsonString() && captureTitle.Text=="Keep this draft" && Find(timerRow,"Timer options").IsKeyboardFocused,"Escape restored compact placement, draft, focus and unchanged session");
        Snap("restored");
        Click(expandTimer!);
        await Task.Delay(450);
        var expanded=overlay!;
        var expandedBounds=Bounds(expanded);
        var eye=Find(expanded,Design.ImmersiveMode);
        Check(eye.ToolTip?.ToString()==Design.ImmersiveMode,"Named eye");
        Snap("expanded");
        Click(eye);
        await Task.Delay(320);
        w=immersive!;
        Snap("expanded-center");
        Change(s=>s["pause"]=DateTimeOffset.UtcNow.ToUnixTimeMilliseconds());
        var pause=w.Digits;
        {
            await Scale(225,"live-225");
            var center=w.Group.TranslatePoint(default,w);
            await Task.Delay(TimeSpan.FromSeconds(55));
            Snap("minute-before");
            Check(w.Group.TranslatePoint(default,w)==center,"Clock did not move early");
            await Task.Delay(TimeSpan.FromSeconds(5));
            Snap("minute-after");
            var after=w.Group.TranslatePoint(default,w);
            Check(after.X<center.X && after.Y<center.Y && pause==w.Digits,"Paused clock moved at 60 seconds without a tick");
            await Scale(100,"live-100");
            Check(w.Group.TranslatePoint(default,w).X<center.X && pause==w.Digits,"Type reversal preserved first shifted position and paused clock");
            w.TestMove(0,false);
            await Task.Delay(200);
        }
        w.TestMove(1,true);
        await Task.Delay(120);
        Snap("moving");
        await Task.Delay(250);
        Snap("position1");
        for(int i=2;i<=9;i++) {
            w.TestMove(i,false);
            await Task.Delay(95);
            Snap("position"+i);
        }
        Check(pause==w.Digits && w.Digits==largeClock!.Text,"Paused time stable across all positions");
        Change(s=>s["end"]=(long)s["pause"]!+3600000L);
        await Task.Delay(130);
        Snap("hour");
        var hourGroup=w.Group.TranslatePoint(default,w);
        Change(s=>s["end"]=(long)s["pause"]!+3599000L);
        await Task.Delay(120);
        Snap("below-hour");
        Check(w.Digits=="59:59" && w.Group.TranslatePoint(default,w)==hourGroup,"Stable hour transition");
        SetCursorPos(14,35);
        mouse_event(2,0,0,0,0);
        mouse_event(4,0,0,0,0);
        await Task.Delay(320);
        Check(immersive==null && expanded==overlay && Bounds(expanded).Equals(expandedBounds) && Find(expanded,Design.ImmersiveMode).IsKeyboardFocused,"Corner click returned to same expanded HWND, restored eye after remote pause");
        Snap("expanded-return");
        expanded.Close();
        await Task.Delay(390);
        await Menu("Hide time");
        await Menu(Design.ImmersiveMode);
        await Task.Delay(480);
        Snap("hidden");
        Check(hideTime && immersive!.Digits=="" && !AutomationProperties.GetItemStatus((Button)immersive.Content).Contains("remaining"),"Private clock omitted");
        CheckStatus("Write the project brief, Paused");
        await Scale(225,"hidden-live-225");
        CheckStatus("Write the project brief, Paused");
        await Scale(100,"hidden-live-100");
        ((IInvokeProvider)new ButtonAutomationPeer((Button)immersive!.Content).GetPattern(PatternInterface.Invoke)!).Invoke();
        await Task.Delay(300);
        Check(immersive==null && hideTime && clockDigits.Text=="","Accessible exit preserves privacy");
        await Menu("Show time");
        Change(s=>{s["task"]="";s["title"]="Stopwatch";s["countUp"]=true;s["end"]=0L;s["start"]=(long)s["pause"]!-3601000;});
        WindowState=WindowState.Maximized;
        await Task.Delay(350);
        var maximized=Bounds(this);
        await Menu(Design.ImmersiveMode);
        Snap("free");
        Check(immersive!.Topic=="Focus" && immersive.Digits=="1:00:01","Free count up over hour");
        Change(s=>{s["id"]=s["id"]+"-rest";s["countUp"]=false;s["resting"]=true;s["end"]=(long)s["pause"]!+180000;});
        await Task.Delay(240);
        Snap("break");
        Check(immersive?.Topic=="Break","Automatic break");
        CheckStatus("Break paused, 3 minutes remaining");
        Change(s=>{s["pause"]=null;s["end"]=DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()+180000;});
        CheckStatus("Break, 3 minutes remaining");
        await Task.Delay(200);
        Snap("break-running");
        ToggleTime();
        CheckStatus("Break");
        await Task.Delay(200);
        Snap("hidden-break");
        Change(s=>{s["pause"]=(long)s["end"]!-180000;});
        CheckStatus("Break paused");
        await Task.Delay(200);
        Snap("hidden-break-paused");
        ToggleTime();
        CheckStatus("Break paused, 3 minutes remaining");
        Change(s=>{s["resting"]=false;s["task"]=task["id"]!.ToString();s["title"]="Break";});
        CheckStatus("Break, Paused, 3 minutes remaining");
        Change(s=>s["id"]="new-timer");
        await Task.Delay(300);
        Check(immersive==null && WindowState==WindowState.Maximized && Bounds(this).Equals(maximized),"Replacement dismissed and restored maximized bounds");
        Change(s=>{s["resting"]=false;s["task"]=task["id"]!.ToString();s["title"]="Finalize the quarterly financial report and presentation for the review meeting with regional partners and stakeholders";s["end"]=(long)s["pause"]!+36541000;});
        await Task.Delay(250);
        await Menu(Design.ImmersiveMode);
        Snap("long-100");
        await Scale(225,"large");
        w=immersive!;
        w.TestMove(2,false);
        await Task.Delay(140);
        Snap("large-shifted");
        w.Width=480;w.Height=320;
        await Task.Delay(120);
        var narrow=w.Group.TransformToAncestor(w).TransformBounds(new Rect(w.Group.RenderSize));
        Check(narrow.X>=23.99 && narrow.Y>=23.99 && narrow.Right<=w.ActualWidth-23.99 && narrow.Bottom<=w.ActualHeight-23.99 && w.ActualWidth==480,"Resize: 480x320 at 225%, measured bounds "+narrow);
        var frame=new System.Windows.Media.Imaging.RenderTargetBitmap(720,480,144,144,PixelFormats.Pbgra32);
        frame.Render(w);
        var png=new System.Windows.Media.Imaging.PngBitmapEncoder();
        png.Frames.Add(System.Windows.Media.Imaging.BitmapFrame.Create(frame));
        using(var output=File.Create($"evidence/{prefix}narrow-150pct.png"))png.Save(output);
        w.Width=monitor.Width;w.Height=monitor.Height;
        await Task.Delay(180);
        Snap("large-restored");
        await Scale(100,"long-restored-100");
        var other=new Window{Title="Other window",Height=240,Width=340};
        other.Show();
        await Task.Delay(340);
        Check(immersive==null && other.IsActive,"Background dismissed without stealing focus");
        other.Close();
        Activate();
        await Task.Delay(300);
        await Menu(Design.ImmersiveMode);
        var ending=state.DeepClone();
        ending["serial"]=(long)ending["serial"]!+1;
        ending["session"]=null;
        Accept(ending);
        await Task.Delay(230);
        Check(immersive==null && captureTitle.Text=="Keep this draft","Session end restored plan");
        if(failed>0)throw new Exception($"{failed} assertions failed");
    }
}
