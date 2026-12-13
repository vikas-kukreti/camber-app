using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using MediaColor = System.Windows.Media.Color;

namespace Planner;

sealed partial class Agenda
{
    readonly ScrollViewer viewport = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    readonly Border scene = new();
    readonly TextBox input = new()
    {
        FontSize = 16, Foreground = Ink, Background = Brushes.Transparent, CaretBrush = Ink,
        BorderThickness = new Thickness(0), VerticalContentAlignment = VerticalAlignment.Center
    };
    readonly BitmapImage landscape = new(new Uri("pack://application:,,,/horizon.png"));
    bool folded, saving;

    static TextBlock Glyph(string symbol, Brush color) => new()
    {
        Text = symbol, Foreground = color, FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"),
        FontSize = 17, VerticalAlignment = VerticalAlignment.Center
    };

    static Button NavButton(string glyph, string title, Action action, bool active)
    {
        var text = active ? Accent : Ink;
        var panel = new StackPanel { Orientation = Orientation.Horizontal };
        panel.Children.Add(Glyph(glyph, text));
        var label = Text(title, 15, text, active);
        label.Margin = new Thickness(12, 0, 0, 0);
        panel.Children.Add(label);
        var button = Btn(panel, action, active ? Mint : Brushes.Transparent);
        button.HorizontalContentAlignment = HorizontalAlignment.Left;
        button.MinHeight = 44;
        AutomationProperties.SetName(button, title);
        return button;
    }

    void Navigate(string target, DateTime date)
    {
        page = target;
        plan = date.Date;
        Draw();
        viewport.ScrollToTop();
        Appear(scene);
    }

