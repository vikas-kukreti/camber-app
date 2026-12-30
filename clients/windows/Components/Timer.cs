using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;
using static Planner.Components.Theme;

namespace Planner.Components;

// The visible phase is a separate action from the task title. Reserve a
// complete phase and chevron through preparation, pause, focus and breaks.
sealed class TimerDisclosure : Button
{
    internal TimerDisclosure(string phase, string task, Brush signal, Action expand)
    {
        UI.StyleAction(this);
        var compact = UI.CompactPreparation(phase);
        var label = UI.Text(compact ?? phase, Design.Metadata, signal);
        const int arrowSize = 16;
        var arrow = UI.Glyph(UI.Symbol.Up, signal, arrowSize);
        arrow.Margin = new Thickness(2, 0, 0, 0);
        var line = new StackPanel { Orientation = Orientation.Horizontal, Children = { label, arrow } };
        if (compact != null)
        {
            // Use the leading inset for the symbol so the schedule target,
            // chevron and disclosure width stay in their existing slots.
            var pause = UI.Glyph(UI.Symbol.Pause, signal, 12);
            pause.Margin = new Thickness(-6, 0, 0, 0);
            line.Children.Insert(0, pause);
            AutomationProperties.SetName(label, phase);
        }
        Content = line;
        Background = Brushes.Transparent;
        Foreground = signal;
        // The chevron's drawing ends four units inside its box.
        Padding = new Thickness(10, 6, 6, 6);
        BorderThickness = new Thickness(0);
        Margin = new Thickness(8, 0, 0, 0);
        VerticalAlignment = VerticalAlignment.Center;
        Click += (_, _) => expand();
        ToolTip = $"{Design.ExpandTimer}: {task}";
        AutomationProperties.SetName(this, $"{Design.ExpandTimer}: {task}, {phase}");
        void Fit() => Width = UI.WidestLabel(Design.Metadata, "Starting focus", "Starting break",
            "Break paused", "Counting up") + arrowSize + arrow.Margin.Left + Padding.Left + Padding.Right + 6;
        Fit();
        OnTypeChange(this, Fit);
    }
}

static partial class UI
{
    internal const string PausedBeforeFocus = "Paused before focus", PausedBeforeBreak = "Paused before break";
    internal static string? CompactPreparation(string phase) => phase switch
    {
        PausedBeforeFocus => "Before focus",
        PausedBeforeBreak => "Before break",
        _ => null
    };

    // Reserve both verbs and all secondary actions so the primary target
    // never shifts when a session pauses, resumes or enters a break.
    internal static (Button Toggle, Button Finish) TransportButtons(bool running, bool expanded, Action toggle,
        bool task, bool rest, Action finish)
    {
        var primary = SymbolButton(running ? Symbol.Pause : Symbol.Play,
            running ? Design.PauseTimer : Design.ResumeTimer, toggle, Accent, Paper);
        // Keep the canvas-colored ring just inside the filled transport.
        primary.Resources["ActionFocusInset"] = new Thickness(2);
        var other = SymbolButton(task ? Symbol.Check : rest ? Symbol.Skip : Symbol.Stop,
            task ? Design.FinishTask : rest ? Design.SkipBreak : Design.EndSession, finish, Secondary, Ink);
        other.BorderThickness = new Thickness(0);
        if (task)
        {
            other.ToolTip = "Mark the task complete and end the timer";
            AutomationProperties.SetHelpText(other, other.ToolTip.ToString());
        }
        primary.MinHeight = other.MinHeight = expanded ? 54 : 48;
        if (expanded)
        {
            void Fit()
            {
                // Reserve the full button including its icon, gap, padding and
                // internal hit gutters for every phase at this text size.
                var chrome = 21 + 6 + primary.Padding.Left + primary.Padding.Right + 6;
                primary.MinWidth = Math.Max(174, chrome + WidestLabel(Design.ActionLabelSize, Design.PauseTimer, Design.ResumeTimer));
                other.MinWidth = Math.Max(174, chrome + WidestLabel(Design.ActionLabelSize,
                    Design.FinishTask, Design.SkipBreak, Design.EndSession));
            }
            Fit();
            OnTypeChange(primary, Fit);
        }
        return (primary, other);
    }

