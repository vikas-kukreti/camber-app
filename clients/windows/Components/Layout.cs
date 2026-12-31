using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using static Planner.Components.Theme;

namespace Planner.Components;

// Draw in the existing row, outside its layout and tab order. The title's
// arranged origin includes the button template, check column and any padding.
// WPF mirrors both this local coordinate space and its content for RTL.
public sealed class TaskRowBorder : Border
{
    public static readonly DependencyProperty HasNextProperty = DependencyProperty.Register(
        nameof(HasNext), typeof(bool), typeof(TaskRowBorder),
        new FrameworkPropertyMetadata(false, FrameworkPropertyMetadataOptions.AffectsRender));
    public bool HasNext
    {
        get => (bool)GetValue(HasNextProperty);
        set => SetValue(HasNextProperty, value);
    }
    internal FrameworkElement? Title { get; init; }

    protected override void OnDpiChanged(DpiScale oldDpi, DpiScale newDpi)
    {
        base.OnDpiChanged(oldDpi, newDpi);
        InvalidateVisual();
    }

    protected override void OnRender(DrawingContext dc)
    {
        base.OnRender(dc);
        if (!HasNext || (Title ?? Child) is not FrameworkElement title || !title.IsDescendantOf(this)) return;
        var start = title.TransformToAncestor(this).TransformBounds(new Rect(title.RenderSize)).Left;
        var end = ActualWidth - Design.GroupInset;
        if (end <= start) return;
        double pixel = 1 / VisualTreeHelper.GetDpi(this).DpiScaleY;
        double y = ActualHeight - pixel;
        dc.PushGuidelineSet(new GuidelineSet([start, end], [y, ActualHeight]));
        dc.DrawRectangle(TaskSeparator, null, new Rect(start, y, end - start, pixel));
        dc.Pop();
    }
}

static partial class UI
{
    internal static double WidestLabel(int size, params string[] choices)
    {
        var sample = Text("", size);
        System.Windows.Documents.Typography.SetNumeralAlignment(sample, FontNumeralAlignment.Tabular);
        double width = 0;
        foreach (var choice in choices)
        {
            sample.Text = choice;
            sample.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            width = Math.Max(width, sample.DesiredSize.Width);
        }
        return Math.Ceiling(width);
    }

    internal static void Docked(DockPanel row, UIElement view, Dock side)
    {
        DockPanel.SetDock(view, side); row.Children.Add(view);
    }

    // DockPanel requires trailing actions first. Lay out controls in reading
    // order instead, so Tab and UI Automation follow the visible sequence.
    internal static Grid ReadingRow(UIElement stretch, params UIElement?[] items)
    {
        var grid = new Grid();
        foreach (var item in items)
        {
            if (item == null) continue;
            Grid.SetColumn(item, grid.ColumnDefinitions.Count);
            grid.ColumnDefinitions.Add(item == stretch ? new ColumnDefinition() : new ColumnDefinition { Width = GridLength.Auto });
            grid.Children.Add(item);
        }
        return grid;
    }

    internal static Grid ReadingColumn(UIElement stretch, params UIElement[] items)
    {
        var grid = new Grid();
        foreach (var item in items)
        {
            Grid.SetRow(item, grid.RowDefinitions.Count);
            grid.RowDefinitions.Add(item == stretch ? new RowDefinition() : new RowDefinition { Height = GridLength.Auto });
            grid.Children.Add(item);
        }
        return grid;
    }

