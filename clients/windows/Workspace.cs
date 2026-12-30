using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;
using IconPath = System.Windows.Shapes.Path;

namespace Planner;

sealed partial class Agenda
{
    readonly ScrollViewer viewport = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    readonly Border scene = new();
    readonly Border notice = new() { Visibility = Visibility.Collapsed, Background = Secondary,
        BorderBrush = Edge, BorderThickness = new Thickness(1),
        CornerRadius = new CornerRadius(16), Padding = new Thickness(16, 3, 8, 3),
        Margin = new Thickness(0, 6, 0, 0) };
    readonly System.Windows.Threading.DispatcherTimer clearNotice = new() { Interval = TimeSpan.FromSeconds(6) };
    bool folded = true, completedVisible, moreChoices;
    string? choicePrompt;
    Action? updateFocusTime;
    readonly List<Button> taskButtons = new();

    void TrackTask(Button edit, JsonNode task, bool preview = false, bool active = false)
    {
        taskButtons.Add(edit);
        if (!active) TrackFocus(edit, (task["id"]!.ToString(), preview ? "preview" : "edit"));
        edit.PreviewKeyDown += (_, e) =>
        {
            if (Keyboard.Modifiers == ModifierKeys.None && e.Key is Key.Up or Key.Down)
            {
                int index = taskButtons.IndexOf(edit) + (e.Key == Key.Down ? 1 : -1);
                if (index < 0 || index >= taskButtons.Count) return;
                taskButtons[index].Focus();
                taskButtons[index].BringIntoView();
            }
            else if (!preview && !active && Keyboard.Modifiers == ModifierKeys.None && e.Key == Key.Space)
                Toggle(task);
            else if (!preview && Keyboard.Modifiers == ModifierKeys.Control && e.Key == Key.Enter && !(bool)task["done"]!)
            {
                if (active) Expand();
                else Act("start", task);
            }
            else return;
            e.Handled = true;
        };
    }

    static IconPath Chevron(bool open)
    {
        var arrow = Glyph(open ? Symbol.Down : Symbol.Right, Muted, 18);
        arrow.Margin = new Thickness(10, 0, 0, 0);
        return arrow;
    }

    static void HighlightArrow(Button button, IconPath arrow)
    {
        button.Tag = "Disclosure";
        button.MouseEnter += (_, _) => arrow.Stroke = Accent;
        button.MouseLeave += (_, _) => arrow.Stroke = Muted;
    }

    void TrackTime(TextBlock label, long elapsed, bool running, JsonNode log, Func<long, string> caption)
    {
        label.Text = caption(elapsed);
        if (running) updateFocusTime += () =>
        {
            long now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() + (long)state!["offset"]!;
            label.Text = caption(elapsed + FocusPlan.LiveDelta(log, now));
        };
    }

    static string WorkedDuration(long ms) => $"{Design.Focused} {ClockText(ms / 1000 * 1000)}";

    TextBlock WorkedTime(JsonNode entry, JsonNode log)
    {
        var label = Text("", Design.Metadata, Muted);
        TrackTime(label, (long)entry["displayMs"]!, (bool)entry["running"]!, log, WorkedDuration);
        return label;
    }

    bool ShowGoal => selected == DateTime.Today && (int?)state?["goal"] > 0;

