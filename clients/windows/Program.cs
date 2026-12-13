using System;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using Forms = System.Windows.Forms;

namespace Planner;

static class Program
{
    [STAThread]
    static void Main()
    {
        using var owner = new Mutex(true, "Local\\app.focuscore.planner", out bool first);
        if (!first) return;
        var app = new Application();
        app.Run(new Agenda());
    }
}

sealed class Agenda : Window
{
    [DllImport("planner_engine.dll", CallingConvention = CallingConvention.Cdecl)]
    static extern IntPtr day_call([MarshalAs(UnmanagedType.LPUTF8Str)] string input);
    [DllImport("planner_engine.dll", CallingConvention = CallingConvention.Cdecl)]
    static extern void day_free(IntPtr output);

    static JsonNode Call(object input)
    {
        var ptr = day_call(JsonSerializer.Serialize(input));
        try { return JsonNode.Parse(Marshal.PtrToStringUTF8(ptr)!)!; }
        finally { day_free(ptr); }
    }

    readonly Forms.NotifyIcon tray = new()
    {
        Icon = new System.Drawing.Icon(typeof(Agenda), "App.ico"),
        Text = Brand.Name,
        Visible = true
    };
    readonly DispatcherTimer tick = new() { Interval = TimeSpan.FromSeconds(1) };
    readonly StackPanel rows = new();
    readonly StackPanel header = new();
    readonly StackPanel nav = new();
    readonly TextBlock clock = Text("", 36, White, true);
    readonly TextBlock largeClock = Text("", 84, White, true);
    readonly TextBlock status = Text("", 13, Muted);
    Window? overlay;
    JsonNode? state;
    JsonNode? session => state?["session"];
    string page = "Today";
    DateTime plan = DateTime.Today;
    DateTime lastDay = DateTime.Today;
    string day => page == "Inbox" ? "" : (page == "Today" ? DateTime.Today : plan).ToString("yyyy-MM-dd");
    static string Today => DateTime.Today.ToString("yyyy-MM-dd");
    static Brush Color(string hex) => (Brush)new BrushConverter().ConvertFromString(hex)!;
    static readonly Brush Paper = Color(Brand.Paper), Ink = Color("#162F29"), Muted = Color("#586D65"),
        Mint = Color("#DDEEE5"), Forest = Color(Brand.Primary), Lime = Color(Brand.Highlight), White = Brushes.White;
    static TextBlock Text(string label, double size = 15, Brush? color = null, bool strong = false) => new()
    {
        Text = label,
        Foreground = color ?? Ink,
        FontSize = size,
        TextWrapping = TextWrapping.Wrap,
        VerticalAlignment = VerticalAlignment.Center,
        FontWeight = strong ? FontWeights.SemiBold : FontWeights.Normal
    };

    static Button Btn(string label, Action action, Brush? fill = null, Brush? fg = null)
    {
        var button = new Button
        {
            Content = label,
            Foreground = fg ?? Forest,
            Background = fill ?? Mint,
            BorderThickness = new Thickness(0),
            Margin = new Thickness(3),
            Cursor = Cursors.Hand,
            MinHeight = 38,
            MinWidth = 38,
            Padding = new Thickness(14, 7, 14, 7),
            FontSize = 14,
            FontWeight = FontWeights.SemiBold
        };
        button.Resources.Add(typeof(Border), new Style(typeof(Border))
        {
            Setters = { new Setter(Border.CornerRadiusProperty, new CornerRadius(18)) }
        });
        button.Click += (_, _) => action();
        return button;
    }
    static Border Card(UIElement child, Brush? fill = null) => new()
    {
        Child = child,
        Background = fill ?? White,
        CornerRadius = new CornerRadius(16),
        Padding = new Thickness(14, 10, 14, 10),
        Margin = new Thickness(0, 3, 0, 3)
    };
    static void Docked(DockPanel row, UIElement view, Dock side)
    {
        DockPanel.SetDock(view, side); row.Children.Add(view);
    }
    static void Appear(UIElement view) => view.BeginAnimation(OpacityProperty,
        new DoubleAnimation(0.25, 1, TimeSpan.FromMilliseconds(280)));