    internal static void Appear(UIElement view)
    {
        if (!SystemParameters.ClientAreaAnimation) return;
        var time = TimeSpan.FromMilliseconds(Design.ArrivalMs);
        view.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(0.55, 1, time) { FillBehavior = FillBehavior.Stop });
    }

    internal static Thickness GroupPadding => new(Design.GroupInset, Design.GroupVerticalInset,
        Design.GroupInset, Design.GroupVerticalInset);

    internal static Border GroupRow(UIElement child, int index, int count, Thickness padding = default,
        FrameworkElement? taskTitle = null)
    {
        var top = index == 0 ? Design.RowOuter : Design.RowInner;
        var bottom = index == count - 1 ? Design.RowOuter : Design.RowInner;
        Border row = taskTitle == null ? new Border { Background = TaskField } :
            new TaskRowBorder { Background = Brushes.Transparent, Title = taskTitle, HasNext = index + 1 < count };
        row.Child = child;
        row.Padding = padding;
        row.CornerRadius = new CornerRadius(top, top, bottom, bottom);
        row.Margin = new Thickness(0, index == 0 ? 0 : Design.RowGap, 0, 0);
        return row;
    }

    // The edit and schedule columns trade space. Their combined width stays
    // constant when the caption changes and excludes the live timer action.
    internal static void FitScheduleCaption(Button button, TextBlock caption, Button edit, string title, string metadata)
    {
        // The calendar already has its own padding. Keep the title aligned
        // and use the space on its right for the complete overnight range.
        edit.Padding = new Thickness(edit.Padding.Left, edit.Padding.Top, 2, edit.Padding.Bottom);
        caption.Visibility = Visibility.Collapsed;
        double required = 0;
        void Arrange()
        {
            if (edit.ActualWidth == 0) return;
            if (required == 0)
            {
                var text = Math.Max(WidestLabel(Design.TaskTitle, title), WidestLabel(Design.Metadata, metadata));
                var action = WidestLabel(Design.ActionLabelSize, caption.Text) + caption.Margin.Left + 21;
                // Include both button templates' three-unit target gutters.
                required = text + edit.Padding.Left + edit.Padding.Right + action +
                    button.Padding.Left + button.Padding.Right + 12 + Design.ControlGap;
            }
            caption.Visibility = Grid.GetRow(button) == Grid.GetRow(edit) && edit.ActualWidth + button.ActualWidth >= required
                ? Visibility.Visible : Visibility.Collapsed;
        }
        edit.SizeChanged += (_, e) => { if (e.WidthChanged) Arrange(); };
        button.SizeChanged += (_, e) => { if (e.WidthChanged) Arrange(); };
        OnTypeChange(button, () => { required = 0; Arrange(); });
    }

    internal static Grid TaskActions(Button edit, FrameworkElement? trailing, FrameworkElement? leading = null, Button? schedule = null)
    {
        var row = ReadingRow(edit, leading, edit, schedule, trailing);
        if (trailing is TimerDisclosure phase)
        {
            // At large text sizes let the phase sit under the task instead of
            // squeezing its name into a column narrower than a single word.
            var last = Grid.GetColumn(phase);
            var inset = phase.Margin;
            var padding = edit.Padding;
            row.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            row.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            void Arrange()
            {
                var below = row.ActualWidth < TypeSize(330);
                var alone = below && schedule == null;
                Grid.SetRow(phase, below ? 1 : 0);
                Grid.SetColumn(phase, alone ? Grid.GetColumn(edit) : last);
                Grid.SetColumnSpan(phase, alone ? last - Grid.GetColumn(edit) + 1 : 1);
                phase.HorizontalAlignment = alone ? HorizontalAlignment.Left : HorizontalAlignment.Right;
                phase.Margin = alone ? new Thickness(2, 0, 0, 0) : inset;
                var alignment = below ? VerticalAlignment.Top : VerticalAlignment.Stretch;
                if (leading != null) leading.VerticalAlignment = alignment;
                if (schedule != null)
                {
                    // Keep the two actions together. The full first row can
                    // then fit the overnight time range and its day label.
                    Grid.SetRow(schedule, below ? 1 : 0);
                    Grid.SetColumnSpan(edit, below ? last - Grid.GetColumn(edit) + 1 : 1);
                    edit.Padding = below ? new Thickness(padding.Left, 0, padding.Right, 0) : padding;
                }
            }
            row.SizeChanged += (_, e) => { if (e.WidthChanged) Arrange(); };
            OnTypeChange(row, Arrange);
        }
        return row;
    }

    internal static Border TaskRow(int index, int count, FrameworkElement leading, Button edit,
        Button? schedule, FrameworkElement? trailing) =>
        GroupRow(TaskActions(edit, trailing, leading, schedule), index, count,
            new Thickness(6, 4, trailing is TimerDisclosure ? 6 : 10, 4),
            (FrameworkElement)edit.Content);

    internal static Border Card(UIElement content, Brush? fill = null, Thickness? padding = null,
        double radius = Design.CardRadius, Thickness margin = default) => new()
    {
        Child = content, Background = fill ?? Surface, CornerRadius = new CornerRadius(radius),
        Padding = padding ?? GroupPadding, Margin = margin
    };

    internal static StackPanel SettingsGroup(StackPanel body)
    {
        var group = new StackPanel();
        body.Children.Add(Card(group, margin: new Thickness(0, 0, 0, 14)));
        return group;
    }

    // Keep each setting in reading order when large type needs a second
    // line for its value. Preserve the input itself and its keyboard focus.
    internal static Grid SettingRow(FrameworkElement label, FrameworkElement value, double lineWidth)
    {
        var row = ReadingRow(label, label, value);
        row.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        row.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        void Fit()
        {
            bool stacked = row.ActualWidth < TypeSize(lineWidth);
            Grid.SetColumnSpan(label, stacked ? 2 : 1);
            Grid.SetColumn(value, stacked ? 0 : 1);
            Grid.SetRow(value, stacked ? 1 : 0);
            Grid.SetColumnSpan(value, stacked ? 2 : 1);
            label.Margin = stacked ? new Thickness(0, 0, 0, 6) : new Thickness(0, 0, 18, 0);
            value.HorizontalAlignment = stacked ? HorizontalAlignment.Left : HorizontalAlignment.Right;
        }
        row.SizeChanged += (_, e) => { if (e.WidthChanged) Fit(); };
        OnTypeChange(row, Fit);
        return row;
    }

    internal static StackPanel DetailLabel(string title, string description, out TextBlock detail)
    {
        detail = Text(description, Design.Metadata, TaskDetail);
        detail.Margin = new Thickness(0, 4, 0, 0);
        if (description.Length == 0) detail.Visibility = Visibility.Collapsed;
        return new StackPanel { VerticalAlignment = VerticalAlignment.Center,
            Children = { Text(title, Design.TaskTitle), detail } };
    }

    internal static Grid ActionRow(FrameworkElement content, UIElement action)
    {
        content.Margin = new Thickness(0, 0, Design.GroupActionGap, 0);
        return ReadingRow(content, content, action);
    }

    internal static void Rule(StackPanel group) => group.Children.Add(new Border
    {
        Height = 1, Margin = new Thickness(0, 7, 0, 7), Background = Edge, Opacity = .7
    });

    internal static TextBlock SectionLabel(string name)
    {
        var label = Text(name, Design.Metadata, Muted);
        AutomationProperties.SetHeadingLevel(label, AutomationHeadingLevel.Level2);
        label.Margin = new Thickness(4, 8, 0, 7);
        return label;
    }
}
