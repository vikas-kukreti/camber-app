#!/usr/bin/env dotnet
#:include ../PlanNavigation.cs
#:include ../Design.cs
#:include ../FocusPlan.cs
#:include ../TaskContent.cs
#:include ../ComposerSchedule.cs
#:include ../Components/WorkspaceLayout.cs
#:include ../Components/ImmersiveLayout.cs

using Planner;
using Planner.Components;
using System.Text.Json.Nodes;

static void Check(bool ok, string scenario)
{
    if (!ok) throw new InvalidOperationException(scenario);
}

foreach (var (width, sidebar, gutter, player) in new[]
{
    (564, 80, 16, PlayerLayout.Compact),
    (580, 80, 16, PlayerLayout.Compact),
    (583, 80, 16, PlayerLayout.Compact),
    (584, 80, 16, PlayerLayout.Compact),
    (610, 80, 16, PlayerLayout.Compact),
    (631, 80, 16, PlayerLayout.Compact),
    (632, 80, 16, PlayerLayout.Standard),
    (699, 80, 16, PlayerLayout.Standard),
    (700, 187, 20, PlayerLayout.Compact),
    (735, 187, 20, PlayerLayout.Compact),
    (740, 187, 20, PlayerLayout.Compact),
    (746, 187, 20, PlayerLayout.Compact),
    (747, 187, 20, PlayerLayout.Standard),
    (899, 187, 20, PlayerLayout.Standard),
    (900, 221, 28, PlayerLayout.Standard),
    (1099, 221, 28, PlayerLayout.Standard),
    (1100, 240, 32, PlayerLayout.Standard)
})
{
    var layout = WorkspaceLayout.At(width);
    Check(layout.Sidebar == sidebar && layout.Gutter == gutter, $"Sidebar at {width}");
    Check(layout.Compact == (width < 700) && layout.Inset == (width < 700 ? 16 : 12), $"Inset at {width}");
    Check(WorkspaceLayout.PlayerAt(width - sidebar - 2 * gutter, 200) == player, $"Player at {width}");
}
Check(WorkspaceLayout.TransportTarget - 6 == Design.DesktopTarget, "44-unit circular player controls");
// Face widths exclude the two 3-unit hit gutters. Exercise both the normal
// pair and the tightly fitted Resume and Finish task at enlarged text sizes.
foreach (var (expanded, label) in new[] { (168d, 40d), (168, 71), (168, 81), (176, 106), (178, 123), (236, 159.5) })
{
    const double compact = Design.DesktopTarget, padding = 14, icon = 21, gap = 6;
    double required = icon + gap + label + 2 * padding;
    var opening = new (double Icon, double Opacity)[1001];
    for (int step = 0; step <= 1000; step++)
    {
        double fraction = step / 1000d;
        double width = compact + (expanded - compact) * TransportMotion.Growth(fraction);
        var motion = opening[step] = TransportMotion.Reveal(fraction, compact, expanded, required);
        Check(width >= required || motion == (0, 0), "Center the icon until the padded group fits");
        if (motion.Opacity > 0)
        {
            double left = (width - icon - gap - label) / 2;
            Check(motion.Icon == 1 && left >= padding && left + icon + gap + label <= width - padding,
                "Every visible verb has the complete gap and both insets");
        }
        if (step == 0) continue;
        var previous = opening[step - 1];
        Check(motion.Icon - previous.Icon is >= 0 and < .01 && motion.Opacity - previous.Opacity is >= 0 and < .01,
            "Glyph travel and verb fade stay continuous");
    }
    Check(opening[0] == (0, 0) && opening[^1] == (1, 1), "Transport reaches both native layouts");
    for (int step = 1000; step >= 0; step--)
        Check(TransportMotion.Reveal(step / 1000d, compact, expanded, required) == opening[step],
            "Collapsing retraces the same frames");
}
Check(WorkspaceLayout.PlayerAt(452, 262) == PlayerLayout.Compact &&
    WorkspaceLayout.PlayerAt(452, 263) == PlayerLayout.Stacked, "Wrap only when enlarged text needs the space");
Check(Design.RailWidth - 2 * Design.RailInset - 1 >= Design.DesktopTarget,
    "Keep full rail targets clear of the trailing border");