    FrameworkElement GoalProgress(JsonNode log)
    {
        int goal = (int)state!["goal"]!;
        var ring = new Dial(24, 3, Accent)
        {
            VerticalAlignment = VerticalAlignment.Center, Track = new Pen(CalendarMuted, 2)
        };
        var progress = Text("", Design.Metadata, Muted);
        progress.Margin = new Thickness(0, 0, 8, 0);
        progress.Visibility = Visibility.Collapsed;
        var content = new StackPanel { Orientation = Orientation.Horizontal, Children = { progress, ring } };
        var goalButton = Btn(content, () => progress.Visibility = progress.IsVisible
            ? Visibility.Collapsed : Visibility.Visible, Paper, Accent);
        goalButton.Padding = new Thickness(6);
        bool running = log["entries"]!.AsArray().Any(entry => (bool)entry!["running"]!);
        TrackTime(progress, (long)log["total"]!, running, log, ms =>
        {
            ring.Fraction = Math.Min(1, ms / (goal * 60000d));
            var elapsed = ClockText(ms / 1000 * 1000);
            var detail = $"{FocusPlan.Goal}: {ms / 60000} of {goal} minutes focused";
            AutomationProperties.SetName(goalButton, detail);
            goalButton.ToolTip = detail;
            return $"{elapsed} · {goal} min goal";
        });
        return goalButton;
    }

    void StartPomodoro() => _ = preferredMinutes == 0
        ? Send(new { op = "free", countUp = true, today = Today })
        : Send(new { op = "free", minutes = preferredMinutes, today = Today });

    // The owning control supplies the accessible name. Use a 24-unit drawing
    // area so the outlines keep their spacing even on older Windows versions.
    static class Symbol
    {
        public const string Add = "M12,3V21 M3,12H21", Close = "M5,5L19,19 M5,19L19,5",
            More = "M4,12H4.5 M11.75,12H12.25 M19.5,12H20",
            CalendarFrame = "M6,5H18Q21,5 21,8V18Q21,21 18,21H6Q3,21 3,18V8Q3,5 6,5Z M8,3V7 M16,3V7 M3,10H21",
            Calendar = CalendarFrame + " M8,14H10 M14,14H16 M8,17H10",
            Schedule = CalendarFrame + " M9,15.5H15 M12,12.5V18.5",
            Minus = "M3,12H21", Edit = "M4,16L16,4Q18,2 20,4Q22,6 20,8L8,20L3,21Z M14,6L18,10",
            Bulb = "M9,16C9,13 5.5,12.5 5.5,8A6.5,6.5 0 1 1 18.5,8C18.5,12.5 15,13 15,16Z M9.5,19H14.5 M11,22H13",
            Check = "M5,12L9.5,16.5 19,7", Play = "M6,5Q6,3 8,4L20,11Q21.5,12 20,13L8,20Q6,21 6,19Z",
            Pause = "M8,5.5V18.5 M16,5.5V18.5", Down = "M6,9L12,15 18,9", Up = "M6,15L12,9 18,15",
            Left = "M15,5L8,12 15,19", Right = "M9,5L16,12 9,19",
            Clock = "M12,2A10,10 0 1 0 12,22A10,10 0 1 0 12,2 M12,6.5V12.5L16,16",
            Search = "M18,10.5A7.5,7.5 0 1 1 3,10.5A7.5,7.5 0 1 1 18,10.5 M16,16L21,21",
            Inbox = "M3,13L6,5H18L21,13V19H3Z M3,13H8L10,16H14L16,13H21",
            Repeat = "M4,11V9Q4,6 7,6H20 M17,3L20,6 17,9 M20,13V15Q20,18 17,18H4 M7,15L4,18 7,21",
            Sun = "M12,7A5,5 0 1 0 12,17A5,5 0 1 0 12,7 M12,2V4 M12,20V22 M2,12H4 M20,12H22 M5,5L6.5,6.5 M19,19L17.5,17.5 M5,19L6.5,17.5 M19,5L17.5,6.5",
            Settings = "M3,7H7 M13,7H21 M3,17H12 M18,17H21 M7,7A3,3 0 1 0 13,7A3,3 0 1 0 7,7 M12,17A3,3 0 1 0 18,17A3,3 0 1 0 12,17";
    }
    static IconPath Glyph(string symbol, Brush color, double size = 21) => new()
    {
        Data = Geometry.Parse(symbol), Stroke = color, Fill = symbol == Symbol.Play ? color : null,
        StrokeThickness = symbol switch { Symbol.More => 3, Symbol.Pause => 3.5, _ => 1.5 },
        StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round, StrokeLineJoin = PenLineJoin.Round,
        Width = 24, Height = 24, LayoutTransform = new ScaleTransform(size / 24, size / 24),
        VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center
    };

