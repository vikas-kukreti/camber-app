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
    readonly Border symbolBox;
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
        symbolBox = new Border { Width = Design.MobileIcon, Child = icon };
        var row = ReadingRow(label, symbolBox, label, count);
        row.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        row.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        Content = row;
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

    internal void ArrangeLabel(bool compact, bool stacked, double labelSize, double countSize)
    {
        label.Visibility = count.Visibility = compact ? Visibility.Collapsed : Visibility.Visible;
        label.FontSize = labelSize;
        label.Margin = new Thickness(stacked ? 0 : Design.SidebarIconGap, 0, 0, 0);
        Grid.SetRow(label, stacked ? 1 : 0);
        Grid.SetColumn(label, stacked ? 0 : 1);
        Grid.SetColumnSpan(label, stacked ? 3 : 1);
        Grid.SetColumnSpan(symbolBox, stacked ? 3 : 1);
        label.TextAlignment = stacked ? TextAlignment.Center : TextAlignment.Left;
        count.HorizontalAlignment = HorizontalAlignment.Right;
        count.FontSize = countSize;
        // Center a square selection and its entire focus ring between the
        // rail insets. Keep the same hit target and peer when labels hide.
        Width = compact ? Design.DesktopTarget : double.NaN;
        HorizontalAlignment = compact ? HorizontalAlignment.Center : HorizontalAlignment.Stretch;
        var vertical = stacked ? 4 : 0;
        Padding = compact ? new Thickness(0) : new Thickness(Design.SidebarInset, vertical, Design.SidebarInset, vertical);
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
        OnTypeChange(this, ArrangeLabels);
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
        ArrangeLabels();
    }

    void ArrangeLabels()
    {
        var compact = Width == Design.RailWidth;
        var room = Width - BorderThickness.Right - 4 * Design.SidebarInset;
        var longest = WidestLabel(Design.SidebarLabelSize, "Suggestions", "Upcoming");
        var number = WidestLabel(Design.Metadata, "999+");
        var inbox = WidestLabel(Design.SidebarLabelSize, "Inbox") + 6 + number;
        var stacked = !compact && Math.Max(longest, inbox) + Design.MobileIcon + Design.SidebarIconGap > room;
        // Use the full width on a second line before limiting the type size.
        var size = TypeSize(Design.SidebarLabelSize);
        var countSize = TypeSize(Design.Metadata);
        if (stacked)
        {
            size *= Math.Min(1, (room - 2) / longest);
            // Leave a gap between the centered symbol and the trailing count.
            var available = (room - Design.MobileIcon) / 2 - 6;
            countSize *= Math.Min(1, available / number);
        }
        foreach (var group in new[] { destinations, tools })
            foreach (NavigationItem item in group.Children) item.ArrangeLabel(compact, stacked, size, countSize);
    }
}
