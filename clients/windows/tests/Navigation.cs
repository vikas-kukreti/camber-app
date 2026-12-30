#!/usr/bin/env dotnet
#:include ../PlanNavigation.cs
#:include ../Design.cs
#:include ../FocusPlan.cs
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
    (580, 106, 16, PlayerLayout.Stacked),
    (610, 106, 16, PlayerLayout.Compact),
    (699, 106, 16, PlayerLayout.Standard),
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
    Check(WorkspaceLayout.PlayerAt(width - sidebar - 2 * gutter) == player, $"Player at {width}");
}
Check(WorkspaceLayout.PlayerAt(471.9) == PlayerLayout.Stacked, "Keep the narrow player stacked");
Check(Design.BarCanvasPercent == 50, "Half-opacity canvas above the live bar blur");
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
    "Start at tomorrow's week across New Year, without selecting tomorrow");
Check(nav.Current.CalendarDate(tomorrow) == tomorrow.AddDays(1), "Follow midnight while unpaged");
nav.Browse(-1, today);
Check(nav.Current.Overview && nav.Current.CalendarDate(today) == tomorrow.AddDays(-7)
    && nav.Current.CaptureDate(today) == tomorrow, "Week browsing preserves overview and capture");
nav.Expand(true);
nav.Browse(1, today);
var overview = Here(420);
nav.Select(today, overview);
Check(!nav.Current.OffersFocusShortcut, "Planning a specific date hides focus, even for today");
Check(nav.Current.Page == Page.Upcoming && nav.Current.Agenda == today && nav.Current.Month,
    "Today's calendar cell stays inside Upcoming and preserves month mode");
nav.Select(past, Here());
nav.Browse(1, today);
Check(nav.Current.CalendarDate(today) == past.AddMonths(1) && nav.Current.CaptureDate(today) == past,
    "Month browsing leaves the selected past day and capture unchanged");
Check(nav.Back() == overview, "Back restores the original overview, scroll and focus");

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
