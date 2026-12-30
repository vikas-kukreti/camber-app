using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net.NetworkInformation;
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
    readonly DispatcherTimer midnight = new();
    Action<JsonNode, string>? updateTrayClock;
    readonly StackPanel rows = new();
    readonly StackPanel header = new();
    bool inboxFolded = true;
    readonly TextBlock clock = Text("", 21);
    readonly System.Windows.Documents.Run clockDigits = new();
    Button? expandTimer;
    TextBlock? largeClock;
    readonly Border player = new();
    ScaleTransform? focusProgress, miniProgress;
    Action? refreshSettings;
    SlideWindow? settingsPage;
    SlideWindow? overlay;
    string? expandedNext;
    bool needsDraw;
    bool plannerVisible => IsVisible && WindowState != WindowState.Minimized &&
        (overlay == null || overlay.Previewing) && (settingsPage == null || settingsPage.Previewing);
    JsonNode? state;
    JsonNode? session => state?["session"];
    DateTime lastDay = DateTime.Today;
    string day => selected.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
    static string Today => DateTime.Today.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
    // Update shared brushes in place so an open editor keeps its draft and focus.
    static bool SystemDark() => Microsoft.Win32.Registry.GetValue(
        @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme", 1) is 0;
    static bool dark = SystemDark();
    static readonly List<(SolidColorBrush brush, Func<bool, string> role)> palette = new();
    static SolidColorBrush Swatch(Func<bool, string> role, double opacity = 1)
    {
        var brush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(role(dark))) { Opacity = opacity };
        palette.Add((brush, role));
        return brush;
    }
    static readonly SolidColorBrush Paper = Swatch(Design.Canvas), Ink = Swatch(Design.Ink),
        Muted = Swatch(Design.Muted), CalendarMuted = Swatch(Design.CalendarMuted), Surface = Swatch(Design.Surface),
        Edge = Swatch(Design.Edge), Danger = Swatch(Design.Danger),
        TaskDetail = Swatch(Design.TaskDetail), TaskField = Swatch(Design.TaskField),
        TaskPlay = Swatch(Design.TaskPlay), TaskPlayInk = Swatch(Design.TaskPlayInk),
        Secondary = Swatch(Design.Selection), ActionFill = Swatch(Design.ActionFill),
        White = Brushes.White, Accent = Swatch(Design.FocusSignal),
        Paused = Swatch(Design.PauseSignal), Resting = Swatch(Design.BreakSignal),
        FocusField = Swatch(Design.FocusField), PauseField = Swatch(Design.PauseField), BreakField = Swatch(Design.BreakField);
    static readonly SolidColorBrush FeaturedField = Swatch(Design.FeaturedField),
        FeaturedInk = Swatch(Design.FeaturedInk), FeaturedDetail = Swatch(Design.FeaturedDetail),
        FeaturedSignal = Swatch(Design.FeaturedSignal), FeaturedPlayInk = Swatch(Design.FeaturedPlayInk);
    // Separate brushes keep the input, glyphs and focus ring fully opaque.
    static readonly SolidColorBrush CaptureFill = Swatch(Design.Surface), CaptureEdge = Swatch(Design.Edge);
    // The selected break preset can scroll directly behind Back in narrow windows.
    static readonly SolidColorBrush BackFill = Swatch(Design.Canvas, .84);
    void ApplyAppearance()
    {
        refreshBackdrop?.Invoke();
        var next = SystemDark();
        if (dark == next) return;
        dark = next;
        foreach (var (brush, role) in palette) brush.Color = (Color)ColorConverter.ConvertFromString(role(dark));
        UpdateSessionColors(animate: false);
        LoadDesk();
    }
    void PreferencesChanged(object? sender, Microsoft.Win32.UserPreferenceChangedEventArgs args) =>
        Dispatcher.InvokeAsync(ApplyAppearance);
    static readonly FontFamily Body = new(new Uri("pack://application:,,,/"), "./font/#Google Sans, Segoe UI");
    static TextBlock Text(string label, double size = 15, Brush? color = null) => new()
    {
        Text = label,
        Foreground = color ?? Ink,
        FontSize = size,
        TextWrapping = TextWrapping.Wrap,
        VerticalAlignment = VerticalAlignment.Center,
        FontFamily = Body,
        FontWeight = FontWeights.Normal
    };

    static Button Btn(object label, Action? action, Brush? fill = null, Brush? fg = null)
    {
        var button = new Button
        {
            Content = label,
            Style = (Style)Application.Current.FindResource("Action"),
            Foreground = fg ?? Ink,
            Background = fill ?? Secondary,
            BorderBrush = Edge,
            BorderThickness = new Thickness(fill == null || fill == Secondary || fill == Surface ? 1 : 0),
            Cursor = Cursors.Hand,
            MinHeight = Design.DesktopTarget,
            MinWidth = Design.DesktopTarget,
            Padding = new Thickness(14, 7, 14, 7),
            FontSize = 14,
            FontFamily = Body,
            FontWeight = FontWeights.Normal
        };
        if (action != null) button.Click += (_, _) => action();
        return button;
    }
    static void Docked(DockPanel row, UIElement view, Dock side)
    {
        DockPanel.SetDock(view, side); row.Children.Add(view);
    }

    // DockPanel requires trailing actions first. Lay out controls in reading
    // order instead, so Tab and UI Automation follow the visible sequence.
    static Grid ReadingRow(UIElement stretch, params UIElement?[] items)
    {
        var grid = new Grid();
        foreach (var item in items)
        {
            if (item == null) continue;
            Grid.SetColumn(item, grid.ColumnDefinitions.Count);
            grid.ColumnDefinitions.Add(item == stretch ? new ColumnDefinition() : new ColumnDefinition { Width = GridLength.Auto });
            grid.Children.Add(item);
        }
        return grid;
    }

    static Grid ReadingColumn(UIElement stretch, params UIElement[] items)
    {
        var grid = new Grid();
        foreach (var item in items)
        {
            Grid.SetRow(item, grid.RowDefinitions.Count);
            grid.RowDefinitions.Add(item == stretch ? new RowDefinition() : new RowDefinition { Height = GridLength.Auto });
            grid.Children.Add(item);
        }
        return grid;
    }
    static void Appear(UIElement view)
    {
        if (!SystemParameters.ClientAreaAnimation) return;
        var time = TimeSpan.FromMilliseconds(Design.ArrivalMs);
        view.BeginAnimation(OpacityProperty, new DoubleAnimation(0.55, 1, time) { FillBehavior = FillBehavior.Stop });
    }

    public Agenda()
    {
        LoadDesk();
        Title = Brand.Name; MinWidth = 580; MinHeight = 480;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        Width = Math.Min(740, SystemParameters.WorkArea.Width);
        Height = Math.Min(660, SystemParameters.WorkArea.Height - 24);
        UseLayoutRounding = true;
        System.Windows.Documents.Typography.SetNumeralAlignment(this, FontNumeralAlignment.Tabular);
        Icon = System.Windows.Interop.Imaging.CreateBitmapSourceFromHIcon(tray.Icon!.Handle,
            Int32Rect.Empty, System.Windows.Media.Imaging.BitmapSizeOptions.FromEmptyOptions());
        Background = Paper; FontFamily = Body;
        clearNotice.Tick += (_, _) => DismissNotice();
        var content = new StackPanel { Margin = new Thickness(0, 0, 0, 10) };
        content.Children.Add(calendarPanel);
        content.Children.Add(scene);
        content.Children.Add(rows);
        viewport.Content = content;
        viewport.SizeChanged += (_, _) => CenterScene();
        header.SizeChanged += (_, _) => CenterScene();
        var shell = Workspace(content);
        var opening = new StackPanel { VerticalAlignment = VerticalAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Center, MaxWidth = 480 };
        Content = opening;
        PreviewMouseDown += (_, e) =>
        {
            if (e.ChangedButton != MouseButton.XButton1 || !navigation.CanGoBack || state?["breakPrompt"] != null) return;
            Back();
            e.Handled = true;
        };
        PreviewKeyDown += (_, e) =>
        {
            if (state == null || state["breakPrompt"] != null) return;
            if (e.Key == Key.Escape && Keyboard.Modifiers == ModifierKeys.None && dismissDaySummary != null)
            {
                dismissDaySummary();
                e.Handled = true;
                return;
            }
            if (navigation.CanGoBack &&
                (e.Key is Key.Escape or Key.BrowserBack && Keyboard.Modifiers == ModifierKeys.None ||
                 e.SystemKey == Key.Left && Keyboard.Modifiers == ModifierKeys.Alt))
            {
                if (!e.IsRepeat) Back();
                e.Handled = true;
                return;
            }
            if (Keyboard.Modifiers == (ModifierKeys.Control | ModifierKeys.Shift))
            {
                if (e.Key == Key.M)
                {
                    if (page != Page.Upcoming) Navigate(Page.Upcoming);
                    toggleMonth?.Invoke();
                    viewport.ScrollToTop();
                }
                else if (e.Key == Key.P && session == null) StartPomodoro();
                else return;
            }
            else if (Keyboard.Modifiers != ModifierKeys.Control) return;
            else if (e.Key == Key.N) Editor(null, capture: inboxOpen);
            else if (e.Key == Key.K)
            {
                if (page == Page.Progress && session != null) SessionEntry();
                else
                {
                    if (page == Page.Progress) Navigate(Page.Today);
                    captureTitle.Focus();
                }
            }
            else if (e.Key == Key.F) FindTask();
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
        var phase = new Forms.ToolStripLabel { AccessibleRole = Forms.AccessibleRole.StaticText };
        tray.ContextMenuStrip.Items.Add(phase);
        JsonNode? menuSession = null;
        bool StillCurrent() => menuSession != null && menuSession["id"]!.ToString() == session?["id"]?.ToString();
        var toggle = tray.ContextMenuStrip.Items.Add(Design.PauseTimer, null, (_, _) =>
        {
            if (StillCurrent() && menuSession is { } s) Control(s["pause"] == null ? "pause" : "resume", s);
        });
        var finish = tray.ContextMenuStrip.Items.Add(Design.FinishTask, null, (_, _) =>
        {
            if (StillCurrent() && menuSession is { } s && !(bool)s["resting"]!) FinishTask(s);
        });
        var stop = tray.ContextMenuStrip.Items.Add(Design.EndSession, null, (_, _) =>
        {
            if (StillCurrent() && menuSession is { } s) Control("stop", s);
        });
        void ShowTrayTime(JsonNode s, string label)
        {
            menuSession = s;
            phase.Text = hideTime ? Phase(s) : $"{Phase(s)} · {label}";
            toggle.Text = s["pause"] == null ? Design.PauseTimer : Design.ResumeTimer;
        }
        tray.ContextMenuStrip.Opening += (_, _) =>
        {
            var s = menuSession = session;
            phase.Visible = toggle.Visible = stop.Visible = s != null;
            var hasTask = s != null && SessionTask(s) != null;
            finish.Visible = hasTask;
            if (s == null) return;
            ShowTrayTime(s, ClockText(ClockValue(s)));
            stop.Text = (bool)s["resting"]! ? Design.SkipBreak : hasTask ? EndAndKeepOpen : Design.EndSession;
        };
        tray.ContextMenuStrip.Opened += (_, _) =>
        {
            updateTrayClock = ShowTrayTime;
            TimerVisibility();
        };
        tray.ContextMenuStrip.Closed += (_, _) =>
        {
            updateTrayClock = null;
            TimerVisibility();
        };
        tray.ContextMenuStrip.Items.Add("Quit", null, (_, _) =>
        {
            if (adding) return;
            if (drafts.Count != 0)
            {
                Restore();
                if (!Confirm(this, "Discard unsaved tasks?", "Quick entry drafts will be lost.", "Quit", Design.KeepEditing, true)) return;
            }
            tray.Dispose();
            Application.Current.Shutdown();
        });
        tray.MouseClick += (_, e) => { if (e.Button == Forms.MouseButtons.Left) Restore(); };
        tray.BalloonTipClicked += (_, _) => OpenNotification();
        Closing += (_, e) => { if (tray.Visible) { e.Cancel = true; Hide(); } };
        IsVisibleChanged += (_, _) => TimerVisibility();
        Activated += (_, _) => { ApplyAppearance(); TimerVisibility(); };
        StateChanged += (_, _) => TimerVisibility();
        tick.Tick += (_, _) =>
        {
            if (plannerVisible && lastDay != DateTime.Today) TimerVisibility();
            else UpdateClock();
        };
        midnight.Tick += (_, _) => TimerVisibility();
        reminder.Tick += (_, _) => ScheduleReminder();
        Microsoft.Win32.SystemEvents.PowerModeChanged += PowerChanged;
        Closed += (_, _) => Microsoft.Win32.SystemEvents.PowerModeChanged -= PowerChanged;
        NetworkChange.NetworkAvailabilityChanged += NetworkChanged;
        Closed += (_, _) => NetworkChange.NetworkAvailabilityChanged -= NetworkChanged;
        Microsoft.Win32.SystemEvents.TimeChanged += ClockChanged;
        Microsoft.Win32.SystemEvents.UserPreferenceChanged += PreferencesChanged;
        Closed += (_, _) => Microsoft.Win32.SystemEvents.UserPreferenceChanged -= PreferencesChanged;
        Closed += (_, _) => Microsoft.Win32.SystemEvents.TimeChanged -= ClockChanged;
        var file = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "app.focuscore.planner");
        async void OpenPlan()
        {
            opening.Children.Clear();
            opening.Children.Add(Text(Design.OpeningPlan, 16, Muted));
            var first = await Task.Run(() =>
            {
                try
                {
                    Directory.CreateDirectory(file);
                    return Call(new { op = "open", path = Path.Combine(file, "plan.json") });
                }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException)
                {
                    return new JsonObject { ["error"] = e.Message };
                }
            });
            if (first["error"] is { } issue)
            {
                opening.Children.Clear();
                var title = Text(Design.OpenFailed, Design.SummaryTitle);
                var detail = Text(issue.ToString(), 15, Muted);
                title.TextAlignment = detail.TextAlignment = TextAlignment.Center;
                detail.Margin = new Thickness(0, 8, 0, 0);
                opening.Children.Add(title);
                opening.Children.Add(detail);
                var retry = Btn(Design.Retry, OpenPlan, ActionFill, White);
                retry.HorizontalAlignment = HorizontalAlignment.Center;
                System.Windows.Automation.AutomationProperties.SetHelpText(retry, detail.Text);
                retry.Margin = new Thickness(0, 12, 0, 0);
                opening.Children.Add(retry);
                retry.Focus();
                return;
            }
            Content = shell;
            Accept(first);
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
        }
        Loaded += (_, _) =>
        {
            if (Content == opening && opening.Children.Count == 0) OpenPlan();
        };
    }
    void NotifyUpdate(string message) => Notify(Brand.Name, message);
    void Restore() { Show(); WindowState = WindowState.Normal; Activate(); }
    async Task<bool> Send(object input) => Accept(await Task.Run(() => Call(input)));
    void RecheckSync()
    {
        if (state?["url"]?.ToString() is { Length: > 0 })
            _ = Send(new { op = "recheckSync" });
    }
    void NetworkChanged(object? sender, NetworkAvailabilityEventArgs args)
    {
        if (args.IsAvailable) Dispatcher.InvokeAsync(RecheckSync);
    }
    async void Control(string op, JsonNode s)
    {
        if (await Send(new { op, target = s["id"] }) && op == "stop" && session == null && !(bool)s["resting"]!)
            ShowNotice(s["task"]!.ToString() != "" ? Design.SessionEnded :
                FocusPlan.CountingUp(s) ? "Stopwatch ended. Time saved." : Design.FreeEnded);
    }
    // The session's parent is the plan snapshot that built this control.
    // Looking up the task on the latest state could finish a newer edit.
    static JsonNode? SessionTask(JsonNode s, bool includeRetained = false)
    {
        var id = s["task"]!.ToString();
        if (id == "" || (bool)s["resting"]! &&
            (!includeRetained || FocusPlan.Remaining(s) > 0 || (bool?)s["keepOpen"] != true)) return null;
        return s.Root["tasks"]!.AsArray().OfType<JsonNode>()
            .FirstOrDefault(t => t["id"]!.ToString() == id && !(bool)t["done"]!);
    }
    void FinishTask(JsonNode s)
    {
        if (SessionTask(s) is { } active) Complete(active, s["id"]!.ToString());
    }
    async void Act(string op, JsonNode t, int? minutes = null, bool countUp = false)
    {
        var previous = session?["id"]?.ToString();
        if (op == "start" && minutes == null && !countUp)
        {
            if (preferredMinutes == 0) countUp = true;
            else if ((int)t["minutes"]! == 0 && preferredMinutes != Design.DefaultMinutes) minutes = preferredMinutes;
        }
        if (op == "start" && session is { } current)
        {
            if (FocusPlan.IsActive(current, t)) { Expand(); return; }
            var hint = (bool)current["resting"]! ? Design.SkipHint :
                current["task"]!.ToString() == "" ? "The timer will end. Your focus time will be saved." : Design.SwitchHint;
            if (!Confirm(this, $"Switch focus to “{t["title"]}”?", hint, Design.SwitchFocus)) return;
            op = "switch";
        }
        var request = new JsonObject { ["op"] = op, ["previous"] = previous, ["target"] = t["id"]!.ToString(),
            ["version"] = t["version"]!.ToString(), ["today"] = Today };
        if (minutes.HasValue) request["minutes"] = minutes.Value;
        if (countUp) request["countUp"] = true;
        var source = location;
        if (await Send(request) && source == location && (page == Page.Today || inboxOpen) &&
            session?["task"]?.ToString() == t["id"]!.ToString())
            viewport.ScrollToTop();
    }

    bool Accept(JsonNode next)
    {
        if (next["error"] is { } error) { ShowProblem(error.ToString(), Title); return false; }
        if (state != null && (long)state["serial"]! >= (long)next["serial"]!) return true;
        var previous = session;
        bool prompt = next["breakPrompt"] != null && state?["breakPrompt"] == null;
        state = next;
        if (noticeMove != null && !MoveIsCurrent(noticeMove)) DismissNotice();
        refreshSuggestionMoves?.Invoke();
        refreshSync?.Invoke();
        refreshOverlaySync?.Invoke();
        ScheduleReminder();
        var change = previous?["id"]?.ToString() != session?["id"]?.ToString();
        // A duration or repeat edit can change the version without changing
        // any session fields. Refresh persistent controls in that case too.
        var edited = !change && (overlay != null || updateTrayClock != null) &&
            previous != null && session != null &&
            SessionTask(previous, includeRetained: true)?["version"]?.ToString() !=
            SessionTask(session, includeRetained: true)?["version"]?.ToString();
        if ((change || edited) && updateTrayClock != null) tray.ContextMenuStrip?.Close();
        refreshSettings?.Invoke();
        refreshSearch?.Invoke();
        var phaseChanged = previous != null && session != null && Phase(previous) != Phase(session);
        if (change || phaseChanged) UpdateSessionColors(animate: !change);
        var finished = previous != null && !FocusPlan.CountingUp(previous) && previous["pause"] == null &&
            (long)previous["end"]! - (DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() + (long)next["offset"]!) is >= -3000 and <= 0;
        if ((bool)next["sounds"]! && previous != null)
        {
            if (!change && session != null && Preparing(previous) && !Preparing(session) &&
                session["pause"] == null && Remaining(previous) >= -3000)
                Chime((bool)session["resting"]! ? "break" : "focus");
            else if (session == null && finished) Chime("complete");
        }
        if (change || phaseChanged || previous?["title"]?.ToString() != session?["title"]?.ToString())
            RefreshTrayTitle();
        if (prompt)
        {
            promptHeading = previous?["rest"]?.GetValue<int>() == 0 ? "Focus complete" : Design.BreakComplete;
            DismissNotice();
            viewport.ScrollToTop();
            if (!IsActive && overlay?.IsActive != true)
                Notify(promptHeading, Design.WhatsNext);
        }
        if (change)
        {
            morningId = null;
            if (session != null) DismissNotice();
            if (!prompt && !IsActive && overlay?.IsActive != true && (session != null || finished) &&
                !OwnedWindows.OfType<Window>().Any(w => w.IsActive))
            {
                Notify(session == null ? "Session complete" :
                    Preparing(session) && !hideTime ? $"{Phase(session)} 5 seconds" : Phase(session),
                    SessionTitle((session ?? previous)!), timeout: 3000);
            }
            if (session == null && !editingSession) overlay?.Close();
        }
        // Tray updates shouldn't create controls that no one can see.
        needsDraw = true;
        if (overlay != null && session != null)
        {
            // The engine can only suggest from its current plan. Compare with
            // what was displayed, even when the session itself hasn't changed.
            var upcoming = BreakPreview(session);
            if (change || edited || !JsonNode.DeepEquals(previous, session) || expandedNext != upcoming)
                overlay.Content = TimerCard(session, true, change, upcoming);
        }
        TimerVisibility();
        if (change && plannerVisible && session != null) Appear(timerRow);
        return true;
    }
    static void Chime(string name) => _ = Task.Run(() =>
    {
        using var stream = typeof(Agenda).Assembly.GetManifestResourceStream($"cue_{name}.wav");
        if (stream == null) return;
        using var sound = new System.Media.SoundPlayer(stream);
        try { sound.PlaySync(); }
        catch (InvalidOperationException) { } // No audio device available.
    });
    static bool Preparing(JsonNode s) => (bool)s["preparing"]!;
    string Phase(JsonNode s)
    {
        if (s["pause"] != null) return (bool)s["resting"]! ? "Break paused" : Design.Paused;
        if (FocusPlan.CountingUp(s)) return "Counting up";
        bool rest = (bool)s["resting"]!;
        if (Preparing(s)) return hideTime ? (rest ? "Starting break" : "Starting focus") :
            rest ? Design.BreakIn : Design.FocusIn;
        return rest ? Design.OnBreak : Design.Focusing;
    }
    void RefreshTrayTitle()
    {
        var label = session == null ? Brand.Name : Phase(session) + " · " + SessionTitle(session);
        tray.Text = label[..Math.Min(62, label.Length)];
    }
    string SessionTitle(JsonNode s)
    {
        if (!(bool)s["resting"]!) return s["title"]!.ToString();
        int next = Math.Min(FocusPlan.Interval, FocusPlan.Remaining(s));
        if (next == 0) return Design.BreakTitle;
        return hideTime ? $"{Design.NextUp} · {s["title"]}" : $"{Design.NextUp} · {next} min · {s["title"]}";
    }
    long Remaining(JsonNode s) => (long)s[Preparing(s) ? "start" : "end"]! - (s["pause"]?.GetValue<long>() ??
        DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() + (long)state!["offset"]!);
    long ClockValue(JsonNode s) => !FocusPlan.CountingUp(s) ? Remaining(s) :
        FocusPlan.Elapsed(s, DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() + (long)state!["offset"]!) / 1000 * 1000;
    void ClockChanged(object? sender, EventArgs args) => Dispatcher.InvokeAsync(() =>
    {
        TimeZoneInfo.ClearCachedData();
        ScheduleReminder();
        needsDraw = true;
        refreshSearch?.Invoke();
        TimerVisibility();
    });
    void TimerVisibility()
    {
        if (plannerVisible && lastDay != DateTime.Today)
        {
            lastDay = DateTime.Today;
            needsDraw = true;
            refreshSearch?.Invoke();
        }
        if (needsDraw && plannerVisible) Draw();
        tick.IsEnabled = session != null && session["pause"] == null &&
            (plannerVisible || overlay != null || updateTrayClock != null);
        // An idle or paused plan has no second ticks. Wake it once when the
        // local day turns over, accounting for changes in the UTC offset.
        midnight.Stop();
        if (plannerVisible && state != null && !tick.IsEnabled)
        {
            var now = DateTimeOffset.Now;
            var next = new DateTimeOffset(now.Date.AddDays(1));
            midnight.Interval = next - now + TimeSpan.FromMilliseconds(100);
            midnight.Start();
        }
        UpdateClock();
    }
    static string ClockText(long remaining)
    {
        long seconds = Math.Max(0, (remaining + 999) / 1000);
        return seconds >= 3600 ? $"{seconds / 3600}:{seconds / 60 % 60:00}:{seconds % 60:00}" :
            $"{seconds / 60:00}:{seconds % 60:00}";
    }
    static string TimeDescription(long remaining, bool countUp)
    {
        var time = TimeSpan.FromSeconds(Math.Max(0, (remaining + 999) / 1000));
        static string Unit(int n, string unit) => $"{n} {unit}{(n == 1 ? "" : "s")}";
        var hours = (int)time.TotalHours;
        var text = hours > 0 ? Unit(hours, "hour") : "";
        if (time.Minutes > 0) text += (text.Length == 0 ? "" : ", ") + Unit(time.Minutes, "minute");
        if (time.Seconds > 0 || text.Length == 0) text += (text.Length == 0 ? "" : ", ") + Unit(time.Seconds, "second");
        return text + (countUp ? " elapsed" : " remaining");
    }
    void UpdateClock()
    {
        tickProgress?.Invoke();
        if (plannerVisible) updateFocusTime?.Invoke();
        if (session == null) return;
        bool countUp = FocusPlan.CountingUp(session);
        var value = ClockValue(session);
        // Re-align to the deadline after resume or a delayed dispatcher turn.
        if (tick.IsEnabled) tick.Interval = TimeSpan.FromMilliseconds(!countUp && value > 0 ? (value - 1) % 1000 + 1 : 1000);
        var duration = Preparing(session) ? 5000 : (long)session["end"]! - (long)session["start"]!;
        var label = hideTime ? "" : ClockText(value);
        var description = hideTime ? "" : TimeDescription(value, countUp);
        updateTrayClock?.Invoke(session, label);
        if (!plannerVisible && overlay == null) return;
        var elapsed = 1 - Math.Clamp((double)value / Math.Max(1, duration), 0, 1);
        if (overlay != null && largeClock != null)
        {
            largeClock.Text = label;
            System.Windows.Automation.AutomationProperties.SetName(largeClock, description);
            if (focusProgress != null) focusProgress.ScaleX = elapsed;
        }
        if (plannerVisible)
        {
            clockDigits.Text = label;
            var status = hideTime ? Phase(session) : $"{Phase(session)}, {description}";
            System.Windows.Automation.AutomationProperties.SetName(clock, status);
            if (expandTimer != null) System.Windows.Automation.AutomationProperties.SetItemStatus(expandTimer, status);
            if (miniProgress != null) miniProgress.ScaleX = elapsed;
        }
    }
    void Expand()
    {
        if (session == null || overlay != null) return;
        overlay = SlideWindow.FullPage(TimerCard(session, true), TimerVisibility);
        overlay.KeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape) overlay?.Close();
            else if (e.Key == Key.K && Keyboard.Modifiers == ModifierKeys.Control) SessionEntry();
        };
        overlay.Closed += (_, _) =>
        {
            overlay = null;
            refreshOverlaySync = null;
            focusProgress = null;
            largeClock = null;
            TimerVisibility();
        };
        overlay.Show(); TimerVisibility();
    }
    static Button BackToPlan(Action close)
    {
        var back = SymbolButton(Symbol.Down, Design.BackToPlan, close, Paper, Muted);
        back.HorizontalAlignment = HorizontalAlignment.Left;
        back.Margin = new Thickness(20, 14, 0, 4);
        return back;
    }

    // The plan and fullscreen timer share the phase brushes. Reversing a
    // transition starts at the displayed color even after a control rebuild.
    readonly SolidColorBrush phaseInk = new(), phaseField = new();
    void UpdateSessionColors(bool animate)
    {
        if (session is not { } s) return;
        var (ink, fill) = s["pause"] != null ? (Paused, PauseField) :
            (bool)s["resting"]! ? (Resting, BreakField) : (Accent, FocusField);
        void Set(SolidColorBrush brush, Color target)
        {
            var from = brush.Color;
            brush.Color = target;
            brush.BeginAnimation(SolidColorBrush.ColorProperty,
                animate && SystemParameters.ClientAreaAnimation && from != target
                ? new ColorAnimation(from, target, TimeSpan.FromMilliseconds(Design.PhaseMs))
                {
                    EasingFunction = new QuadraticEase { EasingMode = EasingMode.EaseOut },
                    FillBehavior = FillBehavior.Stop
                } : null);
        }
        Set(phaseInk, ink.Color);
        Set(phaseField, fill.Color);
    }

    static Button SymbolButton(string icon, string name, Action action, Brush fill, Brush ink, double size = 15)
    {
        var button = Btn(IconLabel(icon, name, ink, size), action, fill, ink);
        System.Windows.Automation.AutomationProperties.SetName(button, name);
        return button;
    }

    static Grid ElapsedBar(Brush signal, bool visible, out ScaleTransform? progress)
    {
        progress = visible ? new ScaleTransform(0, 1) : null;
        var bar = new Grid { Height = 3, Margin = new Thickness(0, 4, 0, 0) };
        if (visible)
        {
            bar.Children.Add(new Border { Background = signal, CornerRadius = new CornerRadius(2), Opacity = .2 });
            bar.Children.Add(new Border { Background = signal, CornerRadius = new CornerRadius(2), RenderTransform = progress });
        }
        return bar;
    }

    // Updates can reorder tasks or replace timer controls. Keep focus on the
    // same action and item, even when its caption changes from Pause to Resume.
    void TrackFocus(Control button, object key)
    {
        button.Tag = key;
        if (Equals(restoreFocus, key))
        {
            button.Loaded += (_, _) => { if (IsActive) button.Focus(); };
            return;
        }
        if (restoreFocus != null) return;
        if (Keyboard.FocusedElement is not Control previous || !Equals(previous.Tag, key)) return;
        // WPF re-evaluates focus at Input priority after detaching a control.
        // Wait for that handoff without overriding a newer user selection.
        Dispatcher.InvokeAsync(() =>
        {
            var owner = Window.GetWindow(button);
            var focused = Keyboard.FocusedElement;
            if (button.IsVisible && owner?.IsActive == true &&
                (focused == null || focused == owner || focused == previous))
                button.Focus();
        }, DispatcherPriority.Background);
    }

    string? BreakPreview(JsonNode s)
    {
        if (!(bool)s["resting"]!) return null;
        var end = FocusPlan.LocalEnd(s, DateTimeOffset.Now);
        return FocusPlan.UpNext(s, DayKey(end), () => SuggestFocus(end)["task"]?.ToString(), hideTime);
    }

    FrameworkElement TimerCard(JsonNode s, bool expanded, bool reveal = true) =>
        TimerCard(s, expanded, reveal, BreakPreview(s));

    FrameworkElement TimerCard(JsonNode s, bool expanded, bool reveal, string? upcoming)
    {
        void Track(Control button, string action) => TrackFocus(button, (s["id"]!.ToString(), expanded, action));
        bool running = s["pause"] == null, rest = (bool)s["resting"]!;
        if (expanded) expandedNext = upcoming;
        var signal = phaseInk;
        var title = s["title"]!.ToString();
        var current = SessionTask(s);
        bool timed = !hideTime && !FocusPlan.CountingUp(s);
        int labelSize = expanded ? 16 : Design.Metadata;
        var toggle = SymbolButton(running ? Symbol.Pause : Symbol.Play, running ? Design.PauseTimer : Design.ResumeTimer,
            () => Control(running ? "pause" : "resume", s), Accent, Paper, labelSize);
        void Stop() => Control("stop", s);
        var finish = current == null
            ? SymbolButton(rest ? Symbol.Skip : Symbol.Stop, rest ? Design.SkipBreak : Design.EndSession, Stop, Secondary, Ink, labelSize)
            : SymbolButton(Symbol.Check, Design.FinishTask, () => FinishTask(s), Secondary, Ink, labelSize);
        finish.BorderThickness = new Thickness(0);
        if (current != null)
        {
            finish.ToolTip = "Mark the task complete and end the timer";
            System.Windows.Automation.AutomationProperties.SetHelpText(finish, finish.ToolTip.ToString());
        }
        var retained = rest ? SessionTask(s, includeRetained: true) : null;
        void ContinueTask()
        {
            // Target the break displayed here, even if a different timer starts remotely.
            if (retained == null) return;
            var minutes = StartMinutes(retained);
            var request = new JsonObject { ["op"] = "switch", ["previous"] = s["id"]!.ToString(),
                ["target"] = retained["id"]!.ToString(), ["version"] = retained["version"]!.ToString(),
                ["today"] = Today };
            if (minutes == 0) request["countUp"] = true;
            else request["minutes"] = minutes;
            _ = Send(request);
        }
        Track(toggle, "toggle");
        Track(finish, current == null ? "stop" : "complete");
        if (!expanded)
        {
            // Reserve the same space for both labels and all timer types.
            toggle.MinWidth = 104;
            finish.MinWidth = 126;
            toggle.Padding = finish.Padding = new Thickness(7, 4, 7, 4);
            var display = clock;
            if (display.Parent is Panel old) old.Children.Remove(display);
            var grip = Glyph(Symbol.Up, signal, Design.MobileIcon);
            var details = new StackPanel { Margin = new Thickness(8, 0, 12, 0), VerticalAlignment = VerticalAlignment.Center };
            display.Foreground = signal;
            display.FontFamily = Body;
            display.TextWrapping = TextWrapping.NoWrap;
            display.Inlines.Clear();
            display.Inlines.Add(clockDigits);
            display.Inlines.Add(new System.Windows.Documents.Run((hideTime ? "" : "  ") + Phase(s)) { FontSize = 14 });
            details.Children.Add(display);
            // A full interval description can crowd the task out of a
            // one-line preview. Keep it in the tooltip and expanded view.
            var description = upcoming == null ? SessionTitle(s) : $"{Design.NextUp} · {upcoming}";
            var task = Text(rest && FocusPlan.Remaining(s) > 0 ? $"{Design.NextUp} · {title}" : description, Design.TaskTitle);
            if (upcoming != null)
            {
                task.MinHeight = Body.LineSpacing * Design.TaskTitle;
                OnArrangePlan(() => task.FontSize = viewport.ActualWidth is >= 520 and < 600 ? Design.Metadata : Design.TaskTitle);
            }
            task.TextWrapping = TextWrapping.NoWrap;
            task.TextTrimming = TextTrimming.CharacterEllipsis;
            task.ToolTip = description;
            details.Children.Add(task);
            details.Children.Add(ElapsedBar(signal, timed, out miniProgress));
            var expand = expandTimer = Btn(ReadingRow(details, grip, details), Expand, Brushes.Transparent, signal);
            Track(expand, "expand");
            expand.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            expand.Padding = new Thickness(4, 0, 0, 0);
            expand.ToolTip = $"{Design.ExpandTimer}: {description}";
            System.Windows.Automation.AutomationProperties.SetName(expand, expand.ToolTip.ToString());
            var actions = new List<(string, Action)>();
            if (retained != null) actions.Add((FocusPlan.ContinueTask, ContinueTask));
            if (current != null) actions.Add((EndAndKeepOpen, Stop));
            actions.Add(("Capture a distraction", () => SessionEntry()));
            if (current != null)
            {
                actions.Add((ResumeNoteAction(current), () => SessionEntry(current)));
                actions.Add((Design.EditTask, () => Editor(current)));
                if (current["day"]!.ToString() == "")
                    actions.Add(("Schedule for today", () => Schedule(current)));
                else if (string.CompareOrdinal(current["day"]!.ToString(), Today) < 0)
                    actions.Add((Design.MoveToToday, () => MoveToToday(current)));
            }
            actions.Add((TimeAction, ToggleTime));
            var more = MenuButton(Symbol.More, "Timer options", actions.ToArray());
            more.Content = Glyph(Symbol.More, signal);
            if (current != null) System.Windows.Automation.AutomationProperties.SetHelpText(more, EndAndKeepOpen);
            Track(more, "more");
            var stripActions = new StackPanel { Orientation = Orientation.Horizontal, Children = { toggle, finish, more } };
            stripActions.VerticalAlignment = VerticalAlignment.Center;
            toggle.MinHeight = finish.MinHeight = 48;
            var strip = ReadingRow(expand, expand, stripActions);
            strip.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            strip.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            OnArrangePlan(() =>
            {
                bool stacked = viewport.ActualWidth < 520;
                Grid.SetRow(stripActions, stacked ? 1 : 0);
                Grid.SetColumn(stripActions, stacked ? 0 : 1);
                Grid.SetColumnSpan(expand, stacked ? 2 : 1);
                Grid.SetColumnSpan(stripActions, stacked ? 2 : 1);
                stripActions.HorizontalAlignment = stacked ? HorizontalAlignment.Center : HorizontalAlignment.Right;
                stripActions.Margin = new Thickness(0, stacked ? 2 : 0, 0, 0);
            });
            strip.Margin = new Thickness(8, 5, 8, 5);
            var card = new StackPanel();
            if (current?["resumeNote"]?.ToString() is { Length: > 0 } noteText)
            {
                var label = Text("Resume: " + noteText, Design.Metadata, signal);
                label.TextWrapping = TextWrapping.NoWrap;
                label.TextTrimming = TextTrimming.CharacterEllipsis;
                var resume = Btn(label, () => SessionEntry(current), Brushes.Transparent);
                resume.HorizontalContentAlignment = HorizontalAlignment.Left;
                System.Windows.Automation.AutomationProperties.SetName(resume, Design.EditResumeNote);
                Track(resume, "note");
                card.Children.Add(resume);
            }
            card.Children.Add(strip);
            return new Border { Background = phaseField, CornerRadius = new CornerRadius(Design.CardRadius),
                Margin = new Thickness(0, 10, 0, 0), Child = card };
        }
        var layout = new DockPanel { Background = Paper };
        var stack = new StackPanel { VerticalAlignment = VerticalAlignment.Center, MaxWidth = 620, Margin = new Thickness(24) };
        var back = BackToPlan(() => overlay?.Close());
        Track(back, "back");
        var capture = SymbolButton(Symbol.Add, "Capture a distraction", () => SessionEntry(), Paper, Accent);
        capture.ToolTip = "Save to Inbox (Ctrl+K)";
        var visibility = SymbolButton(hideTime ? Symbol.Eye : Symbol.EyeOff, TimeAction, ToggleTime, Paper, Muted);
        capture.Margin = new Thickness(0, 14, 0, 4);
        visibility.Margin = new Thickness(0, 14, 20, 4);
        Track(capture, "capture");
        Track(visibility, "time");
        Docked(layout, ReadingRow(back, back, capture, visibility), Dock.Top);
        var recovery = SyncRecovery(expanded: true);
        Track(recovery, "sync");
        Docked(layout, recovery, Dock.Top);
        void Center(StackPanel parent, TextBlock text)
        {
            text.TextAlignment = TextAlignment.Center;
            parent.Children.Add(text);
        }
        var phase = Text(Phase(s), Design.PhaseLabel, signal);
        phase.Margin = new Thickness(0, 0, 0, 12);
        if (reveal) Appear(phase);
        Center(stack, phase);
        var heading = Text(rest ? Design.BreakTitle : title, Design.TimerTitle);
        heading.TextTrimming = TextTrimming.CharacterEllipsis;
        heading.MaxHeight = 132;
        Center(stack, heading);
        if (current?["resumeNote"]?.ToString() is { Length: > 0 } savedNote)
        {
            var note = Text("Resume: " + savedNote, 16, signal);
            note.MaxHeight = 74;
            note.TextTrimming = TextTrimming.CharacterEllipsis;
            Center(stack, note);
        }
        if (rest)
        {
            Center(stack, Text(Design.BreakHint, 16, Muted));
            if (upcoming != null)
                Center(stack, Text($"{Design.NextUp} · {upcoming}", Design.Metadata, Muted));
        }
        else if (SessionTask(s) is { } active && active["subtasks"] is JsonArray { Count: > 0 } steps)
        {
            if (steps.OfType<JsonNode>().FirstOrDefault(step => (bool?)step["done"] != true) is { } step)
            {
                var label = $"{Design.NextStep} · {step["title"]}";
                var check = new CheckBox
                {
                    Content = Text(label, 16), HorizontalAlignment = HorizontalAlignment.Center,
                    VerticalContentAlignment = VerticalAlignment.Center, MinHeight = Design.DesktopTarget,
                    Foreground = Ink, Cursor = Cursors.Hand
                };
                Track(check, "step");
                System.Windows.Automation.AutomationProperties.SetName(check, label);
                bool submitting = false;
                check.Click += async (_, _) =>
                {
                    check.IsChecked = true;
                    if (submitting) return;
                    submitting = true;
                    if (!await Send(new { op = "step", target = s["id"], version = active["version"] }))
                        check.IsChecked = false;
                    submitting = false;
                };
                stack.Children.Add(check);
            }
            else Center(stack, Text("All steps complete", Design.Metadata, Muted));
        }
        if (!hideTime && !rest && FocusPlan.Remaining(s) > 0)
            Center(stack, Text($"{FocusPlan.Remaining(s)} min of focus left after this interval", Design.Metadata, Muted));
        largeClock = Text("", Design.TimerDigits * 2);
        System.Windows.Documents.Typography.SetNumeralAlignment(largeClock, FontNumeralAlignment.Tabular);
        largeClock.TextWrapping = TextWrapping.NoWrap;
        if (!hideTime) stack.Children.Add(new Viewbox { Child = largeClock, StretchDirection = StretchDirection.DownOnly,
            Height = 148, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 12, 0, 16) });
        focusProgress = null;
        if (timed)
        {
            var bar = ElapsedBar(signal, true, out focusProgress);
            bar.MaxWidth = 430;
            bar.Margin = new Thickness(0, 0, 0, 10);
            stack.Children.Add(bar);
            var end = FocusPlan.LocalEnd(s, DateTimeOffset.Now);
            var detail = !running || Preparing(s) ? $"{((long)s["end"]! - (long)s["start"]!) / 60000} min {(rest ? "break" : "focus")}" :
                rest || (int)s["rest"]! == 0 ? $"Ends {end:t}" : $"{s["rest"]} min break at {end:t}";
            Center(stack, Text(detail, Design.Metadata, Muted));
        }
        var controls = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center };
        controls.Margin = new Thickness(0, 42, 0, 6);
        toggle.MinHeight = finish.MinHeight = Design.MobileTarget + 6;
        toggle.MinWidth = finish.MinWidth = 174;
        controls.Children.Add(toggle);
        controls.Children.Add(finish);
        stack.Children.Add(controls);
        if (retained != null)
        {
            var continueTask = SymbolButton(Symbol.Play, FocusPlan.ContinueTask, ContinueTask, Brushes.Transparent, signal);
            DescribeStart(continueTask, StartMinutes(retained), $"End break and continue {retained["title"]}");
            Track(continueTask, "continue");
            stack.Children.Add(continueTask);
        }
        if (current != null)
        {
            var stop = SymbolButton(Symbol.Stop, EndAndKeepOpen, Stop, Paper, Muted, Design.Metadata);
            var note = SymbolButton(Symbol.Edit, ResumeNoteAction(current), () => SessionEntry(current), Paper, Accent, Design.Metadata);
            Track(stop, "stop");
            Track(note, "note");
            stack.Children.Add(new StackPanel { Orientation = Orientation.Horizontal,
                HorizontalAlignment = HorizontalAlignment.Center, Children = { note, stop } });
        }
        layout.Children.Add(new ScrollViewer { Content = stack, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        return layout;
    }

    void CenterScene() => scene.MinHeight = scene.Child == null || page != Page.Today || state?["breakPrompt"] != null
        ? 0 : Math.Max(0, viewport.ActualHeight - 10);

    void Draw(JsonNode? focusSuggestion = null)
    {
        if (state == null) return;
        needsDraw = false;
        updateFocusTime = null;
        expandTimer = null;
        miniProgress = null;
        taskButtons.Clear();
        header.Children.Clear(); rows.Children.Clear(); calendarPanel.Child = null;
        tickProgress = null;
        scene.MinHeight = 0;
        arrangePlan = null;
        var tasks = state["tasks"]!.AsArray().OfType<JsonNode>();
        toggleMonth = null;
        sidebar.Visibility = state["breakPrompt"] == null ? Visibility.Visible : Visibility.Collapsed;
        if (state["breakPrompt"] is { } prompt)
        {
            dismissDaySummary = null;
            timerRow.Child = null;
            player.Child = null;
            scene.Child = NextTask(prompt.ToString(), tasks);
            return;
        }
        // Keep the real occurrence in its list. The player owns the only
        // live clock and transport, including on another page or date.
        var pinned = session == null ? null : tasks.FirstOrDefault(t => FocusPlan.IsActive(session, t));
        var inbox = tasks.Where(t => t["day"]!.ToString() == "").ToList();
        updateSidebar?.Invoke(inbox.Count(t => !(bool)t["done"]!));
        var series = page == Page.Upcoming
            ? tasks.Where(t => !(bool)t["done"]! && t["repeat"]!.ToString() != "none").ToArray()
            : Array.Empty<JsonNode>();
        if (inboxOpen || page == Page.Progress || location.Overview)
        {
            scene.Child = null;
            if (page == Page.Progress) DrawProgress();
            else
            {
                var title = Text(page.ToString(), Design.PageTitle);
                header.Children.Add(ReadingRow(title, title, SearchButton()));
                if (inboxOpen) DrawInbox(inbox, pinned);
                else
                {
                    DrawCalendar(tasks, series);
                    DrawUpcoming(rows, DateTime.Today,
                        tasks.Where(t => !(bool)t["done"]! && t["day"]!.ToString() != ""), series, pinned);
                }
            }
            SetActions();
            return;
        }
        var repeats = series.Length == 0 ? null : Call(new { op = "occurrences", day, tasks = series });
        if (page == Page.Upcoming) DrawCalendar(tasks, series, repeats);
        var previews = repeats?["ids"]?.AsArray().Select(id => id!.ToString()).ToHashSet();
        bool Preview(JsonNode t) => previews?.Contains(t["id"]!.ToString()) == true;
        var list = tasks.Where(t => page == Page.Today
            ? FocusPlan.ShowsOnToday(t, day, pinned)
            : t["day"]!.ToString() == day || Preview(t)).ToList();
        if (previews?.Count > 0)
            list = list.OrderBy(t => (bool)t["done"]!).ThenBy(t => (int?)t["minute"] ?? 1440)
                .ThenBy(t => t["title"]!.ToString()).ToList();
        var log = DayLog(selected);
        long yesterdayMs = 0;
        if (!folded && page == Page.Today && list.All(t => (bool)t["done"]!))
        {
            yesterdayMs = (long)DayLog(selected.AddDays(-1))["total"]!;
        }
        list.AddRange(log["completed"]!.AsArray().OfType<JsonNode>());
        var open = list.Where(t => !(bool)t["done"]!).ToList();
        var suggestion = morningId != null && page == Page.Today ? open.FirstOrDefault(t =>
            t["id"]!.ToString() == morningId && t["day"]!.ToString() == day && t["minute"] == null) : null;
        if (suggestion == null) morningId = null;
        var planned = open.Where(t => t["day"]!.ToString() == day || Preview(t)).ToList();
        // Ask only while drawing an idle Today with a choice of tasks. Play
        // still uses the task estimate or this device's timer preference.
        if (session == null && page == Page.Today)
            FocusPlan.PromoteSuggestion(planned, day, null,
                focusSuggestion == null ? SuggestedTask : () => focusSuggestion["task"]?.ToString());
        var firstAction = session == null && page == Page.Today ? planned.FirstOrDefault() : null;
        // Only Today includes open tasks outside the selected day's plan.
        int overdueCount = page == Page.Today ? open.Count(t => FocusPlan.IsOverdue(t["day"]!.ToString(), day)) : 0;
        DayHeader(FocusPlan.DayTotals(planned, overdueCount), log);
        string focused = ShowGoal ? "" : FocusDuration((long)log["total"]!);
        var welcome = list.Count == 0;
        var celebrate = list.Count > 0 && open.Count == 0 && folded;
        if (page == Page.Upcoming && welcome)
        {
            scene.Child = null;
            var empty = Text("No tasks for this day" + (focused == "" ? "" : $" · {focused}"), Design.SectionTitle, Muted);
            empty.TextAlignment = TextAlignment.Center;
            empty.Margin = new Thickness(0, 28, 0, 0);
            rows.Children.Add(empty);
            SetActions();
            completedVisible = false;
            return;
        }
        if (page == Page.Today && session == null && (welcome || celebrate))
        {
            SetActions();
            scene.Child = OpenDay(list.Count, focused);
            CenterScene();
            completedVisible = false;
            return;
        }
        scene.Child = null;
        scene.MinHeight = 0;
        // Promote exactly one row before grouping and registering keyboard
        // navigation. Stable sorting preserves the remaining schedule order.
        bool Active(JsonNode t) => t == pinned && !Preview(t);
        string Group(JsonNode t) => Active(t) ? "Active" :
            t == firstAction ? Design.NextUp : (bool)t["done"]! ? "Completed" :
            t["day"]!.ToString() != day && !Preview(t) ? Design.Overdue : t["minute"] == null ? "Anytime" : "Schedule";
        list = list.OrderBy(t => Group(t) switch
        {
            "Active" or Design.NextUp => -1, Design.Overdue => 0, "Schedule" => 1, "Anytime" => 2, _ => 3
        }).ToList();
        var times = log["entries"]!.AsArray().OfType<JsonNode>().ToDictionary(e => e["task"]!.ToString());
        var counts = list.GroupBy(Group).ToDictionary(g => g.Key, g => g.Count());
        string section = "";
        StackPanel groupRows = rows;
        foreach (var t in list)
        {
            bool featured = t == firstAction;
            bool done = (bool)t["done"]!;
            bool archived = t["id"]!.ToString().StartsWith("history:", StringComparison.Ordinal);
            bool preview = Preview(t);
            bool active = Active(t);
            var d = t["day"]!.ToString();
            void ViewTask() => RevealTask(t["id"]!.ToString(), DateTime.ParseExact(d, "yyyy-MM-dd", CultureInfo.InvariantCulture));
            string group = Group(t);
            bool newSection = group != section;
            bool hidden = done && folded;
            bool overdue = group == Design.Overdue || active && FocusPlan.IsOverdue(d, day);
            bool outsideDay = active && d != day && !overdue;
            if (!featured && newSection)
            {
                section = group;
                if (done)
                {
                    var completedHeader = new DockPanel();
                    var arrow = Chevron(!folded);
                    Docked(completedHeader, arrow, Dock.Right);
                    var count = counts[group];
                    var caption = open.Count == 0 ? $"{Design.AllDone} · {count} {(count == 1 ? "task" : "tasks")}" : $"Completed · {count}";
                    if (focused != "") Docked(completedHeader, Text(focused, Design.Metadata, Muted), Dock.Right);
                    completedHeader.Children.Add(Text(caption, Design.Metadata, Muted));
                    var toggle = Btn(completedHeader,
                        () => { folded = !folded; Draw(); }, Paper, Muted);
                    HighlightArrow(toggle, arrow);
                    toggle.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                    toggle.Margin = new Thickness(0, 8, 0, 0);
                    toggle.Padding = new Thickness(0, 8, 0, 8);
                    System.Windows.Automation.AutomationProperties.SetName(toggle,
                        $"{caption} {focused}, {(folded ? "Show" : "Hide")} completed tasks");
                    rows.Children.Add(toggle);
                    if (!folded && open.Count == 0 && FocusDuration(yesterdayMs) is { Length: > 0 } yesterday)
                        rows.Children.Add(Text($"{Design.Yesterday} · {yesterday}", Design.Metadata, Muted));
                }
                else if (group == Design.Overdue)
                {
                    var label = Text($"{Design.Overdue} · {counts[group]}", Design.SectionTitle, Danger);
                    label.Margin = new Thickness(0, 4, 0, 8);
                    System.Windows.Automation.AutomationProperties.SetHeadingLevel(label,
                        System.Windows.Automation.AutomationHeadingLevel.Level2);
                    rows.Children.Add(label);
                }
                if (group is "Schedule" or "Anytime" && counts.ContainsKey("Schedule") && counts.ContainsKey("Anytime"))
                    rows.Children.Add(SectionLabel(section));
                if (!hidden)
                {
                    groupRows = new StackPanel { Margin = new Thickness(0, 0, 0, 6) };
                    rows.Children.Add(groupRows);
                    if (done && !completedVisible) Appear(groupRows);
                }
            }
            if (hidden) continue;
            FrameworkElement? trailing = null;
            FrameworkElement leading;
            if (preview)
            {
                leading = new Border { Width = Design.DesktopTarget, Child = Glyph(Symbol.Repeat, Muted) };
            }
            else
            {
                leading = TaskCheck(t, active, featured);
            }
            int? featuredMinutes = featured ? StartMinutes(t) : null;
            if (preview) trailing = Btn(Design.ViewTask, ViewTask, Brushes.Transparent);
            else if (active) trailing = ActivePhase(session!);
            else if (!done) trailing = TaskStart(t, featuredMinutes);
            var details = TaskDetails(t, overdue || outsideDay, featuredMinutes: featuredMinutes);
            var meta = TaskDetails(t, outsideDay, compact: true, featuredMinutes: featuredMinutes);
            if (!featured && !active && t == suggestion) meta = meta.Length == 0 ? Design.Suggested : $"{Design.Suggested} · {meta}";
            Button? move = null;
            if (overdue)
            {
                var schedule = Glyph(Symbol.Schedule, Accent, 21);
                var caption = Text(Design.MoveToToday, Design.Metadata, Accent);
                caption.Margin = new Thickness(6, 0, 0, 0);
                var action = new StackPanel { Orientation = Orientation.Horizontal, Children = { schedule, caption } };
                move = Btn(action, () => MoveToToday(t), Brushes.Transparent, Accent);
                TrackFocus(move, (t["id"]!.ToString(), "move"));
                move.Padding = new Thickness(8, 6, 8, 6);
                OnArrangePlan(() => caption.Visibility = viewport.ActualWidth < 520 ? Visibility.Collapsed : Visibility.Visible);
                move.Margin = new Thickness(0, 0, 4, 0);
                move.ToolTip = Design.MoveToToday;
                System.Windows.Automation.AutomationProperties.SetName(move, $"{Design.MoveToToday}: {t["title"]}");
            }
            var body = new StackPanel();
            var title = Text(t["title"]!.ToString(), Design.TaskTitle, featured ? FeaturedInk : done ? Muted : Ink);
            if (done) title.TextDecorations = TextDecorations.Strikethrough;
            if (featuredMinutes is int duration)
            {
                title.FontWeight = FontWeights.SemiBold;
                title.TextTrimming = TextTrimming.CharacterEllipsis;
                OnArrangePlan(() =>
                {
                    title.FontSize = compactPlan ? 20 : 22;
                    title.LineHeight = compactPlan ? 26 : 28;
                    title.MaxHeight = 2 * title.LineHeight;
                });
                var timing = duration == 0 ? "Count up" : (int)t["minutes"]! == duration ?
                    $"{duration} min" : $"{duration} min timer";
                var next = Text($"{Design.NextUp} · {timing}", Design.Metadata, FeaturedSignal);
                body.Children.Add(next);
                details = details.Length == 0 ? next.Text : $"{next.Text} · {details}";
            }
            body.Children.Add(title);
            if (!done && !preview && t["resumeNote"]?.ToString() is { Length: > 0 } note)
            {
                var resume = Text("Resume: " + note, Design.Metadata, featured ? FeaturedDetail : Accent);
                resume.TextWrapping = TextWrapping.NoWrap;
                resume.TextTrimming = TextTrimming.CharacterEllipsis;
                resume.ToolTip = note;
                body.Children.Add(resume);
            }
            var metadata = Text(meta, Design.Metadata, featured ? FeaturedDetail : t == suggestion ? Accent : TaskDetail);
            if (overdue)
            {
                var due = DateTime.ParseExact(d, "yyyy-MM-dd", CultureInfo.InvariantCulture);
                var date = due == selected.AddDays(-1) ? Design.Yesterday :
                    due.ToString(due.Year == selected.Year ? "MMM d" : "MMM d, yyyy");
                metadata.Inlines.Clear();
                metadata.Inlines.Add(new System.Windows.Documents.Run(date) { Foreground = Danger });
                if (meta.Length > 0) metadata.Inlines.Add(" · " + meta);
                details = $"{Design.Overdue} · {details}";
            }
            metadata.TextWrapping = TextWrapping.NoWrap;
            metadata.TextTrimming = TextTrimming.CharacterEllipsis;
            // WPF can defer updating Text after adding a colored date to Inlines.
            bool hasMetadata = overdue || meta.Length > 0;
            if (!active && times.TryGetValue(t["id"]!.ToString(), out var time))
            {
                var worked = WorkedTime(time, log);
                if (featured) worked.Foreground = FeaturedDetail;
                if (!hasMetadata) body.Children.Add(worked);
                else
                {
                    worked.Margin = new Thickness(10, 0, 0, 0);
                    body.Children.Add(ReadingRow(metadata, metadata, worked));
                }
            }
            else if (hasMetadata) body.Children.Add(metadata);
            if (body.Children.Count > 1) title.Margin = new Thickness(0, featured ? 2 : 0, 0, 4);
            void Edit()
            {
                if (!archived) Editor(t);
                else if (Series(t) is { } seriesTask) Editor(seriesTask);
                else ShowProblem("This series is no longer available.", Design.EditTask);
            }
            var edit = Btn(body, preview ? ViewTask : Edit, Brushes.Transparent);
            TrackTask(edit, t, preview, active);
            if (foundId == t["id"]!.ToString()) foundRow = edit;
            edit.Padding = new Thickness(6, 3, 9, 3);
            edit.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            var namePrefix = preview ? "View " : "Edit ";
            if (featured)
            {
                details += "\nCtrl+Enter to start";
                edit.ToolTip = $"{title.Text}\n{details}";
            }
            else if (details.Length > 0) edit.ToolTip = details;
            System.Windows.Automation.AutomationProperties.SetName(edit, namePrefix + title.Text);
            System.Windows.Automation.AutomationProperties.SetHelpText(edit, t == suggestion ? $"{Design.Suggested}. {details}" : details);
            var row = ReadingRow(edit, leading, edit, move, trailing);
            if (featured)
            {
                var feature = new Border { Background = FeaturedField, Child = row,
                    CornerRadius = new CornerRadius(Design.BannerRadius), Padding = new Thickness(6, 4, 8, 4) };
                OnArrangePlan(() =>
                {
                    feature.MinHeight = compactPlan ? 84 : 100;
                    feature.Margin = new Thickness(0, 0, 0, compactPlan ? 8 : 12);
                });
                rows.Children.Add(feature);
            }
            else
            {
                row.Margin = new Thickness(6, 8, 10, 8);
                groupRows.Children.Add(TaskRow(row, groupRows.Children.Count, counts[group]));
            }
        }
        SetActions();
        completedVisible = !folded && counts.ContainsKey("Completed");
    }

    static Window Sheet(string title, StackPanel body, Window owner, FrameworkElement footer, bool animate = false)
    {
        footer.Margin = new Thickness(20, 12, 20, 16);
        body.Margin = new Thickness(24, 14, 24, 4);
        var scroll = new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        return new SlideWindow
        {
            Animate = animate,
            Owner = owner,
            Title = title,
            Width = 440, MinWidth = 400, MinHeight = 200,
            SizeToContent = SizeToContent.Height,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Content = ReadingColumn(scroll, scroll, footer),
            MaxHeight = SystemParameters.WorkArea.Height * .92,
            Background = Paper, Foreground = Ink, FontFamily = Body,
            FontSize = 16
        };
    }
    void ShowProblem(string message, string title)
    {
        var owner = Application.Current.Windows.OfType<Window>().FirstOrDefault(w => w.IsActive) ?? (Window?)overlay ?? this;
        if (!owner.IsVisible || owner.WindowState == WindowState.Minimized)
        {
            Notify(title, message, warning: true);
            return;
        }
        var body = new StackPanel();
        body.Children.Add(Text(message, 16, Ink));
        var close = Btn("OK", null, ActionFill, White);
        close.HorizontalAlignment = HorizontalAlignment.Right;
        close.IsDefault = close.IsCancel = true;
        var dialog = Sheet(title, body, owner, close);
        close.Click += (_, _) => dialog.Close();
        dialog.Loaded += (_, _) => close.Focus();
        dialog.ShowDialog();
    }

    static bool Confirm(Window owner, string question, string detail, string action,
        string cancel = "Cancel", bool destructive = false)
    {
        var body = new StackPanel();
        body.Children.Add(Text(question, Design.SummaryTitle));
        if (detail.Length > 0)
        {
            var message = Text(detail, 15, Muted);
            message.Margin = new Thickness(0, 10, 0, 0);
            body.Children.Add(message);
        }
        var actions = new WrapPanel { HorizontalAlignment = HorizontalAlignment.Right };
        var dialog = Sheet(action, body, owner, actions);
        var keep = Btn(cancel, null, Surface);
        keep.IsCancel = true;
        actions.Children.Add(keep);
        actions.Children.Add(Btn(action, () => dialog.DialogResult = true, destructive ? Danger : ActionFill,
            destructive ? Paper : White));
        dialog.Loaded += (_, _) => keep.Focus();
        return dialog.ShowDialog() == true;
    }
    static Border InputFrame(Control input)
    {
        if (input is TextBox or PasswordBox)
            input.Template = (ControlTemplate)Application.Current.FindResource("FramedInput");
        input.Background = Brushes.Transparent;
        input.BorderThickness = new Thickness(0);
        input.Foreground = Ink;
        if (input is TextBox text) text.CaretBrush = Ink;
        if (input is PasswordBox password) password.CaretBrush = Ink;
        input.Padding = new Thickness(10, 0, 10, 0);
        input.VerticalContentAlignment = VerticalAlignment.Center;
        var frame = new Border
        {
            Child = input, Background = Surface, CornerRadius = new CornerRadius(Design.FieldRadius),
            BorderThickness = new Thickness(1), BorderBrush = Edge, MinHeight = Design.DesktopTarget
        };
        input.IsKeyboardFocusWithinChanged += (_, _) => frame.BorderBrush = input.IsKeyboardFocusWithin ? Accent : Edge;
        return frame;
    }
    // Keep native selection, typed dates, popups and keyboard navigation.
    // Round the closed control, including the native hover/focus background.
    static Border PickerFrame(Control input, bool grouped = true)
    {
        var frame = InputFrame(input);
        if (grouped) frame.Background = Paper;
        input.FontFamily = Body;
        input.FontSize = 15;
        input.FocusVisualStyle = null;
        input.SizeChanged += (_, e) => input.Clip = new RectangleGeometry(new Rect(e.NewSize),
            Design.FieldRadius - 1, Design.FieldRadius - 1);
        input.Loaded += (_, _) =>
        {
            // A new task starts with the schedule collapsed. Install its
            // template now so the first reveal has the same focus treatment.
            input.ApplyTemplate();
            if (input.Template?.FindName("PART_Button", input) is Button calendar)
            {
                if (input.Template.FindName("BorderElement", input) is Border underline)
                    underline.BorderThickness = new Thickness(0);
                calendar.Template = (ControlTemplate)Application.Current.FindResource("PickerButton");
                calendar.Content = Glyph(Symbol.Down, Muted, Design.MobileIcon);
                System.Windows.Automation.AutomationProperties.SetName(calendar, "Open calendar");
            }
            // Other Windows themes can supply their own dropdown indicator.
            if (input.Template?.FindName("ChevronIcon", input) is TextBlock arrow)
            {
                arrow.FontSize = 14;
                arrow.Margin = new Thickness(0, 0, 6, 0);
                arrow.Foreground = Muted;
            }
        };
        return frame;
    }
    static void Field(StackPanel body, string title, FrameworkElement input, string? icon = null)
    {
        var label = Text(title, Design.Metadata, Muted);
        System.Windows.Automation.AutomationProperties.SetLabeledBy(input, label);
        var caption = ReadingRow(label, icon == null ? null : Glyph(icon, Muted, 19), label);
        caption.Margin = new Thickness(0, 10, 0, 6);
        if (icon != null) label.Margin = new Thickness(6, 0, 0, 0);
        body.Children.Add(caption);
        input.MinHeight = Design.DesktopTarget;
        if (input is TextBox or PasswordBox)
        {
            var frame = InputFrame((Control)input);
            if (icon != null) frame.Background = Paper;
            body.Children.Add(frame);
        }
        else if (input is ComboBox or DatePicker) body.Children.Add(PickerFrame((Control)input, icon != null));
        else body.Children.Add(input);
    }
    static readonly string[] RepeatRules = ["none", "daily", "weekdays", "weekly", "monthly", "yearly"];
    static string RepeatName(string rule) => rule == "none" ? "Doesn’t repeat" : char.ToUpperInvariant(rule[0]) + rule[1..];
    static string TaskDetails(JsonNode task, bool showDay, bool compact = false, int? featuredMinutes = null,
        bool preview = false)
    {
        var parts = new List<string>();
        if (showDay)
        {
            var day = task["day"]!.ToString();
            if (day == "" || day == Today) parts.Add(day == "" ? Design.Inbox : "Today");
            else
            {
                var due = DateTime.ParseExact(day, "yyyy-MM-dd", CultureInfo.InvariantCulture);
                parts.Add(due.ToString(compact && due.Year == DateTime.Today.Year ? "MMM d" : "MMM d, yyyy"));
            }
        }
        int minutes = (int)task["minutes"]!;
        if (task["minute"] is { } slot)
        {
            var start = DateTime.Today.AddMinutes((int)slot);
            var end = start.AddMinutes(minutes);
            parts.Add(minutes == 0 ? $"{start:HH:mm}" :
                $"{start:HH:mm}–{end:HH:mm}" + (end.Date > start.Date ? " " + Design.NextDay : ""));
        }
        if (minutes > 0 && featuredMinutes != minutes)
        {
            if (featuredMinutes.HasValue) parts.Add($"{minutes} min estimated");
            else if (!compact || task["minute"] == null) parts.Add($"{minutes} min");
        }
        var rule = task["repeat"]!.ToString();
        if (rule != "none") parts.Add(preview ? $"{RepeatName(rule)} {Design.Preview}" : RepeatName(rule));
        return TaskContent.Describe(task, string.Join(" · ", parts), showResume: !featuredMinutes.HasValue || !compact);
    }

    void Editor(JsonNode? t, bool capture = false)
    {
        if (t == null && adding) return;
        var body = new StackPanel();
        var actions = new DockPanel();
        var footer = new StackPanel();
        var dialog = Sheet(t == null ? Design.NewTask : Design.EditTask, body, this, footer, animate: true);
        static Rect WorkArea(Window window)
        {
            var area = Forms.Screen.FromHandle(new System.Windows.Interop.WindowInteropHelper(window).Handle).WorkingArea;
            var dpi = VisualTreeHelper.GetDpi(window);
            return new Rect(area.Left / dpi.DpiScaleX, area.Top / dpi.DpiScaleY,
                area.Width / dpi.DpiScaleX, area.Height / dpi.DpiScaleY);
        }
        dialog.MaxHeight = WorkArea(this).Height * .92;
        void Reveal(Control field)
        {
            var area = WorkArea(dialog);
            dialog.MaxHeight = area.Height * .92;
            dialog.UpdateLayout();
            dialog.Top = Math.Max(area.Top, Math.Min(dialog.Top, area.Bottom - dialog.ActualHeight));
            field.Focus();
            field.BringIntoView();
        }
        var error = Text("", 14, Danger);
        System.Windows.Automation.AutomationProperties.SetLiveSetting(error, System.Windows.Automation.AutomationLiveSetting.Polite);
        Control? invalidField = null;
        void Invalid(Control field, string message)
        {
            invalidField = field;
            error.Text = message;
            Reveal(field);
        }
        void ClearError(object? sender)
        {
            if (sender != invalidField) return;
            invalidField = null;
            error.Text = "";
        }
        void ClearValidation(object? sender, RoutedEventArgs _) => ClearError(sender);
        var draftDay = capture ? "" : DayKey(captureDate);
        var draft = t == null ? drafts.GetValueOrDefault(draftDay, "") : "";
        var title = new TextBox { Text = t?["title"]?.ToString() ?? draft,
            FontFamily = Body, FontWeight = FontWeights.Normal, FontSize = Design.TaskTitle };
        Field(body, "Task", title);
        var fields = new TaskFields(body, t, Reveal, ClearError);
        var resumeNote = new TextBox { Text = t?["resumeNote"]?.ToString() ?? "", AcceptsReturn = true,
            TextWrapping = TextWrapping.Wrap, MaxHeight = 120, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        if (t != null && resumeNote.Text.Length > 0)
        {
            Field(body, Design.ResumeNote, resumeNote);
            resumeNote.TextChanged += ClearValidation;
        }
        var date = new DatePicker { SelectedDate = DateTime.TryParseExact(t?["day"]?.ToString() ?? draftDay,
            "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var dt) ? dt : null };
        var details = new StackPanel();
        var schedule = GroupFrame(details);
        schedule.Padding = new Thickness(16, 4, 16, 16);
        schedule.Margin = new Thickness(0, 8, 0, 0);
        Field(details, "Date · leave empty for Inbox", date, Symbol.Calendar);
        // Keyboard focus lands on the template's edit box, not the picker.
        date.Loaded += (_, _) =>
        {
            if (date.Template?.FindName("PART_TextBox", date) is TextBox field)
                System.Windows.Automation.AutomationProperties.SetLabeledBy(field,
                    System.Windows.Automation.AutomationProperties.GetLabeledBy(date));
        };
        var start = new TextBox { Text = t?["minute"] is { } m ? DateTime.Today.AddMinutes((int)m).ToString("HH:mm") : "" };
        Field(details, "Start · HH:mm or leave empty for Anytime", start, Symbol.Clock);
        var duration = new TextBox { Text = (int?)t?["minutes"] > 0 ? t!["minutes"]!.ToString() : "" };
        DurationField(details, duration);
        var repeat = new ComboBox { ItemsSource = RepeatRules.Select(rule => new { Value = rule, Label = RepeatName(rule) }),
            DisplayMemberPath = "Label", SelectedValuePath = "Value", SelectedValue = t?["repeat"]?.ToString() ?? "none" };
        repeat.SelectionChanged += (_, _) => { if (repeat.SelectedIndex > 0) date.SelectedDate ??= captureDate; };
        start.TextChanged += (_, _) => { if (!string.IsNullOrWhiteSpace(start.Text)) date.SelectedDate ??= captureDate; };
        date.SelectedDateChanged += (_, _) =>
        {
            if (date.SelectedDate == null) { repeat.SelectedIndex = 0; start.Clear(); }
        };
        Field(details, "Repeat", repeat, Symbol.Repeat);
        JsonNode? parsed = null;
        if (t == null)
        {
            schedule.Visibility = Visibility.Collapsed;
            var past = Text("", Design.Metadata, Danger);
            void ReviewDate()
            {
                var key = parsed?["day"]?.ToString() ?? date.SelectedDate?.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
                past.Text = key != null && IsPast(key)
                    ? $"Saving to {DateTime.ParseExact(key, "yyyy-MM-dd", CultureInfo.InvariantCulture):D} will add an overdue task."
                    : "";
                past.Visibility = past.Text == "" ? Visibility.Collapsed : Visibility.Visible;
            }
            date.SelectedDateChanged += (_, _) => ReviewDate();
            var summary = Btn("", null, Surface);
            summary.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            summary.Margin = new Thickness(0, 8, 0, 0);
            summary.ToolTip = "Review date, time, estimate and repeat. Use a leading \\ to keep a literal title.";
            System.Windows.Automation.AutomationProperties.SetHelpText(summary, summary.ToolTip.ToString());
            void Preview()
            {
                if (schedule.Visibility == Visibility.Visible) return;
                parsed = ParseCapture(title.Text, draftDay);
                var value = Text(parsed["error"]?.ToString() ?? TaskDetails(parsed, true));
                value.Margin = new Thickness(8, 0, 8, 0);
                summary.Content = ReadingRow(value, Glyph(Symbol.Calendar, Muted), value, Glyph(Symbol.Down, Muted));
                System.Windows.Automation.AutomationProperties.SetName(summary, $"{Design.TaskOptions}: {value.Text}");
                ReviewDate();
            }
            title.TextChanged += (_, _) => Preview();
            Preview();
            summary.Click += (_, _) =>
            {
                summary.Visibility = Visibility.Collapsed;
                schedule.Visibility = Visibility.Visible;
                if (parsed != null && parsed["error"] == null)
                {
                    title.Text = parsed["title"]!.ToString();
                    date.SelectedDate = DateTime.TryParseExact(parsed["day"]!.ToString(), "yyyy-MM-dd",
                        CultureInfo.InvariantCulture, DateTimeStyles.None, out var parsedDay) ? parsedDay : null;
                    start.Text = parsed["minute"] is { } slot ? DateTime.Today.AddMinutes((int)slot).ToString("HH:mm") : "";
                    duration.Text = (int)parsed["minutes"]! > 0 ? parsed["minutes"]!.ToString() : "";
                    repeat.SelectedValue = parsed["repeat"]!.ToString();
                }
                parsed = null;
                ReviewDate();
                Reveal(date);
            };
            body.Children.Add(summary);
            body.Children.Add(past);
        }
        body.Children.Add(schedule);
        title.TextChanged += ClearValidation;
        start.TextChanged += ClearValidation;
        duration.TextChanged += ClearValidation;
        date.SelectedDateChanged += ClearValidation;
        footer.Children.Add(error);
        footer.Children.Add(actions);
        bool submitting = false;
        bool committed = false;
        var original = (title.Text, date.SelectedDate, start.Text, duration.Text, repeat.SelectedValue, fields.Notes, resumeNote.Text);
        var originalSubtasks = fields.Subtasks;
        dialog.Closing += (_, e) =>
        {
            if (committed) return;
            if (submitting) { e.Cancel = true; return; }
            if (original != (title.Text, date.SelectedDate, start.Text, duration.Text, repeat.SelectedValue, fields.Notes, resumeNote.Text)
                || !originalSubtasks.SequenceEqual(fields.Subtasks))
                e.Cancel = !Confirm(dialog, Design.DiscardChanges, "", "Discard", Design.KeepEditing, true);
        };
        async Task<bool> Commit(object request)
        {
            submitting = true;
            body.IsEnabled = actions.IsEnabled = false;
            var result = await Task.Run(() => Call(request));
            submitting = false;
            body.IsEnabled = actions.IsEnabled = true;
            if (result["error"] is { } issue)
            {
                error.Text = issue.ToString();
                error.BringIntoView();
                return false;
            }
            Accept(result);
            committed = true;
            dialog.Close();
            return true;
        }
        var save = Btn("Save", async () =>
        {
            if (submitting) return;
            if (string.IsNullOrWhiteSpace(title.Text)) { Invalid(title, "Enter a task name."); return; }
            if (parsed?["error"] is { } issue) { Invalid(title, issue.ToString()); return; }
            var name = parsed?["title"]?.ToString() ?? title.Text.Trim();
            if (TaskContent.NameTooLong(name)) { Invalid(title, Design.ShortenTitle); return; }
            if (TaskContent.NotesTooLong(TaskContent.CleanNotes(resumeNote.Text)))
            { Invalid(resumeNote, "Shorten the resume note to 16 KB or less."); return; }
            if (!fields.Validate(Invalid)) return;
            int? minute = null;
            if (start.Text.Trim() != "")
            {
                if (!TimeOnly.TryParse(start.Text, out var time)) { Invalid(start, "Enter a start time like 09:30."); return; }
                minute = time.Hour * 60 + time.Minute;
            }
            if (date.SelectedDate == null && (minute.HasValue || repeat.SelectedIndex > 0))
            { Invalid(date, "Choose a date for a time slot or a repeating task."); return; }
            int minutes = 0;
            if (!string.IsNullOrWhiteSpace(duration.Text) && (!int.TryParse(duration.Text, out minutes) || minutes < 1 || minutes > 1440))
            { Invalid(duration, Design.DurationRange); return; }
            bool copy = t != null && !state!["tasks"]!.AsArray().OfType<JsonNode>().Any(item =>
                item["id"]!.ToString() == t["id"]!.ToString() && item["version"]!.ToString() == t["version"]!.ToString());
            if (copy && !Confirm(dialog, Design.SaveCopy + "?", Design.TaskChanged, Design.SaveCopy, Design.KeepEditing)) return;
            var task = new
            {
                id = copy ? "" : t?["id"]?.ToString() ?? "",
                version = copy ? "" : t?["version"]?.ToString() ?? "",
                title = name,
                notes = fields.Notes,
                resumeNote = TaskContent.CleanNotes(resumeNote.Text),
                subtasks = fields.Subtasks,
                day = parsed?["day"]?.ToString() ?? date.SelectedDate?.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) ?? "",
                minute = (int?)parsed?["minute"] ?? minute,
                minutes = (int?)parsed?["minutes"] ?? minutes,
                repeat = parsed?["repeat"]?.ToString() ?? repeat.SelectedValue ?? "none"
            };
            if (await Commit(new { op = "save", task }))
            {
                if (draft.Length > 0) ClearDraft(draftDay, draft);
                if (task.day == "" && inboxOpen) viewport.ScrollToTop();
                else if (task.day == "") ShowNotice("Saved to Inbox", "View", () => OpenDestination(null));
                else if (copy || inboxOpen || page == Page.Progress || task.day != draftDay && task.day != t?["day"]?.ToString()) Destination(task.day);
            }
        }, Accent, Paper);
        if (t != null) Docked(actions, Btn("Delete task", async () =>
        {
            bool repeating = t["repeat"]!.ToString() != "none";
            var detail = repeating ? Design.SeriesHint : "";
            if (FocusPlan.IsActive(session, t))
                detail += (repeating ? "\n\n" : "") + Design.DeleteTimer;
            if (!Confirm(dialog, repeating ? Design.DeleteSeries : "Delete this task?", detail, "Delete", destructive: true)) return;
            await Commit(new { op = "delete", target = t["id"], version = t["version"], today = Today });
        }, Paper, error.Foreground), Dock.Left);
        var cancel = Btn("Cancel", null, Paper);
        cancel.IsCancel = true;
        Docked(actions, cancel, Dock.Left);
        save.IsDefault = true;
        save.ToolTip = "Save (Ctrl+Enter)";
        System.Windows.Automation.AutomationProperties.SetAcceleratorKey(save, "Ctrl+Enter");
        dialog.PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.Enter || Keyboard.Modifiers != ModifierKeys.Control ||
                e.OriginalSource is not TextBox || date.IsKeyboardFocusWithin) return;
            e.Handled = true;
            if (save.IsEnabled && !e.IsRepeat) save.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        };
        actions.Children.Add(save);
        dialog.Loaded += (_, _) => title.Focus(); dialog.ShowDialog();
    }
    void Settings() => Settings(openSync: false);

    void Settings(bool openSync)
    {
        if (state == null || refreshSettings != null || overlay != null) return;
        var back = BackToPlan(() => settingsPage?.Close());
        back.Background = BackFill;
        var body = new StackPanel { MaxWidth = 620, Margin = new Thickness(24, 0, 24, 24) };
        var scroll = new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        var layout = ReadingColumn(scroll, back, scroll);
        layout.Background = Paper;
        ScrollBackdrop(layout, scroll, body, back);
        var dialog = SlideWindow.FullPage(layout, TimerVisibility);
        dialog.Owner = this;
        dialog.Title = "Settings";
        dialog.FontFamily = Body;
        dialog.FontSize = 16;
        dialog.Foreground = Ink;
        dialog.Resources["PlannerCanvas"] = Paper;
        dialog.KeyDown += (_, e) => { if (e.Key == Key.Escape) { e.Handled = true; dialog.Close(); } };
        var url = new TextBox { Text = state["url"]!.ToString() };
        var token = new PasswordBox();
        bool savingSync = false;
        bool EditingSync() => url.Text != state["url"]!.ToString() || token.Password != "";
        dialog.Closing += (_, e) =>
        {
            e.Cancel = savingSync || (EditingSync() &&
                !Confirm(dialog, Design.DiscardChanges, Design.SyncDevices, "Discard", Design.KeepEditing, true));
        };
        var heading = Text("Settings", Design.PageTitle);
        heading.FontWeight = FontWeights.SemiBold;
        heading.Margin = new Thickness(0, 16, 0, 16);
        body.Children.Add(heading);
        var refreshFocus = FocusSettings(body);
        var sync = SettingsGroup(body);
        var summary = Text("", Design.Metadata, Muted);
        var syncTitle = Text(Design.SyncDevices);
        var syncRow = ReadingRow(syncTitle, syncTitle, summary);
        syncRow.MinHeight = Design.DesktopTarget;
        sync.Children.Add(syncRow);
        var detail = Text("", 14, Muted);
        System.Windows.Automation.AutomationProperties.SetLiveSetting(detail, System.Windows.Automation.AutomationLiveSetting.Polite);
        sync.Children.Add(detail);
        bool saved = false;
        void DescribeSync()
        {
            var status = state["status"]!.ToString();
            var label = status == "Live" ? "Server connection verified" : status;
            summary.Text = label;
            var result = !saved || status == "Live" ? "" : status == "On device" ?
                "Sync disconnected. " : "Settings saved on this device. ";
            detail.Text = result + state["syncDetail"];
            detail.Foreground = status == "Check token" || state["issue"]!.ToString() != "" ? Danger : Muted;
            System.Windows.Automation.AutomationProperties.SetHelpText(token, status == "Check token" ? detail.Text : "");
            System.Windows.Automation.AutomationProperties.SetHelpText(url, status == "Check token" ? "" : detail.Text);
        }
        refreshSettings = () =>
        {
            DescribeSync();
            refreshFocus();
        };
        refreshSettings();
        Rule(sync);
        Field(sync, "Server URL", url, Symbol.Edit);
        Field(sync, "Pairing token", token, Symbol.Edit);
        var disconnect = Text(Design.DisconnectHint, Design.Metadata, Muted);
        sync.Children.Add(disconnect);
        void FocusSync()
        {
            if (state["status"]!.ToString() == "Check token") token.Focus();
            else url.Focus();
            sync.BringIntoView();
        }
        dialog.Loaded += (_, _) =>
        {
            if (openSync) FocusSync();
            else back.Focus();
        };
        var syncError = Text("", Design.Metadata, Danger);
        System.Windows.Automation.AutomationProperties.SetLiveSetting(syncError, System.Windows.Automation.AutomationLiveSetting.Polite);
        sync.Children.Add(syncError);
        var done = Btn("Save sync", null, Accent, Paper);
        done.Click += async (_, _) =>
        {
            if (savingSync || !EditingSync()) return;
            savingSync = true;
            body.IsEnabled = false;
            var request = new { op = "connect", url = url.Text.Trim(), token = token.Password };
            var result = await Task.Run(() => Call(request));
            body.IsEnabled = true;
            savingSync = false;
            if (result["error"] is { } issue)
            {
                syncError.Text = issue.ToString();
                syncError.Visibility = Visibility.Visible;
                syncError.BringIntoView();
                return;
            }
            Accept(result);
            // Saving writes the credentials locally. Leave the server status
            // visible while the engine checks them in the background.
            url.Text = state["url"]!.ToString();
            token.Clear();
            RefreshAction(justSaved: true);
            FocusSync();
        };
        void RefreshAction(bool justSaved = false)
        {
            if (saved != justSaved)
            {
                saved = justSaved;
                DescribeSync();
            }
            disconnect.Visibility = state["url"]!.ToString() == "" ? Visibility.Collapsed : Visibility.Visible;
            syncError.Visibility = Visibility.Collapsed;
            done.Visibility = EditingSync() ? Visibility.Visible : Visibility.Collapsed;
        }
        RefreshAction();
        url.TextChanged += (_, _) => RefreshAction();
        token.PasswordChanged += (_, _) => RefreshAction();
        done.IsDefault = true;
        done.HorizontalAlignment = HorizontalAlignment.Right;
        done.MinWidth = 92;
        done.Margin = new Thickness(0, 12, 0, 12);
        sync.Children.Add(done);
        if (Updates.Installed)
        {
            var feedback = Text("", Design.Metadata, Muted);
            feedback.Margin = new Thickness(4, 8, 4, 0);
            System.Windows.Automation.AutomationProperties.SetLiveSetting(feedback, System.Windows.Automation.AutomationLiveSetting.Polite);
            var updates = Btn("Check for updates", null, Surface);
            updates.Click += async (_, _) =>
            {
                updates.IsEnabled = false;
                feedback.Text = "Checking for updates…";
                var message = await Updates.Check();
                feedback.Text = message;
                updates.IsEnabled = true;
                if (!feedback.IsVisible) NotifyUpdate(message);
            };
            body.Children.Add(updates);
            body.Children.Add(feedback);
        }
        settingsPage = dialog;
        TimerVisibility();
        try { dialog.ShowDialog(); }
        finally
        {
            settingsPage = null;
            refreshSettings = null;
            TimerVisibility();
        }
    }
}