    static StackPanel IconLabel(string icon, string title, Brush color)
    {
        var panel = new StackPanel { Orientation = Orientation.Horizontal };
        panel.Children.Add(Glyph(icon, color));
        var label = Text(title, 15, color);
        label.Margin = new Thickness(7, 0, 0, 0);
        panel.Children.Add(label);
        return panel;
    }

    Action? refreshSync, refreshOverlaySync;
    void OpenSync()
    {
        if (overlay == null) { Settings(openSync: true); return; }
        // Leave full screen without stopping the session. Settings belongs to
        // the planner so a timer ending cannot close an in-progress token edit.
        overlay.Closed += (_, _) => Dispatcher.InvokeAsync(() => Settings(openSync: true));
        overlay.Close();
    }

    Button SyncRecovery(bool expanded = false)
    {
        var message = Text("", Design.Metadata, Danger);
        var action = Text("", Design.Metadata, Accent);
        action.Margin = new Thickness(12, 0, 0, 0);
        var button = Btn(ReadingRow(message, message, action), OpenSync, Surface);
        button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        button.Margin = new Thickness(expanded ? Design.DesktopGutter : 0, 4, expanded ? Design.DesktopGutter : 0, 0);
        button.MaxWidth = expanded ? Design.DesktopWidth : Design.WorkspaceWidth;
        button.Visibility = Visibility.Collapsed;
        AutomationProperties.SetLiveSetting(button, AutomationLiveSetting.Polite);
        void Refresh()
        {
            var status = state!["status"]!.ToString();
            var issue = state["issue"]!.ToString();
            if (status is not ("Offline" or "Check token") && issue == "")
            {
                button.Visibility = Visibility.Collapsed;
                return;
            }
            message.Text = status switch
            {
                "Check token" => "Sync · Check token",
                "Offline" when issue == "" => "Sync offline · Retrying automatically",
                _ => issue
            };
            action.Text = status == "Check token" ? "Update token" : "Sync settings";
            button.ToolTip = state["syncDetail"]!.ToString();
            AutomationProperties.SetName(button, $"{message.Text}. {action.Text}");
            AutomationProperties.SetHelpText(button, button.ToolTip.ToString());
            button.Visibility = Visibility.Visible;
        }
        if (expanded) refreshOverlaySync = Refresh;
        else refreshSync = Refresh;
        if (state != null) Refresh();
        return button;
    }

    StackPanel Tools(string? planned = null)
    {
        var actions = new StackPanel { Orientation = Orientation.Horizontal };
        var search = Btn(Glyph(Symbol.Search, Ink), FindTask, Paper);
        search.Padding = new Thickness(6);
        search.ToolTip = $"{Design.SearchTasks} (Ctrl+F)";
        AutomationProperties.SetName(search, Design.SearchTasks);
        actions.Children.Add(search);

        var dots = Glyph(Symbol.More, Ink);
        var more = Btn(dots, null, Paper);
        more.Padding = new Thickness(6);
        more.ToolTip = "More options";
        AutomationProperties.SetName(more, "More options");
        var menu = new ContextMenu { PlacementTarget = more, Placement = PlacementMode.Bottom,
            FontFamily = Body, FontSize = 15, MinWidth = 216 };
        MenuItem Option(string icon, string label, Action handler)
        {
            var item = new MenuItem { Header = label, Icon = Glyph(icon, Ink, 17), MinHeight = Design.DesktopTarget };
            item.Click += (_, _) => handler();
            menu.Items.Add(item);
            return item;
        }
        Option(Symbol.Bulb, "Suggestions", Suggestions);
        menu.Items.Add(new Separator());
        var settings = Option(Symbol.Settings, "Settings", Settings);
        settings.InputGestureText = "Ctrl+,";
        if (planned != null)
        {
            menu.Items.Add(new Separator());
            menu.Items.Add(new MenuItem { Header = planned, IsEnabled = false, FontSize = Design.Metadata });
        }
        more.ContextMenu = menu;
        more.Click += (_, _) => menu.IsOpen = true;
        more.Unloaded += (_, _) => menu.IsOpen = false;
        actions.Children.Add(more);
        return actions;
    }

