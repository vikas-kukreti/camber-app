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
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;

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
    readonly BitmapImage meadow = new(new Uri("pack://application:,,,/meadow.png"));
    readonly Border notice = new() { Visibility = Visibility.Collapsed, Background = Forest,
        CornerRadius = new CornerRadius(16), Padding = new Thickness(16, 3, 8, 3), MaxWidth = 680,
        Margin = new Thickness(Design.DesktopGutter, 6, Design.DesktopGutter, 0) };
    readonly System.Windows.Threading.DispatcherTimer clearNotice = new() { Interval = TimeSpan.FromSeconds(6) };
    bool folded, saving, quickEntryFocused;
    bool showTimes, completedVisible, revealTimes;
    Action? updateFocusTime;

    sealed class FocusChart : FrameworkElement
    {
        public readonly List<(Brush dye, double share)> Parts = new();
        protected override void OnRender(DrawingContext dc)
        {
            double x = 0;
            for (int i = 0; i < Parts.Count; i++)
            {
                var (dye, share) = Parts[i];
                double span = ActualWidth * share, inset = Math.Min(1, span / 5);
                double left = i == 0 ? 0 : inset;
                double right = i == Parts.Count - 1 ? 0 : inset;
                dc.DrawRoundedRectangle(dye, null, new Rect(x + left, 0, span - left - right, ActualHeight), 4, 4);
                x += span;
            }
        }
    }

    static TextBlock Chevron(bool open)
    {
        var arrow = Glyph(open ? "\uE70D" : "\uE76C", Muted);
        arrow.FontSize = 13;
        arrow.Margin = new Thickness(10, 0, 0, 0);
        return arrow;
    }

    void FocusTime(JsonNode log)
    {
        var entries = log["entries"]!.AsArray();
        if (entries.Count == 0) return;
        long total = (long)log["total"]!;
        static string Duration(long ms) => ms >= 3600000
            ? $"{ms / 3600000}:{ms / 60000 % 60:00}:{ms / 1000 % 60:00}"
            : $"{ms / 60000:00}:{ms / 1000 % 60:00}";
        var heading = new DockPanel();
        var sum = Text(Duration(total), Design.SectionTitle, Accent);
        Docked(heading, Chevron(showTimes), Dock.Right);
        Docked(heading, sum, Dock.Right);
        heading.Children.Add(Text(Design.FocusTime, Design.SectionTitle, Ink, true));
        var button = Btn(heading, () =>
            {
                showTimes = !showTimes;
                revealTimes = showTimes;
                Draw();
                revealTimes = false;
            }, Paper);
        button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        button.Padding = new Thickness(0, 8, 0, 8);
        button.Margin = new Thickness(0, 12, 0, 0);
        AutomationProperties.SetName(button, Design.FocusTime);
        rows.Children.Add(button);
        Action<long>? refreshChart = null;
        if (showTimes)
        {
            var body = new StackPanel { Margin = new Thickness(16) };
            var chart = new FocusChart { Height = 16 };
            body.Children.Add(chart);
            var palette = new[] { Color(Design.ChartPine(Dark)), Color(Design.ChartSky(Dark)),
                Color(Design.ChartClay(Dark)), Color(Design.ChartIris(Dark)), Color(Design.ChartMoss(Dark)) };
            int task = 0;
            var legend = new List<(TextBlock time, TextBlock percent, long ms, long displayMs, bool running)>();
            foreach (var entry in entries.OfType<JsonNode>())
            {
                var dye = (bool)entry["free"]! ? Color(Design.ChartFree(Dark)) : palette[task++ % palette.Length];
                chart.Parts.Add((dye, 0));
                var line = new DockPanel { Margin = new Thickness(0, 12, 0, 0) };
                Docked(line, new Border { Width = 10, Height = 10, CornerRadius = new CornerRadius(5),
                    Background = dye, Margin = new Thickness(0, 0, 10, 0) }, Dock.Left);
                var time = Text("", 15);
                time.Width = 76;
                time.TextAlignment = TextAlignment.Right;
                Docked(line, time, Dock.Right);
                var percent = Text("", 15, Muted);
                percent.Margin = new Thickness(10, 0, 0, 0);
                Docked(line, percent, Dock.Right);
                line.Children.Add(Text(entry["title"]!.ToString(), 15, Ink, true));
                body.Children.Add(line);
                legend.Add((time, percent, (long)entry["ms"]!, (long)entry["displayMs"]!, (bool)entry["running"]!));
            }
            refreshChart = delta =>
            {
                for (int i = 0; i < legend.Count; i++)
                {
                    var (time, percent, ms, displayMs, running) = legend[i];
                    long advance = running ? delta : 0;
                    long elapsed = ms + advance;
                    double share = (double)elapsed / Math.Max(1, total + delta);
                    chart.Parts[i] = (chart.Parts[i].dye, share);
                    int n = (int)(share * 100 + .5);
                    percent.Text = n == 0 && elapsed > 0 ? "<1%" : n == 100 && share < 1 ? ">99%" : $"{n}%";
                    time.Text = Duration(displayMs + advance);
                }
                chart.InvalidateVisual();
            };
            refreshChart(0);
            rows.Children.Add(new Border { Child = body, Background = Surface, CornerRadius = new CornerRadius(Design.CardRadius) });
            if (revealTimes) Appear(body);
        }
        if (!entries.Any(e => (bool)e!["running"]!)) return;
        updateFocusTime = () =>
        {
            long now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() + (long)state!["offset"]!;
            long delta = Math.Max(0, Math.Min(now, (long)log["until"]!) - (long)log["asOf"]!);
            sum.Text = Duration(total + delta);
            refreshChart?.Invoke(delta);
        };
    }

    // The owning control supplies the name. A private-use font character
    // shouldn't appear as a second, unreadable text node in UI Automation.
    sealed class DecorativeGlyph : TextBlock
    {
        protected override System.Windows.Automation.Peers.AutomationPeer OnCreateAutomationPeer() => null!;
    }
    static TextBlock Glyph(string symbol, Brush color) => new DecorativeGlyph
    {
        Text = symbol, Foreground = color, FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"),
        FontSize = 17, VerticalAlignment = VerticalAlignment.Center
    };

    Button SettingsButton()
    {
        var panel = new StackPanel { Orientation = Orientation.Horizontal };
        panel.Children.Add(Glyph("\uE713", Muted));
        var label = Text("Settings", 15, Muted);
        label.Margin = new Thickness(12, 0, 0, 0);
        panel.Children.Add(label);
        var button = Btn(panel, Settings, Brushes.Transparent);
        button.HorizontalContentAlignment = HorizontalAlignment.Left;
        AutomationProperties.SetName(button, "Settings");
        return button;
    }

    void SelectDay(DateTime value)
    {
        DismissNotice();
        date = value.Date == DateTime.Today ? null : value.Date;
        Draw();
        viewport.ScrollToTop();
        Appear(scene);
    }

    bool shortPlan;
    Action? arrangeHeading;

    FrameworkElement DateHeading()
    {
        var titles = new WrapPanel();
        var title = (selected - DateTime.Today).Days switch
        {
            0 => "Today", 1 => "Tomorrow", -1 => "Yesterday", _ => selected.ToString("dddd")
        };
        var heading = Text(title, Design.PageTitle, Ink, true);
        titles.Children.Add(heading);
        var line = new WrapPanel { VerticalAlignment = VerticalAlignment.Center };
        var pick = Btn(selected.ToString("MMM d, yyyy") + "  ▾", null);
        pick.ToolTip = "Jump to date";
        pick.Click += (_, _) =>
        {
            var calendar = new System.Windows.Controls.Calendar { SelectedDate = selected, DisplayDate = selected };
            var popup = new Popup { Child = calendar, Placement = PlacementMode.Bottom, PlacementTarget = pick, StaysOpen = false };
            calendar.SelectedDatesChanged += (_, _) =>
            {
                if (calendar.SelectedDate is not { } value) return;
                popup.IsOpen = false;
                SelectDay(value);
            };
            calendar.PreviewKeyDown += (_, e) => { if (e.Key == Key.Escape) popup.IsOpen = false; };
            popup.IsOpen = true;
            calendar.Focus();
        };
        line.Children.Add(pick);
        if (selected == DateTime.Today && session == null)
        {
            var free = Btn(Design.FreeFocus + "  ▾", null, Paper);
            free.ToolTip = "Focus without a task";
            free.Click += (_, _) =>
            {
                var menu = new ContextMenu { PlacementTarget = free, Placement = PlacementMode.Bottom };
                foreach (int minutes in Design.Presets)
                {
                    var option = new MenuItem { Header = $"{minutes} min" };
                    option.Click += async (_, _) =>
                    {
                        if (await Send(new { op = "free", minutes, today = Today }) && session?["task"]?.ToString() == "" && IsActive)
                            Expand();
                    };
                    menu.Items.Add(option);
                }
                menu.IsOpen = true;
            };
            line.Children.Add(free);
        }
        if (selected != DateTime.Today) line.Children.Add(Btn("Today", () => SelectDay(DateTime.Today), Paper));
        titles.Children.Add(line);
        var find = Btn(Glyph("\uE721", Accent), FindTask, Surface);
        find.ToolTip = Design.SearchTasks + " (Ctrl+F)";
        AutomationProperties.SetName(find, Design.SearchTasks);
        find.VerticalAlignment = VerticalAlignment.Top;
        var bar = ReadingRow(titles, titles, find);
        arrangeHeading = () =>
        {
            titles.Orientation = shortPlan ? Orientation.Horizontal : Orientation.Vertical;
            heading.Margin = new Thickness(0, 0, shortPlan ? 12 : 0, 0);
            bar.Margin = new Thickness(0, 0, 0, shortPlan ? 8 : 16);
        };
        arrangeHeading();
        return bar;
    }

    bool monthOpen;

    FrameworkElement Week(DateTime date, IEnumerable<JsonNode> tasks, JsonArray? repeats)
    {
        var first = CultureInfo.CurrentCulture.DateTimeFormat.FirstDayOfWeek;
        var month = date.AddDays(1 - date.Day);
        var start = month.AddDays(-((7 + (int)month.DayOfWeek - (int)first) % 7));
        int anchor = (date - start).Days / 7;
        var busy = tasks.Where(t => !(bool)t["done"]!).Select(t => t["day"]!.ToString()).ToHashSet();
        if (repeats != null) busy.UnionWith(repeats.Select(d => d!.ToString()));
        var strip = new StackPanel { Background = Brushes.Transparent };
        var labels = new UniformGrid { Rows = 1, Columns = 7, Height = 21 };
        for (int i = 0; i < 7; i++)
        {
            var label = Text(start.AddDays(i).ToString("ddd"), Design.Weekday, Muted);
            label.TextAlignment = TextAlignment.Center;
            labels.Children.Add(label);
        }
        strip.Children.Add(labels);
        const double row = Design.DesktopTarget, travel = 5 * row;
        var clip = new Canvas { ClipToBounds = true, Height = monthOpen ? 6 * row : row };
        var slide = new TranslateTransform(0, monthOpen ? 0 : -anchor * row);
        var grid = new StackPanel { RenderTransform = slide };
        clip.SizeChanged += (_, e) => { if (e.WidthChanged) grid.Width = e.NewSize.Width; };
        clip.Children.Add(grid);
        strip.Children.Add(clip);
        var previous = Btn(Glyph("\uE76B", Muted), () => Page(-1), Paper);
        var next = Btn(Glyph("\uE76C", Muted), () => Page(1), Paper);
        previous.Padding = next.Padding = new Thickness(0);
        var panel = ReadingRow(strip, previous, strip, next);
        panel.Margin = new Thickness(0, 0, 0, 16);
        void Page(int step) => SelectDay(monthOpen ? date.AddMonths(step) : date.AddDays(7 * step));

        Button? selectedButton = null;
        void Navigation()
        {
            void Describe(Button button, string name)
            {
                button.ToolTip = name;
                AutomationProperties.SetName(button, name);
            }
            Describe(previous, monthOpen ? "Previous month" : "Previous week");
            Describe(next, monthOpen ? "Next month" : "Next week");
            var hint = monthOpen ? Design.ShowWeek : Design.ShowMonth;
            selectedButton!.ToolTip = hint;
            // Narrator reads the button's help, but skips ItemStatus.
            AutomationProperties.SetHelpText(selectedButton, AutomationProperties.GetItemStatus(selectedButton) + ". " + hint);
        }

        // Create only the selected week until the first expansion.
        void Populate(bool all)
        {
            for (int w = 0; w < 6; w++)
            {
                if (!all && w != anchor) continue;
                var days = (UniformGrid)grid.Children[w];
                if (days.Children.Count != 0) continue;
                for (int i = 0; i < 7; ++i)
                {
                    var d = start.AddDays(w * 7 + i);
                    bool active = d == date, today = d == DateTime.Today;
                    bool marked = busy.Contains(d.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture));
                    var face = new Grid { Width = Design.DayCircle, Height = Design.DayCircle };
                    if (active || today)
                        face.Children.Add(new System.Windows.Shapes.Ellipse { Fill = active ? Forest : Mint });
                    var number = Text(d.Day.ToString(), Design.DayNumber,
                        active ? White : today ? Accent : d.Month == date.Month ? Ink : Muted, true);
                    number.TextAlignment = TextAlignment.Center;
                    face.Children.Add(number);
                    if (marked && !active) face.Children.Add(new System.Windows.Shapes.Ellipse
                    {
                        Width = Design.DayDot, Height = Design.DayDot, Fill = d.Month == date.Month ? Accent : Muted,
                        RenderTransform = new TranslateTransform(0, 13)
                    });
                    var button = Btn(face, () => { if (active) Settle(!monthOpen); else SelectDay(d); }, Paper);
                    if (active) selectedButton = button;
                    button.Tag = d;
                    if (Keyboard.FocusedElement is Button { Tag: DateTime focusedDay } previousDay && focusedDay == d)
                    {
                        // A keyboard selection rebuilds the strip. Keep focus on
                        // the same date without displacing a newer selection.
                        Dispatcher.InvokeAsync(() =>
                        {
                            var current = Keyboard.FocusedElement;
                            if (IsActive && button.IsVisible && (current == null || current == this || current == previousDay))
                                button.Focus();
                        }, System.Windows.Threading.DispatcherPriority.Background);
                    }
                    AutomationProperties.SetName(button, d.ToLongDateString());
                    AutomationProperties.SetItemStatus(button, active
                        ? (marked ? "Selected. Has open tasks" : "Selected")
                        : (marked ? "Has open tasks" : ""));
                    if (marked && !active) AutomationProperties.SetHelpText(button, "Has open tasks");
                    button.Padding = new Thickness(0);
                    button.MinWidth = 0;
                    days.Children.Add(button);
                }
            }
        }

        for (int w = 0; w < 6; w++) grid.Children.Add(new UniformGrid { Rows = 1, Columns = 7, Height = row });
        void ShowRows(bool all)
        {
            for (int w = 0; w < 6; w++)
                grid.Children[w].Visibility = all || w == anchor ? Visibility.Visible : Visibility.Hidden;
        }
        void Settle(bool open)
        {
            if (open) Populate(true);
            else if (grid.IsKeyboardFocusWithin) selectedButton!.Focus();
            monthOpen = open;
            Navigation();
            double height = clip.Height, offset = slide.Y;
            clip.BeginAnimation(HeightProperty, null);
            slide.BeginAnimation(TranslateTransform.YProperty, null);
            clip.Height = open ? 6 * row : row;
            slide.Y = open ? 0 : -anchor * row;
            if (!SystemParameters.ClientAreaAnimation) { ShowRows(open); return; }
            ShowRows(true);
            DoubleAnimation Tween(double from, double to) => new(from, to, TimeSpan.FromMilliseconds(Design.ArrivalMs))
            {
                EasingFunction = new QuadraticEase { EasingMode = EasingMode.EaseOut }, FillBehavior = FillBehavior.Stop
            };
            var resize = Tween(height, clip.Height);
            resize.Completed += (_, _) => ShowRows(monthOpen);
            clip.BeginAnimation(HeightProperty, resize);
            slide.BeginAnimation(TranslateTransform.YProperty, Tween(offset, slide.Y));
        }
        Populate(monthOpen);
        ShowRows(monthOpen);
        Navigation();
        double? origin = null;
        double initialHeight = 0;
        strip.PreviewMouseLeftButtonDown += (_, e) => origin = e.GetPosition(viewport).Y;
        strip.PreviewMouseMove += (_, e) =>
        {
            if (e.LeftButton != MouseButtonState.Pressed || origin == null) return;
            double dy = e.GetPosition(viewport).Y - origin.Value;
            if (!strip.IsMouseCaptured)
            {
                if (Math.Abs(dy) < SystemParameters.MinimumVerticalDragDistance) return;
                // Capturing the pointer can synchronously route another move.
                initialHeight = clip.Height;
                if (!strip.CaptureMouse()) return;
                Populate(true);
                ShowRows(true);
                clip.BeginAnimation(HeightProperty, null);
                slide.BeginAnimation(TranslateTransform.YProperty, null);
            }
            if (!SystemParameters.ClientAreaAnimation) return;
            double extra = Math.Clamp(initialHeight - row + dy, 0, travel);
            clip.Height = row + extra;
            slide.Y = (extra - travel) * anchor / 5;
        };
        strip.PreviewMouseLeftButtonUp += (_, e) =>
        {
            if (origin == null) return;
            double dy = e.GetPosition(viewport).Y - origin.Value;
            origin = null;
            if (!strip.IsMouseCaptured) return;
            strip.ReleaseMouseCapture();
            Settle(monthOpen ? dy > -travel / 4 : dy > travel / 4);
            e.Handled = true;
        };
        strip.LostMouseCapture += (_, e) =>
        {
            if (e.OriginalSource != strip || origin == null) return;
            origin = null;
            Settle(monthOpen);
        };
        return panel;
    }

    FrameworkElement NextTask(string target, IEnumerable<JsonNode> tasks)
    {
        var panel = new StackPanel { MaxWidth = 560 };
        var back = Btn(Design.BackToPlan, () => _ = Send(new { op = "dismissBreak", target }), Paper, Muted);
        back.HorizontalAlignment = HorizontalAlignment.Left;
        panel.Children.Add(back);
        var heading = Text(Design.BreakComplete, 15, Color(Design.BreakSignal(Dark)), true);
        heading.Margin = new Thickness(0, 24, 0, 6);
        panel.Children.Add(heading);
        panel.Children.Add(Text(Design.WhatsNext, Design.PageTitle, Ink, true));
        var open = tasks.Where(t => !(bool)t["done"]! && t["day"]!.ToString() != "" &&
            string.CompareOrdinal(t["day"]!.ToString(), Today) <= 0).ToList();
        if (open.Count == 0) panel.Children.Add(Text(Design.EmptyDay, 16, Muted));
        foreach (var t in open)
        {
            var line = new DockPanel();
            Docked(line, Glyph("\uE768", Accent), Dock.Right);
            var body = new StackPanel();
            body.Children.Add(Text(t["title"]!.ToString(), Design.TaskTitle, Ink, true));
            var details = TaskDetails(t, t["day"]!.ToString() != Today);
            body.Children.Add(Text(details, Design.Metadata, Muted));
            line.Children.Add(body);
            var pick = Btn(line, () => Act("start", t), Surface);
            pick.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            pick.Margin = new Thickness(0, 12, 0, 0);
            AutomationProperties.SetName(pick, $"Start {t["title"]}, {details}");
            panel.Children.Add(pick);
        }
        var add = Btn(Design.AddTask, async () =>
        {
            if (!await Send(new { op = "dismissBreak", target })) return;
            SelectDay(DateTime.Today);
            input.Focus();
        }, Forest, White);
        add.Margin = new Thickness(0, 20, 0, 0);
        panel.Children.Add(add);
        return panel;
    }

    FrameworkElement OpenDay()
    {
        var body = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 30, 0, 12) };
        body.Children.Add(new Image { Source = meadow, Width = 248, Height = 154 });
        var title = Text(Design.EmptyDay, Design.EmptyTitle, Ink, true);
        title.TextAlignment = TextAlignment.Center;
        title.Margin = new Thickness(0, 10, 0, 6);
        body.Children.Add(title);
        var hint = Text(Design.DayHint, 15, Muted);
        hint.TextAlignment = TextAlignment.Center;
        var prompt = Btn(hint, () => input.Focus(), Brushes.Transparent);
        AutomationProperties.SetName(prompt, Design.AddTask);
        body.Children.Add(prompt);
        return body;
    }

    FrameworkElement QuickEntry()
    {
        int minutes = Design.DefaultMinutes;
        bool compact = false;
        string recurrence = "none";
        var time = new ComboBox { IsEditable = true, IsTextSearchEnabled = false, Width = 116,
            VerticalAlignment = VerticalAlignment.Center, MaxDropDownHeight = 260, TabIndex = 1 };
        time.Items.Add("Anytime");
        for (int m = 0; m < 1440; m += 30) time.Items.Add($"{m / 60:00}:{m % 60:00}");
        time.SelectedIndex = 0;
        time.ToolTip = "Choose or type a start time, such as 09:15";
        AutomationProperties.SetName(time, "Start time");
        string Start() => time.Text.Trim() == "Anytime" ? "" : time.Text.Trim();
        var repeats = new ContextMenu();
        var repeat = Btn("Repeat", () => repeats.IsOpen = true, Surface);
        void EditDetails()
        {
            if (!saving && state != null)
                Editor(null, draft: new QuickDraft(input.Text, minutes, recurrence, Start()), onSaved: ClearTask);
            input.Focus();
        }
        var details = Btn(Glyph("\uE787", Accent), EditDetails, Surface);
        details.ToolTip = "Set date, time, duration and repeat";
        AutomationProperties.SetName(details, "Task details");
        details.Padding = new Thickness(3);
        repeat.Padding = new Thickness(5);
        repeats.PlacementTarget = repeat;
        repeats.Placement = PlacementMode.Bottom;
        void RepeatLabel()
        {
            string label = $"Repeat, {RepeatName(recurrence)}";
            repeat.Content = compact ? Glyph("\uE712", Accent)
                : (recurrence == "none" ? "Repeat" : RepeatName(recurrence)) + "  ▾";
            repeat.Background = compact && recurrence != "none" ? Mint : Surface;
            repeat.ToolTip = compact ? $"Task details and repeat ({RepeatName(recurrence)})" : "Repeat task";
            AutomationProperties.SetName(repeat, compact ? $"Task details and {label}" : label);
        }
        void SetRepeat(string rule)
        {
            recurrence = rule;
            RepeatLabel();
            foreach (var item in repeats.Items.OfType<MenuItem>()) item.IsChecked = item.Tag as string == rule;
        }
        var edit = new MenuItem { Header = "Task details…", Visibility = Visibility.Collapsed };
        edit.Click += (_, _) => EditDetails();
        var divider = new Separator { Visibility = Visibility.Collapsed };
        repeats.Items.Add(edit);
        repeats.Items.Add(divider);
        foreach (var rule in RepeatRules)
        {
            var option = new MenuItem { Header = RepeatName(rule), Tag = rule };
            option.Click += (_, _) => { SetRepeat(rule); input.Focus(); };
            repeats.Items.Add(option);
        }
        SetRepeat("none");
        void ClearTask()
        {
            input.Clear();
            SetRepeat("none");
            // Custom input can leave the selection at index zero while the text changes.
            time.SelectedIndex = 0;
            time.Text = "Anytime";
        }
        var placeholder = Text(Design.QuickAdd, Design.TaskTitle, Muted);
        placeholder.TextWrapping = TextWrapping.NoWrap;
        placeholder.TextTrimming = TextTrimming.CharacterEllipsis;
        placeholder.IsHitTestVisible = false;
        input.Template = (ControlTemplate)Application.Current.FindResource("FramedInput");
        var field = new Grid { MinWidth = 100, Margin = new Thickness(6, 0, 6, 0) };
        field.Children.Add(placeholder);
        field.Children.Add(input);
        var submit = Btn(Glyph("\uE74A", White), null, Forest, White);
        submit.Width = submit.Height = Design.DesktopTarget;
        submit.Click += (_, _) => _ = Submit();
        submit.ToolTip = "Save task (Enter)";
        submit.Padding = new Thickness(8);
        AutomationProperties.SetName(submit, "Save task");
        AutomationProperties.SetName(input, "Quick add a task");
        input.TabIndex = 0;
        input.ToolTip = "Quick add (Ctrl+N)";
        void Refresh()
        {
            placeholder.Visibility = input.Text.Length == 0 ? Visibility.Visible : Visibility.Hidden;
            submit.IsEnabled = !saving && !string.IsNullOrWhiteSpace(input.Text);
        }
        async Task Submit()
        {
            if (state == null || saving || string.IsNullOrWhiteSpace(input.Text)) return;
            var title = input.Text;
            if (NameTooLong(title))
            {
                ShowProblem(Design.ShortenTitle, "Task name");
                input.Focus();
                return;
            }
            int? minute = null;
            if (Start() != "")
            {
                if (!TimeOnly.TryParse(Start(), out var slot))
                {
                    ShowProblem("Enter a time like 09:15 or choose Anytime.", "Start time");
                    time.Focus();
                    return;
                }
                minute = slot.Hour * 60 + slot.Minute;
            }
            var submitted = new QuickDraft(title, minutes, recurrence, Start());
            var task = new { title, day, minute, minutes, repeat = recurrence };
            saving = true;
            Refresh();
            if (await Send(new { op = "save", task }) &&
                submitted == new QuickDraft(input.Text, minutes, recurrence, Start())) ClearTask();
            saving = false;
            Refresh();
            if (IsActive && (quickEntryFocused || Keyboard.FocusedElement == this)) input.Focus();
        }
        input.TextChanged += (_, _) => Refresh();
        input.KeyDown += (_, e) =>
        {
            if (e.Key == Key.Enter) { e.Handled = true; _ = Submit(); }
        };
        time.PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Enter && !time.IsDropDownOpen) { e.Handled = true; _ = Submit(); }
        };
        var lengths = new ContextMenu();
        var caption = new StackPanel { Orientation = Orientation.Horizontal };
        string DurationLabel() => compact ? $"{minutes}m" : $"{minutes} min";
        var value = Text(DurationLabel(), 14, Accent, true);
        value.Margin = new Thickness(6, 0, 6, 0);
        var clock = new System.Windows.Shapes.Path
        {
            Data = Geometry.Parse("M8,1 A7,7 0 1 0 8,15 A7,7 0 1 0 8,1 M8,4 V8 L11,10"),
            Stroke = Accent, StrokeThickness = 1.5, StrokeLineJoin = PenLineJoin.Round,
            StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round,
            Width = 16, Height = 16, VerticalAlignment = VerticalAlignment.Center
        };
        caption.Children.Add(clock);
        caption.Children.Add(value);
        caption.Children.Add(Glyph("\uE70D", Accent));
        var length = Btn(caption, () => lengths.IsOpen = true, Surface);
        lengths.PlacementTarget = length;
        lengths.Placement = PlacementMode.Bottom;
        length.ToolTip = Design.FocusDuration;
        length.Padding = new Thickness(6);
        AutomationProperties.SetName(length, $"{Design.FocusDuration}, {minutes} minutes");
        foreach (var n in Design.QuickMinutes)
        {
            var option = new MenuItem { Header = $"{n} min", IsChecked = n == minutes };
            option.Click += (_, _) =>
            {
                minutes = n;
                value.Text = DurationLabel();
                AutomationProperties.SetName(length, $"{Design.FocusDuration}, {n} minutes");
                foreach (MenuItem item in lengths.Items) item.IsChecked = item == option;
                input.Focus();
            };
            lengths.Items.Add(option);
        }
        length.TabIndex = 2;
        repeat.TabIndex = 3;
        details.TabIndex = 4;
        submit.TabIndex = 5;
        var panel = ReadingRow(field, field, time, length, repeat, details, submit);
        Refresh();
        var outer = new Border
        {
            Child = panel, Padding = new Thickness(12, 7, 8, 7), Background = Surface,
            CornerRadius = new CornerRadius(Design.CardRadius), BorderThickness = new Thickness(1),
            Margin = new Thickness(Design.DesktopGutter, 12, Design.DesktopGutter, 16), MaxWidth = Design.DesktopWidth
        };
        outer.IsKeyboardFocusWithinChanged += (_, _) =>
        {
            quickEntryFocused = outer.IsKeyboardFocusWithin;
            outer.BorderBrush = quickEntryFocused ? Accent : null;
        };
        outer.SizeChanged += (_, _) =>
        {
            bool narrow = outer.ActualWidth < 550;
            if (compact == narrow) return;
            compact = narrow;
            details.Visibility = clock.Visibility = compact ? Visibility.Collapsed : Visibility.Visible;
            edit.Visibility = divider.Visibility = compact ? Visibility.Visible : Visibility.Collapsed;
            value.Text = DurationLabel();
            RepeatLabel();
        };
        return outer;
    }

    static TextBlock SectionLabel(string name, int count)
    {
        var label = Text($"{name}   {count}", Design.SectionTitle, name == "Overdue" ? Danger : Ink, true);
        label.Margin = new Thickness(0, 19, 0, 9);
        return label;
    }

    sealed class Dial : Grid
    {
        readonly Pen track, arc;
        readonly bool large;
        static readonly DependencyProperty RevealProperty = DependencyProperty.Register(
            "Reveal", typeof(double), typeof(Dial),
            new FrameworkPropertyMetadata(1d, FrameworkPropertyMetadataOptions.AffectsRender));
        double value;
        public double Fraction
        {
            set { if (this.value != value) { this.value = value; InvalidateVisual(); } }
        }
        public Dial(int size, int stroke, Brush signal, bool reveal = false)
        {
            Width = Height = size;
            large = size == Design.DialSize;
            var tint = signal.Clone();
            tint.Opacity = .21;
            track = new Pen(tint, stroke);
            arc = new Pen(signal, stroke) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round };
            if (reveal && SystemParameters.ClientAreaAnimation)
                BeginAnimation(RevealProperty, new DoubleAnimation(0, 1, TimeSpan.FromMilliseconds(Design.DialMs))
                {
                    EasingFunction = new QuadraticEase { EasingMode = EasingMode.EaseOut },
                    FillBehavior = FillBehavior.Stop
                });
        }
        protected override void OnRender(DrawingContext dc)
        {
            var c = Width / 2;
            var r = c - (large ? Design.DialInset : arc.Thickness / 2);
            dc.DrawEllipse(null, value >= 1 ? arc : track, new Point(c, c), r, r);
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
            if (!large) return;
            var reveal = (double)GetValue(RevealProperty);
            var tick = new Pen(arc.Brush, 2) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round };
            var edge = r - 18 + 6 * reveal;
            for (int i = 0; i < 12; i++)
            {
                bool major = i % 3 == 0;
                dc.PushTransform(new RotateTransform(30 * i, c, c));
                dc.PushOpacity((major ? .49 : .27) * reveal);
                dc.DrawLine(tick, new Point(c, c - edge), new Point(c, c - edge + (major ? 6 : 3)));
                dc.Pop();
                dc.Pop();
            }
            if (value <= 0) return;
            dc.DrawEllipse(Paper, null, At(r), 9, 9);
            var dot = 4 + reveal * 2;
            dc.DrawEllipse(arc.Brush, null, At(r), dot, dot);
        }
    }

    FrameworkElement Progress(int total, int done, int minutes)
    {
        if (done == total)
        {
            var finished = new DockPanel();
            Docked(finished, new Image { Source = meadow, Width = 84, Height = 52 }, Dock.Right);
            Docked(finished, Glyph("\uE73E", Accent), Dock.Left);
            finished.Children.Add(Text("  " + Design.CaughtUp, Design.SummaryTitle, Accent, true));
            return finished;
        }
        var panel = new StackPanel();
        var copy = new DockPanel();
        var time = minutes < 60 ? $"{minutes} min" :
            $"{minutes / 60} hr" + (minutes % 60 > 0 ? $" {minutes % 60} min" : "");
        Docked(copy, Text(time + " left", 14, Muted), Dock.Right);
        copy.Children.Add(Text($"{done} of {total} done", 14, Muted, true));
        panel.Children.Add(copy);
        panel.Children.Add(new ProgressBar { Maximum = total, Value = done, Height = 5,
            Background = Divider, Foreground = Accent, Margin = new Thickness(0, 7, 0, 0) });
        return panel;
    }

    void DismissNotice()
    {
        clearNotice.Stop();
        notice.Visibility = Visibility.Collapsed;
        notice.Child = null;
    }

    void ShowNotice(string message, string? label = null, Action? action = null, Action? undo = null)
    {
        DismissNotice();
        var panel = new DockPanel { MinHeight = Design.DesktopTarget };
        if (undo != null)
            Docked(panel, Btn("Undo", () => { DismissNotice(); undo(); }, Forest, Lime), Dock.Right);
        if (action != null && label != null)
            Docked(panel, Btn(label, () => { DismissNotice(); action(); }, Forest, Lime), Dock.Right);
        panel.Children.Add(Text(message, 15, White));
        notice.Child = panel;
        notice.Visibility = Visibility.Visible;
        Appear(notice);
        clearNotice.Start();
    }

    void Destination(string target, bool recurring = false, Action? undo = null)
    {
        var date = DateTime.ParseExact(target, "yyyy-MM-dd", CultureInfo.InvariantCulture);
        ShowNotice((recurring ? "Next: " : "Saved to ") + date.ToString("ddd, MMM d"), "View",
            () => SelectDay(date), undo);
    }

    async void Complete(JsonNode task, string? sessionId = null)
    {
        DismissNotice();
        var id = task["id"]!.ToString();
        var op = sessionId == null ? "done" : "finish";
        if (!await Send(new { op, target = sessionId ?? id, version = task["version"], today = Today })) return;
        if ((bool)task["done"]!) return;
        var updated = state!["tasks"]!.AsArray().OfType<JsonNode>().FirstOrDefault(t => t["id"]!.ToString() == id);
        if (updated == null) return;
        if (task["repeat"]!.ToString() != "none")
        {
            var reversible = state["repeatUndo"]?[id]?.ToString() == task["version"]!.ToString();
            Destination(updated["day"]!.ToString(), true, reversible
                ? () => _ = Send(new { op = "undoRepeat", target = id, version = updated["version"] }) : null);
        }
        else if ((bool)updated["done"]!) ShowNotice("Task completed", "Undo", () => Complete(updated));
    }
}
