#!/usr/bin/env dotnet
#:include ../PlanNavigation.cs

using Planner;

static void Check(bool ok, string scenario)
{
    if (!ok) throw new InvalidOperationException(scenario);
}

var today = new DateTime(2026, 12, 31);
var tomorrow = today.AddDays(1);
var past = today.AddDays(-7);
var nav = new PlanNavigation();
ReturnPoint Here(double scroll = 0) => new(nav.Current, scroll, false, "row");

Check(nav.Current.Page == Page.Today && !nav.CanGoBack, "Launch on Today");
nav.Navigate(Page.Upcoming, Here());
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
Check(nav.Current.CaptureDate(today) == today && nav.Back() == detail, "Inbox schedules today and returns to the day");
nav.Navigate(Page.Progress, detail);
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