Check(Design.BarCanvasPercent == 25, "25% canvas opacity above the live bar blur");
Check(Design.HeaderCanvasPercent == 50, "50% canvas opacity above the header blur");
Check(WorkspaceLayout.AtScrollEdge(742.9166666666674, 243, 986, -120) &&
    !WorkspaceLayout.AtScrollEdge(742.9166666666674, 243, 986, 120),
    "At 225% text, route downward wheel to the card after Subtasks.ScrollToEnd, but keep upward scrolling local");
Check(WorkspaceLayout.AtScrollEdge(.0833, 243, 986, 120) &&
    !WorkspaceLayout.AtScrollEdge(742, 243, 986, -120) &&
    !WorkspaceLayout.AtScrollEdge(1, 243, 986, 120),
    "Allow fractional rounding at either edge while preserving a full DIP of text scrolling");
Check(WorkspaceLayout.AtScrollEdge(0, 243, 243, -120) && WorkspaceLayout.AtScrollEdge(0, 243, 243, 120),
    "A field with no overflow passes both wheel directions to the card");
Check(TaskContent.CaptureSubtasks("  Review  \r\n \r\nReply\n").SequenceEqual(
    [new Subtask("Review", false), new Subtask("Reply", false)]), "Composer preserves one unchecked step per nonempty line");
Check(TaskContent.CaptureSubtasks(string.Concat(Enumerable.Repeat("Item\r\n", 65))).Length > TaskContent.MaxSubtasks,
    "Retain all entered steps for validation instead of truncating them");
var steps = string.Join("\r\n", Enumerable.Range(1, TaskContent.MaxSubtasks).Select(index => $"Step {index}"));
Check(TaskContent.CaptureSubtasks(steps)[^1] == new Subtask($"Step {TaskContent.MaxSubtasks}", false),
    "Keep the last line of a long subtask list on submission");
Check(ComposerSchedule.Read("", "25", "none").Preview == "", "An estimate alone keeps the resting card compact");
var briefing = ComposerSchedule.Read("09:00", "", "daily");
Check(briefing.Minute == 540 && briefing.Preview == "09:00 · Daily", "Preview a parsed recurring task");
Check(ComposerSchedule.Read("9:00", "15", "daily").Preview == "09:00–09:15 · Daily",
    "Preview edits using the same clock and estimate used to save");
Check(ComposerSchedule.Read("", "", "weekdays").Preview == "Weekdays", "Repeat without a time");
Check(ComposerSchedule.Read("00:00", "", "none").Preview == "00:00", "Midnight is a time");
Check(ComposerSchedule.Read("23:50", "25", "weekly").Preview == "23:50–00:15 next day · Weekly",
    "Preview an overnight interval");
Check(ComposerSchedule.Read("09:30", "1440", "none").Preview == "09:30–09:30 next day",
    "Allow a full-day estimate");
Check(ComposerSchedule.Read("25:30", "", "none").InvalidTime &&
    ComposerSchedule.Read("09:00:12", "", "none").InvalidTime, "Reject invalid times and seconds that would be lost");
foreach (var invalid in new[] { "0", "-1", "1441", "1.5", "abc" })
    Check(ComposerSchedule.Read("09:00", invalid, "none").Minutes < 0, "Block invalid estimates");
Check(ComposerSchedule.Read("09:00", "1441", "daily").Minutes < 0 &&
    ComposerSchedule.Read("09:00", "1440", "daily").Preview == "09:00–09:00 next day · Daily",
    "Correct an out-of-range estimate while keeping the time and repeat");
