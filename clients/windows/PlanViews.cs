using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;

namespace Planner;

sealed partial class Agenda
{
    Action? reloadProgress, tickProgress;

    static string DayKey(DateTime date) => date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);

    // Ask for consecutive local midnights so DST and sessions crossing
    // midnight are accounted for by the same ledger used on the day page.
    static JsonNode DayLog(DateTime date) => Call(new
    {
        op = "dayLog", day = DayKey(date),
        from = new DateTimeOffset(date.Date).ToUnixTimeMilliseconds(),
        to = new DateTimeOffset(date.Date.AddDays(1)).ToUnixTimeMilliseconds()
    });

    Window PlanSheet(string title, StackPanel body)
    {
        var close = Btn(Design.BackToPlan, null, Surface);
        close.IsCancel = true;
        close.HorizontalAlignment = HorizontalAlignment.Right;
        var dialog = Sheet(title, body, this, close);
        dialog.Width = 540;
        dialog.SizeToContent = SizeToContent.Manual;
        dialog.Height = Math.Min(620, dialog.MaxHeight);
        return dialog;
    }

    void Upcoming()
    {
        var body = new StackPanel();
        var dialog = PlanSheet("Upcoming", body);
        var today = DateTime.Today;
        body.Children.Add(Text("Upcoming", Design.PageTitle));
        body.Children.Add(Text("Scheduled tasks and the next seven days of repeats", Design.Metadata, Muted));
        var tasks = state!["tasks"]!.AsArray().OfType<JsonNode>().Where(t => !(bool)t["done"]!).ToList();
        var repeats = tasks.Where(t => t["repeat"]!.ToString() != "none").ToArray();
        var upcoming = tasks.Where(t => string.CompareOrdinal(t["day"]!.ToString(), DayKey(today)) > 0)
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
            var label = date == today.AddDays(1) ? "Tomorrow" : date.ToString("ddd, MMM d, yyyy");
            body.Children.Add(SectionLabel(label));
            foreach (var task in scheduled.OrderBy(t => (int?)t["minute"] ?? 1440))
            {
                var info = new StackPanel();
                info.Children.Add(Text(task["title"]!.ToString(), Design.TaskTitle));
                var details = TaskDetails(task, false);
                if (details.Length > 0) info.Children.Add(Text(details, Design.Metadata, Muted));
                var row = Btn(ReadingRow(info, info, Chevron(false)), () =>
                {
                    dialog.Close();
                    RevealTask(task["id"]!.ToString(), date);
                }, Surface);
                AutomationProperties.SetName(row, $"{label}, {task["title"]}, {details}");
                row.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                body.Children.Add(row);
            }
        }
        if (body.Children.Count == 2) body.Children.Add(SectionLabel("No upcoming tasks."));
        dialog.ShowDialog();
    }

    void Progress()
    {
        var body = new StackPanel();
        var dialog = PlanSheet("Progress", body);
        var first = CultureInfo.CurrentCulture.DateTimeFormat.FirstDayOfWeek;
        var today = DateTime.Today;
        DateTime WeekStart(DateTime date) => date.AddDays(-((7 + (int)date.DayOfWeek - (int)first) % 7));
        var currentWeek = WeekStart(today);
        var start = selected > today || inboxOpen ? currentWeek : WeekStart(selected);
        var heading = Text("Progress", Design.PageTitle);
        var previous = Btn(Glyph(Symbol.Left, Ink), null, Paper);
        var next = Btn(Glyph(Symbol.Right, Ink), null, Paper);
        AutomationProperties.SetName(previous, "Previous week");
        AutomationProperties.SetName(next, "Next week");
        body.Children.Add(ReadingRow(heading, heading, previous, next));
        var summary = new StackPanel();
        body.Children.Add(summary);
        int? selectedDay = null;
        previous.Click += (_, _) => { selectedDay = null; Load(start.AddDays(-7)); };
        next.Click += (_, _) => { selectedDay = null; Load(start.AddDays(7)); };
        void Load(DateTime weekStart)
        {
            start = weekStart;
            next.IsEnabled = start < currentWeek;
            summary.Children.Clear();
            var logs = Enumerable.Range(0, 7).Select(n => DayLog(start.AddDays(n))).ToArray();
            long total = logs.Sum(log => (long)log["total"]!);
            var live = logs.FirstOrDefault(log => log["entries"]!.AsArray().Any(e => (bool)e!["running"]!));
            var days = logs.Select((_, i) => DayKey(start.AddDays(i))).ToHashSet();
            int completedCount = logs.Sum(log => log["completed"]!.AsArray().Count) +
                state!["tasks"]!.AsArray().OfType<JsonNode>().Count(t => (bool)t["done"]! && days.Contains(t["day"]!.ToString()));
            string range = $"{start:MMM d} – {start.AddDays(6):MMM d, yyyy}";
            var week = Btn("", null, Paper, Accent);
            week.Padding = new Thickness(0);
            week.HorizontalAlignment = HorizontalAlignment.Left;
            week.ToolTip = "Show the whole week";
            summary.Children.Add(week);
            var chart = new UniformGrid { Rows = 1 };
            summary.Children.Add(chart);
            var list = new StackPanel();
            summary.Children.Add(list);
            Action<long>? adjustRow = null;
            Action<long> adjustChart = _ => { };
            void Refresh()
            {
                long now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() + (long)state["offset"]!;
                long delta = live == null ? 0 : FocusPlan.LiveDelta(live, now);
                week.Content = $"{range}  ·  {ClockText((total + delta) / 1000 * 1000)} focused  ·  {completedCount} completed";
                adjustRow?.Invoke(delta);
                adjustChart(delta);
            }
            void Show(int? index)
            {
                selectedDay = index;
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
                list.Children.Add(SectionLabel(index is int day ? $"{start.AddDays(day):dddd, MMM d} · By task" : "Week · By task"));
                if (entries.Count == 0) list.Children.Add(Text("No focus time recorded.", Design.Metadata, Muted));
                foreach (var (key, (title, ms)) in entries.OrderByDescending(entry => entry.Value.Ms))
                {
                    var label = Text(title, Design.TaskTitle);
                    label.Margin = new Thickness(0, 6, 12, 6);
                    var worked = Text(ClockText(ms / 1000 * 1000), 15, Muted);
                    if (running == key) adjustRow = delta => worked.Text = ClockText((ms + delta) / 1000 * 1000);
                    list.Children.Add(ReadingRow(label, label, worked));
                }
                foreach (var (n, item) in chart.Children.OfType<Button>().Index())
                    item.Background = n == index ? FocusField : Surface;
                Refresh();
            }
            week.Click += (_, _) => Show(null);
            var peak = Math.Max(60000, logs.Max(log => (long)log["total"]!));
            foreach (var (i, log) in logs.Index())
            {
                var date = start.AddDays(i);
                var ms = (long)log["total"]!;
                var bar = new Grid { Height = 70 };
                var fill = new Border { VerticalAlignment = VerticalAlignment.Bottom,
                    Width = 12, CornerRadius = new CornerRadius(6) };
                bar.Children.Add(fill);
                var label = Text(date.ToString("ddd"), Design.Metadata, Muted);
                label.TextAlignment = TextAlignment.Center;
                var value = Text("", 13);
                value.TextAlignment = TextAlignment.Center;
                var button = Btn(new StackPanel { Children = { value, bar, label } }, () => Show(i), Surface);
                button.Padding = new Thickness(0, 8, 0, 8);
                adjustChart += delta =>
                {
                    var worked = log == live ? ms + delta : ms;
                    fill.Background = worked > 0 ? Accent : Divider;
                    fill.Height = Math.Max(2, 70d * worked / Math.Max(peak, ((long?)live?["total"] ?? 0) + delta));
                    value.Text = worked is > 0 and < 60000 ? "<1m" : $"{worked / 60000}m";
                    button.ToolTip = $"{date:D} · {ClockText(worked / 1000 * 1000)} focused";
                    AutomationProperties.SetName(button, button.ToolTip.ToString());
                };
                chart.Children.Add(button);
            }
            tickProgress = live == null ? null : Refresh;
            Show(selectedDay);
        }
        reloadProgress = () => Load(start);
        reloadProgress();
        try { dialog.ShowDialog(); }
        finally { reloadProgress = tickProgress = null; }
    }
}
