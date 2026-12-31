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
    NavigationItem settingsItem = null!;
    StackPanel? settingsBody;
    Func<bool>? canLeaveSettings;
    Action? focusSync;
    ReturnPoint beforeSettings;
    Control? settingsOpener;
    bool inSettings => settingsBody != null;

    // Settings owns its form until navigation succeeds. Keep the agenda
    // location (including a selected date, month and history) untouched.
    bool LeaveSettings(bool restore = false)
    {
        if (!inSettings) return true;
        if (canLeaveSettings?.Invoke() == false) return false;
        settingsBody = null;
        canLeaveSettings = null;
        refreshSettings = focusSync = null;
        refreshSync?.Invoke();
        var opener = settingsOpener;
        settingsOpener = null;
        ShowLocation(beforeSettings with { Focus = restore ? beforeSettings.Focus : null });
        if (restore && opener?.IsVisible == true) opener.Focus();
        return true;
    }

    ReturnPoint Origin() => inSettings ? beforeSettings :
        new(location, viewport.VerticalOffset, folded, (Keyboard.FocusedElement as Control)?.Tag);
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

    void ChooseDate()
    {
        navigation.ChooseDate(Origin());
        ShowLocation(new(location, 0, true, "Calendar month"));
    }

    void Back()
    {
        if (inSettings) LeaveSettings(restore: true);
        else if (location.ChoosingDate) AllUpcoming();
        else if (location.Month) toggleMonth?.Invoke();
        else if (navigation.CanGoBack) ShowLocation(navigation.Back());
    }

    void SelectDay(DateTime value)
    {
        if (location.Agenda == value.Date) return;
        navigation.Select(value, Origin());
        // A list heading and a picker cell both lead to the selected day.
        // Keep the original trigger in history for the return to the list.
        ShowLocation(new(location, 0, true, value.Date));
    }

    void OpenDestination(DateTime? value)
    {
        var origin = Origin();
        if (!LeaveSettings()) return;
        navigation.Reveal(value, DateTime.Today, origin);
        ShowLocation();
    }

    void Navigate(Page destination)
    {
        var origin = Origin();
        if (inSettings && (!LeaveSettings() || destination == page || state?["breakPrompt"] != null)) return;
        if (destination == Page.Upcoming && (location.Agenda != null || location.ChoosingDate)) { AllUpcoming(); return; }
        if (page == destination && destination != Page.Today) { viewport.ScrollToTop(); return; }
        if (destination == Page.Progress)
        {
            if (navigation.PreviousPage == Page.Progress) { ShowLocation(navigation.Back()); return; }
            progressDate = inboxOpen || selected > DateTime.Today ? DateTime.Today : selected;
            progressDay = null;
        }
        navigation.Navigate(destination, origin);
        ShowLocation();
    }

    Grid Workspace(StackPanel content)
    {
        BuildCapture();
        var topBar = new StackPanel { Children = { header, capturePanel, SyncRecovery() } };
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
            AutomationProperties.SetAcceleratorKey(item, $"Ctrl+{(int)target + 1}");
            updateSidebar += open => item.Select(!inSettings && page == target, target == Page.Inbox ? open : 0);
        }
        sidebar.Add("Suggestions", Symbol.Bulb, Suggestions, utility: true, hint: "Suggestions for Today");
        settingsItem = sidebar.Add("Settings", Symbol.Settings, Settings, utility: true);
        updateSidebar += _ =>
        {
            settingsItem.Select(inSettings);
            settingsItem.ToolTip = "Settings (Ctrl+,)";
        };
        AutomationProperties.SetAcceleratorKey(settingsItem, "Ctrl+,");
        shell.SizeChanged += (_, e) =>
        {
            var layout = WorkspaceLayout.At(e.NewSize.Width);
            var gutter = layout.Gutter;
            shortPlan = e.NewSize.Height < 600;
            const int top = 12; // Native caption and window controls sit above the client.
            sidebar.Resize(layout, top, shortPlan ? 12 : 18);
            topBar.Margin = new Thickness(gutter, top, gutter, 0);
            viewport.Margin = bottomBar.Margin = new Thickness(gutter, 0, gutter, 0);
            arrangePlan?.Invoke();
        };
        viewport.SizeChanged += (_, _) => arrangePlan?.Invoke();
        Theme.OnTypeChange(shell, () => arrangePlan?.Invoke());
        plan = shell;
        stage.Children.Add(plan);
        return stage;
    }
}