    FrameworkElement Week(DateTime date, IEnumerable<JsonNode> tasks)
    {
        var first = CultureInfo.CurrentCulture.DateTimeFormat.FirstDayOfWeek;
        var start = date.AddDays(-((7 + (int)date.DayOfWeek - (int)first) % 7));
        var busy = tasks.Where(t => !(bool)t["done"]!).Select(t => t["day"]!.ToString()).ToHashSet();
        var panel = new DockPanel { Margin = new Thickness(0, 0, 0, 16) };
        void Select(DateTime d) => Navigate(d == DateTime.Today ? "Today" : "Plan", d);
        foreach (var step in new[] { -7, 7 })
        {
            var arrow = Btn(Glyph(step < 0 ? "\uE76B" : "\uE76C", Muted),
                () => Select(date.AddDays(step)), Paper);
            arrow.ToolTip = step < 0 ? "Previous week" : "Next week";
            AutomationProperties.SetName(arrow, arrow.ToolTip.ToString());
            arrow.Padding = new Thickness(0);
            Docked(panel, arrow, step < 0 ? Dock.Left : Dock.Right);
        }
        var days = new UniformGrid { Rows = 1, Columns = 7 };
        for (int i = 0; i < 7; ++i)
        {
            var d = start.AddDays(i);
            bool active = d == date;
            var labels = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center };
            var shortDay = Text(d.ToString("ddd"), 12, active ? White : Muted);
            shortDay.TextAlignment = TextAlignment.Center;
            labels.Children.Add(shortDay);
            var number = Text(d.Day.ToString(), 17, active ? White : Ink, true);
            number.TextAlignment = TextAlignment.Center;
            labels.Children.Add(number);
            labels.Children.Add(new Border
            {
                Width = 4, Height = 4, CornerRadius = new CornerRadius(2), Margin = new Thickness(0, 3, 0, 0),
                Background = busy.Contains(d.ToString("yyyy-MM-dd")) ? (active ? Lime : Accent) : Brushes.Transparent
            });
            var button = Btn(labels, () => Select(d), active ? Forest : Paper, active ? White : Accent);
            AutomationProperties.SetName(button, d.ToLongDateString());
            button.Padding = new Thickness(1, 7, 1, 7);
            button.MinWidth = 0;
            days.Children.Add(button);
        }
        panel.Children.Add(days);
        return panel;
    }

    FrameworkElement Horizon(StackPanel body)
    {
        var frame = new Grid { MinHeight = 150, Background = Color("#0C4A40") };
        // A brush does not contribute a desired size to the scrollable layout.
        frame.Children.Add(new Border
        {
            Background = new ImageBrush(landscape) { Stretch = Stretch.Uniform, AlignmentX = AlignmentX.Right }
        });
        var tint = new LinearGradientBrush { EndPoint = new Point(1, 0) };
        tint.GradientStops.Add(new GradientStop(MediaColor.FromRgb(12, 74, 64), 0));
        tint.GradientStops.Add(new GradientStop(MediaColor.FromArgb(235, 12, 74, 64), 0.38));
        tint.GradientStops.Add(new GradientStop(MediaColor.FromArgb(0, 12, 74, 64), 0.83));
        frame.Children.Add(new Border { Background = tint });
        body.Margin = new Thickness(24, 17, 24, 17);
        body.VerticalAlignment = VerticalAlignment.Center;
        frame.Children.Add(body);
        frame.SizeChanged += (_, e) => frame.Clip = new RectangleGeometry(
            new Rect(0, 0, e.NewSize.Width, e.NewSize.Height + 20), 20, 20);
        return frame;
    }

    FrameworkElement Overview(JsonNode? next, bool complete)
    {
        var body = new StackPanel();
        if (next != null)
        {
            body.Children.Add(Text(string.CompareOrdinal(day, Today) > 0 ? "Planned" : "Up next", 14, Lime, true));
            var title = Text(next["title"]!.ToString(), 23, White, true);
            title.Margin = new Thickness(0, 4, 150, 9);
            title.MaxHeight = 64;
            title.TextTrimming = TextTrimming.CharacterEllipsis;
            body.Children.Add(title);
            var start = Btn($"▶   Start · {next["minutes"]} min", () => Act("start", next), Lime);
            start.HorizontalAlignment = HorizontalAlignment.Left;
            start.Margin = new Thickness(0);
            body.Children.Add(start);
        }
        else
        {
            bool inbox = page == "Inbox";
            body.Children.Add(Glyph(complete ? "\uE73E" : inbox ? "\uE715" : "\uE706", Lime));
            var title = Text(complete ? "All caught up" : inbox ? "Inbox clear" : "Your day is open", 23, White, true);
            title.Margin = new Thickness(0, 9, 0, 5);
            body.Children.Add(title);
            body.Children.Add(Text(complete ? "All tasks complete." : inbox ? "Capture a task now. Plan it later." :
                "Add a task below to get started.", 15, White));
        }
        return Horizon(body);
    }

    FrameworkElement QuickEntry()
    {
        int minutes = 25;
        var panel = new DockPanel();
        var placeholder = Text("Quick add a task…", 16, Muted);
        placeholder.IsHitTestVisible = false;
        var field = new Grid { Margin = new Thickness(6, 0, 6, 0) };
        field.Children.Add(placeholder);
        field.Children.Add(input);
        var submit = Btn(Glyph("\uE74A", White), null, Forest, White);
        submit.Click += (_, _) => _ = Submit();
        submit.ToolTip = "Save task (Enter)";
        submit.Padding = new Thickness(8);
        AutomationProperties.SetName(submit, "Save task");
        AutomationProperties.SetName(input, "Quick add a task");
        void Refresh()
        {
            placeholder.Visibility = input.Text.Length == 0 ? Visibility.Visible : Visibility.Hidden;
            submit.IsEnabled = !saving && !string.IsNullOrWhiteSpace(input.Text);
        }
        async Task Submit()
        {
            if (state == null || saving || string.IsNullOrWhiteSpace(input.Text)) return;
            var title = input.Text;
            var task = new { title, day, minutes, repeat = "none" };
            saving = true;
            Refresh();
            if (await Send(new { op = "save", task }) && title == input.Text) input.Clear();
            saving = false;
            Refresh();
            input.Focus();
        }
        input.TextChanged += (_, _) => Refresh();
        input.KeyDown += (_, e) =>
        {
            if (e.Key == Key.Enter) { e.Handled = true; _ = Submit(); }
        };
        Docked(panel, submit, Dock.Right);
        var lengths = new ContextMenu();
        var length = Btn("25m  ⌄", () => lengths.IsOpen = true, Surface);
        lengths.PlacementTarget = length;
        lengths.Placement = PlacementMode.Bottom;
        length.ToolTip = "Focus length";
        foreach (var n in new[] { 5, 10, 15, 25, 30, 45, 60, 90 })
        {
            var option = new MenuItem { Header = $"{n} min" };
            option.Click += (_, _) => { minutes = n; length.Content = $"{n}m  ⌄"; input.Focus(); };
            lengths.Items.Add(option);
        }
        Docked(panel, length, Dock.Right);
        panel.Children.Add(field);
        Refresh();
        var outer = new Border
        {
            Child = panel, Padding = new Thickness(12, 7, 8, 7), Background = Surface,
            CornerRadius = new CornerRadius(0, 0, 20, 20), BorderThickness = new Thickness(1)
        };
        input.IsKeyboardFocusedChanged += (_, _) => outer.BorderBrush = input.IsKeyboardFocused ? Accent : null;
        return outer;
    }

    static TextBlock SectionLabel(string name)
    {
        var label = Text(name, 14, Muted, true);
        label.Margin = new Thickness(0, 17, 0, 6);
        return label;
    }

    void Shortcuts()
    {
        rows.Children.Add(SectionLabel("Quick actions"));
        rows.Children.Add(NavButton("\uE787", "Schedule a task", () => Editor(null, scheduled: true), false));
        rows.Children.Add(NavButton("\uE8EE", "Create a routine", () => Editor(null, routine: true), false));
    }

    static FrameworkElement Progress(int total, int done, int minutes)
    {
        var panel = new DockPanel { Margin = new Thickness(0, 18, 0, 0) };
        Docked(panel, Text($"{done} of {total} done", 14, Muted, true), Dock.Left);
        Docked(panel, Text($"{minutes} min left", 14, Muted), Dock.Right);
        var track = new Grid { MaxWidth = 150, Height = 5, HorizontalAlignment = HorizontalAlignment.Left,
            Width = 130, Margin = new Thickness(14, 0, 0, 0) };
        track.Children.Add(new Border { CornerRadius = new CornerRadius(3), Background = Mint });
        track.Children.Add(new Border
        {
            CornerRadius = new CornerRadius(3), Background = Accent, Width = track.Width * done / total,
            HorizontalAlignment = HorizontalAlignment.Left
        });
        panel.Children.Add(track);
        return panel;
    }
}
