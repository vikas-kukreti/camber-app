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

    Grid Workspace(Grid pane)
    {
        var shell = ReadingRow(pane, sidebar, pane);
        pane.MaxWidth = Design.WorkspaceWidth;
        var items = new StackPanel();
        sidebar.Child = items;
        foreach (var (target, path) in new[] {
            (Page.Today, Symbol.Sun), (Page.Inbox, Symbol.Inbox), (Page.Upcoming, Symbol.Calendar),
            (Page.Progress, "M3,20H21 M6,16V11 M12,16V4 M18,16V8")
        })
        {
            var icon = Glyph(path, Muted, 20);
            var name = Text(target.ToString(), Design.Metadata);
            name.Margin = new Thickness(10, 0, 0, 0);
            var count = Text("", 13, Muted);
            var contents = ReadingRow(name, icon, name, count);
            var button = Btn(contents, () => Navigate(target), Brushes.Transparent);
            button.Tag = "Sidebar";
            var marker = new Border
            {
                Width = 3, Height = 20, CornerRadius = new CornerRadius(1.5), Background = Accent,
                HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(6, 0, 0, 0), IsHitTestVisible = false, Visibility = Visibility.Collapsed
            };
            items.Children.Add(new Grid { Margin = new Thickness(0, 0, 0, 4), Children = { button, marker } });
            sidebar.SizeChanged += (_, _) =>
            {
                bool compact = sidebar.Width == Design.RailWidth;
                name.Visibility = count.Visibility = compact ? Visibility.Collapsed : Visibility.Visible;
                button.Padding = new Thickness(compact ? 0 : 8, 0, compact ? 0 : 8, 0);
                button.HorizontalContentAlignment = compact ? HorizontalAlignment.Center : HorizontalAlignment.Stretch;
            };
            updateSidebar += open =>
            {
                bool active = page == target;
                var title = target.ToString();
                if (target == Page.Inbox && open > 0)
                {
                    count.Text = open > 999 ? "999+" : open.ToString();
                    title += $", {open} open";
                }
                else count.Text = "";
                button.ToolTip = title;
                AutomationProperties.SetName(button, $"Open {title}" + (active ? ", selected" : ""));
                button.Background = active ? FocusField : Brushes.Transparent;
                marker.Visibility = active ? Visibility.Visible : Visibility.Collapsed;
                icon.Stroke = name.Foreground = count.Foreground = button.Foreground = active ? Accent : Muted;
            };
        }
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
            items.Margin = new Thickness(8, top, 8, 0);
            pane.Margin = new Thickness(gutter, top, gutter, 0);
        };
        pane.SizeChanged += (_, _) => arrangePlan?.Invoke();
        return shell;
    }
}
