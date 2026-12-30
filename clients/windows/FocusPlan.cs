using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Nodes;

namespace Planner;

// Descriptions only. The engine owns all deadlines, including the lead-ins
// and the decision to resume focus after a break.
static class FocusPlan
{
    public const int Interval = 30;
    public const string ContinueTask = "Continue this task";
    public const string Goal = "Daily focus goal";

    public static int Remaining(JsonNode s) => (int?)s["remainingFocus"] ?? 0;

    // The occurrence stays active between intervals. A final break may
    // still offer Continue, but no longer owns a row in the planner.
    public static bool IsActive(JsonNode? s, JsonNode task) =>
        s != null && (!(bool)s["resting"]! || Remaining(s) > 0) &&
        !(bool)task["done"]! && task["id"]!.ToString() == s["task"]!.ToString();

    public static bool IsOverdue(string date, string today) =>
        date.Length > 0 && string.CompareOrdinal(date, today) < 0;

    // Visibility on Today does not change a task's date or estimate.
    public static bool ShowsOnToday(JsonNode task, string today, JsonNode? pinned)
    {
        var day = task["day"]!.ToString();
        return day == today || task == pinned || IsOverdue(day, today) && !(bool)task["done"]!;
    }

    public static int Minutes(JsonNode task, int fallback = Design.DefaultMinutes) =>
        (int)task["minutes"]! is > 0 and var minutes ? minutes : fallback;
    public static bool CountingUp(JsonNode s) => (bool?)s["countUp"] == true;
    public static string Topic(JsonNode s)
    {
        if ((bool)s["resting"]!) return Design.OnBreak;
        var title = s["title"]?.ToString().Trim();
        return s["task"]?.ToString() is { Length: > 0 } && !string.IsNullOrEmpty(title) ? title : "Focus";
    }

    // The engine appends "-rest" and ":<remaining minutes>" to the starting
    // event UUID during automatic breaks and subsequent intervals.
    public static bool SameTimer(JsonNode? previous, JsonNode? current)
    {
        static string Root(JsonNode s)
        {
            var id = s["id"]!.ToString().Split(':', 2)[0];
            return id.EndsWith("-rest", StringComparison.Ordinal) ? id[..^5] : id;
        }
        return previous != null && current != null && Root(previous) == Root(current);
    }

    public static long Elapsed(JsonNode s, long now) =>
        Math.Max(0, ((long?)s["pause"] ?? now) - (long)s["start"]!);

    public static string DayTotals(IReadOnlyCollection<JsonNode> planned, int overdue)
    {
        if (planned.Count == 0 && overdue > 0) return $"{overdue} overdue";
        var summary = overdue > 0 ? $"{planned.Count} scheduled for today" : $"{planned.Count} open";
        var minutes = planned.Sum(t => (long)t["minutes"]!);
        if (minutes > 0) summary += $" · {minutes} min estimated";
        if (overdue > 0) summary += $" · {overdue} overdue";
        return summary;
    }

    public static string Preview(JsonNode plan, int minutes, bool skipBreaks = false)
    {
        if (minutes == 0) return "Count up until you stop. No automatic breaks.";
        int rest = skipBreaks ? 0 : (int)plan["rest"]!;
        int chunks = rest > 0 && (bool?)plan["intervals"] == true ? (minutes + Interval - 1) / Interval : 1;
        int breaks = rest == 0 ? 0 : chunks;
        var pause = breaks switch
        {
            0 => "no break",
            1 => $"{rest} min break",
            _ => $"{breaks} × {rest} min breaks"
        };
        int seconds = (chunks + breaks) * 5;
        int total = minutes + breaks * rest + seconds / 60;
        var duration = $"{total} min" + (seconds % 60 == 0 ? "" : $" {seconds % 60} sec");
        var timing = $"{minutes} min focus · {pause}\n{duration} total, including 5 sec before each phase.";
        return breaks <= 1 ? timing :
            timing + "\nBreak every 30 min. Focus resumes after intermediate breaks.";
    }

    public static IEnumerable<JsonNode> Choices(IEnumerable<JsonNode> tasks, string today, string? preferred)
    {
        // The task just focused may be from another date or the Inbox.
        bool Preferred(JsonNode t) => t["id"]!.ToString() == preferred;
        return tasks.Where(t => !(bool)t["done"]! && (Preferred(t) ||
            t["day"]!.ToString() != "" && string.CompareOrdinal(t["day"]!.ToString(), today) <= 0))
            .OrderByDescending(Preferred).ThenByDescending(t => t["day"]!.ToString() == today);
    }

    // Both Today and Choices put today's open tasks first, except for a
    // retained task from a previous session. Move just the recommended row.
    public static void PromoteSuggestion(List<JsonNode> open, string today, string? retained, Func<string?> suggest)
    {
        if (open.Count < 2 || open[0]["id"]!.ToString() == retained ||
            open[1]["day"]!.ToString() != today || suggest() is not { Length: > 0 } id) return;
        int index = open.FindIndex(t => t["day"]!.ToString() == today && t["id"]!.ToString() == id);
        if (index <= 0) return;
        var task = open[index];
        open.RemoveAt(index);
        open.Insert(0, task);
    }

    public static List<JsonNode> NextChoices(IEnumerable<JsonNode> tasks, string today, string? retained, Func<string?> suggest)
    {
        var open = Choices(tasks, today, retained).ToList();
        PromoteSuggestion(open, today, retained, suggest);
        return open;
    }

    public static DateTime LocalEnd(JsonNode session, DateTimeOffset now)
    {
        var end = (long)session["end"]!;
        // A paused timer would finish this much later if resumed now.
        return session["pause"] is { } pause ? now.AddMilliseconds(end - (long)pause).LocalDateTime :
            DateTimeOffset.FromUnixTimeMilliseconds(end - (long)session.Root["offset"]!).LocalDateTime;
    }

    public static string? UpNext(JsonNode session, string today, Func<string?> suggest, bool hideTime = false)
    {
        int remaining = Remaining(session);
        if (remaining > 0)
        {
            if (hideTime) return $"{session["title"]} · resumes after this break";
            var next = Math.Min(remaining, Interval);
            var total = remaining > next ? $" ({remaining} min left)" : "";
            return $"{session["title"]} · {next} min{total} · resumes after this break";
        }
        var preferred = (bool?)session["keepOpen"] == true ? session["task"]?.ToString() : null;
        var tasks = session.Root["tasks"]!.AsArray().OfType<JsonNode>();
        return NextChoices(tasks, today, preferred, suggest).FirstOrDefault()?["title"]?.ToString();
    }

    public static JsonNode? MorningTask(JsonNode plan, string today) =>
        plan["tasks"]!.AsArray().OfType<JsonNode>().Where(t => !(bool)t["done"]! &&
            t["day"]!.ToString() == today && t["minute"] == null &&
            t["id"]!.ToString() != plan["session"]?["task"]?.ToString())
            .OrderByDescending(t => t["subtasks"] is JsonArray steps && steps.Any(s => (bool?)s?["done"] == true)
                && steps.Any(s => (bool?)s?["done"] != true))
            .ThenBy(t => Minutes(t))
            .FirstOrDefault();

    public static long LiveDelta(JsonNode log, long now) =>
        Math.Max(0, Math.Min(now, (long)log["until"]!) - (long)log["asOf"]!);
}
