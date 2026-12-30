using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

namespace Planner;

sealed partial class Agenda
{
    readonly PlanNavigation navigation = new();
    PlanLocation location => navigation.Current;
    Page page => location.Page;
    bool inboxOpen => page == Page.Inbox;
    DateTime selected => location.Agenda ?? DateTime.Today;
    DateTime captureDate => location.CaptureDate(DateTime.Today);
    readonly Border sidebar = new() { Background = Surface, BorderBrush = Edge, BorderThickness = new Thickness(0, 0, 1, 0) };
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
        var destinations = new StackPanel();
        var tools = new StackPanel();
        var items = ReadingColumn(destinations, destinations, tools);
        sidebar.Child = items;
        Button Row(string label, string path, Action action, Page? target = null, string? hint = null)
        {
            var icon = Glyph(path, Muted, Design.MobileIcon);
            var name = Text(label, Design.Metadata, Muted);
            name.Margin = new Thickness(10, 0, 0, 0);
            var count = Text("", 13, Muted);
            var contents = ReadingRow(name, icon, name, count);
            var button = Btn(contents, null, Brushes.Transparent, Muted);
            button.Click += (_, _) =>
            {
                // The sidebar survives redraws. Set the owner's logical focus
                // before a modal opens, including UI Automation invocations.
                button.Focus();
                action();
            };
            button.Tag = "Sidebar";
            var group = target == null ? tools : destinations;
            if (group.Children.Count > 0) button.Margin = new Thickness(0, 4, 0, 0);
            group.Children.Add(button);
            sidebar.SizeChanged += (_, _) =>
            {
                bool compact = sidebar.Width == Design.RailWidth;
                name.Visibility = count.Visibility = compact ? Visibility.Collapsed : Visibility.Visible;
                button.Padding = new Thickness(compact ? 0 : 8, 0, compact ? 0 : 8, 0);
                button.MinHeight = compact ? 48 : Design.DesktopTarget;
                button.HorizontalContentAlignment = compact ? HorizontalAlignment.Center : HorizontalAlignment.Stretch;
            };
            if (target == null)
            {
                button.ToolTip = hint ?? label;
                AutomationProperties.SetName(button, hint ?? label);
                return button;
            }
            updateSidebar += open =>
            {
                bool active = page == target;
                var title = label;
                if (target == Page.Inbox && open > 0)
                {
                    count.Text = open > 999 ? "999+" : open.ToString();
                    title += $", {open} open";
                }
                else count.Text = "";
                button.ToolTip = title;
                AutomationProperties.SetName(button, $"Open {title}" + (active ? ", selected" : ""));
                button.Background = active ? FocusField : Brushes.Transparent;
                icon.Stroke = name.Foreground = count.Foreground = button.Foreground = active ? Accent : Muted;
            };
            return button;
        }
        foreach (var (target, path) in new[] {
            (Page.Today, Symbol.Sun), (Page.Inbox, Symbol.Inbox), (Page.Upcoming, Symbol.Calendar),
            (Page.Progress, Symbol.Progress)
        })
            Row(target.ToString(), path, () => Navigate(target), target);
        Row("Suggestions", Symbol.Bulb, Suggestions, hint: "Suggestions for Today");
        var settings = Row("Settings", Symbol.Settings, Settings);
        settings.ToolTip = "Settings (Ctrl+,)";
        AutomationProperties.SetAcceleratorKey(settings, "Ctrl+,");
        shell.SizeChanged += (_, e) =>
        {
            var (width, gutter) = e.NewSize.Width switch
            {
                < Design.SidebarThreshold => (Design.RailWidth, 16),
                < Design.SidebarMedium => (Design.SidebarWidth, 20),
                < Design.SidebarWide => (184, 28),
                _ => (200, Design.DesktopGutter)
            };
            sidebar.Width = width;
            shortPlan = e.NewSize.Height < 600;
            var top = shortPlan ? 12 : 26;
            int inset = width == Design.RailWidth ? 16 : width == Design.SidebarWidth ? 8 : 12;
            items.Margin = new Thickness(inset, top, inset, shortPlan ? 12 : 18);
            topBar.Margin = new Thickness(gutter, top, gutter, 0);
            viewport.Margin = bottomBar.Margin = new Thickness(gutter, 0, gutter, 0);
            arrangePlan?.Invoke();
        };
        viewport.SizeChanged += (_, _) => arrangePlan?.Invoke();
        return shell;
    }
}
