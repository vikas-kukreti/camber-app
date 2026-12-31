using System;
using System.Collections.Generic;

namespace Planner;

enum Page { Today, Inbox, Upcoming, Progress }

// A null anchor follows tomorrow across local midnight. Browsing changes only
// the visible range; only an explicit selection changes the agenda or draft.
readonly record struct PlanLocation(Page Page, DateTime? Agenda = null, DateTime? Anchor = null, bool Month = false,
    bool ChoosingDate = false)
{
    public bool PlanningTomorrow => Page == Page.Upcoming && Agenda == null;
    public bool Overview => PlanningTomorrow && !ChoosingDate;
    public bool OffersFocusShortcut => Page is Page.Today or Page.Inbox || PlanningTomorrow;
    public DateTime CalendarDate(DateTime today) => Anchor ?? today.AddDays(1);
    public DateTime CaptureDate(DateTime today) => PlanningTomorrow ? today.AddDays(1) : Agenda ?? today;

    public PlanLocation Browse(int step, DateTime today)
    {
        var date = CalendarDate(today);
        var next = Month ? date.AddMonths(step) : date.AddDays(7 * step);
        var home = CaptureDate(today);
        if (Month && next.Year == home.Year && next.Month == home.Month) next = home;
        return this with { Anchor = next == home ? Agenda : next };
    }
}

readonly record struct ReturnPoint(PlanLocation Location, double Scroll, bool Folded, object? Focus);

sealed class PlanNavigation
{
    readonly Stack<ReturnPoint> history = new();
    public PlanLocation Current { get; private set; }
    public bool CanGoBack => history.Count != 0 || Current.Page != Page.Today;
    public Page? PreviousPage => history.TryPeek(out var point) ? point.Location.Page : null;

    public void Browse(int step, DateTime today) => Current = Current.Browse(step, today);
    public void Expand(bool month) => Current = Current with { Month = month };

    public void ChooseDate(ReturnPoint origin)
    {
        if (!Current.Overview) return;
        history.Push(origin);
        Current = new(Page.Upcoming, Month: true, ChoosingDate: true);
    }

    public void Navigate(Page destination, ReturnPoint origin)
    {
        // Inbox and Progress can be temporary detours from a chosen day.
        if (Current.Page == Page.Upcoming && destination is Page.Inbox or Page.Progress)
            history.Push(origin);
        else history.Clear();
        Current = new(destination);
    }

    public void Select(DateTime date, ReturnPoint origin)
    {
        // Choosing another date in the strip replaces the detail, not the
        // original overview position or the Progress filter we came from.
        if (Current.Overview) history.Push(origin);
        Current = new(Page.Upcoming, date.Date, date.Date, Current.Month && !Current.ChoosingDate);
    }

    public void Reveal(DateTime? date, DateTime today, ReturnPoint origin)
    {
        history.Push(origin);
        Current = date == null ? new(Page.Inbox) : date == today ? new(Page.Today) :
            new(Page.Upcoming, date, date, Current.Month && !Current.ChoosingDate);
    }

    public ReturnPoint Back(bool overview = false)
    {
        while (history.TryPop(out var point))
        {
            if (overview && !point.Location.Overview) continue;
            Current = point.Location;
            return point;
        }
        Current = new(overview || Current.Agenda != null ? Page.Upcoming : Page.Today);
        return new(Current, 0, true, null);
    }
}