Check(Design.DesktopHeadingSize == 24 && Design.Metadata == 14, "Desktop heading and date sizes");
Check(Design.ImmersiveShiftSeconds == 60 && Design.ImmersiveInset == 24, "Immersive cadence and safe margin");
foreach (var (width, height, w, h) in new[] { (1920d, 1080d, 320d, 186d), (480d, 320d, 299d, 194d),
    (420.5, 830.5, 266.5, 333.5), (848d, 472d, 560d, 278d) })
{
    var offsets = Enumerable.Range(0, 10).Select(i => ImmersiveLayout.Offset(i, width, height, w, h)).ToArray();
    Check(offsets.First() == (0, 0) && offsets.Last() == (0, 0) && offsets.Distinct().Count() == 9,
        "Visit nine distinct positions with a centered start and return");
    foreach (var (x, y) in offsets)
        Check(Math.Abs(x) + w / 2 <= width / 2 - Design.ImmersiveInset &&
            Math.Abs(y) + h / 2 <= height / 2 - Design.ImmersiveInset, "Keep the entire group inside the safe margin");
}
var timer = new JsonObject { ["id"] = "timer", ["resting"] = false, ["title"] = "Draft", ["task"] = "abc" };
Check(FocusPlan.Topic(timer) == "Draft", "Immersive topic uses the session snapshot");
var rest = new JsonObject { ["id"] = "timer-rest", ["resting"] = true, ["title"] = "Draft", ["task"] = "abc" };
Check(FocusPlan.Topic(rest) == "Break" && FocusPlan.SameTimer(timer, rest), "Automatic break hides the task");
rest["id"] = "timer:45-rest";
Check(FocusPlan.SameTimer(timer, rest), "Retain the presentation between intervals");
timer["id"] = "different";
Check(!FocusPlan.SameTimer(timer, rest) && !FocusPlan.SameTimer(timer, null), "Dismiss on replacement or end");
timer["task"] = "";
timer["title"] = "Stopwatch";
Check(FocusPlan.Topic(timer) == "Focus", "Free timer title is independent of the timer direction");
Check(Design.Presets.SequenceEqual([15, 25, 45, 60]) && Design.FocusPresets.SequenceEqual([5, 15, 25, 45])
    && Design.BreakPresets.SequenceEqual([0, 5, 10]), "Separate estimates, focus and break durations");

var today = new DateTime(2026, 12, 31);
var tomorrow = today.AddDays(1);
var past = today.AddDays(-7);
var nav = new PlanNavigation();
ReturnPoint Here(double scroll = 0) => new(nav.Current, scroll, false, "row");

Check(nav.Current.Page == Page.Today && !nav.CanGoBack, "Launch on Today");
Check(nav.Current.OffersFocusShortcut, "Today offers focus even with no tasks");
nav.Navigate(Page.Upcoming, Here());
Check(nav.Current.OffersFocusShortcut, "Upcoming overview offers focus");
Check(nav.Current.Overview && !nav.Current.Month && nav.Current.CalendarDate(today) == tomorrow,
    "Upcoming starts on the list across New Year, without selecting tomorrow");
Check(nav.Current.CalendarDate(tomorrow) == tomorrow.AddDays(1), "Follow midnight while unpaged");
var overview = Here(420) with { Focus = Design.ChooseDate };
nav.ChooseDate(overview);
Check(!nav.Current.Overview && nav.Current.ChoosingDate && nav.Current.Month && nav.Current.Agenda == null
    && nav.Current.CalendarDate(today) == tomorrow, "Picker starts on tomorrow's month with no selected day");
nav.Browse(1, today);
Check(nav.Current.CalendarDate(today) == tomorrow.AddMonths(1) && nav.Current.CaptureDate(today) == tomorrow,
    "Month paging leaves tomorrow capture intact");
var picker = Here(91);
nav.Reveal(past, today, picker);
Check(nav.Current.Agenda == past && !nav.Current.Month && !nav.Current.ChoosingDate,
    "A search result opens its own week without inheriting picker expansion");
Check(nav.Back() == picker && nav.Current.Month && nav.Current.ChoosingDate, "Search returns to the month picker");
nav.Browse(-1, today);
nav.Expand(false);
nav.Browse(-1, today);
Check(!nav.Current.Overview && nav.Current.ChoosingDate && nav.Current.CalendarDate(today) == tomorrow.AddDays(-7)
    && nav.Current.CaptureDate(today) == tomorrow, "Picker replaces overview and preserves capture");
Check(nav.Back(overview: true) == overview, "Cancel restores list position and focus");
nav.ChooseDate(overview);
Check(nav.Current.CalendarDate(today) == tomorrow && nav.Current.Month, "Reopen on tomorrow's month");
Check(nav.Back() == overview, "Escape from the expanded picker restores the list in one step");
nav.ChooseDate(overview);
nav.Select(today, Here());
Check(!nav.Current.OffersFocusShortcut, "Planning a specific date hides focus, even for today");
Check(nav.Current.Page == Page.Upcoming && nav.Current.Agenda == today && !nav.Current.Month && !nav.Current.ChoosingDate,
    "Choosing a day opens its week in Upcoming");
