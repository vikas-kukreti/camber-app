using System;
using System.Globalization;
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
    readonly StackPanel inboxRows = new();
    readonly ScrollViewer inboxScroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    readonly TextBlock inboxCount = Text("", 14, Muted);
    bool inboxFolded = true;
    readonly TextBlock clock = Text("", 36, White, true);
    readonly TextBlock largeClock = Text("", 60, White, true);
    readonly Border elapsed = ElapsedBar();
    Dial? focusDial;
    readonly TextBlock status = Text("", 13, Muted);
    Window? overlay;
    bool needsDraw;
    bool plannerVisible => IsVisible && WindowState != WindowState.Minimized && overlay == null;
    JsonNode? state;
    JsonNode? session => state?["session"];
    DateTime? date;
    DateTime selected => date ?? DateTime.Today;
    DateTime lastDay = DateTime.Today;
    string day => selected.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
    static string Today => DateTime.Today.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
    static Brush Color(string hex) => (Brush)new BrushConverter().ConvertFromString(hex)!;
    static readonly bool Dark = Microsoft.Win32.Registry.GetValue(
        @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme", 1) is 0;
    static readonly Brush Paper = Color(Design.Canvas(Dark)), Ink = Color(Design.Ink(Dark)),
        Muted = Color(Design.Muted(Dark)), Surface = Color(Design.Surface(Dark)),
        Divider = Color(Design.Divider(Dark)), Danger = Color(Design.Danger(Dark)),
        Mint = Color(Design.Selection(Dark)), Forest = Color(Brand.Primary), Lime = Color(Brand.Highlight),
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
        var side = new DockPanel { Width = Design.SidebarWidth, Background = Surface };
        var footer = new StackPanel { Margin = new Thickness(16) };
        footer.Children.Add(SettingsButton());
        status.Margin = new Thickness(16, 0, 0, 4);
        footer.Children.Add(status);
        Docked(side, footer, Dock.Bottom);
        var brand = new DockPanel { Margin = new Thickness(20, 36, 12, 30) };
        Docked(brand, new Image { Source = Icon, Width = 32, Height = 32, Margin = new Thickness(0, 0, 9, 0) }, Dock.Left);
        brand.Children.Add(Text(Brand.Name, 21, Ink, true));
        Docked(side, brand, Dock.Top);
        Docked(side, InboxHeading(), Dock.Top);
        inboxRows.Margin = new Thickness(14, 0, 14, 0);
        inboxScroll.Content = inboxRows;
        side.Children.Add(inboxScroll);
        Docked(shell, side, Dock.Left);
        var workspace = new DockPanel();
        Docked(workspace, QuickEntry(), Dock.Bottom);
        Docked(workspace, notice, Dock.Bottom);
        clearNotice.Tick += (_, _) => DismissNotice();
        var content = new StackPanel { Margin = new Thickness(Design.DesktopGutter, 26, Design.DesktopGutter, 10), MaxWidth = Design.DesktopWidth };
        content.Children.Add(header);
        content.Children.Add(scene);
        content.Children.Add(rows);
        viewport.Content = content;
        workspace.Children.Add(viewport);
        shell.Children.Add(workspace);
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
        if (overlay != null) { largeClock.Text = label; if (focusDial != null) focusDial.Fraction = fraction; }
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
        overlay.Closed += (_, _) => { overlay = null; focusDial = null; TimerVisibility(); };
        overlay.Show(); TimerVisibility(); Appear(overlay);
    }
    FrameworkElement TimerCard(JsonNode s, bool expanded)
    {
        var stack = new StackPanel { VerticalAlignment = VerticalAlignment.Center, MaxWidth = expanded ? 540 : 850 };
        if (!expanded) stack.Children.Add(Text(Phase(s), 14, Lime, true));
        var task = Text(s["title"]!.ToString(), expanded ? 32 : 21, White, true);
        task.Margin = new Thickness(0, 4, expanded ? 0 : 130, 8);
        task.TextTrimming = TextTrimming.CharacterEllipsis;
        task.MaxHeight = expanded ? 132 : 62;
        stack.Children.Add(task);
        var line = new DockPanel { LastChildFill = !expanded };
        var display = expanded ? largeClock : clock;
        if (display.Parent is Panel old) old.Children.Remove(display);
        if (expanded)
        {
            task.TextAlignment = TextAlignment.Center;
            focusDial = new Dial(310, 8) { Margin = new Thickness(0, 22, 0, 26) };
            var face = new StackPanel { VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
            var phase = Text(Phase(s), 18, Lime, true);
            phase.TextAlignment = TextAlignment.Center;
            face.Children.Add(phase);
            display.TextAlignment = TextAlignment.Center;
            face.Children.Add(display);
            var length = Text($"{((long)s["end"]! - (long)s["start"]!) / 60000} min", 16, White);
            length.TextAlignment = TextAlignment.Center;
            face.Children.Add(length);
            focusDial.Children.Add(face);
            stack.Children.Add(focusDial);
            line.HorizontalAlignment = HorizontalAlignment.Center;
        }
        else { display.Margin = new Thickness(0, 0, 16, 0); Docked(line, display, Dock.Left); }
        bool running = s["pause"] == null;
        Docked(line, Btn(running ? "Pause" : "Resume", () => Control(running ? "pause" : "resume", s), Lime), Dock.Left);
        Docked(line, Btn((bool)s["resting"]! ? "Skip break" : "Stop", () => Control("stop", s), Color("#073B35"), White), Dock.Left);
        var back = Btn(expanded ? (object)Design.BackToPlan : Glyph("\uE740", White),
            () => { if (expanded) overlay?.Close(); else Expand(); }, Color("#073B35"), White);
        back.ToolTip = expanded ? Design.BackToPlan : Design.ExpandTimer;
        System.Windows.Automation.AutomationProperties.SetName(back, back.ToolTip.ToString());
        if (expanded)
        {
            back.HorizontalAlignment = HorizontalAlignment.Left;
            stack.Children.Insert(0, back);
        }
        else
        {
            back.Padding = new Thickness(8);
            back.HorizontalAlignment = HorizontalAlignment.Right;
            line.Children.Add(back);
        }
        stack.Children.Add(line);
        if (expanded)
        {
            var active = state!["tasks"]!.AsArray().OfType<JsonNode>().FirstOrDefault(t => t["id"]!.ToString() == s["task"]!.ToString());
            if (!(bool)s["resting"]! && active != null)
                stack.Children.Add(Btn(Design.FinishTask, () => Complete(active), Forest, White));
            return new ScrollViewer { Content = stack, Background = Forest, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        }
        if (elapsed.Parent is Border track) track.Child = null;
        stack.Children.Add(new Border
        {
            Child = elapsed, Background = Color("#4DFFFFFF"), CornerRadius = new CornerRadius(3),
            Margin = new Thickness(0, 11, 0, 4), Height = 5, Width = 200,
            HorizontalAlignment = HorizontalAlignment.Left
        });
        return Horizon(stack);
    }

    static Border ElapsedBar() => new()
    {
        Width = 0, CornerRadius = new CornerRadius(3), Background = Lime, HorizontalAlignment = HorizontalAlignment.Left
    };

    void Draw()
    {
        if (state == null) return;
        needsDraw = false;
        header.Children.Clear(); rows.Children.Clear();
        var heading = new DockPanel { Margin = new Thickness(0, 0, 0, 16) };
        var add = Btn("+  " + Design.AddTask, () => Editor(null), Forest, White);
        add.MinHeight = Design.DesktopTarget;
        add.VerticalAlignment = VerticalAlignment.Center;
        System.Windows.Automation.AutomationProperties.SetName(add, Design.AddTask);
        add.ToolTip = "New task (Ctrl+N)";
        Docked(heading, add, Dock.Right);
        var tasks = state["tasks"]!.AsArray().OfType<JsonNode>();
        DrawInbox(tasks.Where(t => t["day"]!.ToString() == "").ToList());
        var list = tasks.Where(t =>
        {
            var d = t["day"]!.ToString();
            return d == day || (selected == DateTime.Today && d != "" && string.CompareOrdinal(d, day) < 0 && !(bool)t["done"]!);
        }).ToList();
        heading.Children.Add(DateHeading()); header.Children.Add(heading);
        header.Children.Add(Week(selected, tasks));
        var open = list.Where(t => !(bool)t["done"]!).ToList();
        scene.Child = session != null ? TimerCard(session, false) : list.Count == 0 ? OpenDay() :
            Progress(list.Count, list.Count - open.Count, open.Sum(t => (int)t["minutes"]!));
        string Group(JsonNode t) => (bool)t["done"]! ? "Completed" :
            t["day"]!.ToString() != day ? "Overdue" : t["minute"] == null ? "Anytime" : "Schedule";
        var counts = list.GroupBy(Group).ToDictionary(g => g.Key, g => g.Count());
        string section = "";
        var groupRows = new StackPanel();
        foreach (var t in list)
        {
            bool done = (bool)t["done"]!;
            var d = t["day"]!.ToString();
            string group = Group(t);
            if (group != section)
            {
                section = group;
                if (done)
                {
                    var toggle = Btn($"Completed   {counts[group]}   {(folded ? "›" : "⌄")}", () => { folded = !folded; Draw(); }, Paper, Muted);
                    toggle.HorizontalAlignment = HorizontalAlignment.Left;
                    toggle.Padding = new Thickness(0, 6, 14, 6);
                    rows.Children.Add(toggle);
                }
                else rows.Children.Add(SectionLabel(section, counts[group]));
                groupRows = new StackPanel();
                if (!done || !folded) rows.Children.Add(new Border { Background = Surface,
                    CornerRadius = new CornerRadius(Design.CardRadius), Child = groupRows, Padding = new Thickness(8, 3, 8, 3) });
            }
            if (done && folded) continue;
            var row = new DockPanel();
            var check = Btn(new Border {
                BorderBrush = done ? Forest : Muted, Background = done ? Forest : Brushes.Transparent,
                BorderThickness = new Thickness(1.5), CornerRadius = new CornerRadius(11), Height = 22, Width = 22,
                Child = done ? Glyph("\uE73E", White) : null
            }, () => Complete(t), Brushes.Transparent);
            check.Padding = new Thickness(4);
            check.ToolTip = done ? "Reopen task" : "Complete task";
            System.Windows.Automation.AutomationProperties.SetName(check, (done ? "Reopen " : "Complete ") + t["title"]);
            Docked(row, check, Dock.Left);
            if (!done && session == null)
            {
                var play = Btn(Glyph("\uE768", Accent), () => Act("start", t));
                play.Padding = new Thickness(8);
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
            meta += $"{minutes} min";
            if (t["repeat"]!.ToString() != "none") meta += "   ·   " + RepeatName(t["repeat"]!.ToString());
            var body = new StackPanel();
            var title = Text(t["title"]!.ToString(), Design.TaskTitle, done ? Muted : Ink, true);
            if (done) title.TextDecorations = TextDecorations.Strikethrough;
            body.Children.Add(title);
            body.Children.Add(Text(meta, Design.Metadata, Muted));
            var edit = Btn(body, () => Editor(t), Brushes.Transparent);
            edit.Padding = new Thickness(6, 2, 6, 2);
            edit.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            System.Windows.Automation.AutomationProperties.SetName(edit, "Edit " + title.Text);
            row.Children.Add(edit);
            if (groupRows.Children.Count > 0) groupRows.Children.Add(new Border {
                Background = Divider, Height = 1, Margin = new Thickness(52, 0, 8, 0) });
            groupRows.Children.Add(new Border { Padding = new Thickness(2, 5, 2, 5), CornerRadius = new CornerRadius(13),
                Background = !done && session?["task"]?.ToString() == t["id"]!.ToString() ? Mint : Brushes.Transparent, Child = row });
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
            Content = new ScrollViewer { Content = body, Background = Paper, VerticalScrollBarVisibility = ScrollBarVisibility.Auto },
            MaxHeight = SystemParameters.WorkArea.Height * .92,
            Background = Paper,
            FontSize = 16
        };
    }
    static void Field(StackPanel body, string title, FrameworkElement input)
    {
        var label = Text(title, 14, Muted); label.Margin = new Thickness(0, 10, 0, 4);
        body.Children.Add(label); input.MinHeight = 32; body.Children.Add(input);
    }
    static readonly string[] RepeatRules = ["none", "daily", "weekdays", "weekly", "monthly", "yearly"];
    static string RepeatName(string rule) => rule == "none" ? "Doesn’t repeat" : char.ToUpperInvariant(rule[0]) + rule[1..];
    sealed record QuickDraft(string Title, int Minutes, string Repeat);

    void Editor(JsonNode? t, bool capture = false, QuickDraft? draft = null, Action? onSaved = null)
    {
        var body = new StackPanel(); var dialog = Sheet(t == null ? "New task" : "Edit task", body);
        var title = new TextBox { Text = t?["title"]?.ToString() ?? draft?.Title ?? "", Padding = new Thickness(5) };
        Field(body, "Task", title);
        var date = new DatePicker { SelectedDate = DateTime.TryParseExact(t?["day"]?.ToString() ?? (capture ? "" : day),
            "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var dt) ? dt : null };
        Field(body, "Date · leave empty for Inbox", date);
        var start = new TextBox { Text = t?["minute"] is { } m ? DateTime.Today.AddMinutes((int)m).ToString("HH:mm") : "" };
        Field(body, "Start · HH:mm or leave empty for Anytime", start);
        var duration = new TextBox { Text = t?["minutes"]?.ToString() ?? (draft?.Minutes ?? Design.DefaultMinutes).ToString() };
        Field(body, Design.FocusDuration + " (min)", duration);
        var presets = new System.Windows.Controls.Primitives.UniformGrid { Rows = 1 };
        foreach (int n in Design.Presets)
        {
            var chip = Btn($"{n}m", () => duration.Text = n.ToString());
            System.Windows.Automation.AutomationProperties.SetName(chip, $"{n} minutes");
            void Highlight()
            {
                bool selected = duration.Text == n.ToString();
                chip.Background = selected ? Forest : Surface;
                chip.Foreground = selected ? White : Ink;
            }
            duration.TextChanged += (_, _) => Highlight();
            Highlight();
            presets.Children.Add(chip);
        }
        body.Children.Add(presets);
        var repeat = new ComboBox { ItemsSource = RepeatRules.Select(rule => new { Value = rule, Label = RepeatName(rule) }),
            DisplayMemberPath = "Label", SelectedValuePath = "Value", SelectedValue = t?["repeat"]?.ToString() ?? draft?.Repeat ?? "none" };
        repeat.SelectionChanged += (_, _) => { if (repeat.SelectedIndex > 0) date.SelectedDate ??= selected; };
        start.TextChanged += (_, _) => { if (!string.IsNullOrWhiteSpace(start.Text)) date.SelectedDate ??= selected; };
        date.SelectedDateChanged += (_, _) =>
        {
            if (date.SelectedDate == null) { repeat.SelectedIndex = 0; start.Clear(); }
        };
        Field(body, "Repeat", repeat);
        var error = Text("", 14, Danger);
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
                day = date.SelectedDate?.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) ?? "",
                minute,
                minutes,
                repeat = repeat.SelectedValue ?? "none"
            };
            submitting = true;
            if (await Send(new { op = "save", task }))
            {
                dialog.Close();
                onSaved?.Invoke();
                if (task.day == "") inboxScroll.ScrollToTop();
                else if (task.day != day && task.day != t?["day"]?.ToString()) Destination(task.day);
            }
            submitting = false;
        }, Forest, White);
        var actions = new DockPanel { Margin = new Thickness(0, 14, 0, 0) };
        if (t != null) Docked(actions, Btn("Delete task", () =>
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
        var breaks = new[] { 0, 5, 10 };
        var rest = new ComboBox { ItemsSource = breaks.Select(n => new { Value = n, Label = n == 0 ? "No break" : $"{n} minutes" }),
            DisplayMemberPath = "Label", SelectedValuePath = "Value", SelectedValue = (int)state["rest"]! };
        Field(body, "Break after focus", rest);
        rest.SelectionChanged += async (_, _) =>
        {
            if (!rest.IsEnabled || rest.SelectedValue == null) return;
            rest.IsEnabled = false;
            if (!await Send(new { op = "rest", minutes = rest.SelectedValue }))
                rest.SelectedValue = (int)state["rest"]!;
            rest.IsEnabled = true;
        };
        var url = new TextBox { Text = state["url"]!.ToString() };
        var token = new PasswordBox();
        var sync = new StackPanel();
        Field(sync, url.Text == "" ? "Server URL" : "Server URL · clear to disconnect", url);
        Field(sync, "Pairing token", token);
        body.Children.Add(new Expander {
            Header = Text($"Sync devices   ·   {state["status"]}", 15, Ink, true),
            Content = sync, Margin = new Thickness(0, 18, 0, 18)
        });
        bool EditingSync() => url.Text != state["url"]!.ToString() || token.Password != "";
        var done = Btn("Done", async () =>
        {
            if (EditingSync() &&
                !await Send(new { op = "connect", url = url.Text, token = token.Password })) return;
            dialog.Close();
        }, Forest, White);
        void RefreshAction() => done.Content = EditingSync() ? "Save sync" : "Done";
        url.TextChanged += (_, _) => RefreshAction();
        token.PasswordChanged += (_, _) => RefreshAction();
        done.IsDefault = true;
        body.Children.Add(done);
        dialog.ShowDialog();
    }
}
