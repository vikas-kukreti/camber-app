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
    readonly BitmapImage meadow = new(new Uri("pack://application:,,,/meadow.png"));
    readonly Border notice = new() { Visibility = Visibility.Collapsed, Background = Forest,
        CornerRadius = new CornerRadius(16), Padding = new Thickness(16, 3, 8, 3), MaxWidth = 680,
        Margin = new Thickness(32, 6, 32, 0) };
    readonly System.Windows.Threading.DispatcherTimer clearNotice = new() { Interval = TimeSpan.FromSeconds(6) };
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
        DismissNotice();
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

    FrameworkElement Horizon(FrameworkElement body)
    {
        var frame = new Grid { MinHeight = 110, Background = Color("#0C4A40") };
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
            new Rect(0, 0, e.NewSize.Width, e.NewSize.Height), 20, 20);
        return frame;
    }

    FrameworkElement OpenDay()
    {
        bool inbox = page == "Inbox";
        var body = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 30, 0, 12) };
        body.Children.Add(new Image { Source = meadow, Width = 248, Height = 154 });
        var title = Text(inbox ? "Your inbox is clear" : "Your day is open", 24, Ink, true);
        title.TextAlignment = TextAlignment.Center;
        title.Margin = new Thickness(0, 10, 0, 6);
        body.Children.Add(title);
        var hint = Text(inbox ? "Capture a thought and plan it later." : "What would you like to get done?", 15, Muted);
        hint.TextAlignment = TextAlignment.Center;
        body.Children.Add(hint);
        var add = Btn("+  Add a task", () => Editor(null), Forest, White);
        add.HorizontalAlignment = HorizontalAlignment.Center;
        add.Margin = new Thickness(0, 20, 0, 0);
        body.Children.Add(add);
        return body;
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
            CornerRadius = new CornerRadius(18), BorderThickness = new Thickness(1),
            Margin = new Thickness(32, 12, 32, 16), MaxWidth = 790
        };
        input.IsKeyboardFocusedChanged += (_, _) => outer.BorderBrush = input.IsKeyboardFocused ? Accent : null;
        return outer;
    }

    static TextBlock SectionLabel(string name)
    {
        var label = Text(name, 16, Ink, true);
        label.Margin = new Thickness(0, 19, 0, 9);
        return label;
    }

    sealed class Dial : Grid
    {
        readonly Pen track, arc;
        double value;
        public double Fraction
        {
            set { if (this.value != value) { this.value = value; InvalidateVisual(); } }
        }
        public Dial(int size, int stroke)
        {
            Width = Height = size;
            track = new Pen(Color("#36DEFAAC"), stroke);
            arc = new Pen(Lime, stroke) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round };
        }
        protected override void OnRender(DrawingContext dc)
        {
            var c = Width / 2;
            var r = c - arc.Thickness / 2;
            dc.DrawEllipse(null, value >= 1 ? arc : track, new Point(c, c), r, r);
            // Subpixel arcs can round back to their starting point in WPF.
            if (value * Math.Tau * r < 1 || value >= 1) return;
            var path = new StreamGeometry();
            using (var context = path.Open())
            {
                context.BeginFigure(new Point(c, c - r), false, false);
                var angle = value * Math.Tau;
                context.ArcTo(new Point(c + r * Math.Sin(angle), c - r * Math.Cos(angle)),
                    new Size(r, r), 0, value > .5, SweepDirection.Clockwise, true, false);
            }
            dc.DrawGeometry(null, arc, path);
        }
    }

    FrameworkElement Progress(int total, int done, int minutes)
    {
        var panel = new DockPanel();
        var fraction = (double)done / total;
        var ring = new Dial(66, 5) { Fraction = fraction, Margin = new Thickness(0, 0, 18, 0) };
        var percentage = Text($"{Math.Round(fraction * 100)}%", 15, White, true);
        percentage.TextAlignment = TextAlignment.Center;
        ring.Children.Add(percentage);
        Docked(panel, ring, Dock.Left);
        var copy = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 94, 0) };
        copy.Children.Add(Text(done == total ? "All caught up" : $"{done} of {total} done", 22, White, true));
        var time = minutes < 60 ? $"{minutes} min" :
            $"{minutes / 60} hr" + (minutes % 60 > 0 ? $" {minutes % 60} min" : "");
        copy.Children.Add(Text(done == total ? "No tasks left" : time + " left", 15, Lime));
        panel.Children.Add(copy);
        return Horizon(panel);
    }

    void DismissNotice()
    {
        clearNotice.Stop();
        notice.Visibility = Visibility.Collapsed;
        notice.Child = null;
    }

    void ShowNotice(string message, string label, Action action)
    {
        DismissNotice();
        var panel = new DockPanel();
        Docked(panel, Btn(label, () => { DismissNotice(); action(); }, Forest, Lime), Dock.Right);
        panel.Children.Add(Text(message, 15, White));
        notice.Child = panel;
        notice.Visibility = Visibility.Visible;
        Appear(notice);
        clearNotice.Start();
    }

    void Destination(string target, bool recurring = false)
    {
        bool inbox = target.Length == 0;
        var date = inbox ? DateTime.Today : DateTime.ParseExact(target, "yyyy-MM-dd", CultureInfo.InvariantCulture);
        string name = inbox ? "Inbox" : date.ToString("ddd, MMM d");
        ShowNotice((recurring ? "Next: " : "Saved to ") + name, "View",
            () => Navigate(inbox ? "Inbox" : date == DateTime.Today ? "Today" : "Plan", date));
    }

    async void Complete(JsonNode task)
    {
        DismissNotice();
        var id = task["id"]!.ToString();
        if (!await Send(new { op = "done", target = id, version = task["version"], today = Today })) return;
        if ((bool)task["done"]!) return;
        var updated = state!["tasks"]!.AsArray().OfType<JsonNode>().FirstOrDefault(t => t["id"]!.ToString() == id);
        if (updated == null) return;
        if ((bool)updated["done"]!) ShowNotice("Task completed", "Undo", () => Complete(updated));
        else if (task["repeat"]!.ToString() != "none") Destination(updated["day"]!.ToString(), true);
    }
}
