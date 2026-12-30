using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;

namespace Planner;

sealed partial class Agenda
{
    enum Page { Today, Inbox, Upcoming, Progress }
    Page page;
    bool inboxOpen => page == Page.Inbox;
    DateTime captureDate => page switch
    {
        Page.Upcoming => DateTime.Today.AddDays(1),
        Page.Progress => DateTime.Today,
        _ => selected
    };
    readonly Border sidebar = new() { Background = Surface, BorderBrush = Edge, BorderThickness = new Thickness(0, 0, 1, 0) };
    Action<int>? updateSidebar;

    void Navigate(Page destination)
    {
        if (destination == Page.Today) { SelectDay(DateTime.Today); return; }
        if (page == destination && foundId == null) { viewport.ScrollToTop(); return; }
        DismissNotice();
        if (destination == Page.Progress)
        {
            progressDate = inboxOpen || selected > DateTime.Today ? DateTime.Today : selected;
            progressDay = null;
        }
        page = destination;
        Draw();
        viewport.ScrollToTop();
    }

    Grid Workspace(Grid pane)
    {
        var shell = ReadingRow(pane, sidebar, pane);
        pane.MaxWidth = Design.WorkspaceWidth;
        var items = new StackPanel();
        sidebar.Child = items;
        var selection = Swatch(Design.FocusSignal);
        selection.Opacity = .13;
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
                if (active && button.Background != selection) Appear(button);
                button.Background = active ? selection : Brushes.Transparent;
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
