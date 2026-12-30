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

namespace Planner;

sealed partial class Agenda
{
    Action? tickProgress;
    DateTime progressDate;
    int? progressDay;

    static string DayKey(DateTime date) => date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);

    // Ask for consecutive local midnights so DST and sessions crossing
    // midnight are accounted for by the same ledger used on the day page.
    static JsonNode DayLog(DateTime date) => Call(new
    {
        op = "dayLog", day = DayKey(date),
        from = new DateTimeOffset(date.Date).ToUnixTimeMilliseconds(),
        to = new DateTimeOffset(date.Date.AddDays(1)).ToUnixTimeMilliseconds()
    });

    void DrawUpcoming(StackPanel list, DateTime today, List<JsonNode> tasks, JsonNode? pinned)
    {
        var tomorrow = today.AddDays(1);
        bool hasTomorrow = false;
        var repeats = tasks.Where(t => t["repeat"]!.ToString() != "none").ToArray();
        var upcoming = tasks.Where(t => t != pinned && string.CompareOrdinal(t["day"]!.ToString(), DayKey(today)) > 0)
            .ToLookup(t => t["day"]!.ToString());
        var week = Enumerable.Range(1, 7).Select(n => DayKey(today.AddDays(n)));
        foreach (var key in week.Union(upcoming.Select(g => g.Key)).Order(StringComparer.Ordinal))
        {
            var scheduled = upcoming[key].ToList();
            if (repeats.Length > 0 && string.CompareOrdinal(key, DayKey(today.AddDays(7))) <= 0)
            {
                var ids = Call(new { op = "occurrences", day = key, tasks = repeats })["ids"]!
                    .AsArray().Select(id => id!.ToString()).ToHashSet();
                scheduled.AddRange(repeats.Where(t => ids.Contains(t["id"]!.ToString()) && t["day"]!.ToString() != key));
            }
            if (scheduled.Count == 0) continue;
            var date = DateTime.ParseExact(key, "yyyy-MM-dd", CultureInfo.InvariantCulture);
            if (date == tomorrow) hasTomorrow = true;
            var label = date == tomorrow ? "Tomorrow" : date.ToString("dddd");
            var stamp = date.ToString(date.Year == today.Year ? "MMM d" : "MMM d, yyyy");
            var minutes = scheduled.Sum(t => (int)t["minutes"]!);
            var total = minutes == 0 || scheduled.Count == 1 ? "" : PlannedDuration(minutes);
            var name = Text(label, Design.SectionTitle, Accent);
            var calendar = Text(stamp, Design.Metadata, Muted);
            calendar.Margin = new Thickness(9, 0, 6, 0);
            var head = Btn(ReadingRow(calendar, name, calendar, Text(total, Design.Metadata, Muted), Chevron(false)),
                () => SelectDay(date), Paper);
            TrackFocus(head, key);
            head.Margin = new Thickness(0, 14, 0, 4);
            head.Padding = new Thickness(4, 6, 4, 6);
            head.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            var count = scheduled.Count == 1 ? "1 task" : $"{scheduled.Count} tasks";
            var estimate = minutes == 0 ? "" : $", {PlannedDuration(minutes)} planned";
            AutomationProperties.SetName(head, $"Open {label}, {stamp}, {count}{estimate}");
            list.Children.Add(head);
            var group = new StackPanel();
            list.Children.Add(new Border { Background = Surface, CornerRadius = new CornerRadius(Design.CardRadius), Child = group });
            foreach (var task in scheduled.OrderBy(t => (int?)t["minute"] ?? 1440))
            {
                if (group.Children.Count > 0) group.Children.Add(new Border
                    { Height = 1, Background = Divider, Margin = new Thickness(16, 0, 16, 0) });
                var info = new StackPanel();
                info.Children.Add(Text(task["title"]!.ToString(), Design.TaskTitle));
                var details = TaskDetails(task, false, compact: true, preview: task["day"]!.ToString() != key);
                if (details.Length > 0) info.Children.Add(Text(details, Design.Metadata, Muted));
                var id = task["id"]!.ToString();
                var row = Btn(info, () => RevealTask(id, date), System.Windows.Media.Brushes.Transparent);
                TrackFocus(row, (key, id));
                row.Padding = new Thickness(16, 10, 16, 10);
                AutomationProperties.SetName(row, $"{label}, {stamp}, {task["title"]} {details}".TrimEnd());
                row.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                group.Children.Add(row);
            }
        }
        if (!hasTomorrow)
        {
            var tomorrowKey = DayKey(tomorrow);
            var empty = list.Children.Count == 0;
            var stamp = tomorrow.ToString(tomorrow.Year == today.Year ? "MMM d" : "MMM d, yyyy");
            var plan = Btn($"Plan tomorrow  ·  {stamp}", () => SelectDay(tomorrow), FocusField, Accent);
            TrackFocus(plan, tomorrowKey);
            plan.HorizontalAlignment = empty ? HorizontalAlignment.Center : HorizontalAlignment.Left;
            plan.Margin = new Thickness(0, 16, 0, 0);
            list.Children.Insert(0, plan);
            if (empty)
            {
                var title = Text("No upcoming tasks", Design.SectionTitle);
                title.HorizontalAlignment = HorizontalAlignment.Center;
                title.Margin = new Thickness(0, 32, 0, 0);
                list.Children.Insert(0, title);
            }
        }
    }

    void DrawProgress()
    {
        static string Duration(long ms) => ms is > 0 and < 60000 ? "<1 min" : PlannedDuration((int)(ms / 60000));
        var first = CultureInfo.CurrentCulture.DateTimeFormat.FirstDayOfWeek;
        var today = DateTime.Today;
        DateTime WeekStart(DateTime date) => date.AddDays(-((7 + (int)date.DayOfWeek - (int)first) % 7));
        var currentWeek = WeekStart(today);
        var start = WeekStart(progressDate > today ? today : progressDate);
        var heading = Text("Progress", Design.PageTitle);
        header.Children.Add(ReadingRow(heading, heading, Tools()));
        var period = Text("", Design.SectionTitle);
        var range = Text("", Design.Metadata, Muted);
        var dates = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Children = { period, range } };
        var previous = Btn(Glyph(Symbol.Left, Ink), null, Paper);
        var next = Btn(Glyph(Symbol.Right, Ink), null, Paper);
        previous.Padding = next.Padding = new Thickness(0);
        previous.ToolTip = "Previous week";
        next.ToolTip = "Next week";
        AutomationProperties.SetName(previous, "Previous week");
        AutomationProperties.SetName(next, "Next week");
        TrackFocus(previous, "Previous week");
        TrackFocus(next, "Next week");
        var navigation = ReadingRow(dates, dates, previous, next);
        navigation.Margin = new Thickness(0, 12, 0, 14);
        rows.Children.Add(navigation);
        var summary = new StackPanel();
        rows.Children.Add(summary);
        previous.Click += (_, _) => { progressDay = null; Load(start.AddDays(-7)); viewport.ScrollToTop(); };
        next.Click += (_, _) => { progressDay = null; Load(start.AddDays(7)); viewport.ScrollToTop(); };
        void Load(DateTime weekStart)
        {
            progressDate = start = weekStart;
            next.IsEnabled = start < currentWeek;
            period.Text = start == currentWeek ? "This week" : start == currentWeek.AddDays(-7) ? "Last week" : $"{start:yyyy}";
            var end = start.AddDays(6);
            range.Text = start.Year == end.Year ? $"{start:MMM d} – {end:MMM d}" : $"{start:MMM d, yyyy} – {end:MMM d, yyyy}";
            summary.Children.Clear();
            var logs = Enumerable.Range(0, 7).Select(n => DayLog(start.AddDays(n))).ToArray();
            long total = logs.Sum(log => (long)log["total"]!);
            var live = logs.FirstOrDefault(log => log["entries"]!.AsArray().Any(e => (bool)e!["running"]!));
            var days = logs.Select((_, i) => DayKey(start.AddDays(i))).ToHashSet();
            int completedCount = logs.Sum(log => log["completed"]!.AsArray().Count) +
                state!["tasks"]!.AsArray().OfType<JsonNode>().Count(t => (bool)t["done"]! && days.Contains(t["day"]!.ToString()));
            var week = Text("", Design.SummaryTitle);
            var completedLabel = Text($"{completedCount} completed", Design.Metadata, Muted);
            completedLabel.Margin = new Thickness(0, 4, 0, 10);
            var chart = new UniformGrid { Rows = 1, Columns = 7 };
            summary.Children.Add(new Border
            {
                Background = Surface, CornerRadius = new CornerRadius(Design.CardRadius),
                Padding = new Thickness(18, 16, 18, 12),
                Child = new StackPanel { Children = { week, completedLabel, chart } }
            });
            var byTask = Text(Design.FocusByTask, Design.SectionTitle);
            byTask.Margin = new Thickness(0, 18, 0, 8);
            AutomationProperties.SetHeadingLevel(byTask, AutomationHeadingLevel.Level2);
            summary.Children.Add(byTask);
            var selectedDate = Text("", Design.TaskTitle);
            var dayTotal = Text("", Design.Metadata, Accent);
            var selection = new StackPanel { Children = { selectedDate, dayTotal }, VerticalAlignment = VerticalAlignment.Center };
            var showWeek = Btn(Design.ShowWeek, null, Paper, Accent);
            var openDay = Btn(Design.OpenDay, () =>
            {
                if (progressDay is int day) SelectDay(start.AddDays(day));
            }, Surface);
            TrackFocus(showWeek, Design.ShowWeek);
            TrackFocus(openDay, Design.OpenDay);
            var filter = ReadingRow(selection, selection, showWeek, openDay);
            filter.Margin = new Thickness(0, 0, 0, 8);
            summary.Children.Add(filter);
            var list = new StackPanel();
            summary.Children.Add(list);
            Action<long>? adjustRow = null;
            Action<long> adjustChart = _ => { };
            void Refresh()
            {
                long now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() + (long)state["offset"]!;
                long delta = live == null ? 0 : FocusPlan.LiveDelta(live, now);
                week.Text = $"{Duration(total + delta)} focused";
                if (progressDay is int day)
                {
                    var log = logs[day];
                    dayTotal.Text = $"{Duration((long)log["total"]! + (log == live ? delta : 0))} focused";
                }
                adjustRow?.Invoke(delta);
                adjustChart(delta);
            }
            void Show(int? index)
            {
                progressDay = index;
                filter.Visibility = index.HasValue ? Visibility.Visible : Visibility.Collapsed;
                if (index is int day)
                {
                    var date = start.AddDays(day);
                    selectedDate.Text = $"{date:dddd, MMM d}";
                    AutomationProperties.SetName(openDay, $"{Design.OpenDay}: {date:D}");
                }
                list.Children.Clear();
                adjustRow = null;
                string? running = null;
                var entries = new Dictionary<string, (string Title, long Ms)>();
                foreach (var log in index is int i ? new[] { logs[i] } : logs)
                {
                    var completed = log["completed"]!.AsArray().OfType<JsonNode>()
                        .ToDictionary(t => t["id"]!.ToString(), t => t["series"]?.ToString());
                    foreach (var entry in log["entries"]!.AsArray().OfType<JsonNode>())
                    {
                        var id = entry["task"]!.ToString();
                        // Repeats have a different history ID for each completion.
                        var key = completed.GetValueOrDefault(id) ?? id;
                        if ((bool)entry["running"]!) running = key;
                        entries[key] = (key == "" ? "Without a task" : entry["title"]!.ToString(),
                            entries.GetValueOrDefault(key).Ms + (long)entry["ms"]!);
                    }
                }
                if (entries.Count == 0) list.Children.Add(Text(index.HasValue ?
                    "No focus time recorded for this day." : "No focus time recorded this week.", Design.Metadata, Muted));
                foreach (var (key, (title, ms)) in entries.OrderByDescending(entry => entry.Value.Ms)
                    .ThenBy(entry => entry.Value.Title).ThenBy(entry => entry.Key))
                {
                    var label = Text(title, Design.TaskTitle);
                    label.Margin = new Thickness(0, 6, 12, 6);
                    var worked = Text(Duration(ms), 15, running == key ? Accent : Muted);
                    if (running == key) adjustRow = delta => worked.Text = Duration(ms + delta);
                    list.Children.Add(ReadingRow(label, label, worked));
                }
                foreach (var (n, item) in chart.Children.OfType<ToggleButton>().Index())
                {
                    bool active = n == index;
                    item.IsChecked = active;
                    item.Background = active ? FocusField : Brushes.Transparent;
                    item.BorderThickness = new Thickness(active ? 2 : 0);
                    AutomationProperties.SetItemStatus(item, active ? "Selected" : "");
                    AutomationProperties.SetHelpText(item, active ? Design.ShowWeek : "Filter focus by this day");
                }
                Refresh();
            }
            showWeek.Click += (_, _) =>
            {
                if (progressDay is int day) chart.Children[day].Focus();
                Show(null);
            };
            var peak = Math.Max(60000, logs.Max(log => (long)log["total"]!));
            foreach (var (i, log) in logs.Index())
            {
                var date = start.AddDays(i);
                var ms = (long)log["total"]!;
                var bar = new Grid { Height = 76, Margin = new Thickness(0, 0, 0, 6) };
                var fill = new Border { VerticalAlignment = VerticalAlignment.Bottom,
                    Width = 14, CornerRadius = new CornerRadius(7) };
                bar.Children.Add(fill);
                var weekday = Text(StringInfo.GetNextTextElement(date.ToString("dddd")), Design.Weekday,
                    date == today ? Accent : Muted);
                var number = Text(date.Day.ToString(), Design.Metadata);
                weekday.TextAlignment = number.TextAlignment = TextAlignment.Center;
                var button = new ToggleButton
                {
                    Style = (Style)Application.Current.FindResource("Action"),
                    MinWidth = Design.DesktopTarget, MinHeight = Design.DesktopTarget,
                    Cursor = Cursors.Hand, BorderBrush = Accent, Foreground = Accent,
                    Padding = new Thickness(0, 8, 0, 8),
                    Content = new StackPanel { Children = { bar, weekday, number } }
                };
                KeyboardNavigation.SetAcceptsReturn(button, true);
                button.Click += (_, _) =>
                {
                    Show(progressDay == i ? null : i);
                    // In a short window the compact player can leave the
                    // selected total and both actions below the viewport.
                    if (progressDay == i) Dispatcher.InvokeAsync(() =>
                    {
                        if (filter.IsVisible) filter.BringIntoView();
                    });
                };
                TrackFocus(button, ("Progress", date));
                adjustChart += delta =>
                {
                    var worked = log == live ? ms + delta : ms;
                    fill.Background = worked > 0 ? Accent : Muted;
                    fill.Opacity = worked == 0 || date == today || progressDay == i ? 1 : .68;
                    fill.Height = Math.Max(2, bar.Height * worked / Math.Max(peak, ((long?)live?["total"] ?? 0) + delta));
                    button.ToolTip = $"{date:D} · {ClockText(worked / 1000 * 1000)} focused";
                    AutomationProperties.SetName(button, button.ToolTip.ToString());
                };
                chart.Children.Add(button);
            }
            tickProgress = live == null ? null : Refresh;
            Show(progressDay);
        }
        Load(start);
    }
}