    void SelectDay(DateTime value)
    {
        DismissNotice();
        page = Page.Today;
        if (selected != value.Date) folded = true;
        date = value.Date == DateTime.Today ? null : value.Date;
        Draw();
        viewport.ScrollToTop();
    }

    bool shortPlan;
    bool compactPlan => shortPlan || viewport.ActualWidth < 520;
    Action? arrangePlan;

    void OnArrangePlan(Action arrange)
    {
        arrangePlan += arrange;
        arrange();
    }

    Action? toggleCalendar, toggleMonth;
    bool calendarOpen, monthOpen;
    readonly StackPanel calendarPanel = new();
    void AddCalendar(string planned, IEnumerable<JsonNode> tasks, JsonArray? repeats, JsonNode log)
    {
        var today = selected == DateTime.Today;
        var title = today ? "Today" : selected.ToString(selected.Year == DateTime.Today.Year ? "MMM d" : "MMM d, yyyy");
        var label = new StackPanel { Orientation = Orientation.Horizontal };
        label.Children.Add(Text(title, today ? Design.PageTitle + 2 : Design.EmptyTitle));
        var arrow = Chevron(true);
        label.Children.Add(arrow);
        var caption = new StackPanel { Children = { label } };
        var dateLine = Text(selected.ToString("dddd, MMMM d"), Design.Metadata, Muted);
        if (today) caption.Children.Add(dateLine);
        var heading = Btn(caption, () => toggleCalendar?.Invoke(), Brushes.Transparent);
        HighlightArrow(heading, arrow);
        heading.Padding = new Thickness(0, 2, 6, 2);
        heading.HorizontalAlignment = HorizontalAlignment.Left;
        AutomationProperties.SetName(heading, today ? $"Today, {selected:D}" : title);
        var bar = ReadingRow(heading, heading, ShowGoal ? GoalProgress(log) : null, Tools(planned));
        OnArrangePlan(() => bar.Margin = new Thickness(0, 0, 0, shortPlan ? 8 : 16));
        header.Children.Add(bar);
        var calendar = new Border();
        calendarPanel.Children.Add(calendar);
        void Reveal(bool visible)
        {
            calendarOpen = visible;
            arrow.Data = Geometry.Parse(visible ? Symbol.Up : Symbol.Down);
            var hint = visible ? "Hide calendar" : "Show calendar";
            heading.ToolTip = hint;
            AutomationProperties.SetHelpText(heading, hint);
            if (visible)
            {
                var mode = Btn("", () => toggleMonth?.Invoke(), Paper, Accent);
                mode.ToolTip = "Ctrl+Shift+M";
                var hide = Btn("Hide calendar", () => Reveal(false), Paper, Muted);
                var goToday = today ? null : Btn("Today", () => SelectDay(DateTime.Today), Paper, Accent);
                var space = new Border();
                var controls = ReadingRow(space, mode, goToday, space, hide);
                var week = Week(selected, tasks, repeats, name => mode.Content = name);
                calendar.Child = new StackPanel { Children = { controls, week } };
            }
            else
            {
                if (calendar.IsKeyboardFocusWithin) heading.Focus();
                calendar.Child = null;
                toggleMonth = null;
                monthOpen = false;
            }
            CenterScene();
        }
        toggleCalendar = () => Reveal(!calendarOpen);
        Reveal(calendarOpen);
    }

