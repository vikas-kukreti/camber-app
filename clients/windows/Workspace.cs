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
using Planner.Components;
using static Planner.Components.Theme;
using static Planner.Components.UI;

namespace Planner;

sealed partial class Agenda
{
    readonly ScrollViewer viewport = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    readonly Border scene = new();
    readonly Border notice = new() { Visibility = Visibility.Collapsed, Background = NoticeFill,
        BorderBrush = Edge, BorderThickness = new Thickness(1),
        CornerRadius = new CornerRadius(16), Padding = new Thickness(16, 3, 8, 3),
        Margin = new Thickness(0, 6, 0, 0) };
    readonly System.Windows.Threading.DispatcherTimer clearNotice = new() { Interval = TimeSpan.FromSeconds(6) };
    bool folded = true, completedVisible, moreChoices;
    string? choicePrompt;
    Action? updateFocusTime;
    readonly List<Button> taskButtons = new();

    Button TaskButton(UIElement content, Action action, JsonNode task, bool preview = false, bool active = false)
    {
        var edit = RowButton(content, action, new Thickness(6, 3, 9, 3));
        if (foundId == task["id"]!.ToString()) foundRow = edit;
        taskButtons.Add(edit);
        TrackFocus(edit, (task["id"]!.ToString(), preview ? "preview" : "edit"));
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
        return edit;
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

    bool ShowGoal => page == Page.Today && (int?)state?["goal"] > 0;
    Action? dismissDaySummary;

    Button DaySummary(string planned, JsonNode log, TextBlock details)
    {
        int goal = ShowGoal ? (int)state!["goal"]! : 0;
        var ring = goal == 0 ? null : new Dial(24, 3, Accent)
        {
            VerticalAlignment = VerticalAlignment.Center, Track = new Pen(Ink, 2.5),
            Children = { new Border { Width = 6, Height = 6, CornerRadius = new CornerRadius(3), Background = Accent } }
        };
        var button = Btn(ring is null ? Glyph(Symbol.Info, Muted) : ring, null, Brushes.Transparent, Accent);
        button.Padding = new Thickness(6);
        TrackFocus(button, ("Day summary", selected));
        void Show(bool visible)
        {
            dismissDaySummary = visible ? () => Show(false) : null;
            details.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
            AutomationProperties.SetItemStatus(button, visible ? "Expanded" : "Collapsed");
        }
        Show(dismissDaySummary != null);
        button.Click += (_, _) => Show(!details.IsVisible);
        bool running = ring != null && log["entries"]!.AsArray().Any(entry => (bool)entry!["running"]!);
        TrackTime(details, (long)log["total"]!, running, log, ms =>
        {
            var summary = planned;
            var description = $"Day summary: {planned}";
            if (ring != null)
            {
                ring.Fraction = Math.Min(1, ms / (goal * 60000d));
                summary += $" · {WorkedDuration(ms)} · {goal} min goal";
                description += $". {FocusPlan.Goal}: {ms / 60000} of {goal} minutes focused";
            }
            AutomationProperties.SetName(button, description);
            button.ToolTip = description;
            return summary;
        });
        return button;
    }

    void StartPomodoro() => _ = preferredMinutes == 0
        ? Send(new { op = "free", countUp = true, today = Today })
        : Send(new { op = "free", minutes = preferredMinutes, today = Today });

    Action? refreshSync, refreshOverlaySync;
    void OpenSync()
    {
        if (overlay == null) { Settings(openSync: true); return; }
        // Return to the planner so a timer ending cannot close a token edit.
        CollapseTimer(() => Settings(openSync: true));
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
            if (!expanded && inSettings) { button.Visibility = Visibility.Collapsed; return; }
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

    Button SearchButton()
    {
        var search = IconButton(Symbol.Search, Design.SearchTasks, FindTask, shortcut: "Ctrl+F");
        TrackFocus(search, Design.SearchTasks);
        return search;
    }

    Button? DateAction()
    {
        if (inSettings || !location.PlanningTomorrow) return null;
        var button = location.ChoosingDate
            ? IconButton(Symbol.Close, "Cancel", AllUpcoming)
            : IconButton(Symbol.Calendar, Design.ChooseDate, ChooseDate);
        TrackFocus(button, location.ChoosingDate ? "Cancel" : Design.ChooseDate);
        return button;
    }

    void PageHeader(string name)
    {
        var heading = Text(name, Design.DesktopHeadingSize);
        CommandRow(heading, calendar: DateAction());
    }

    // The date has its own line below Today. Center the commands against
    // the whole heading and preserve their hit areas as captions shorten.
    void CommandRow(TextBlock heading, Button? summary = null, bool today = false, Button? back = null, Button? calendar = null)
    {
        AutomationProperties.SetHeadingLevel(heading, AutomationHeadingLevel.Level1);
        heading.FontWeight = FontWeights.SemiBold;
        var titles = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Children = { heading } };
        var titleSlot = new Border { Child = titles };
        var full = selected.ToString("dddd, MMMM\u00a0d");
        var abbreviated = selected.ToString("ddd, MMM\u00a0d");
        var shortDate = selected.ToString("MMM\u00a0d");
        var date = today ? Text(full, Design.Metadata, Muted) : null;
        if (date != null)
        {
            date.Margin = new Thickness(0, 2, 0, 0);
            titles.Children.Add(date);
        }
        var actions = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        bool capture = !inSettings && page != Page.Progress;
        addTask = null;
        TextBlock? addLabel = null, focusLabel = null;
        Button? focus = null;
        string focusName = preferredMinutes == 0 ? "Count up" : $"Focus {preferredMinutes} min";
        if (capture)
        {
            addTask = SymbolButton(Symbol.Add, Design.AddTask, ShowCapture, Accent, Paper, out addLabel);
            addTask.Resources["ActionFocusInset"] = new Thickness(2);
            AutomationProperties.SetAcceleratorKey(addTask, "Ctrl+N");
            TrackFocus(addTask, "quick entry");
            actions.Children.Add(addTask);
            if (session == null && location.OffersFocusShortcut)
            {
                focus = SymbolButton(Symbol.Clock, focusName, StartPomodoro, Brushes.Transparent, Accent, out focusLabel);
                DescribeFreeTimer(focus);
                TrackFocus(focus, "quick focus");
                var options = TimerOptions();
                TrackFocus(options, "focus choices");
                var split = FloatingField(new StackPanel { Orientation = Orientation.Horizontal, Children = { focus, options } });
                split.Margin = new Thickness(Design.ControlGap, 0, 0, 0);
                actions.Children.Add(split);
            }
        }
        if (calendar != null) actions.Children.Add(calendar);
        if (summary != null) actions.Children.Add(summary);
        actions.Children.Add(SearchButton());
        var row = ReadingRow(titleSlot, back, titleSlot, actions);
        row.Margin = new Thickness(0, 0, 0, 12);
        row.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        row.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        actions.HorizontalAlignment = HorizontalAlignment.Right;
        void Fit()
        {
            var width = viewport.ActualWidth;
            var minimum = Design.DesktopTarget;
            // Reserve Today's two lines on every destination so commands
            // stay on the same centerline when the active tab changes.
            titleSlot.MinHeight = Math.Ceiling(TypeSize(Design.DesktopHeadingSize + Design.Metadata) * 1.28) + 2;
            var titleWidth = WidestLabel(Design.DesktopHeadingSize, heading.Text) + 6;
            if (today) titleWidth = Math.Max(titleWidth, WidestLabel(Design.Metadata, shortDate));
            titleWidth += 16;
            var reserve = actions.Children.Count * minimum + (focus == null ? 0 : minimum + Design.ControlGap + 2);
            bool stack = width < titleWidth + reserve + (back == null ? 0 : minimum);
            Grid.SetRow(actions, stack ? 1 : 0);
            Grid.SetColumn(actions, stack ? 0 : row.ColumnDefinitions.Count - 1);
            Grid.SetColumnSpan(actions, stack ? row.ColumnDefinitions.Count : 1);
            Grid.SetColumnSpan(titleSlot, stack ? 2 : 1);
            actions.Margin = stack ? new Thickness(0, 6, 0, 0) : new Thickness(0);
            var spare = width - reserve - (stack ? 0 : titleWidth + (back == null ? 0 : minimum));
            void Label(Button action, TextBlock label)
            {
                var extra = WidestLabel(Design.ActionLabelSize, label.Text) + 21 + 6 + 26 - minimum;
                bool show = spare >= extra;
                if (show) spare -= extra;
                label.Visibility = show ? Visibility.Visible : Visibility.Collapsed;
                action.Padding = new Thickness(show ? 10 : 0, 0, show ? 10 : 0, 0);
            }
            if (addTask != null && addLabel != null) Label(addTask, addLabel);
            if (focus != null && focusLabel != null) Label(focus, focusLabel);
            if (date != null)
            {
                double room = stack ? width : titleWidth + spare - 16;
                var value = room >= WidestLabel(Design.Metadata, full) ? full :
                    room >= WidestLabel(Design.Metadata, abbreviated) ? abbreviated : shortDate;
                if (date.Text != value) date.Text = value;
                date.ToolTip = full;
                AutomationProperties.SetName(date, full);
            }
        }
        OnArrangePlan(Fit);
        header.Children.Add(row);
    }

    bool shortPlan;
    bool compactPlan => shortPlan || viewport.ActualWidth < Design.PlayerWrapWidth;
    Action? arrangePlan;

    void OnArrangePlan(Action arrange)
    {
        arrangePlan += arrange;
        arrange();
    }

    void DayHeader(string planned, JsonNode log)
    {
        // Keep the expanded summary legible over scrolling content.
        static TextBlock Detail(string value)
        {
            var text = Text(value, Design.Metadata);
            text.Opacity = .84;
            return text;
        }
        var today = page == Page.Today;
        var format = selected.Year == DateTime.Today.Year ? "MMM\u00a0d" : "MMM\u00a0d, yyyy";
        var heading = today ? "Today" : selected.ToString("ddd, " + format);
        var title = Text(heading, Design.DesktopHeadingSize);
        var details = Detail("");
        var summary = DaySummary(planned, log, details);
        Button? back = null;
        if (!today)
        {
            back = IconButton(Symbol.Left, "All upcoming", AllUpcoming, Accent);
            AutomationProperties.SetName(title, selected.ToLongDateString());
            TrackFocus(back, "All upcoming");
        }
        CommandRow(title, summary, today, back);
        details.Margin = new Thickness(0, 0, 0, 8);
        header.Children.Add(details);
    }

    Action? toggleMonth;
    bool monthOpen => location.Month;
    readonly Border calendarPanel = new();
    void DrawCalendar(IEnumerable<JsonNode> tasks, JsonNode[] series, JsonNode? selectedRepeats = null)
    {
        var date = location.CalendarDate(DateTime.Today);
        var repeats = series.Length == 0 ? null : date == location.Agenda ? selectedRepeats :
            Call(new { op = "occurrences", day = DayKey(date), tasks = series });
        var first = CultureInfo.CurrentCulture.DateTimeFormat.FirstDayOfWeek;
        var month = date.AddDays(1 - date.Day);
        var start = month.AddDays(-((7 + (int)month.DayOfWeek - (int)first) % 7));
        int anchor = (date - start).Days / 7;
        var busy = tasks.Where(t => !(bool)t["done"]!).Select(t => t["day"]!.ToString()).ToHashSet();
        if (repeats?["busy"] is JsonArray projected) busy.UnionWith(projected.Select(d => d!.ToString()));
        var strip = new StackPanel { Background = Brushes.Transparent };
        var labels = new UniformGrid { Rows = 1, Columns = 7, MinHeight = Design.WeekdayHeight };
        for (int i = 0; i < 7; i++)
        {
            var label = Text(start.AddDays(i).ToString("ddd"), Design.Weekday, CalendarMuted);
            label.TextAlignment = TextAlignment.Center;
            labels.Children.Add(label);
        }
        strip.Children.Add(labels);
        double CircleSize() => Math.Max(Design.DayCircle, Math.Ceiling(TypeSize(Design.DayNumber) * 1.3) + 10);
        var circle = CircleSize();
        // The two-unit focus stroke sits at the cell edge. Keep three
        // units of canvas between it and the selected circle at any scale.
        double RowHeight() => Math.Max(Design.DesktopTarget, circle + 10);
        var row = RowHeight();
        var travel = 5 * row;
        var clip = new Canvas { ClipToBounds = true, Height = monthOpen ? 6 * row : row };
        var slide = new TranslateTransform(0, monthOpen ? 0 : -anchor * row);
        var grid = new StackPanel { RenderTransform = slide };
        clip.SizeChanged += (_, e) => { if (e.WidthChanged) grid.Width = e.NewSize.Width; };
        clip.Children.Add(grid);
        strip.Children.Add(clip);
        var monthName = date.ToString("Y");
        var arrow = Chevron(true);
        var caption = Text(monthName, Design.SectionTitle);
        var heading = Btn(ReadingRow(caption, caption, arrow), () => toggleMonth?.Invoke(), Paper);
        heading.HorizontalAlignment = HorizontalAlignment.Left;
        heading.Padding = new Thickness(14, 7, 10, 7);
        AutomationProperties.SetAcceleratorKey(heading, "Ctrl+Shift+M");
        var previous = IconButton(Symbol.Left, "Previous week", () => Browse(-1), Muted);
        var next = IconButton(Symbol.Right, "Next week", () => Browse(1), Muted);
        TrackFocus(heading, "Calendar month");
        TrackFocus(previous, "Calendar previous");
        TrackFocus(next, "Calendar next");
        var panel = new StackPanel { Margin = new Thickness(0, 0, 0, 8),
            Children = { ReadingRow(heading, heading, previous, next), strip } };
        void Browse(int step)
        {
            navigation.Browse(step, DateTime.Today);
            DrawCalendar(tasks, series, selectedRepeats);
        }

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
            arrow.Data = Geometry.Parse(monthOpen ? Symbol.Up : Symbol.Down);
            heading.ToolTip = $"{hint} (Ctrl+Shift+M)";
            AutomationProperties.SetName(heading, $"{monthName}, {hint}");
        }

        // Create only the visible week until the first expansion.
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
                    bool active = d == location.Agenda, today = d == DateTime.Today;
                    bool marked = busy.Contains(d.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture));
                    var face = new Grid { Width = circle, Height = circle };
                    if (active || today)
                        face.Children.Add(new System.Windows.Shapes.Ellipse {
                            Fill = active ? ActionFill : null, Stroke = active ? null : Accent
                        });
                    var number = Text(d.Day.ToString(), Design.DayNumber,
                        active ? White : today ? Accent : d.Month == date.Month ? Ink : CalendarMuted);
                    number.TextAlignment = TextAlignment.Center;
                    face.Children.Add(number);
                    if (marked && !active) face.Children.Add(new System.Windows.Shapes.Ellipse
                    {
                        Width = Design.DayDot, Height = Design.DayDot, Fill = today || d.Month == date.Month ? Accent : CalendarMuted,
                        RenderTransform = new TranslateTransform(0, circle / 2 - Design.DayDot)
                    });
                    var button = Btn(face, () => SelectDay(d), Paper);
                    button.Resources["ActionFocusInset"] = new Thickness(-3);
                    TrackFocus(button, d);
                    AutomationProperties.SetName(button, (today ? "Today, " : "") + d.ToLongDateString());
                    AutomationProperties.SetItemStatus(button, active
                        ? (marked ? "Selected. Has open tasks" : "Selected")
                        : (marked ? "Has open tasks" : ""));
                    AutomationProperties.SetHelpText(button, AutomationProperties.GetItemStatus(button));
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
            else if (grid.IsKeyboardFocusWithin) heading.Focus();
            navigation.Expand(open);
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
        OnTypeChange(strip, () =>
        {
            circle = CircleSize();
            row = RowHeight();
            travel = 5 * row;
            foreach (UniformGrid days in grid.Children)
            {
                days.Height = row;
                foreach (Button day in days.Children)
                {
                    var face = (Grid)day.Content;
                    face.Width = face.Height = circle;
                    foreach (UIElement part in face.Children)
                        if (part.RenderTransform is TranslateTransform dot) dot.Y = circle / 2 - Design.DayDot;
                }
            }
            Settle(monthOpen);
        });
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
        calendarPanel.Child = panel;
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
            var pick = Btn(line, () => Act("start", t), suggested ? ActionFill : Brushes.Transparent);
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
            foreach (var (index, task) in open.Index().Skip(1))
            {
                var pick = Choice(task, false);
                others.Children.Add(new TaskRowBorder
                {
                    Child = pick, Title = (FrameworkElement)pick.Content, HasNext = index + 1 < open.Count
                });
            }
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
            Navigate(Page.Today);
            ShowCapture();
        }, Brushes.Transparent, Accent);
        add.Margin = new Thickness(0, 8, 0, 0);
        panel.Children.Add(add);
        return panel;
    }

    void LoadDesk()
    {
        var suffix = Dark ? "_dark" : "";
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
            var hint = Text(Design.DayHint, 15, Muted);
            hint.TextAlignment = TextAlignment.Center;
            body.Children.Add(hint);
            var label = preferredMinutes == 0 ? "Start counting up" : $"Start {preferredMinutes} min";
            var start = SymbolButton(Symbol.Play, label, StartPomodoro, Accent, Paper);
            DescribeFreeTimer(start);
            TrackFocus(start, (day, "free"));
            start.HorizontalAlignment = HorizontalAlignment.Center;
            start.Margin = new Thickness(0, 10, 0, 0);
            body.Children.Add(start);
        }
        return body;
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
            () => OpenDestination(date), undo);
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
