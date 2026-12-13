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
        using (var owner = new Mutex(true, "Local\\app.focuscore.planner", out bool first))
        {
            if (!first) return;
            // WPF marks the code equivalent of XAML's ThemeMode="System" experimental.
#pragma warning disable WPF0001
            var app = new Application { ThemeMode = ThemeMode.System };
#pragma warning restore WPF0001
            app.Resources.MergedDictionaries.Add(new ResourceDictionary { Source = new Uri("pack://application:,,,/Controls.xaml") });
            app.Run(new Agenda());
        }
        Updates.InstallOnExit();
    }
}

sealed partial class Agenda : Window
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
    readonly Border elapsed = ElapsedBar(), largeElapsed = ElapsedBar();
    readonly TextBlock status = Text("", 13, Muted);
    Window? overlay;
    bool needsDraw;
    bool plannerVisible => IsVisible && WindowState != WindowState.Minimized && overlay == null;
    JsonNode? state;
    JsonNode? session => state?["session"];
    string page = "Today";
    DateTime plan = DateTime.Today;
    DateTime lastDay = DateTime.Today;
    string day => page == "Inbox" ? "" : (page == "Today" ? DateTime.Today : plan).ToString("yyyy-MM-dd");
    static string Today => DateTime.Today.ToString("yyyy-MM-dd");
    static Brush Color(string hex) => (Brush)new BrushConverter().ConvertFromString(hex)!;
    static readonly bool Dark = Microsoft.Win32.Registry.GetValue(
        @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme", 1) is 0;
    static readonly Brush Paper = Color(Dark ? "#101614" : Brand.Paper), Ink = Color(Dark ? "#F3F5ED" : "#162F29"),
        Muted = Color(Dark ? "#ABBFB6" : "#586D65"), Surface = Color(Dark ? "#1D2824" : "#FFFFFF"),
        Mint = Color(Dark ? "#244439" : "#DDEEE5"), Forest = Color(Brand.Primary), Lime = Color(Brand.Highlight),
        White = Brushes.White, Accent = Dark ? Lime : Forest;
    static TextBlock Text(string label, double size = 15, Brush? color = null, bool strong = false) => new()
    {
        Text = label,
        Foreground = color ?? Ink,
        FontSize = size,
        TextWrapping = TextWrapping.Wrap,
        VerticalAlignment = VerticalAlignment.Center,
        FontWeight = strong ? FontWeights.SemiBold : FontWeights.Normal
    };

    static Button Btn(object label, Action? action, Brush? fill = null, Brush? fg = null)
    {
        var button = new Button
        {
            Content = label,
            Style = (Style)Application.Current.FindResource("Action"),
            Foreground = fg ?? (fill == Lime ? Forest : Accent),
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
        if (action != null) button.Click += (_, _) => action();
        return button;
    }
    static Border Card(UIElement child, Brush? fill = null) => new()
    {
        Child = child,
        Background = fill ?? Surface,
        CornerRadius = new CornerRadius(16),
        Padding = new Thickness(14, 10, 14, 10),
        Margin = new Thickness(0, 3, 0, 3)
    };
    static void Docked(DockPanel row, UIElement view, Dock side)
    {
        DockPanel.SetDock(view, side); row.Children.Add(view);
    }
    static void Appear(UIElement view)
    {
        if (!SystemParameters.ClientAreaAnimation) return;
        var time = TimeSpan.FromMilliseconds(180);
        var lift = new TranslateTransform();
        view.RenderTransform = lift;
        lift.BeginAnimation(TranslateTransform.YProperty, new DoubleAnimation(5, 0, time) { FillBehavior = FillBehavior.Stop });
        view.BeginAnimation(OpacityProperty, new DoubleAnimation(0.55, 1, time) { FillBehavior = FillBehavior.Stop });
    }

    public Agenda()
    {
        Title = Brand.Name; Width = 930; Height = 750; MinWidth = 740; MinHeight = 510;
        Icon = System.Windows.Interop.Imaging.CreateBitmapSourceFromHIcon(tray.Icon!.Handle,
            Int32Rect.Empty, System.Windows.Media.Imaging.BitmapSizeOptions.FromEmptyOptions());
        Background = Paper; FontFamily = new FontFamily("Segoe UI Variable Text, Segoe UI");
        var shell = new DockPanel();
        var side = new DockPanel { Width = 194, Background = Surface };
        var footer = new StackPanel { Margin = new Thickness(16) };
        footer.Children.Add(NavButton("\uE713", "Settings", Settings, false));
        status.Margin = new Thickness(16, 0, 0, 4);
        footer.Children.Add(status);
        Docked(side, footer, Dock.Bottom);
        var brand = new DockPanel { Margin = new Thickness(20, 36, 12, 30) };
        Docked(brand, new Image { Source = Icon, Width = 32, Height = 32, Margin = new Thickness(0, 0, 9, 0) }, Dock.Left);
        brand.Children.Add(Text(Brand.Name, 21, Ink, true));
        Docked(side, brand, Dock.Top);
        nav.Margin = new Thickness(14, 0, 14, 0); side.Children.Add(nav);
        Docked(shell, side, Dock.Left);
        var content = new StackPanel { Margin = new Thickness(32, 28, 32, 28), MaxWidth = 790 };
        content.Children.Add(header);
        content.Children.Add(scene);
        content.Children.Add(QuickEntry());
        content.Children.Add(rows);
        viewport.Content = content;
        shell.Children.Add(viewport);
        Content = shell;
        PreviewKeyDown += (_, e) =>
        {
            if (state == null || Keyboard.Modifiers != ModifierKeys.Control) return;
            if (e.Key == Key.N) Editor(null);
            else if (e.Key == Key.K) { input.Focus(); input.SelectAll(); }
            else if (e.Key == Key.OemComma) Settings();
            else return;
            e.Handled = true;
        };
        tray.ContextMenuStrip = new Forms.ContextMenuStrip();
        tray.ContextMenuStrip.Items.Add("Open plan", null, (_, _) => Restore());
        if (Updates.Installed)
            tray.ContextMenuStrip.Items.Add("Check for updates", null, async (_, _) =>
            {
                if (await Updates.Check() is { } message) NotifyUpdate(message);
            });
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
            _ = Updates.Schedule(NotifyUpdate);
        };
    }
    void NotifyUpdate(string message) => tray.ShowBalloonTip(5000, Brand.Name, message, Forms.ToolTipIcon.Info);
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
        // Tray updates shouldn't create controls that no one can see.
        needsDraw = true;
        if (overlay != null && session != null) { overlay.Content = null; overlay.Content = TimerCard(session, true); }
        TimerVisibility();
        if (change && plannerVisible) { Appear(scene); if (!input.IsKeyboardFocused) viewport.ScrollToTop(); }
        return true;
    }
    static string Phase(JsonNode s) => s["pause"] != null ? "Paused" : (bool)s["resting"]! ? "Break" : "Focusing";
    long Remaining(JsonNode s) => (long)s["end"]! - (s["pause"]?.GetValue<long>() ??
        DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() + (long)state!["offset"]!);
    void TimerVisibility()
    {
        if (needsDraw && plannerVisible) Draw();
        tick.IsEnabled = session != null && session["pause"] == null && (plannerVisible || overlay != null);
        UpdateClock();
    }
    void UpdateClock()
    {
        if (session == null) return;
        var remaining = Remaining(session);
        var duration = (long)session["end"]! - (long)session["start"]!;
        long seconds = Math.Max(0, (remaining + 999) / 1000);
        var label = $"{seconds / 60:00}:{seconds % 60:00}";
        var fraction = Math.Clamp(1 - (double)remaining / Math.Max(1, duration), 0, 1);
        if (overlay != null) { largeClock.Text = label; largeElapsed.Width = 320 * fraction; }
        else { clock.Text = label; elapsed.Width = 200 * fraction; }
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
        overlay.Show(); TimerVisibility(); Appear(overlay);
    }
    FrameworkElement TimerCard(JsonNode s, bool expanded)
    {
        var stack = new StackPanel { VerticalAlignment = VerticalAlignment.Center, MaxWidth = expanded ? 540 : 850 };
        stack.Children.Add(Text(Phase(s), 14, Lime, true));
        var task = Text(s["title"]!.ToString(), expanded ? 32 : 21, White, true);
        task.Margin = new Thickness(0, 4, expanded ? 0 : 130, 8);
        task.TextTrimming = TextTrimming.CharacterEllipsis;
        task.MaxHeight = expanded ? 132 : 62;
        stack.Children.Add(task);
        var line = new DockPanel();
        var display = expanded ? largeClock : clock;
        if (display.Parent is Panel old) old.Children.Remove(display);
        if (expanded) stack.Children.Add(display);
        else { display.Margin = new Thickness(0, 0, 16, 0); Docked(line, display, Dock.Left); }
        bool running = s["pause"] == null;
        Docked(line, Btn(running ? "Pause" : "Resume", () => Control(running ? "pause" : "resume", s), Lime), Dock.Left);
        Docked(line, Btn((bool)s["resting"]! ? "Skip break" : "Stop", () => Control("stop", s), Color("#073B35"), White), Dock.Left);
        var back = Btn(expanded ? "Back to plan" : "Expand", () => { if (expanded) overlay?.Close(); else Expand(); }, Color("#073B35"), White);
        back.HorizontalAlignment = HorizontalAlignment.Right;
        line.Children.Add(back);
        stack.Children.Add(line);
        var progress = expanded ? largeElapsed : elapsed;
        if (progress.Parent is Border track) track.Child = null;
        stack.Children.Add(new Border
        {
            Child = progress, Background = Color("#4DFFFFFF"), CornerRadius = new CornerRadius(3),
            Margin = new Thickness(0, 11, 0, 4), Height = 5, Width = expanded ? 320 : 200,
            HorizontalAlignment = HorizontalAlignment.Left
        });
        return expanded ? Card(stack, Forest) : Horizon(stack);
    }

    static Border ElapsedBar() => new()
    {
        Width = 0, CornerRadius = new CornerRadius(3), Background = Lime, HorizontalAlignment = HorizontalAlignment.Left
    };

    void Draw()
    {
        if (state == null) return;
        needsDraw = false;
        nav.Children.Clear(); header.Children.Clear(); rows.Children.Clear();
        foreach (var (p, glyph) in new[] { ("Today", "\uE706"), ("Plan", "\uE787"), ("Inbox", "\uE715") })
            nav.Children.Add(NavButton(glyph, p, () => Navigate(p, DateTime.Today), p == page));
        var heading = new DockPanel { Margin = new Thickness(0, 0, 0, 16) };
        var add = Btn("+  Add task", () => Editor(null), Forest, White);
        add.ToolTip = "New task (Ctrl+N)";
        Docked(heading, add, Dock.Right);
        if (page == "Plan")
        {
            var picker = new DatePicker { SelectedDate = plan, VerticalAlignment = VerticalAlignment.Center, FontSize = 16 };
            picker.SelectedDateChanged += (_, _) => Navigate("Plan", picker.SelectedDate ?? DateTime.Today);
            Docked(heading, picker, Dock.Right);
        }
        var tasks = state["tasks"]!.AsArray().OfType<JsonNode>();
        var list = tasks.Where(t =>
        {
            var d = t["day"]!.ToString();
            return d == day || (page == "Today" && d != "" && string.CompareOrdinal(d, day) < 0 && !(bool)t["done"]!);
        }).ToList();
        var titles = new StackPanel();
        titles.Children.Add(Text(page, 31, Ink, true));
        var selected = page == "Today" ? DateTime.Today : plan;
        titles.Children.Add(Text(page == "Inbox" ? "Tasks without a date" : selected.ToString("dddd, MMMM d"), 14, Muted));
        heading.Children.Add(titles); header.Children.Add(heading);
        if (page != "Inbox") header.Children.Add(Week(selected, tasks));
        var open = list.Where(t => !(bool)t["done"]!).ToList();
        scene.Child = session != null ? TimerCard(session, false) : Overview(open.FirstOrDefault(), list.Count != 0);
        if (list.Count == 0) { Shortcuts(); return; }
        rows.Children.Add(Progress(list.Count, list.Count - open.Count, open.Sum(t => (int)t["minutes"]!)));
        string section = "";
        foreach (var t in list)
        {
            bool done = (bool)t["done"]!;
            var d = t["day"]!.ToString();
            string group = done ? "Completed" : d == "" ? "Unscheduled" : d != day ? "Overdue" : t["minute"] == null ? "Anytime" : "Schedule";
            if (group != section)
            {
                section = group;
                if (done)
                {
                    var toggle = Btn(folded ? "Completed   ›" : "Completed   ⌄", () => { folded = !folded; Draw(); }, Paper, Muted);
                    toggle.HorizontalAlignment = HorizontalAlignment.Left;
                    toggle.Padding = new Thickness(0, 6, 14, 6);
                    rows.Children.Add(toggle);
                }
                else rows.Children.Add(SectionLabel(section));
            }
            if (done && folded) continue;
            var row = new DockPanel();
            var check = new CheckBox { IsChecked = done, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(4, 0, 14, 0), ToolTip = "Complete task" };
            System.Windows.Automation.AutomationProperties.SetName(check, (done ? "Reopen " : "Complete ") + t["title"]);
            check.Click += (_, _) => { check.IsChecked = done; Act("done", t); };
            Docked(row, check, Dock.Left);
            if (!done && session == null)
            {
                var play = Btn(Glyph("\uE768", Accent), () => Act("start", t));
                play.ToolTip = "Start " + t["title"];
                System.Windows.Automation.AutomationProperties.SetName(play, play.ToolTip.ToString());
                Docked(row, play, Dock.Right);
            }
            int minutes = (int)t["minutes"]!;
            var meta = d != day ? d + "   ·   " : "";
            if (t["minute"] is { } slot)
            {
                var start = DateTime.Today.AddMinutes((int)slot);
                meta += $"{start:HH:mm}–{start.AddMinutes(minutes):HH:mm}   ·   ";
            }
            meta += $"{minutes}m";
            if (t["repeat"]!.ToString() != "none") meta += "   ·   " + t["repeat"];
            var body = new StackPanel();
            var title = Text(t["title"]!.ToString(), 16, done ? Muted : Ink, true);
            if (done) title.TextDecorations = TextDecorations.Strikethrough;
            body.Children.Add(title);
            body.Children.Add(Text(meta, 13, Muted));
            var edit = Btn(body, () => Editor(t), Brushes.Transparent);
            edit.Padding = new Thickness(6, 2, 6, 2);
            edit.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            System.Windows.Automation.AutomationProperties.SetName(edit, "Edit " + title.Text);
            row.Children.Add(edit);
            rows.Children.Add(Card(row, !done && session?["task"]?.ToString() == t["id"]!.ToString() ? Mint : Surface));
        }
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
    void Editor(JsonNode? t, bool scheduled = false, bool routine = false)
    {
        var body = new StackPanel(); var dialog = Sheet(t == null ? "New task" : "Edit task", body);
        var title = new TextBox { Text = t?["title"]?.ToString() ?? "", Padding = new Thickness(5) };
        Field(body, "Task", title);
        var date = new DatePicker { SelectedDate = DateTime.TryParse(t?["day"]?.ToString() ?? day, out var dt) ? dt : null };
        if (scheduled || routine) date.SelectedDate ??= DateTime.Today;
        Field(body, "Date · leave empty for Inbox", date);
        var start = new TextBox { Text = t?["minute"] is { } m ? DateTime.Today.AddMinutes((int)m).ToString("HH:mm") : scheduled ? "09:00" : "" };
        Field(body, "Start · HH:mm or leave empty for Anytime", start);
        var duration = new TextBox { Text = t?["minutes"]?.ToString() ?? "25" };
        Field(body, "Focus minutes", duration);
        var presets = new System.Windows.Controls.Primitives.UniformGrid { Rows = 1 };
        foreach (int n in new[] { 15, 25, 45, 60 }) presets.Children.Add(Btn($"{n}m", () => duration.Text = n.ToString()));
        body.Children.Add(presets);
        var repeat = new ComboBox { ItemsSource = new[] { "none", "daily", "weekdays", "weekly", "monthly", "yearly" }, SelectedItem = t?["repeat"]?.ToString() ?? (routine ? "daily" : "none") };
        Field(body, "Repeat", repeat);
        var error = Text("", 14, Color(Dark ? "#FFB7A9" : "#A23425"));
        body.Children.Add(error);
        bool submitting = false;
        var save = Btn("Save", async () =>
        {
            if (submitting) return;
            if (string.IsNullOrWhiteSpace(title.Text)) { error.Text = "Enter a task name."; title.Focus(); return; }
            int? minute = null;
            if (start.Text.Trim() != "")
            {
                if (!TimeOnly.TryParse(start.Text, out var time)) { error.Text = "Enter a start time like 09:30."; start.Focus(); return; }
                minute = time.Hour * 60 + time.Minute;
            }
            if (date.SelectedDate == null && (minute.HasValue || repeat.SelectedIndex > 0))
            { error.Text = "Choose a date for a time slot or a repeating task."; date.Focus(); return; }
            if (!int.TryParse(duration.Text, out var minutes) || minutes < 1 || minutes > 1440) { error.Text = "Enter 1 to 1,440 minutes."; duration.Focus(); return; }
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
            submitting = true;
            if (await Send(new { op = "save", task })) dialog.Close();
            submitting = false;
        }, Forest, White);
        var actions = new DockPanel { Margin = new Thickness(0, 14, 0, 0) };
        if (t != null) Docked(actions, Btn("Delete", () =>
        {
            if (MessageBox.Show(dialog, "Delete this task?", Brand.Name, MessageBoxButton.YesNo, MessageBoxImage.Question) != MessageBoxResult.Yes) return;
            Act("delete", t); dialog.Close();
        }, Paper, error.Foreground), Dock.Left);
        var cancel = Btn("Cancel", dialog.Close, Paper);
        cancel.IsCancel = true;
        Docked(actions, cancel, Dock.Left);
        save.IsDefault = true;
        actions.Children.Add(save);
        body.Children.Add(actions);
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
