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

    // Keep the same command, automation name and glyph at both sizes.
    internal static (Button Toggle, Button Finish) TransportButtons(bool running, bool expanded, Action toggle,
        bool task, bool rest, Action finish)
    {
        Button Transport(string icon, string name, Action action, Brush fill, Brush ink)
        {
            if (expanded) return SymbolButton(icon, name, action, fill, ink);
            var button = IconButton(icon, name, action, ink, fill: fill);
            button.Width = button.Height = WorkspaceLayout.TransportTarget;
            return button;
        }
        var primary = Transport(running ? Symbol.Pause : Symbol.Play,
            running ? Design.PauseTimer : Design.ResumeTimer, toggle, Accent, Paper);
        // Keep the canvas-colored ring just inside the filled transport.
        primary.Resources["ActionFocusInset"] = new Thickness(2);
        var other = Transport(task ? Symbol.Check : rest ? Symbol.Skip : Symbol.Stop,
            task ? Design.FinishTask : rest ? Design.SkipBreak : Design.EndSession, finish, Secondary, Ink);
        if (task)
        {
            other.ToolTip = "Mark the task complete and end the timer";
            AutomationProperties.SetHelpText(other, other.ToolTip.ToString());
        }
        if (expanded)
        {
            primary.MinHeight = other.MinHeight = 54;
            other.BorderThickness = new Thickness(0);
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

    internal static Grid PlayerDetails(TextBlock clock, StackPanel details, Grid track)
    {
        var content = ReadingRow(details, details, clock);
        details.Margin = new Thickness(0, 0, Design.ControlGap, 0);
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        content.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetRow(track, 1);
        Grid.SetColumnSpan(track, 2);
        content.Children.Add(track);
        return content;
    }

    internal static Grid PlayerStrip(TextBlock clock, Button expand, Button toggle, Button finish, Button more)
    {
        more.Width = more.Height = WorkspaceLayout.TransportTarget;
        var actions = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center,
            Children = { toggle, finish, more } };
        var strip = ReadingRow(expand, expand, actions);
        strip.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        strip.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        double textWidth = 0;
        void Measure()
        {
            // Reserve a full phase and two-digit hours across phase changes.
            textWidth = WidestLabel(Design.Metadata, "Starting focus", "Starting break", "Counting up", "Break paused");
            if (clock.Visibility != Visibility.Collapsed) textWidth += WidestLabel(21, "88:88:88");
            if (strip.ActualWidth > 0) Arrange(strip.ActualWidth);
        }
        void Arrange(double width)
        {
            var mode = WorkspaceLayout.PlayerAt(width, textWidth);
            bool stacked = mode == PlayerLayout.Stacked;
            clock.FontSize = TypeSize(stacked && width < textWidth + 40 ? 18 : 21);
            expand.Padding = new Thickness(5, 0, 6, 0);
            expand.Margin = new Thickness(8, 7, stacked ? 7 : 0, stacked ? 0 : 7);
            Grid.SetRow(actions, stacked ? 1 : 0);
            Grid.SetColumn(actions, stacked ? 0 : 1);
            Grid.SetColumnSpan(expand, stacked ? 2 : 1);
            Grid.SetColumnSpan(actions, stacked ? 2 : 1);
            actions.HorizontalAlignment = stacked ? HorizontalAlignment.Center : HorizontalAlignment.Right;
            actions.Margin = stacked ? new Thickness(0, 2, 0, 5) :
                new Thickness(0, 0, mode == PlayerLayout.Compact ? 4 : 6, 0);
        }
        Measure();
        OnTypeChange(strip, Measure);
        strip.SizeChanged += (_, e) => { if (e.WidthChanged) Arrange(e.NewSize.Width); };
        return strip;
    }

    internal static TextBlock PhaseLabel(StackPanel details, Brush signal, string phase)
    {
        var caption = SingleLine(phase, Design.Metadata, signal);
        if (CompactPreparation(phase) is not { } compact) return caption;

        var pause = Glyph(Symbol.Pause, signal, Design.Metadata);
        pause.Margin = new Thickness(-2, 0, 0, -2);
        var marker = new InlineUIContainer(pause);
        bool shortened = false;
        void Fit()
        {
            var shorten = details.ActualWidth < WidestLabel(Design.Metadata, phase);
            if (shorten == shortened) return;
            shortened = shorten;
            caption.Inlines.Clear();
            if (shorten) caption.Inlines.Add(marker);
            caption.Inlines.Add(shorten ? compact : phase);
            AutomationProperties.SetName(caption, phase);
        }
        details.SizeChanged += (_, _) => Fit();
        OnTypeChange(details, Fit);
        return caption;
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
