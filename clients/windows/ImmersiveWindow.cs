using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using Microsoft.Win32;
using Planner.Components;
using static Planner.Components.Theme;
using static Planner.Components.UI;

namespace Planner;

sealed class ImmersiveWindow : Window
{
    [DllImport("user32.dll")]
    static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int width, int height, uint flags);

    [DllImport("kernel32.dll")]
    static extern uint SetThreadExecutionState(uint flags);

    const uint Continuous = 0x80000000, DisplayRequired = 2;
    readonly TextBlock topic = Text("", Design.TimerTitle, ImmersiveTopic);
    readonly TextBlock digits = Text("", Design.TimerDigits * 2, ImmersiveDigits);
    readonly Grid clock = new() { Margin = new Thickness(0, Design.ControlGap, 0, 0) };
    readonly Viewbox group = new() { StretchDirection = StretchDirection.DownOnly };
    readonly TranslateTransform translation = new();
    readonly DispatcherTimer shift = new() { Interval = TimeSpan.FromSeconds(Design.ImmersiveShiftSeconds) };
    readonly Button exit;
    bool closing;
    int step;
    internal Button Opener { get; set; }

    internal ImmersiveWindow(Window owner, Button opener)
    {
        Owner = owner;
        Opener = opener;
        Title = Design.ImmersiveMode;
        ShowInTaskbar = false;
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        Background = Brushes.Black;
        Cursor = Cursors.None;
        ForceCursor = true;

        topic.TextAlignment = TextAlignment.Center;
        topic.TextTrimming = TextTrimming.CharacterEllipsis;
        topic.LineStackingStrategy = LineStackingStrategy.BlockLineHeight;
        digits.TextWrapping = TextWrapping.NoWrap;
        digits.TextAlignment = TextAlignment.Center;
        Typography.SetNumeralAlignment(digits, FontNumeralAlignment.Tabular);
        clock.Children.Add(new Viewbox { Child = digits, StretchDirection = StretchDirection.DownOnly,
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center });
        group.Child = new StackPanel { Children = { topic, clock } };
        group.RenderTransform = translation;
        group.SizeChanged += (_, _) => Position(false);
        void FitToDisplay()
        {
            // Leave travel on both axes, including at 225% text size. Fit the
            // digits independently so a long clock doesn't shrink the topic.
            var width = Math.Max(1, ActualWidth - 2 * Design.ImmersiveInset);
            var height = Math.Max(1, ActualHeight - 2 * Design.ImmersiveInset);
            topic.MaxWidth = width * .70;
            topic.FontSize = Math.Min(TypeSize(Design.TimerTitle), Math.Min(width * .06, height * .08));
            topic.LineHeight = Math.Ceiling(topic.FontSize * 1.32);
            topic.MaxHeight = 3 * topic.LineHeight;
            // Keep the same anchor as the reading crosses the hour boundary.
            clock.Width = Math.Min(width * .70, digits.FontSize * 4.5);
            clock.Height = Math.Min(height * .36, digits.FontSize * 1.33);
            group.MaxHeight = height * .72;
            Position(false);
        }
        SizeChanged += (_, _) => FitToDisplay();
        OnTypeChange(group, FitToDisplay);
        exit = new Button { Content = group, Template = (ControlTemplate)FindResource("ImmersiveExit"),
            HorizontalAlignment = HorizontalAlignment.Stretch, VerticalAlignment = VerticalAlignment.Stretch,
            FocusVisualStyle = null };
        AutomationProperties.SetName(exit, Design.ExitImmersive);
        AutomationProperties.SetAcceleratorKey(exit, "Esc");
        exit.Click += (_, _) => Close();
        Content = exit;
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.Escape) return;
            e.Handled = true;
            Close();
        };
        shift.Tick += (_, _) =>
        {
            step = (step + 1) % Design.ImmersivePositions.Length;
            Position(SystemParameters.ClientAreaAnimation);
        };
        SourceInitialized += (_, _) => CoverMonitor();
        DpiChanged += (_, _) => Dispatcher.InvokeAsync(() =>
        {
            if (closing) return;
            CoverMonitor();
            FitToDisplay();
        });
        Deactivated += (_, _) =>
        {
            if (closing) return;
            // Blank immediately. Destroying an owned HWND inside WM_ACTIVATE
            // can give its owner focus before the new foreground window gets it.
            Content = null;
            Dispatcher.InvokeAsync(Dismiss);
        };
        StateChanged += (_, _) => { if (WindowState == WindowState.Minimized) Dismiss(); };
        Closing += (_, _) => closing = true;
        Closed += (_, _) =>
        {
            closing = true;
            if (!shift.IsEnabled) return;
            SystemEvents.DisplaySettingsChanged -= DisplayChanged;
            SystemEvents.SessionSwitch -= SessionChanged;
            SystemEvents.PowerModeChanged -= PowerChanged;
            shift.Stop();
            System.IO.File.AppendAllText("evidence/checks.txt",$"Display released: previous {SetThreadExecutionState(Continuous):x}\n");
        };
    }

    internal void Present()
    {
        // Initial monitor sizing can raise Loaded before Show has activated
        // this HWND. Check activation once the native show operation returns.
        Show();
        if (closing) return;
        if (!IsActive) { Close(); return; }
        CoverMonitor();
        exit.Focus();
        System.IO.File.AppendAllText("evidence/checks.txt",$"Display acquired: previous {SetThreadExecutionState(Continuous | DisplayRequired):x}\n");
        shift.Start();
        SystemEvents.DisplaySettingsChanged += DisplayChanged;
        SystemEvents.SessionSwitch += SessionChanged;
        SystemEvents.PowerModeChanged += PowerChanged;
    }

    // Native monitor coordinates cover the taskbar, including on a display
    // left of the primary one. Never make the window topmost or reactivate it.
    void CoverMonitor()
    {
        if (closing) return;
        var bounds = System.Windows.Forms.Screen.FromHandle(new WindowInteropHelper(Owner).Handle).Bounds;
        const uint noZOrder = 4, noActivate = 16, noOwnerZOrder = 512;
        SetWindowPos(new WindowInteropHelper(this).Handle, IntPtr.Zero, bounds.X, bounds.Y,
            bounds.Width, bounds.Height, noZOrder | noActivate | noOwnerZOrder);
    }

    void Dismiss() { if (!closing) Close(); }
    void DisplayChanged(object? sender, EventArgs e) => Dispatcher.InvokeAsync(CoverMonitor);
    void SessionChanged(object sender, SessionSwitchEventArgs e)
    {
        if (e.Reason is SessionSwitchReason.SessionLock or SessionSwitchReason.ConsoleDisconnect or SessionSwitchReason.RemoteDisconnect)
            Dispatcher.InvokeAsync(Dismiss);
    }
    void PowerChanged(object sender, PowerModeChangedEventArgs e)
    {
        if (e.Mode == PowerModes.Suspend) Dispatcher.InvokeAsync(Dismiss);
    }

    internal void Update(string title, string phase, string label, string description)
    {
        topic.Text = title;
        digits.Text = label;
        clock.Visibility = label.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        AutomationProperties.SetName(digits, description);
        // The break phase already names the topic. A task named “Break”
        // still needs its title when the phase is Focusing or Paused.
        var status = title == Design.OnBreak && phase.Contains(Design.OnBreak, StringComparison.OrdinalIgnoreCase)
            ? phase : $"{title}, {phase}";
        AutomationProperties.SetItemStatus(exit, description.Length == 0 ? status : $"{status}, {description}");
    }

    internal Viewbox Group => group;
    internal string Digits => digits.Text;
    internal string Topic => topic.Text;
    internal TextBlock TitleBlock => topic;
    internal TextBlock NumberBlock => digits;
    internal Grid ClockBox => clock;
    internal void TestMove(int index,bool animated) { step=index; Position(animated); }
    void Position(bool animate)
    {
        var (x, y) = ImmersiveLayout.Offset(step, ActualWidth, ActualHeight, group.ActualWidth, group.ActualHeight);
        Move(TranslateTransform.XProperty, x);
        Move(TranslateTransform.YProperty, y);
        void Move(DependencyProperty axis, double target)
        {
            var current = (double)translation.GetValue(axis);
            translation.SetValue(axis, target);
            translation.BeginAnimation(axis, animate && current != target
                ? new DoubleAnimation(current, target, TimeSpan.FromMilliseconds(Design.PhaseMs))
                {
                    EasingFunction = new QuadraticEase { EasingMode = EasingMode.EaseInOut },
                    FillBehavior = FillBehavior.Stop
                } : null);
        }
    }
}