nav.Expand(true);
nav.Select(past, Here());
nav.Browse(1, today);
Check(nav.Current.CalendarDate(today) == past.AddMonths(1) && nav.Current.CaptureDate(today) == past,
    "Month browsing leaves the selected past day and capture unchanged");
Check(nav.Back() == overview, "Back restores the original overview, scroll and focus");

var group = Here(375) with { Focus = tomorrow.ToString("yyyy-MM-dd") };
nav.Select(tomorrow, group);
nav.Select(past, Here());
Check(nav.Back(overview: true) == group, "All upcoming restores the original scrolled group heading");

nav.Select(tomorrow, Here(18));
var detail = Here(105);
nav.Navigate(Page.Inbox, detail);
Check(nav.Current.OffersFocusShortcut, "Inbox offers focus");
Check(nav.Current.CaptureDate(today) == today && nav.Back() == detail, "Inbox schedules today and returns to the day");
nav.Navigate(Page.Progress, detail);
Check(!nav.Current.OffersFocusShortcut, "Progress has no capture or focus shortcut");
var progress = Here(75);
nav.Reveal(past, today, progress);
Check(nav.Current.Agenda == past && nav.PreviousPage == Page.Progress && nav.Back() == progress,
    "Open day returns to Progress");
nav.Reveal(today, today, progress);
Check(nav.Current.Page == Page.Today && nav.Back() == progress, "Today's result returns to Progress");
Check(nav.Back() == detail, "Return to the previous selection");
nav.Reveal(null, today, detail);
Check(nav.Current.Page == Page.Inbox && nav.Back() == detail, "Undated search result returns to the selection");
nav.Reveal(past, today, detail);
Check(nav.Back(overview: true).Scroll == 18 && nav.Current.Overview, "All upcoming skips nested search results");
nav.Navigate(Page.Today, Here());
Check(!nav.CanGoBack && nav.Current.CaptureDate(tomorrow) == tomorrow, "Today always follows local midnight");
var end = new DateTime(2027, 1, 31);
var month = new PlanLocation(Page.Upcoming, end, end, true);
Check(month.Browse(1, today).Browse(-1, today).CalendarDate(today) == end,
    "Returning from February restores the selected week");

var untimed = new JsonObject { ["minutes"] = 0L };
var estimated = new JsonObject { ["minutes"] = 25L };
Check(FocusPlan.DayTotals([untimed], 2) == "1 scheduled for today · 2 overdue",
    "Mixed day distinguishes overdue work without adding default estimates");
Check(FocusPlan.DayTotals([], 2) == "2 overdue", "Overdue work alone never reads as zero open");
Check(FocusPlan.DayTotals([estimated, untimed], 1) == "2 scheduled for today · 25 min estimated · 1 overdue",
    "Explicit estimates describe only the selected day's tasks");
Check(FocusPlan.DayTotals([estimated], 0) == "1 open · 25 min estimated",
    "A selected Upcoming day keeps its own totals");

var task = new JsonObject { ["id"] = "active", ["done"] = false };
var session = new JsonObject { ["task"] = "active", ["resting"] = false, ["remainingFocus"] = 15 };
Check(FocusPlan.IsActive(session, task), "A running interval owns its task");
session["resting"] = true;
Check(FocusPlan.IsActive(session, task), "Keep the occurrence during an intermediate break");
session["remainingFocus"] = 0;
session["keepOpen"] = true;
Check(!FocusPlan.IsActive(session, task), "A final break releases even a retained occurrence");
Check(!FocusPlan.IsOverdue("", "2026-12-31") && !FocusPlan.IsOverdue("2027-01-01", "2026-12-31") &&
    FocusPlan.IsOverdue("2026-12-30", "2026-12-31"), "Inbox and future pins never add to Overdue");
foreach (var source in new[] { "", "2027-01-01" })
{
    task["day"] = source;
    Check(FocusPlan.ShowsOnToday(task, "2026-12-31", task) &&
        !FocusPlan.ShowsOnToday(task, "2026-12-31", null) && task["day"]!.ToString() == source,
        "Only the pinned Inbox or future occurrence is visible on Today, with its source preserved");
}