    FrameworkElement Week(DateTime date, IEnumerable<JsonNode> tasks, JsonArray? repeats, Action<string> describeHeading)
    {
        var first = CultureInfo.CurrentCulture.DateTimeFormat.FirstDayOfWeek;
        var month = date.AddDays(1 - date.Day);
        var start = month.AddDays(-((7 + (int)month.DayOfWeek - (int)first) % 7));
        int anchor = (date - start).Days / 7;
        var busy = tasks.Where(t => !(bool)t["done"]!).Select(t => t["day"]!.ToString()).ToHashSet();
        if (repeats != null) busy.UnionWith(repeats.Select(d => d!.ToString()));
        var strip = new StackPanel { Background = Brushes.Transparent };
        var labels = new UniformGrid { Rows = 1, Columns = 7, Height = Design.WeekdayHeight };
        for (int i = 0; i < 7; i++)
        {
            var label = Text(start.AddDays(i).ToString("ddd"), Design.Weekday, CalendarMuted);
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
        var previous = Btn(Glyph(Symbol.Left, Muted), () => Page(-1), Paper);
        var next = Btn(Glyph(Symbol.Right, Muted), () => Page(1), Paper);
        previous.Padding = next.Padding = new Thickness(0);
        var panel = ReadingRow(strip, previous, strip, next);
        panel.Margin = new Thickness(0, 0, 0, 12);
        void Page(int step)
        {
            if (monthOpen) { SelectDay(date.AddMonths(step)); return; }
            var week = start.AddDays(7 * (anchor + step));
            SelectDay((DateTime.Today - week).Days is >= 0 and < 7 ? DateTime.Today : week);
        }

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
            describeHeading(hint);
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
                        face.Children.Add(new System.Windows.Shapes.Ellipse {
                            Fill = active ? ActionFill : Accent, Stroke = active ? null : Accent
                        });
                    var number = Text(d.Day.ToString(), Design.DayNumber,
                        active ? White : today ? Paper : d.Month == date.Month ? Ink : CalendarMuted);
                    number.TextAlignment = TextAlignment.Center;
                    face.Children.Add(number);
                    if (marked && !active) face.Children.Add(new System.Windows.Shapes.Ellipse
                    {
                        Width = Design.DayDot, Height = Design.DayDot, Fill = today ? Paper : d.Month == date.Month ? Accent : CalendarMuted,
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
            CenterScene();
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
        toggleMonth = () => Settle(!monthOpen);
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

    string promptHeading = Design.BreakComplete;

    FrameworkElement NextTask(string target, IEnumerable<JsonNode> tasks)
    {
        var panel = new StackPanel { MaxWidth = 560 };
        var back = Btn(Design.BackToPlan, () => _ = Send(new { op = "dismissBreak", target }), Paper, Muted);
        back.HorizontalAlignment = HorizontalAlignment.Left;
        panel.Children.Add(back);
        var heading = Text(promptHeading, 15, Resting);
        heading.Margin = new Thickness(0, 24, 0, 6);
        panel.Children.Add(heading);
        panel.Children.Add(Text(Design.WhatsNext, Design.PageTitle));
        var preferred = state!["continueTask"]?.ToString();
        var open = FocusPlan.NextChoices(tasks, Today, preferred, SuggestedTask);
        if (choicePrompt != target)
        {
            choicePrompt = target;
            moreChoices = false;
        }
        Button Choice(JsonNode t, bool suggested)
        {
            var line = new DockPanel();
            Docked(line, Glyph(Symbol.Play, suggested ? White : Accent), Dock.Right);
            var body = new StackPanel();
            bool resume = t["id"]!.ToString() == preferred;
            if (suggested)
            {
                var badge = Text(resume ? FocusPlan.ContinueTask : Design.StartFocus, 14, White);
                badge.Margin = new Thickness(0, 0, 0, 3);
                body.Children.Add(badge);
            }
            body.Children.Add(Text(t["title"]!.ToString(), suggested ? Design.SummaryTitle : Design.TaskTitle,
                suggested ? White : Ink));
            var details = TaskDetails(t, t["day"]!.ToString() != Today);
            var minutes = StartMinutes(t);
            body.Children.Add(Text(minutes == 0 ? "Count up" : $"{minutes} min focus", Design.Metadata, suggested ? White : Muted));
            if (resume && t["resumeNote"]?.ToString() is { Length: > 0 } note)
                body.Children.Add(Text(note, Design.Metadata, suggested ? White : Muted));
            line.Children.Add(body);
            var pick = Btn(line, () => Act("start", t), suggested ? ActionFill : Surface);
            TrackFocus(pick, (target, t["id"]!.ToString(), "choice"));
            DescribeStart(pick, minutes);
            pick.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            pick.Margin = new Thickness(0, 12, 0, 0);
            AutomationProperties.SetName(pick,
                (resume ? FocusPlan.ContinueTask + ": " : suggested ? Design.Suggested + ": Start " : "Start ") +
                $"{t["title"]}, {details}");
            return pick;
        }
        if (open.Count == 0) panel.Children.Add(Text(Design.EmptyDay, 16, Muted));
        if (open.Count > 0)
        {
            var task = open[0];
            panel.Children.Add(Choice(task, true));
            var options = new WrapPanel();
            options.Children.Add(Btn("5 min", () => Act("start", task, minutes: 5), Paper, Accent));
            options.Children.Add(Btn("Count up", () => Act("start", task, countUp: true), Paper, Accent));
            if (task["id"]!.ToString() == preferred)
                options.Children.Add(Btn(Design.FinishTask, async () =>
                {
                    if (await Send(new { op = "done", target = task["id"], version = task["version"], today = Today }))
                        await Send(new { op = "dismissBreak", target });
                }, Paper, Muted));
            panel.Children.Add(options);
        }
        if (open.Count > 1)
        {
            var others = new StackPanel { Visibility = moreChoices ? Visibility.Visible : Visibility.Collapsed };
            Button? toggle = null;
            toggle = Btn(moreChoices ? Design.HideOtherTasks : Design.ChooseAnother, () =>
            {
                moreChoices = !moreChoices;
                others.Visibility = moreChoices ? Visibility.Visible : Visibility.Collapsed;
                toggle!.Content = moreChoices ? Design.HideOtherTasks : Design.ChooseAnother;
                AutomationProperties.SetName(toggle, toggle.Content.ToString()!);
            }, Brushes.Transparent, Accent);
            toggle.Margin = new Thickness(0, 8, 0, 0);
            toggle.HorizontalAlignment = HorizontalAlignment.Left;
            AutomationProperties.SetName(toggle, toggle.Content.ToString()!);
            panel.Children.Add(toggle);
            foreach (var t in open.Skip(1)) others.Children.Add(Choice(t, false));
            panel.Children.Add(others);
        }
        var timer = Btn(preferredMinutes == 0 ? "Count up without a task" : $"Focus {preferredMinutes} min without a task",
            StartPomodoro, open.Count == 0 ? ActionFill : Secondary, open.Count == 0 ? White : Accent);
        DescribeStart(timer, preferredMinutes);
        var quick = ReadingRow(timer, timer, DurationButton());
        quick.Margin = new Thickness(0, 14, 0, 0);
        panel.Children.Add(quick);
        var add = Btn(Design.AddTask, async () =>
        {
            if (!await Send(new { op = "dismissBreak", target })) return;
            SelectDay(DateTime.Today);
            Editor(null);
        }, Brushes.Transparent, Accent);
        add.Margin = new Thickness(0, 8, 0, 0);
        panel.Children.Add(add);
        return panel;
    }

    void LoadDesk()
    {
        var suffix = dark ? "_dark" : "";
        foreach (var layer in new[] { "desk", "plan", "done", "open", "closed", "rays", "check" })
            Resources["pip_" + layer] = new BitmapImage(new Uri($"pack://application:,,,/companion_{layer}{suffix}.png"));
    }

    static Image DeskLayer(string name, double width = 480, double height = 144)
    {
        var image = new Image { Width = width, Height = height, IsHitTestVisible = false };
        image.SetResourceReference(Image.SourceProperty, "pip_" + name);
        RenderOptions.SetBitmapScalingMode(image, BitmapScalingMode.HighQuality);
        return image;
    }

    string? lastPose;
    Grid Desk(bool finished)
    {
        var group = new Grid { HorizontalAlignment = HorizontalAlignment.Center };
        var head = DeskLayer(finished ? "done" : "plan");
        var book = DeskLayer(finished ? "closed" : "open");
        var accent = DeskLayer(finished ? "check" : "rays");
        group.Children.Add(DeskLayer("desk"));
        group.Children.Add(head);
        group.Children.Add(book);
        group.Children.Add(accent);
        var pose = $"{day}:{finished}";
        var animate = SystemParameters.ClientAreaAnimation && pose != lastPose;
        lastPose = pose;
        if (!animate) return group;

        var tilt = new RotateTransform(0, 240, 91);
        head.RenderTransform = tilt;
        var turn = new DoubleAnimationUsingKeyFrames { FillBehavior = FillBehavior.Stop };
        var angles = finished ? new[] { 6, -3, 1, 0 } : new[] { -10, 0, 0, -8, 0 };
        for (int i = 0; i < angles.Length; i++)
            turn.KeyFrames.Add(new EasingDoubleKeyFrame(angles[i], TimeSpan.FromMilliseconds(i * (finished ? 315 : 650)),
                new SineEase { EasingMode = EasingMode.EaseInOut }));
        tilt.BeginAnimation(RotateTransform.AngleProperty, turn);
        var pages = new ScaleTransform(1, 1, 240, 124);
        book.RenderTransform = pages;
        pages.BeginAnimation(ScaleTransform.ScaleYProperty,
            new DoubleAnimation(finished ? 1.42 : .8, 1, TimeSpan.FromMilliseconds(430)) { FillBehavior = FillBehavior.Stop });
        var scale = new ScaleTransform(1, 1, finished ? 323 : 150, finished ? 45 : 65);
        accent.RenderTransform = scale;
        var delay = finished ? 350 : 150;
        var appear = new DoubleAnimationUsingKeyFrames { FillBehavior = FillBehavior.Stop };
        appear.KeyFrames.Add(new DiscreteDoubleKeyFrame(0, TimeSpan.Zero));
        appear.KeyFrames.Add(new DiscreteDoubleKeyFrame(0, TimeSpan.FromMilliseconds(delay)));
        appear.KeyFrames.Add(new EasingDoubleKeyFrame(1, TimeSpan.FromMilliseconds(delay + 480),
            new BackEase { EasingMode = EasingMode.EaseOut, Amplitude = .7 }));
        scale.BeginAnimation(ScaleTransform.ScaleXProperty, appear);
        scale.BeginAnimation(ScaleTransform.ScaleYProperty, appear);
        return group;
    }

    FrameworkElement OpenDay(int completed, string focused)
    {
        var body = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
            Margin = new Thickness(0, 16, 0, 16) };
        var desk = new Viewbox { Child = Desk(completed > 0), StretchDirection = StretchDirection.DownOnly };
        OnArrangePlan(() => desk.Height = shortPlan ? 100 : 144);
        body.Children.Add(desk);
        var title = Text(completed > 0 ? Design.AllDone : Design.EmptyDay, Design.EmptyTitle);
        title.TextAlignment = TextAlignment.Center;
        title.Margin = new Thickness(0, 14, 0, 6);
        body.Children.Add(title);
        if (completed > 0)
        {
            var summary = completed == 1 ? "1 task completed" : $"{completed} tasks completed";
            if (focused != "") summary += " · " + focused;
            var details = new StackPanel { Orientation = Orientation.Horizontal };
            details.Children.Add(Text(summary, 15, Muted));
            details.Children.Add(Chevron(true));
            var show = Btn(details, () => { folded = false; Draw(); }, Paper, Accent);
            AutomationProperties.SetName(show, $"{summary}, Show completed tasks");
            body.Children.Add(show);
        }
        else
        {
            var hint = Text("Add a task below or focus without one.", 15, Muted);
            hint.TextAlignment = TextAlignment.Center;
            body.Children.Add(hint);
            var label = preferredMinutes == 0 ? "Start counting up" : $"Start {preferredMinutes} min";
            var start = Btn(IconLabel(Symbol.Play, label, White), StartPomodoro, ActionFill, White);
            DescribeFreeTimer(start);
            TrackFocus(start, (day, "free"));
            body.Children.Add(new StackPanel
            {
                Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center,
                Margin = new Thickness(0, 10, 0, 0), Children = { start, TimerOptions() }
            });
        }
        return body;
    }

    static TextBlock SectionLabel(string name)
    {
        var label = Text(name, Design.Metadata, Muted);
        label.Margin = new Thickness(4, 8, 0, 7);
        return label;
    }

    sealed class Dial : Grid
    {
        readonly Pen arc;
        readonly bool large;
        public Pen? Track { get; init; }
        public bool MinuteMarks { get; init; }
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
            if (MinuteMarks)
            {
                var minute = new Pen(arc.Brush, 1);
                var hour = new Pen(arc.Brush, 1.5);
                dc.PushOpacity(.56);
                for (int i = 0; i < 60; i++)
                {
                    var (x, y) = Math.SinCos(i * Math.Tau / 60);
                    Point Mark(double radius) => new(c + x * radius, c - y * radius);
                    bool major = i % 5 == 0;
                    dc.DrawLine(major ? hour : minute, Mark(r - 4), Mark(r - (major ? 8 : 6)));
                }
                dc.Pop();
                if (value <= 0) return; // Count up has no duration arc or track.
            }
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

    static string PlannedDuration(int minutes) => minutes < 60 ? $"{minutes} min" :
        $"{minutes / 60} hr" + (minutes % 60 > 0 ? $" {minutes % 60} min" : "");

    static string FocusDuration(long milliseconds)
    {
        int minutes = (int)Math.Round(milliseconds / 60000.0, MidpointRounding.AwayFromZero);
        if (minutes <= 0) return "";
        return PlannedDuration(minutes) + " focused";
    }

    void DismissNotice()
    {
        noticeMove = null;
        clearNotice.Stop();
        notice.Visibility = Visibility.Collapsed;
        notice.Child = null;
    }

    void ShowNotice(string message, string? label = null, Action? action = null, Action? undo = null)
    {
        DismissNotice();
        var panel = new DockPanel { MinHeight = Design.DesktopTarget };
        if (undo != null)
            Docked(panel, Btn("Undo", () => { DismissNotice(); undo(); }, Secondary, Accent), Dock.Right);
        if (action != null && label != null)
            Docked(panel, Btn(label, () => { DismissNotice(); action(); }, Secondary, Accent), Dock.Right);
        panel.Children.Add(Text(message, 15, Ink));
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

    JsonNode? Series(JsonNode task) => state!["tasks"]!.AsArray().OfType<JsonNode>()
        .FirstOrDefault(t => t["id"]!.ToString() == task["series"]?.ToString());

    void Toggle(JsonNode task)
    {
        if (!(bool)task["done"]!) { Complete(task); return; }
        if (!Confirm(this, Design.UndoCompletion, task["title"]!.ToString(), "Undo")) return;
        if (!task["id"]!.ToString().StartsWith("history:", StringComparison.Ordinal)) { Complete(task); return; }
        var next = Series(task);
        if (next == null || task["id"]!.ToString() != "history:" + next["version"] ||
            state!["repeatUndo"]?[next["id"]!.ToString()] == null)
        {
            ShowProblem(Design.RepeatChanged, "Undo");
            return;
        }
        DismissNotice();
        _ = Send(new { op = "undoRepeat", target = next["id"], version = next["version"] });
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