    // Let long task details scroll independently of the clock and transport.
    // Reserve the same secondary action area for a break as for a task.
    internal static Grid ExpandedPlayer(StackPanel summary, FrameworkElement? digits, StackPanel timing,
        StackPanel controls, StackPanel secondary, string endLabel)
    {
        var scroll = new ScrollViewer { Content = summary, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        summary.VerticalAlignment = VerticalAlignment.Bottom;
        summary.Margin = new Thickness(Design.GroupInset, 0, Design.GroupInset, 0);
        var face = new Border { Child = digits };
        var body = ReadingColumn(scroll, scroll, face, timing, controls, secondary);
        // Soften a partial line at the viewport edge without masking the
        // scrollbar or changing the measured height of the note or clock.
        var fade = new Border
        {
            Style = (Style)Application.Current.FindResource("TimerOverflowFade"),
            Background = Paper, Visibility = Visibility.Collapsed
        };
        body.Children.Add(fade);
        void UpdateFade()
        {
            fade.Visibility = !summary.IsKeyboardFocusWithin &&
                scroll.VerticalOffset < scroll.ScrollableHeight ? Visibility.Visible : Visibility.Collapsed;
            // Cover the last antialiased pixel at fractional viewport heights.
            fade.Height = Math.Min(TypeSize(10), scroll.ViewportHeight / 4) + 1;
            fade.Margin = new Thickness(0, 0, Math.Max(0, scroll.ActualWidth - scroll.ViewportWidth), -1);
        }
        scroll.ScrollChanged += (_, _) => UpdateFade();
        summary.IsKeyboardFocusWithinChanged += (_, _) => UpdateFade();
        body.Margin = new Thickness(24, 8, 24, 12);
        var clockRow = body.RowDefinitions[1];
        double pairedWidth = 0;
        void Arrange()
        {
            var separate = body.ActualWidth < pairedWidth;
            secondary.Orientation = separate ? Orientation.Vertical : Orientation.Horizontal;
            secondary.MinHeight = (separate ? 2 : 1) * Math.Max(Design.DesktopTarget, Math.Ceiling(TypeSize(20)) + 20);
            var tight = body.ActualHeight < TypeSize(350);
            controls.Margin = new Thickness(0, tight ? 12 : 42, 0, 6);
            if (digits != null)
            {
                // Share the remaining height with the note and next step.
                // Let enlarged text use two thirds on a short display.
                clockRow.Height = new GridLength(tight ? .48 : 1, GridUnitType.Star);
                face.Padding = new Thickness(0, tight ? 4 : 12, 0, tight ? 6 : 16);
            }
        }
        void Measure()
        {
            const int chrome = 21 + 6 + 2 * (14 + 3);
            pairedWidth = WidestLabel(Design.Metadata, Design.AddResumeNote, Design.EditResumeNote) +
                WidestLabel(Design.Metadata, endLabel) + 2 * chrome + Design.ControlGap;
            body.MaxWidth = Math.Max(620, TypeSize(420));
            body.MaxHeight = (digits == null ? 60 : 296) + TypeSize(180);
            clockRow.MaxHeight = digits == null ? 0 : 176;
            Arrange();
        }
        Measure();
        body.SizeChanged += (_, _) => Arrange();
        OnTypeChange(body, Measure);
        return body;
    }

    internal static Grid PlayerDetails(TextBlock clock, FrameworkElement grip, StackPanel details)
    {
        var content = ReadingRow(details, grip, details);
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        content.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetRow(details, 1);
        content.Children.Insert(0, clock);
        return content;
    }

    internal static Grid PlayerStrip(TextBlock clock, FrameworkElement grip, StackPanel details, Button expand,
        Button toggle, Button finish, Button more, Action<double, int>? fitPhase = null)
    {
        var actions = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center,
            Children = { toggle, finish } };
        var strip = ReadingRow(expand, expand, actions, more);
        more.VerticalAlignment = VerticalAlignment.Center;
        strip.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        strip.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        // A compact action has a 21-unit icon, six-unit gap, four-unit
        // padding on each side and three-unit internal hit gutters.
        const int chrome = 21 + 6 + 2 * (4 + 3);
        double primary = 0, secondary = 0, minimum = 0, stackedClock = 0;
        void Measure()
        {
            primary = WidestLabel(Design.ActionLabelSize, Design.PauseTimer, Design.ResumeTimer);
            secondary = WidestLabel(Design.ActionLabelSize, Design.FinishTask, Design.SkipBreak, Design.EndSession);
            // Count up can reach two-digit hours; a paused break uses a
            // longer phase but only minutes and seconds.
            var counting = WidestLabel(Design.Metadata, "Counting up  ");
            var longClock = counting + WidestLabel(18, "88:88:88");
            stackedClock = counting + WidestLabel(21, "88:88:88") + Design.MobileIcon + Design.DesktopTarget + 2 * 8 + 4 + 6 + 12;
            var pausedBreak = WidestLabel(Design.Metadata, "Break paused  ") + WidestLabel(18, "88:88");
            var compactActions = primary + secondary + 2 * chrome + Design.DesktopTarget;
            minimum = Math.Max(longClock, pausedBreak) + compactActions + 40;
            if (strip.ActualWidth > 0) Arrange(strip.ActualWidth);
        }
        void Arrange(double width)
        {
            var mode = WorkspaceLayout.PlayerAt(width);
            bool stacked = mode == PlayerLayout.Stacked || width < minimum;
            bool compact = !stacked && (mode == PlayerLayout.Compact || width < minimum + 48);
            var padding = stacked ? 12 : compact ? 4 : 7;
            toggle.Padding = finish.Padding = new Thickness(padding, 4, padding, 4);
            toggle.MinWidth = Math.Max(compact ? 96 : 106, primary + chrome + 2 * (padding - 4));
            finish.MinWidth = Math.Max(compact ? 120 : 132, secondary + chrome + 2 * (padding - 4));
            // More moves beside the clock when the transport is below it.
            // At the largest scale put the chevron beside the task only, so
            // even a two-digit hour count fits without shrinking the verbs.
            bool wideClock = stacked && width < stackedClock;
            bool compactClock = compact || wideClock;
            clock.FontSize = TypeSize(compactClock ? 18 : 21);
            Grid.SetRow(grip, wideClock ? 1 : 0);
            Grid.SetRowSpan(grip, wideClock ? 1 : 2);
            Grid.SetColumn(clock, wideClock ? 0 : 1);
            Grid.SetColumnSpan(clock, wideClock ? 2 : 1);
            details.Margin = compactClock ? new Thickness(3, 0, 4, 0) : new Thickness(6, 0, 6, 0);
            clock.Margin = wideClock ? new Thickness(0) : details.Margin;
            expand.Padding = new Thickness(compactClock ? 0 : 4, 0, 0, 0);
            expand.Margin = new Thickness(wideClock ? 7 : compact ? 2 : 8, 5, 0, stacked ? 0 : 5);
            more.Margin = new Thickness(0, 0, wideClock ? 0 : compact ? 4 : 8, 0);
            Grid.SetRow(actions, stacked ? 1 : 0);
            Grid.SetColumn(actions, stacked ? 0 : 1);
            Grid.SetColumnSpan(expand, stacked ? 2 : 1);
            Grid.SetColumnSpan(actions, stacked ? 3 : 1);
            actions.HorizontalAlignment = stacked ? HorizontalAlignment.Center : HorizontalAlignment.Right;
            actions.Margin = new Thickness(0, stacked ? 2 : 0, 0, stacked ? 5 : 0);
            // Adapt only the phase to the space left by the existing layout.
            // Preparation must never change the transport breakpoints.
            fitPhase?.Invoke(width - more.MinWidth - more.Margin.Right - (stacked ? 0 : toggle.MinWidth + finish.MinWidth)
                - expand.Margin.Left - expand.Padding.Left - 6 - (wideClock ? 0 : Design.MobileIcon)
                - clock.Margin.Left - clock.Margin.Right, compactClock ? 18 : 21);
        }
        Measure();
        OnTypeChange(strip, Measure);
        strip.SizeChanged += (_, e) => { if (e.WidthChanged) Arrange(e.NewSize.Width); };
        return strip;
    }

