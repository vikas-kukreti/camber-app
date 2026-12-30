using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using Planner.Components;
using static Planner.Components.UI;

namespace Planner;

sealed partial class Agenda
{
    readonly PlanNavigation navigation = new();
    PlanLocation location => navigation.Current;
    Page page => location.Page;
    bool inboxOpen => page == Page.Inbox;
    DateTime selected => location.Agenda ?? DateTime.Today;
    DateTime captureDate => location.CaptureDate(DateTime.Today);
    readonly NavigationPane sidebar = new();
    Action<int>? updateSidebar;

    ReturnPoint Origin() => new(location, viewport.VerticalOffset, folded, (Keyboard.FocusedElement as Control)?.Tag);
    object? restoreFocus;
    void ShowLocation(ReturnPoint? point = null)
    {
        DismissNotice();
        dismissDaySummary = null;
        folded = point?.Folded ?? true;
        restoreFocus = point?.Focus;
        Draw();
        restoreFocus = null;
        viewport.ScrollToVerticalOffset(point?.Scroll ?? 0);
    }

    void AllUpcoming() => ShowLocation(navigation.Back(overview: true));

    void Back()
    {
        if (location.Month) toggleMonth?.Invoke();
        else if (navigation.CanGoBack) ShowLocation(navigation.Back());
    }

    void SelectDay(DateTime value)
    {
        if (location.Agenda == value.Date) return;
        navigation.Select(value, Origin());
        ShowLocation();
    }

    void OpenDestination(DateTime? value)
    {
        navigation.Reveal(value, DateTime.Today, Origin());
        ShowLocation();
    }

    void Navigate(Page destination)
    {
        if (destination == Page.Upcoming && location.Agenda != null) { AllUpcoming(); return; }
        if (page == destination && destination != Page.Today) { viewport.ScrollToTop(); return; }
        if (destination == Page.Progress)
        {
            if (navigation.PreviousPage == Page.Progress) { ShowLocation(navigation.Back()); return; }
            progressDate = inboxOpen || selected > DateTime.Today ? DateTime.Today : selected;
            progressDay = null;
        }
        navigation.Navigate(destination, Origin());
        ShowLocation();
    }

    Grid Workspace(StackPanel content)
    {
        var topBar = new StackPanel { Children = { header, SyncRecovery() } };
        var bottomBar = new StackPanel { Children = { notice, player } };
        var pane = ReadingColumn(viewport, topBar, viewport, bottomBar);
        var shell = ReadingRow(pane, sidebar, pane);
        ScrollBackdrop(pane, viewport, content, topBar, bottomBar);
        topBar.MaxWidth = viewport.MaxWidth = bottomBar.MaxWidth = Design.WorkspaceWidth;
        foreach (var (target, path) in new[] {
            (Page.Today, Symbol.Sun), (Page.Inbox, Symbol.Inbox), (Page.Upcoming, Symbol.Calendar),
            (Page.Progress, Symbol.Progress)
        })
        {
            var item = sidebar.Add(target.ToString(), path, () => Navigate(target));
            updateSidebar += open => item.Select(page == target, target == Page.Inbox ? open : 0);
        }
        sidebar.Add("Suggestions", Symbol.Bulb, Suggestions, utility: true, hint: "Suggestions for Today");
        var settings = sidebar.Add("Settings", Symbol.Settings, Settings, utility: true);
        settings.ToolTip = "Settings (Ctrl+,)";
        AutomationProperties.SetAcceleratorKey(settings, "Ctrl+,");
        shell.SizeChanged += (_, e) =>
        {
            var layout = WorkspaceLayout.At(e.NewSize.Width);
            var gutter = layout.Gutter;
            shortPlan = e.NewSize.Height < 600;
            var top = shortPlan ? 12 : 26;
            sidebar.Resize(layout, top, shortPlan ? 12 : 18);
            topBar.Margin = new Thickness(gutter, top, gutter, 0);
            viewport.Margin = bottomBar.Margin = new Thickness(gutter, 0, gutter, 0);
            arrangePlan?.Invoke();
        };
        viewport.SizeChanged += (_, _) => arrangePlan?.Invoke();
        Theme.OnTypeChange(shell, () => arrangePlan?.Invoke());
        return shell;
    }
}
