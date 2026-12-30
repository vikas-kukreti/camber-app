using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;
using static Planner.Components.Theme;

namespace Planner.Components;

static partial class UI
{
    // Reserve both verbs and all secondary actions so the primary target
    // never shifts when a session pauses, resumes or enters a break.
    internal static (Button Toggle, Button Finish) TransportButtons(bool running, bool expanded, Action toggle,
        bool task, bool rest, Action finish)
    {
        var primary = SymbolButton(running ? Symbol.Pause : Symbol.Play,
            running ? Design.PauseTimer : Design.ResumeTimer, toggle, Accent, Paper);
        var other = SymbolButton(task ? Symbol.Check : rest ? Symbol.Skip : Symbol.Stop,
            task ? Design.FinishTask : rest ? Design.SkipBreak : Design.EndSession, finish, Secondary, Ink);
        other.BorderThickness = new Thickness(0);
        if (task)
        {
            other.ToolTip = "Mark the task complete and end the timer";
            AutomationProperties.SetHelpText(other, other.ToolTip.ToString());
        }
        primary.MinHeight = other.MinHeight = expanded ? 54 : 48;
        if (expanded) primary.MinWidth = other.MinWidth = 174;
        return (primary, other);
    }

    internal static Grid PlayerStrip(TextBlock clock, StackPanel details, Button expand,
        Button toggle, Button finish, Button more)
    {
        var actions = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center,
            Children = { toggle, finish, more } };
        var strip = ReadingRow(expand, expand, actions);
        strip.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        strip.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var primary = WidestLabel(Design.ActionLabelSize, Design.PauseTimer, Design.ResumeTimer);
        var secondary = WidestLabel(Design.ActionLabelSize, Design.FinishTask, Design.SkipBreak, Design.EndSession);
        var phase = WidestLabel(Design.Metadata, "Break paused  ", "Counting up  ", Design.Focusing + "  ");
        var digits = WidestLabel(18, "8:88:88");
        // A compact action has a 21-unit icon, six-unit gap, four-unit
        // padding on each side and three-unit internal hit gutters.
        const int chrome = 21 + 6 + 2 * (4 + 3);
        var compactActions = primary + secondary + 2 * chrome + Design.DesktopTarget;
        var minimum = phase + digits + compactActions + 40;
        strip.SizeChanged += (_, e) =>
        {
            if (!e.WidthChanged) return;
            var width = e.NewSize.Width;
            var mode = WorkspaceLayout.PlayerAt(width);
            bool stacked = mode == PlayerLayout.Stacked || width < minimum;
            bool compact = !stacked && (mode == PlayerLayout.Compact || width < minimum + 48);
            var padding = stacked && width < compactActions + 16 ? 2 : compact ? 4 : 7;
            toggle.Padding = finish.Padding = new Thickness(padding, 4, padding, 4);
            toggle.MinWidth = Math.Max(compact ? 96 : 106, primary + chrome + 2 * (padding - 4));
            finish.MinWidth = Math.Max(compact ? 120 : 132, secondary + chrome + 2 * (padding - 4));
            clock.FontSize = TypeSize(compact ? 18 : 21);
            details.Margin = compact ? new Thickness(3, 0, 4, 0) : new Thickness(8, 0, 12, 0);
            expand.Padding = new Thickness(compact ? 0 : 4, 0, 0, 0);
            expand.Margin = new Thickness(compact ? 2 : 8, 5, stacked ? 8 : 0, stacked ? 0 : 5);
            Grid.SetRow(actions, stacked ? 1 : 0);
            Grid.SetColumn(actions, stacked ? 0 : 1);
            Grid.SetColumnSpan(expand, stacked ? 2 : 1);
            Grid.SetColumnSpan(actions, stacked ? 2 : 1);
            actions.HorizontalAlignment = stacked ? HorizontalAlignment.Center : HorizontalAlignment.Right;
            actions.Margin = new Thickness(0, stacked ? 2 : 0, stacked ? 0 : compact ? 4 : 8, stacked ? 5 : 0);
        };
        return strip;
    }

    internal static void ClockLine(TextBlock display, Run digits, Brush signal, string phase, bool hidden)
    {
        if (display.Parent is Panel old) old.Children.Remove(display);
        display.Foreground = signal;
        display.TextWrapping = TextWrapping.NoWrap;
        Typography.SetNumeralAlignment(display, FontNumeralAlignment.Tabular);
        display.Inlines.Clear();
        display.Inlines.Add(new Run(phase + (hidden ? "" : "  ")) { FontSize = TypeSize(Design.Metadata) });
        display.Inlines.Add(digits);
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