    public Agenda()
    {
        Title = Brand.Name; Width = 930; Height = 750; MinWidth = 740; MinHeight = 510;
        Icon = System.Windows.Interop.Imaging.CreateBitmapSourceFromHIcon(tray.Icon!.Handle,
            Int32Rect.Empty, System.Windows.Media.Imaging.BitmapSizeOptions.FromEmptyOptions());
        Background = Paper; FontFamily = new FontFamily("Segoe UI Variable Text, Segoe UI");
        var shell = new DockPanel();
        var side = new DockPanel { Width = 202, Background = White };
        var footer = new StackPanel { Margin = new Thickness(16) };
        footer.Children.Add(status);
        footer.Children.Add(Btn("Settings", Settings, White));
        Docked(side, footer, Dock.Bottom);
        var brand = new DockPanel { Margin = new Thickness(20, 36, 12, 30) };
        Docked(brand, new Image { Source = Icon, Width = 32, Height = 32, Margin = new Thickness(0, 0, 9, 0) }, Dock.Left);
        brand.Children.Add(Text(Brand.Name, 21, Forest, true));
        Docked(side, brand, Dock.Top);
        nav.Margin = new Thickness(14, 0, 14, 0); side.Children.Add(nav);
        Docked(shell, side, Dock.Left);
        var content = new DockPanel { Margin = new Thickness(32, 28, 32, 18), MaxWidth = 850 };
        Docked(content, header, Dock.Top);
        content.Children.Add(new ScrollViewer { Content = rows, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        shell.Children.Add(content);
        Content = shell;
        tray.ContextMenuStrip = new Forms.ContextMenuStrip();
        tray.ContextMenuStrip.Items.Add("Open plan", null, (_, _) => Restore());
        tray.ContextMenuStrip.Items.Add("Pause / Resume", null, (_, _) =>
        {
            if (session is { } s) Control(s["pause"] == null ? "pause" : "resume", s);
        });
        tray.ContextMenuStrip.Items.Add("Quit", null, (_, _) => { tray.Dispose(); Application.Current.Shutdown(); });
        tray.MouseClick += (_, e) => { if (e.Button == Forms.MouseButtons.Left) Restore(); };
        Closing += (_, e) => { if (tray.Visible) { e.Cancel = true; Hide(); } };
        IsVisibleChanged += (_, _) => TimerVisibility();
        Activated += (_, _) => {
            if (lastDay != DateTime.Today) { lastDay = DateTime.Today; Draw(); }
        };
        StateChanged += (_, _) => TimerVisibility();
        tick.Tick += (_, _) => UpdateClock();
        var file = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "app.focuscore.planner");
        Directory.CreateDirectory(file);
        Loaded += async (_, _) =>
        {
            var first = await Task.Run(() => Call(new { op = "open", path = Path.Combine(file, "plan.json") }));
            if (!Accept(first)) return;
            var thread = new Thread(() =>
            {
                var serial = (long)first["serial"]!;
                while (true)
                {
                    var update = Call(new { op = "wait", serial });
                    Dispatcher.InvokeAsync(() => Accept(update));
                    if (update["serial"] == null) break;
                    serial = (long)update["serial"]!;
                }
            })
            { IsBackground = true };
            thread.Start();
        };
    }
    void Restore() { Show(); WindowState = WindowState.Normal; Activate(); }
    async Task<bool> Send(object input) => Accept(await Task.Run(() => Call(input)));
    void Control(string op, JsonNode s) => _ = Send(new { op, target = s["id"] });
    void Act(string op, JsonNode t) => _ = Send(new { op, target = t["id"], version = t["version"], today = Today });

    bool Accept(JsonNode next)
    {
        if (next["error"] is { } error) { MessageBox.Show(error.ToString(), Title); return false; }
        if (state != null && (long)state["serial"]! >= (long)next["serial"]!) return true;
        var previous = session;
        state = next;
        var change = previous?["id"]?.ToString() != session?["id"]?.ToString();
        var issue = next["issue"]!.ToString();
        status.Text = issue == "" ? next["status"]!.ToString() : issue;
        if (change)
        {
            var label = session == null ? Brand.Name : Phase(session) + " · " + session["title"];
            tray.Text = label[..Math.Min(62, label.Length)];
            if (session != null || (previous != null && previous["pause"] == null && Remaining(previous) < 1200))
            {
                tray.ShowBalloonTip(3000, session == null ? "Session complete" : Phase(session),
                    (session ?? previous)!["title"]!.ToString(), Forms.ToolTipIcon.Info);
            }
            if (session == null) overlay?.Close();
        }
        Draw();
        if (change) Appear(header);
        if (overlay != null && session != null) { overlay.Content = null; overlay.Content = TimerCard(session, true); }
        TimerVisibility();
        return true;
    }
    static string Phase(JsonNode s) => s["pause"] != null ? "Paused" : (bool)s["resting"]! ? "Break" : "Focusing";
    long Remaining(JsonNode s) => (long)s["end"]! - (s["pause"]?.GetValue<long>() ??
        DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() + (long)state!["offset"]!);
    void TimerVisibility()
    {
        tick.IsEnabled = session != null && session["pause"] == null && ((IsVisible && WindowState != WindowState.Minimized) || overlay != null);
        UpdateClock();
    }
    void UpdateClock()
    {
        if (session == null) return;
        long seconds = Math.Max(0, (Remaining(session) + 999) / 1000);
        largeClock.Text = clock.Text = $"{seconds / 60:00}:{seconds % 60:00}";
    }
    void Expand()
    {
        if (session == null || overlay != null) return;
        overlay = new Window
        {
            WindowStyle = WindowStyle.None,
            WindowState = WindowState.Maximized,
            Background = Forest,
            Topmost = true,
            Content = TimerCard(session, true)
        };
        overlay.KeyDown += (_, e) => { if (e.Key == Key.Escape) overlay?.Close(); };
        overlay.Closed += (_, _) => { overlay = null; TimerVisibility(); };
        overlay.Show(); Appear(overlay);
    }
    Border TimerCard(JsonNode s, bool expanded)
    {
        var stack = new StackPanel { VerticalAlignment = VerticalAlignment.Center, MaxWidth = expanded ? 540 : 850 };
        stack.Children.Add(Text(Phase(s), 14, Lime, true));
        stack.Children.Add(Text(s["title"]!.ToString(), expanded ? 32 : 19, White, true));
        var line = new DockPanel();
        var display = expanded ? largeClock : clock;
        if (display.Parent is Panel old) old.Children.Remove(display);
        if (expanded) stack.Children.Add(display);
        Docked(line, Btn(expanded ? "Back to plan" : "Expand", () => { if (expanded) overlay?.Close(); else Expand(); }, Forest, White), Dock.Right);
        Docked(line, Btn((bool)s["resting"]! ? "Skip" : "Stop", () => Control("stop", s), Forest, White), Dock.Right);
        bool running = s["pause"] == null;
        Docked(line, Btn(running ? "Pause" : "Resume", () => Control(running ? "pause" : "resume", s), Lime), Dock.Right);
        if (!expanded) line.Children.Add(display);
        stack.Children.Add(line);
        return Card(stack, Forest);
    }

    void Draw()
    {
        if (state == null) return;
        nav.Children.Clear(); header.Children.Clear(); rows.Children.Clear();
        foreach (var p in new[] { "Today", "Plan", "Inbox" })
            nav.Children.Add(Btn(p, () => { page = p; Draw(); }, p == page ? Mint : White));
        var heading = new DockPanel { Margin = new Thickness(0, 0, 0, 16) };
        Docked(heading, Btn("+  Add task", () => Editor(null), Forest, White), Dock.Right);
        if (page == "Plan")
        {
            var picker = new DatePicker { SelectedDate = plan, VerticalAlignment = VerticalAlignment.Center, FontSize = 16 };
            picker.SelectedDateChanged += (_, _) => { plan = picker.SelectedDate ?? DateTime.Today; Draw(); };
            Docked(heading, picker, Dock.Right);
        }
        var list = state["tasks"]!.AsArray().OfType<JsonNode>().Where(t =>
        {
            var d = t["day"]!.ToString();
            return d == day || (page == "Today" && d != "" && string.CompareOrdinal(d, day) < 0 && !(bool)t["done"]!);
        }).ToList();
        var titles = new StackPanel();
        titles.Children.Add(Text(page, 31, Ink, true));
        var prefix = page == "Today" ? DateTime.Today.ToString("dddd, MMM d") + "   ·   " : "";
        titles.Children.Add(Text(prefix + list.Where(t => !(bool)t["done"]!).Sum(t => (int)t["minutes"]!) + " min planned", 14, Muted));
        heading.Children.Add(titles); header.Children.Add(heading);
        if (session != null) header.Children.Add(TimerCard(session, false));
        string section = "";
        foreach (var t in list)
        {
            bool done = (bool)t["done"]!;
            var d = t["day"]!.ToString();
            string group = done ? "Completed" : d == "" ? "Unscheduled" : d != day ? "Overdue" : t["minute"] == null ? "Anytime" : "Schedule";
            if (group != section)
            {
                section = group;
                var label = Text(section, 14, Muted, true); label.Margin = new Thickness(0, 20, 0, 6); rows.Children.Add(label);
            }
            var row = new DockPanel();
            var check = new CheckBox { IsChecked = done, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(4, 0, 14, 0), ToolTip = "Complete task" };
            check.Click += (_, _) => Act("done", t);
            Docked(row, check, Dock.Left);
            if (!done && session == null) Docked(row, Btn("▶  Start", () => Act("start", t)), Dock.Right);
            int minutes = (int)t["minutes"]!;
            var meta = d != day ? d + "   ·   " : "";
            if (t["minute"] is { } slot)
            {
                var start = DateTime.Today.AddMinutes((int)slot);
                meta += $"{start:HH:mm}–{start.AddMinutes(minutes):HH:mm}   ·   ";
            }
            meta += $"{minutes}m";
            if (t["repeat"]!.ToString() != "none") meta += "   ·   " + t["repeat"];
            var body = new StackPanel { Cursor = Cursors.Hand, Background = Brushes.Transparent };
            body.Children.Add(Text(t["title"]!.ToString(), 17, done ? Muted : Ink, true));
            body.Children.Add(Text(meta, 13, Muted));
            body.MouseLeftButtonUp += (_, _) => Editor(t);
            row.Children.Add(body); rows.Children.Add(Card(row));
        }
        if (list.Count == 0) rows.Children.Add(Card(Text("Nothing planned. Add a task for a time slot or keep it flexible.", 16, Muted)));
    }

    Window Sheet(string title, StackPanel body)
    {
        body.Margin = new Thickness(24);
        return new Window
        {
            Owner = this,
            Title = title,
            Width = 410,
            SizeToContent = SizeToContent.Height,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Content = body,
            Background = Paper,
            FontSize = 16
        };
    }
    static void Field(StackPanel body, string title, FrameworkElement input)
    {
        var label = Text(title, 14, Muted); label.Margin = new Thickness(0, 10, 0, 4);
        body.Children.Add(label); input.MinHeight = 32; body.Children.Add(input);
    }
    void Editor(JsonNode? t)
    {
        var body = new StackPanel(); var dialog = Sheet(t == null ? "New task" : "Edit task", body);
        var title = new TextBox { Text = t?["title"]?.ToString() ?? "", Padding = new Thickness(5) };
        Field(body, "Task", title);
        var date = new DatePicker { SelectedDate = DateTime.TryParse(t?["day"]?.ToString() ?? day, out var dt) ? dt : null };
        Field(body, "Date · leave empty for Inbox", date);
        var start = new TextBox { Text = t?["minute"] is { } m ? DateTime.Today.AddMinutes((int)m).ToString("HH:mm") : "" };
        Field(body, "Start · HH:mm or leave empty for Anytime", start);
        var duration = new TextBox { Text = t?["minutes"]?.ToString() ?? "25" };
        Field(body, "Focus minutes", duration);
        var repeat = new ComboBox { ItemsSource = new[] { "none", "daily", "weekdays", "weekly", "monthly", "yearly" }, SelectedItem = t?["repeat"]?.ToString() ?? "none" };
        Field(body, "Repeat", repeat);
        var save = Btn("Save", async () =>
        {
            int? minute = null;
            if (start.Text.Trim() != "")
            {
                if (!TimeOnly.TryParse(start.Text, out var time)) { start.Focus(); return; }
                minute = time.Hour * 60 + time.Minute;
            }
            if (!int.TryParse(duration.Text, out var minutes) || minutes < 1 || minutes > 1440) { duration.Focus(); return; }
            var task = new
            {
                id = t?["id"]?.ToString() ?? "",
                version = t?["version"]?.ToString() ?? "",
                title = title.Text,
                day = date.SelectedDate?.ToString("yyyy-MM-dd") ?? "",
                minute,
                minutes,
                repeat = repeat.SelectedItem
            };
            if (await Send(new { op = "save", task })) dialog.Close();
        }, Forest, White);
        save.IsDefault = true; body.Children.Add(save);
        if (t != null) body.Children.Add(Btn("Delete task", () => { Act("delete", t); dialog.Close(); }, Paper));
        dialog.Loaded += (_, _) => title.Focus(); dialog.ShowDialog();
    }
    void Settings()
    {
        if (state == null) return;
        var body = new StackPanel(); var dialog = Sheet("Settings", body);
        var rest = new ComboBox { ItemsSource = new[] { 0, 5, 10 }, SelectedItem = (int)state["rest"]! };
        Field(body, "Break minutes · 0 skips the break", rest);
        var url = new TextBox { Text = state["url"]!.ToString() };
        var token = new PasswordBox();
        Field(body, "Server URL · clear to disconnect", url); Field(body, "Pairing token", token);
        body.Children.Add(Btn("Save", async () =>
        {
            if ((url.Text != state["url"]!.ToString() || token.Password != "") &&
               !await Send(new { op = "connect", url = url.Text, token = token.Password })) return;
            if (await Send(new { op = "rest", minutes = rest.SelectedItem })) dialog.Close();
        }, Forest, White));
        dialog.ShowDialog();
    }
}
