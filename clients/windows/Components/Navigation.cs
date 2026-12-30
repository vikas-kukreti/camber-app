using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using static Planner.Components.Theme;
using static Planner.Components.UI;

namespace Planner.Components;

// Keep the same button, keyboard focus and automation peer across rail changes.
sealed class NavigationItem : Button
{
    readonly System.Windows.Shapes.Path icon;
    readonly TextBlock label;
    readonly TextBlock count = Text("", Design.Metadata, Muted);

    internal NavigationItem(string title, string symbol, Action action, string? hint = null)
    {
        StyleAction(this);
        Tag = "Sidebar";
        Resources["ItemRadius"] = new CornerRadius(Design.SidebarRowRadius);
        Resources["ItemFocus"] = Accent;
        Resources["ItemHover"] = Muted;
        Background = Brushes.Transparent;
        BorderThickness = new Thickness(0);
        icon = Glyph(symbol, Muted, Design.SidebarIconSize);
        label = Text(title, Design.SidebarLabelSize, Muted);
        label.Margin = new Thickness(Design.SidebarIconGap, 0, 0, 0);
        Content = ReadingRow(label, new Border { Width = Design.MobileIcon, Child = icon }, label, count);
        ToolTip = hint ?? title;
        AutomationProperties.SetName(this, hint ?? title);
        Click += (_, _) =>
        {
            // Set the owner's logical focus before opening a modal, even for UIA.
            Focus();
            action();
        };
        MouseEnter += (_, _) => Feedback(true);
        MouseLeave += (_, _) => Feedback(false);
        IsEnabledChanged += (_, _) => Feedback();
    }

    protected override void OnIsPressedChanged(DependencyPropertyChangedEventArgs e)
    {
        base.OnIsPressedChanged(e);
        Feedback();
    }

    void Feedback(bool? hovered = null)
    {
        if (!IsLoaded || Template?.FindName("Feedback", this) is not Border feedback) return;
        var target = !IsEnabled ? 0 : IsPressed ? .18 : (hovered ?? IsMouseOver) ? .09 : 0;
        var from = feedback.Opacity;
        feedback.Opacity = target;
        feedback.BeginAnimation(OpacityProperty, SystemParameters.ClientAreaAnimation && !IsPressed
            ? new DoubleAnimation(from, target, TimeSpan.FromMilliseconds(Design.PressMs)) { FillBehavior = FillBehavior.Stop }
            : null);
    }

    internal void SetCompact(bool compact, double scale)
    {
        label.Visibility = count.Visibility = compact ? Visibility.Collapsed : Visibility.Visible;
        label.FontSize = TypeSize(Design.SidebarLabelSize) * scale;
        count.FontSize = TypeSize(Design.Metadata) * scale;
        Width = compact ? 52 : double.NaN;
        HorizontalAlignment = compact ? HorizontalAlignment.Center : HorizontalAlignment.Stretch;
        Padding = compact ? new Thickness(0) : new Thickness(Design.SidebarInset, 0, Design.SidebarInset, 0);
        HorizontalContentAlignment = compact ? HorizontalAlignment.Center : HorizontalAlignment.Stretch;
    }

    internal void Select(bool active, int open = 0)
    {
        count.Text = open > 999 ? "999+" : open > 0 ? open.ToString() : "";
        var title = open > 0 ? $"{label.Text}, {open} open" : label.Text;
        ToolTip = title;
        AutomationProperties.SetName(this, $"Open {title}" + (active ? ", selected" : ""));
        AutomationProperties.SetItemStatus(this, active ? "Selected" : "");
        Background = active ? FocusField : Brushes.Transparent;
        icon.Stroke = label.Foreground = count.Foreground = Foreground = active ? Accent : Muted;
    }
}

sealed class NavigationPane : Border
{
    readonly StackPanel destinations = new(), tools = new();
    readonly Grid items;

    internal NavigationPane()
    {
        Background = Surface;
        BorderBrush = Edge;
        BorderThickness = new Thickness(0, 0, 1, 0);
        Child = items = ReadingColumn(destinations, destinations, tools);
    }

    internal NavigationItem Add(string title, string symbol, Action action, bool utility = false, string? hint = null)
    {
        var button = new NavigationItem(title, symbol, action, hint);
        var group = utility ? tools : destinations;
        if (group.Children.Count > 0) button.Margin = new Thickness(0, Design.SidebarItemGap, 0, 0);
        group.Children.Add(button);
        return button;
    }

    internal void Resize(WorkspaceLayout layout, int top, int bottom)
    {
        items.Margin = new Thickness(layout.Inset, top, layout.Inset, bottom);
        if (Width == layout.Sidebar) return;
        Width = layout.Sidebar;
        // A fixed-width sidebar needs a common size for all six labels. Grow
        // them together until the longest utility or the Inbox count fills it.
        var room = Width - BorderThickness.Right - 4 * layout.Inset - Design.MobileIcon - Design.SidebarIconGap;
        var required = Math.Max(WidestLabel(Design.SidebarLabelSize, "Suggestions", "Upcoming"),
            WidestLabel(Design.SidebarLabelSize, "Inbox") + 6 + WidestLabel(Design.Metadata, "999+"));
        var scale = layout.Compact ? 1 : Math.Min(1, room / required);
        foreach (var group in new[] { destinations, tools })
            foreach (NavigationItem item in group.Children) item.SetCompact(layout.Compact, scale);
    }
}
