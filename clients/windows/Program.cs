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
using static Planner.Components.Theme;
using static Planner.Components.UI;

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
    TextBlock clock = Text("", 21);
    Button? expandTimer;
    TextBlock? largeClock;
    readonly Border player = new();
    ScaleTransform? focusProgress, miniProgress;
    Action? refreshSettings;
    ImmersiveWindow? immersive;
    string? expandedNext;
    bool needsDraw;
    bool plannerVisible => IsVisible && WindowState != WindowState.Minimized &&
        (overlay == null || travel != null);
    JsonNode? state;
    JsonNode? session => state?["session"];
    DateTime lastDay = DateTime.Today;
    string day => selected.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
    static string Today => DateTime.Today.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
    void ApplyAppearance()
    {
        RefreshType();
        refreshBackdrop?.Invoke();
        if (!RefreshTheme()) return;
        UpdateSessionColors(animate: false);
        LoadDesk();
    }
    void PreferencesChanged(object? sender, Microsoft.Win32.UserPreferenceChangedEventArgs args) =>
        Dispatcher.InvokeAsync(ApplyAppearance);
    public Agenda()
    {
        LoadDesk();
        Title = Brand.Name; MinWidth = 580;
        // Keep a scrollable task area between the heading and stacked player
        // even at the largest Windows text size.
        void ResizeForType() => MinHeight = Math.Max(480, Math.Min(SystemParameters.WorkArea.Height, 230 + TypeSize(200)));
        ResizeForType();
        OnTypeChange(this, ResizeForType);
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
            if (overlay != null)
            {
                if (e.ChangedButton == MouseButton.XButton1) { CollapseTimer(); e.Handled = true; }
                return;
            }
            if (e.ChangedButton != MouseButton.XButton1 || !inSettings && (!navigation.CanGoBack || state?["breakPrompt"] != null)) return;
            Back();
            e.Handled = true;
        };
        PreviewKeyDown += (_, e) =>
        {
            if (overlay != null)
            {
                if (e.Key is Key.Escape or Key.BrowserBack || e.SystemKey == Key.Left && Keyboard.Modifiers == ModifierKeys.Alt)
                {
                    e.Handled = true;
                    if (!e.IsRepeat) CollapseTimer();
                }
                else if (Keyboard.Modifiers == ModifierKeys.Control && e.Key == Key.K)
                {
                    e.Handled = true;
                    if (travel == null && !e.IsRepeat) SessionEntry();
                }
                else if (travel != null) e.Handled = true;
                return;
            }
            if (state == null || !inSettings && state["breakPrompt"] != null) return;
            if (e.Key == Key.Escape && Keyboard.Modifiers == ModifierKeys.None && capturePanel.IsVisible)
            {
                HideCapture();
                e.Handled = true;
                return;
            }
            if (e.Key == Key.Escape && Keyboard.Modifiers == ModifierKeys.None && dismissDaySummary != null)
            {
                dismissDaySummary();
                e.Handled = true;
                return;
            }
            if ((inSettings || navigation.CanGoBack) &&
                (e.Key is Key.Escape or Key.BrowserBack && Keyboard.Modifiers == ModifierKeys.None ||
                 e.SystemKey == Key.Left && Keyboard.Modifiers == ModifierKeys.Alt))
            {
                if (!e.IsRepeat) Back();
                e.Handled = true;
                return;
            }
            if (inSettings && (Keyboard.Modifiers == ModifierKeys.Control && (e.Key == Key.N || e.Key == Key.K && session == null) ||
                Keyboard.Modifiers == (ModifierKeys.Control | ModifierKeys.Shift) && e.Key == Key.M))
            {
                e.Handled = true;
                if (e.IsRepeat || !LeaveSettings() || state["breakPrompt"] != null) return;
            }
            if (Keyboard.Modifiers == (ModifierKeys.Control | ModifierKeys.Shift))
            {
                if (e.Key == Key.M)
                {
                    if (page != Page.Upcoming) Navigate(Page.Upcoming);
                    if (location.Overview)
                    {
                        ChooseDate();
                        e.Handled = true;
                        return;
                    }
                    toggleMonth?.Invoke();
                    viewport.ScrollToTop();
                }
                else if (e.Key == Key.P && session == null) StartPomodoro();
                else return;
            }
            else if (Keyboard.Modifiers != ModifierKeys.Control) return;
            else if (e.Key >= Key.D1 && e.Key <= Key.D4)
            {
                if (!e.IsRepeat) Navigate((Page)(e.Key - Key.D1));
            }
            else if (e.Key == Key.N) Editor(null, capture: inboxOpen);
            else if (e.Key == Key.K)
            {
                if ((inSettings || page == Page.Progress) && session != null) SessionEntry();
                else
                {
                    if (page == Page.Progress) Navigate(Page.Today);
                    ShowCapture();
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
            if (inSettings)
            {
                Restore();
                if (!LeaveSettings()) return;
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
        if (await Send(request) && !inSettings && source == location && (page == Page.Today || inboxOpen) &&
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
        if (immersive != null && !FocusPlan.SameTimer(previous, session)) immersive.Close();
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
            if (!inSettings) viewport.ScrollToTop();
            if (!IsActive && immersive?.IsActive != true)
                Notify(promptHeading, Design.WhatsNext);
        }
        if (change)
        {
            morningId = null;
            if (session != null) DismissNotice();
            if (!prompt && !IsActive && immersive?.IsActive != true && (session != null || finished) &&
                !OwnedWindows.OfType<Window>().Any(w => w.IsActive))
            {
                Notify(session == null ? "Session complete" :
                    Preparing(session) && session["pause"] == null && !hideTime ? $"{Phase(session)} 5 seconds" : Phase(session),
                    SessionTitle((session ?? previous)!), timeout: 3000);
            }
            if (overlay != null && !FocusPlan.SameTimer(previous, session)) FinishTravel(false);
        }
        // Tray updates shouldn't create controls that no one can see.
        needsDraw = true;
        if (overlay != null && session != null)
        {
            // The engine can only suggest from its current plan. Compare with
            // what was displayed, even when the session itself hasn't changed.
            var upcoming = BreakPreview(session);
            if (change || edited || !JsonNode.DeepEquals(previous, session) || expandedNext != upcoming)
                overlay.Child = TimerCard(session, true, upcoming);
        }
        TimerVisibility();
        if (change && plannerVisible && session != null && travel == null) Appear(timerRow);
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
    string Phase(JsonNode s, bool withCountdown = true)
    {
        bool rest = (bool)s["resting"]!;
        if (s["pause"] != null)
        {
            if (Preparing(s)) return rest ? PausedBeforeBreak : PausedBeforeFocus;
            return rest ? "Break paused" : Design.Paused;
        }
        if (FocusPlan.CountingUp(s)) return "Counting up";
        if (Preparing(s)) return hideTime || !withCountdown ? (rest ? "Starting break" : "Starting focus") :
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
            (plannerVisible || overlay != null && IsVisible && WindowState != WindowState.Minimized || updateTrayClock != null);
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
        travel?.InvalidateVisual();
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
        immersive?.Update(FocusPlan.Topic(session), Phase(session), label, description);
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
            clock.Text = label;
            var status = hideTime ? Phase(session) : $"{Phase(session)}, {description}";
            System.Windows.Automation.AutomationProperties.SetName(clock, status);
            if (expandTimer != null) System.Windows.Automation.AutomationProperties.SetItemStatus(expandTimer, status);
            if (miniProgress != null) miniProgress.ScaleX = elapsed;
        }
    }
    void EnterImmersive(JsonNode shown, Button opener)
    {
        if (immersive != null || session?["id"]?.ToString() != shown["id"]!.ToString() ||
            Window.GetWindow(opener) is not { IsActive: true, IsEnabled: true } owner) return;
        // A separate owned HWND keeps both the planner's normal/maximized
        // placement and the existing expanded page intact.
        var window = immersive = new ImmersiveWindow(owner, opener);
        window.Closed += (_, _) =>
        {
            immersive = null;
            Dispatcher.InvokeAsync(() =>
            {
                if (owner.IsActive && window.Opener.IsVisible) window.Opener.Focus();
            }, DispatcherPriority.Input);
        };
        UpdateClock();
        window.Present();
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

    FrameworkElement TimerCard(JsonNode s, bool expanded) =>
        TimerCard(s, expanded, BreakPreview(s));

    FrameworkElement TimerCard(JsonNode s, bool expanded, string? upcoming)
    {
        void Track(Control button, string action) => TrackFocus(button, (s["id"]!.ToString(), expanded, action));
        bool running = s["pause"] == null, rest = (bool)s["resting"]!;
        if (expanded) expandedNext = upcoming;
        var signal = phaseInk;
        var title = s["title"]!.ToString();
        var current = SessionTask(s);
        bool timed = !hideTime && !FocusPlan.CountingUp(s);
        void Stop() => Control("stop", s);
        var (toggle, finish) = TransportButtons(running, expanded, () => Control(running ? "pause" : "resume", s),
            current != null, rest, current == null ? Stop : () => FinishTask(s));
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
        var privacy = new MenuAction(TimeAction, ToggleTime, Symbol.Clock);
        if (!expanded)
        {
            var grip = Glyph(Symbol.Up, signal, Design.MobileIcon);
            clock = SingleLine("", 21, signal);
            System.Windows.Documents.Typography.SetNumeralAlignment(clock, FontNumeralAlignment.Tabular);
            clock.Visibility = hideTime ? Visibility.Collapsed : Visibility.Visible;
            var details = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            var status = PhaseLabel(details, signal, Phase(s));
            // A full interval description can crowd the task out of a
            // one-line preview. Keep it in the tooltip and expanded view.
            var description = upcoming == null ? SessionTitle(s) : $"{Design.NextUp} · {upcoming}";
            var task = SingleLine(rest && FocusPlan.Remaining(s) > 0 ? $"{Design.NextUp} · {title}" : description, Design.TaskTitle);
            task.HorizontalAlignment = status.HorizontalAlignment = HorizontalAlignment.Left;
            task.ToolTip = description;
            details.Children.Add(status);
            details.Children.Add(task);
            var track = ElapsedBar(signal, timed, out miniProgress);
            var expand = expandTimer = RowButton(PlayerDetails(clock, grip, details, track), Expand);
            expand.Foreground = signal;
            Track(expand, "expand");
            expand.ToolTip = $"{Design.ExpandTimer}: {description}";
            System.Windows.Automation.AutomationProperties.SetName(expand, expand.ToolTip.ToString());
            var actions = new List<MenuAction>();
            if (retained != null) actions.Add(new(FocusPlan.ContinueTask, ContinueTask, Symbol.Play));
            if (current != null) actions.Add(new(EndAndKeepOpen, Stop, Symbol.Stop));
            actions.Add(new("Capture a distraction", () => SessionEntry(), Symbol.Add));
            if (current != null)
            {
                actions.Add(new(ResumeNoteAction(current), () => SessionEntry(current), Symbol.Edit));
                actions.Add(new(Design.EditTask, () => Editor(current), Symbol.Edit));
                if (current["day"]!.ToString() == "")
                    actions.Add(new("Schedule for today", () => Schedule(current), Symbol.Schedule));
                else if (string.CompareOrdinal(current["day"]!.ToString(), Today) < 0)
                    actions.Add(new(Design.MoveToToday, () => MoveToToday(current), Symbol.Schedule));
            }
            Button more = null!;
            // Let the native context menu return activation to the planner
            // before showing another window. Recheck the session and owner then.
            actions.Add(new(Design.ImmersiveMode, () => Dispatcher.InvokeAsync(
                () => EnterImmersive(s, more), DispatcherPriority.ContextIdle), Symbol.Eye));
            actions.Add(privacy);
            more = MenuButton(Symbol.More, "Timer options", signal, actions.ToArray());
            if (immersive != null && overlay == null) immersive.Opener = more;
            if (current != null) System.Windows.Automation.AutomationProperties.SetHelpText(more, EndAndKeepOpen);
            Track(more, "more");
            var card = new StackPanel();
            if (current?["resumeNote"]?.ToString() is { Length: > 0 } noteText)
            {
                var label = SingleLine("Resume: " + noteText, Design.Metadata, signal);
                var resume = Btn(label, () => SessionEntry(current), Brushes.Transparent);
                resume.HorizontalContentAlignment = HorizontalAlignment.Left;
                System.Windows.Automation.AutomationProperties.SetName(resume, Design.EditResumeNote);
                Track(resume, "note");
                card.Children.Add(resume);
            }
            card.Children.Add(PlayerStrip(clock, grip, details, expand, toggle, finish, more));
            var surface = Card(card, phaseField, new Thickness(0), margin: new Thickness(0, 10, 0, 0));
            compactParts = new(surface, status, task, hideTime ? null : clock, timed ? track : null, toggle, finish,
                [grip, more], Note: card.Children.OfType<Button>().FirstOrDefault());
            return surface;
        }
        var layout = new DockPanel { Background = Paper };
        var stack = new StackPanel();
        var back = BackToPlan(() => CollapseTimer());
        Track(back, "back");
        var capture = SymbolButton(Symbol.Add, "Capture a distraction", () => SessionEntry(), Paper, Accent, out var captureLabel);
        capture.ToolTip = "Save to Inbox (Ctrl+K)";
        var eye = IconButton(Symbol.Eye, Design.ImmersiveMode, ink: Muted);
        eye.Click += (_, _) => EnterImmersive(s, eye);
        if (immersive != null) immersive.Opener = eye;
        var options = MenuButton(Symbol.More, "Timer options", Muted, privacy);
        capture.Margin = eye.Margin = new Thickness(0, 14, 0, 4);
        options.Margin = new Thickness(0, 14, 20, 4);
        Track(capture, "capture");
        Track(eye, "immersive");
        Track(options, "more");
        var toolbar = ReadingRow(back, back, capture, eye, options);
        void FitToolbar()
        {
            var required = WidestLabel(Design.ActionLabelSize, Design.BackToPlan) +
                WidestLabel(Design.ActionLabelSize, captureLabel.Text) + 2 * (61 + Design.DesktopTarget) + 40;
            var compact = toolbar.ActualWidth < required;
            captureLabel.Visibility = compact ? Visibility.Collapsed : Visibility.Visible;
            capture.Padding = compact ? new Thickness(0) : back.Padding;
        }
        toolbar.SizeChanged += (_, _) => FitToolbar();
        OnTypeChange(toolbar, FitToolbar);
        Docked(layout, toolbar, Dock.Top);
        var recovery = SyncRecovery(expanded: true);
        Track(recovery, "sync");
        Docked(layout, recovery, Dock.Top);
        void Center(StackPanel parent, TextBlock text)
        {
            text.TextAlignment = TextAlignment.Center;
            parent.Children.Add(text);
        }
        var phase = Text(Phase(s), Design.PhaseLabel, signal);
        phase.HorizontalAlignment = HorizontalAlignment.Center;
        phase.Margin = new Thickness(0, 0, 0, 12);
        Center(stack, phase);
        var heading = Text(rest ? Design.BreakTitle : title, Design.TimerTitle);
        heading.HorizontalAlignment = HorizontalAlignment.Center;
        Center(stack, heading);
        if (current?["resumeNote"]?.ToString() is { Length: > 0 } savedNote)
        {
            var note = Text("Resume: " + savedNote, Design.SectionTitle, signal);
            note.MaxWidth = 700;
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
                const double focusInset = 4;
                var check = new CheckBox
                {
                    Content = Text(label, 16), HorizontalAlignment = HorizontalAlignment.Center,
                    VerticalContentAlignment = VerticalAlignment.Center, MinHeight = Design.DesktopTarget,
                    Margin = new Thickness(0, 0, 0, focusInset),
                    Foreground = Ink, Cursor = Cursors.Hand
                };
                // Tab can jump straight to the step from above the scrolling note.
                // Include the native focus outline in the reveal request.
                check.GotKeyboardFocus += (_, _) => check.BringIntoView(
                    new Rect(0, -focusInset, check.ActualWidth, check.ActualHeight + 2 * focusInset));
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
        var digits = hideTime ? null : new Viewbox { Child = largeClock, StretchDirection = StretchDirection.DownOnly,
            HorizontalAlignment = HorizontalAlignment.Center };
        var timing = new StackPanel();
        focusProgress = null;
        Grid? elapsedBar = null;
        if (timed)
        {
            var bar = elapsedBar = ElapsedBar(signal, true, out focusProgress);
            bar.MaxWidth = 430;
            bar.Margin = new Thickness(0, 0, 0, 10);
            timing.Children.Add(bar);
            var end = FocusPlan.LocalEnd(s, DateTimeOffset.Now);
            var detail = !running || Preparing(s) ? $"{((long)s["end"]! - (long)s["start"]!) / 60000} min {(rest ? "break" : "focus")}" :
                rest || (int)s["rest"]! == 0 ? $"Ends {end:t}" : $"{s["rest"]} min break at {end:t}";
            Center(timing, Text(detail, Design.Metadata, Muted));
        }
        var controls = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center };
        controls.Children.Add(toggle);
        controls.Children.Add(finish);
        var secondary = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center };
        if (retained != null)
        {
            var continueTask = SymbolButton(Symbol.Play, FocusPlan.ContinueTask, ContinueTask, Brushes.Transparent, signal);
            DescribeStart(continueTask, StartMinutes(retained), $"End break and continue {retained["title"]}");
            Track(continueTask, "continue");
            secondary.Children.Add(continueTask);
        }
        if (current != null)
        {
            var stop = SymbolButton(Symbol.Stop, EndAndKeepOpen, Stop, Paper, Muted, Design.Metadata);
            var note = SymbolButton(Symbol.Edit, ResumeNoteAction(current), () => SessionEntry(current), Paper, Accent, Design.Metadata);
            Track(stop, "stop");
            Track(note, "note");
            secondary.Children.Add(note);
            secondary.Children.Add(stop);
        }
        var body = ExpandedPlayer(stack, digits, timing, controls, secondary, EndAndKeepOpen);
        layout.Children.Add(body);
        expandedParts = new(layout, phase, heading, digits, elapsedBar, toggle, finish,
            [toolbar, recovery], stack, secondary, timing.Children.OfType<TextBlock>().FirstOrDefault());
        backToPlan = back;
        return layout;
    }

    void CenterScene() => scene.MinHeight = inSettings || scene.Child == null || page != Page.Today || state?["breakPrompt"] != null
        ? 0 : Math.Max(0, viewport.ActualHeight - 10);

    void Draw(JsonNode? focusSuggestion = null)
    {
        if (state == null) return;
        needsDraw = false;
        updateFocusTime = null;
        compactParts = null;
        expandTimer = null;
        miniProgress = null;
        taskButtons.Clear();
        header.Children.Clear(); rows.Children.Clear(); calendarPanel.Child = null;
        tickProgress = null;
        scene.MinHeight = 0;
        arrangePlan = null;
        var tasks = state["tasks"]!.AsArray().OfType<JsonNode>();
        toggleMonth = null;
        sidebar.Visibility = inSettings || state["breakPrompt"] == null ? Visibility.Visible : Visibility.Collapsed;
        if (settingsBody != null)
        {
            updateSidebar?.Invoke(tasks.Count(t => t["day"]!.ToString() == "" && !(bool)t["done"]!));
            PageHeader("Settings");
            if (scene.Child != settingsBody) scene.Child = settingsBody;
            SetActions();
            return;
        }
        if (state["breakPrompt"] is { } prompt)
        {
            dismissDaySummary = null;
            capturePanel.Visibility = Visibility.Collapsed;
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
        if (inboxOpen || page == Page.Progress || location.PlanningTomorrow)
        {
            scene.Child = null;
            if (page == Page.Progress) DrawProgress();
            else
            {
                PageHeader(page.ToString());
                if (inboxOpen) DrawInbox(inbox, pinned);
                else if (location.ChoosingDate) DrawCalendar(tasks, series);
                else
                {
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
                    var count = counts[group];
                    var caption = open.Count == 0 ? $"{Design.AllDone} · {count} {(count == 1 ? "task" : "tasks")}" : $"Completed · {count}";
                    rows.Children.Add(Disclosure(caption, !folded, () => { folded = !folded; Draw(); }, focused));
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
            var body = new StackPanel();
            var title = Text(t["title"]!.ToString(), Design.TaskTitle, featured ? FeaturedInk : done ? Muted : Ink);
            if (done) title.TextDecorations = TextDecorations.Strikethrough;
            if (featuredMinutes is int duration)
            {
                title.FontWeight = FontWeights.SemiBold;
                title.TextTrimming = TextTrimming.CharacterEllipsis;
                OnArrangePlan(() =>
                {
                    title.FontSize = TypeSize(compactPlan ? 20 : 22);
                    title.LineHeight = TypeSize(compactPlan ? 26 : 28);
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
                meta = meta.Length > 0 ? $"{date} · {meta}" : date;
                details = $"{Design.Overdue} · {details}";
            }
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
                    body.Children.Add(new WrapPanel { Children = { metadata, worked } });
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
            var edit = TaskButton(body, preview ? ViewTask : Edit, t, preview, active);
            var move = overdue ? ScheduleButton(t, true, edit, meta) : null;
            var namePrefix = preview ? "View " : "Edit ";
            if (featured)
            {
                details += "\nCtrl+Enter to start";
                edit.ToolTip = $"{title.Text}\n{details}";
            }
            else if (details.Length > 0) edit.ToolTip = details;
            System.Windows.Automation.AutomationProperties.SetName(edit, namePrefix + title.Text);
            System.Windows.Automation.AutomationProperties.SetHelpText(edit, t == suggestion ? $"{Design.Suggested}. {details}" : details);
            if (featured)
            {
                var feature = Card(ReadingRow(edit, leading, edit, trailing), FeaturedField,
                    new Thickness(6, 4, 8, 4), Design.BannerRadius);
                feature.MinHeight = 80;
                feature.Margin = new Thickness(0, 0, 0, 8);
                rows.Children.Add(feature);
            }
            else groupRows.Children.Add(TaskRow(groupRows.Children.Count, counts[group], leading, edit, move, trailing));
        }
        SetActions();
        completedVisible = !folded && counts.ContainsKey("Completed");
    }

    void ShowProblem(string message, string title)
    {
        var owner = Application.Current.Windows.OfType<Window>().FirstOrDefault(w => w.IsActive) ?? this;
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
            var nextDay = compact ? Design.NextDay.Replace(' ', '\u00a0') : Design.NextDay;
            // Prefer a line break before the range over one at the en dash.
            var dash = compact ? "\u2060–\u2060" : "–";
            parts.Add(minutes == 0 ? $"{start:HH:mm}" :
                $"{start:HH:mm}{dash}{end:HH:mm}" + (end.Date > start.Date ? " " + nextDay : ""));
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
        var error = Text("", Design.Metadata, Danger);
        System.Windows.Automation.AutomationProperties.SetLiveSetting(error, System.Windows.Automation.AutomationLiveSetting.Polite);
        Control? invalidField = null;
        void Invalid(Control field, string message)
        {
            if (invalidField != null) System.Windows.Automation.AutomationProperties.SetItemStatus(invalidField, "");
            invalidField = field;
            System.Windows.Automation.AutomationProperties.SetItemStatus(field, message);
            error.Text = message;
            Reveal(field);
        }
        void ClearError(object? sender)
        {
            if (sender != invalidField) return;
            if (invalidField != null) System.Windows.Automation.AutomationProperties.SetItemStatus(invalidField, "");
            invalidField = null;
            error.Text = "";
        }
        void ClearValidation(object? sender, RoutedEventArgs _) => ClearError(sender);
        var draftDay = capture ? "" : DayKey(captureDate);
        var draft = t == null ? drafts.GetValueOrDefault(draftDay, "") : "";
        var title = Sized(new TextBox { Text = t?["title"]?.ToString() ?? draft,
            FontFamily = Body, FontWeight = FontWeights.Normal }, Design.TaskTitle);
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
        var schedule = Card(details, padding: new Thickness(Design.GroupInset, 4, Design.GroupInset, Design.GroupInset),
            margin: new Thickness(0, 8, 0, 0));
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
        if (t != null)
        {
            var delete = Btn("Delete task", async () =>
            {
                bool repeating = t["repeat"]!.ToString() != "none";
                var detail = repeating ? Design.SeriesHint : "";
                if (FocusPlan.IsActive(session, t))
                    detail += (repeating ? "\n\n" : "") + Design.DeleteTimer;
                if (!Confirm(dialog, repeating ? Design.DeleteSeries : "Delete this task?", detail, "Delete", destructive: true)) return;
                await Commit(new { op = "delete", target = t["id"], version = t["version"], today = Today });
            }, Paper, error.Foreground);
            actions.Children.Add(delete);
            void PlaceDelete() => DockPanel.SetDock(delete, TypeSize(Design.ActionLabelSize) > 21 ? Dock.Top : Dock.Left);
            PlaceDelete();
            OnTypeChange(actions, PlaceDelete);
        }
        Docked(actions, CancelButton(quiet: true), Dock.Left);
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
        if (state == null || overlay != null) return;
        if (inSettings)
        {
            if (openSync) focusSync?.Invoke();
            else { settingsItem.Focus(); viewport.ScrollToTop(); }
            return;
        }
        beforeSettings = Origin();
        settingsOpener = Keyboard.FocusedElement as Control;
        var body = new StackPanel();
        Sized(body, Design.SectionTitle);
        body.Resources["PlannerCanvas"] = Paper;
        var url = new TextBox { Text = state["url"]!.ToString() };
        var token = new PasswordBox();
        bool savingSync = false;
        bool EditingSync() => url.Text != state["url"]!.ToString() || token.Password != "";
        canLeaveSettings = () => !savingSync && (!EditingSync() ||
            Confirm(this, Design.DiscardChanges, Design.SyncDevices, "Discard", Design.KeepEditing, true));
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
        focusSync = FocusSync;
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
        settingsBody = body;
        settingsItem.Focus();
        refreshSync?.Invoke();
        ShowLocation();
        if (openSync) Dispatcher.InvokeAsync(() => focusSync?.Invoke(), DispatcherPriority.Input);
    }
}