    internal static Action<double, int>? ClockLine(TextBlock display, Run digits, Brush signal, string phase, bool hidden)
    {
        if (display.Parent is Panel old) old.Children.Remove(display);
        display.Foreground = signal;
        display.TextWrapping = TextWrapping.NoWrap;
        Typography.SetNumeralAlignment(display, FontNumeralAlignment.Tabular);
        display.Inlines.Clear();
        var gap = hidden ? "" : "  ";
        var status = new Run(phase + gap);
        SizeRun(status, Design.Metadata);
        display.Inlines.Add(status);
        display.Inlines.Add(digits);
        if (CompactPreparation(phase) is not { } compact) return null;

        var pause = Glyph(Symbol.Pause, signal, Design.Metadata);
        pause.Margin = new Thickness(-2, 0, 0, -2);
        var marker = new InlineUIContainer(pause);
        double measuredSize = 0, required = 0;
        return (width, size) =>
        {
            // A rebuilt strip reuses the same clock and digits.
            var first = display.Inlines.FirstInline;
            if (first != status && first != marker) return;
            if (measuredSize != TypeSize(size))
            {
                measuredSize = TypeSize(size);
                // Only the five-second lead-in uses these labels.
                required = WidestLabel(Design.Metadata, phase + gap) + (hidden ? 0 : WidestLabel(size, "88:88"));
            }
            var shorten = width < required;
            if (shorten == (first == marker)) return;
            status.Text = (shorten ? compact : phase) + gap;
            if (shorten) display.Inlines.InsertBefore(status, marker);
            else display.Inlines.Remove(marker);
        };
    }

    internal static Grid ElapsedBar(Brush signal, bool visible, out ScaleTransform? progress)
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

    internal sealed class Dial : Grid
    {
        readonly Pen arc;
        public Pen? Track { get; init; }
        double value;
        public double Fraction
        {
            set { if (this.value != value) { this.value = value; InvalidateVisual(); } }
        }
        public Dial(int size, int stroke, Brush signal)
        {
            Width = Height = size;
            arc = new Pen(signal, stroke) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round };
        }
        protected override void OnRender(DrawingContext dc)
        {
            var c = Width / 2;
            var r = c - arc.Thickness / 2;
            dc.PushOpacity(value >= 1 || Track != null ? 1 : .21);
            dc.DrawEllipse(null, value >= 1 ? arc : Track ?? arc, new Point(c, c), r, r);
            dc.Pop();
            var angle = value * Math.Tau;
            Point At(double length) => new(c + length * Math.Sin(angle), c - length * Math.Cos(angle));
            if (value < 1 && value * Math.Tau * r >= 1)
            {
                var path = new StreamGeometry();
                using (var context = path.Open())
                {
                    context.BeginFigure(new Point(c, c - r), false, false);
                    context.ArcTo(At(r), new Size(r, r), 0, value > .5, SweepDirection.Clockwise, true, false);
                }
                dc.DrawGeometry(null, arc, path);
            }
        }
    }
}
