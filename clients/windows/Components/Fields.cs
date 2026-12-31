using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using static Planner.Components.Theme;

namespace Planner.Components;

static partial class UI
{
    static void PrepareInput(Control input)
    {
        if (input is TextBox or PasswordBox)
            input.Template = (ControlTemplate)Application.Current.FindResource("FramedInput");
        input.Background = Brushes.Transparent;
        input.BorderThickness = new Thickness(0);
        input.Foreground = Ink;
        if (input is TextBox text) text.CaretBrush = Ink;
        if (input is PasswordBox password) password.CaretBrush = Ink;
        input.MinHeight = Math.Max(input.MinHeight, Design.DesktopTarget);
        input.VerticalContentAlignment = VerticalAlignment.Center;
    }

    static Border FieldFrame(UIElement content, Brush fill, Brush edge, double radius)
    {
        var frame = new Border
        {
            Child = content, Background = fill, CornerRadius = new CornerRadius(radius),
            BorderThickness = new Thickness(1), BorderBrush = edge
        };
        frame.IsKeyboardFocusWithinChanged += (_, _) => frame.BorderBrush = frame.IsKeyboardFocusWithin ? Accent : edge;
        return frame;
    }

    internal static Border InputFrame(Control input)
    {
        PrepareInput(input);
        input.Padding = new Thickness(10, 0, 10, 0);
        return FieldFrame(input, Surface, Edge, Design.FieldRadius);
    }

    // Keep the native text host stable as the hint, shortcut and actions change.
    internal static Border InlineInput(TextBox input, UIElement? leading, UIElement trailing,
        TextBlock? hint = null, string? shortcut = null)
    {
        PrepareInput(input);
        input.Padding = new Thickness(0);
        var slot = new Grid();
        if (leading == null) slot.Margin = new Thickness(Design.GroupInset, 0, 0, 0);
        if (hint != null)
        {
            hint.IsHitTestVisible = false;
            hint.HorizontalAlignment = HorizontalAlignment.Left;
            hint.Margin = new Thickness(0, 0, Design.GroupInset, 0);
            slot.Children.Add(hint);
        }
        Action? fitShortcut = null;
        if (shortcut != null && hint != null)
        {
            var keys = Text(shortcut, Design.Weekday, Muted);
            keys.HorizontalAlignment = HorizontalAlignment.Right;
            keys.Margin = new Thickness(0, 0, Design.GroupInset, 0);
            keys.IsHitTestVisible = false;
            // Measure the destination against the whole empty field. The
            // shortcut can disappear without reducing the hint's own width.
            fitShortcut = () => keys.Visibility =
                input.Text.Length == 0 && WidestLabel(Design.SectionTitle, hint.Text) +
                    Design.ControlGap + keys.ActualWidth + Design.GroupInset <= slot.ActualWidth
                    ? Visibility.Visible : Visibility.Hidden;
            void Fit(object? sender, SizeChangedEventArgs args) => fitShortcut();
            slot.SizeChanged += Fit;
            hint.SizeChanged += Fit;
            keys.SizeChanged += Fit;
            slot.Children.Add(keys);
            AutomationProperties.SetAcceleratorKey(input, shortcut);
        }
        slot.Children.Add(input);
        void Changed()
        {
            bool empty = input.Text.Length == 0;
            if (hint != null) hint.Visibility = empty ? Visibility.Visible : Visibility.Collapsed;
            trailing.Visibility = empty ? Visibility.Collapsed : Visibility.Visible;
            fitShortcut?.Invoke();
        }
        Changed();
        input.TextChanged += (_, _) => Changed();
        var row = ReadingRow(slot, leading, slot, trailing);
        var frame = hint == null ? FieldFrame(row, Surface, Edge, Design.FieldRadius) : FloatingField(row);
        frame.MouseLeftButtonDown += (_, e) =>
        {
            if (!e.Handled) input.Focus();
        };
        return frame;
    }

    internal static Border FloatingField(UIElement content) =>
        FieldFrame(content, CaptureFill, CaptureEdge, Design.MobileTarget / 2);

    // Keep native selection, typed dates, popups and keyboard navigation.
    // Round the closed control, including the native hover/focus background.
    internal static Border PickerFrame(Control input, bool grouped = true)
    {
        var frame = InputFrame(input);
        if (grouped) frame.Background = Paper;
        input.FontFamily = Body;
        Sized(input, Design.ActionLabelSize);
        input.FocusVisualStyle = null;
        input.SizeChanged += (_, e) => input.Clip = new RectangleGeometry(new Rect(e.NewSize),
            Design.FieldRadius - 1, Design.FieldRadius - 1);
        input.Loaded += (_, _) =>
        {
            // A new task starts with the schedule collapsed. Install its
            // template now so the first reveal has the same focus treatment.
            input.ApplyTemplate();
            if (input.Template?.FindName("PART_Button", input) is Button calendar)
            {
                if (input.Template.FindName("BorderElement", input) is Border underline)
                    underline.BorderThickness = new Thickness(0);
                calendar.Template = (ControlTemplate)Application.Current.FindResource("PickerButton");
                calendar.Content = Glyph(Symbol.Down, Muted, Design.MobileIcon);
                AutomationProperties.SetName(calendar, "Open calendar");
            }
            // Other Windows themes can supply their own dropdown indicator.
            if (input.Template?.FindName("ChevronIcon", input) is TextBlock arrow)
            {
                arrow.FontSize = 14;
                arrow.Margin = new Thickness(0, 0, 6, 0);
                arrow.Foreground = Muted;
            }
        };
        return frame;
    }
    internal static void Field(StackPanel body, string title, FrameworkElement input, string? icon = null)
    {
        var label = Text(title, Design.Metadata, Muted);
        AutomationProperties.SetLabeledBy(input, label);
        var caption = ReadingRow(label, icon == null ? null : Glyph(icon, Muted, 19), label);
        caption.Margin = new Thickness(0, 10, 0, 6);
        if (icon != null) label.Margin = new Thickness(6, 0, 0, 0);
        body.Children.Add(caption);
        input.MinHeight = Design.DesktopTarget;
        if (input is TextBox or PasswordBox)
        {
            var frame = InputFrame((Control)input);
            if (icon != null) frame.Background = Paper;
            body.Children.Add(frame);
        }
        else if (input is ComboBox or DatePicker) body.Children.Add(PickerFrame((Control)input, icon != null));
        else body.Children.Add(input);
    }

    internal static CheckBox SettingSwitch(string label) => Sized(new CheckBox
    {
        Content = label, MinHeight = Design.DesktopTarget, Foreground = Ink,
        HorizontalAlignment = HorizontalAlignment.Stretch,
        Background = Accent, BorderBrush = Muted, VerticalContentAlignment = VerticalAlignment.Center,
        Template = (ControlTemplate)Application.Current.FindResource("SettingSwitch")
    }, Design.ActionLabelSize);

    internal static ComboBox MinutePicker(StackPanel body, string title, IEnumerable<int> minutes, int selected, string zero)
    {
        var box = new ComboBox
        {
            ItemsSource = minutes.Select(n => new { Value = n, Label = n == 0 ? zero : $"{n} min" }),
            DisplayMemberPath = "Label", SelectedValuePath = "Value", SelectedValue = selected, MinWidth = 130
        };
        AutomationProperties.SetName(box, title);
        body.Children.Add(SettingRow(Text(title), PickerFrame(box), 260));
        return box;
    }

    internal static Action MinutePresets(StackPanel body, string purpose, int[] minutes, Func<int?> selection, Action<int> choose)
    {
        var group = new UniformGrid { Columns = minutes.Length, Margin = new Thickness(-3, 6, -3, 0) };
        group.Resources["ItemFocus"] = Accent;
        var box = new GroupBox { Content = group, Focusable = false,
            Template = (ControlTemplate)Application.Current.FindResource("PresetGroup") };
        AutomationProperties.SetName(box, purpose);
        void Arrange()
        {
            var minimum = WidestLabel(Design.ActionLabelSize, "60 min") + 16;
            group.Columns = Math.Clamp((int)(group.ActualWidth / minimum), 1, minutes.Length);
        }
        group.SizeChanged += (_, e) => { if (e.WidthChanged) Arrange(); };
        OnTypeChange(group, Arrange);
        body.Children.Add(box);
        bool refreshing = false;
        foreach (var value in minutes)
        {
            var label = value == 0 ? "Off" : $"{value} min";
            var button = new RadioButton { Content = label, Tag = "Preset", BorderBrush = Edge, Padding = new Thickness(4) };
            StyleAction(button);
            AutomationProperties.SetName(button, purpose == Design.BreakAfter ? $"{purpose}, {label}" : $"{value} minutes");
            // UIA SelectionItem.Select and keyboard navigation both raise Checked.
            button.Checked += (_, _) =>
            {
                if (refreshing) return;
                choose(value);
                Refresh();
            };
            button.PreviewKeyDown += (_, e) =>
            {
                if (e.Key != System.Windows.Input.Key.Enter) return;
                e.Handled = true;
                button.IsChecked = true;
            };
            group.Children.Add(button);
        }
        void Refresh()
        {
            refreshing = true;
            var current = selection();
            for (var i = 0; i < minutes.Length; i++)
            {
                var choice = (RadioButton)group.Children[i];
                bool selected = current == minutes[i];
                choice.IsChecked = selected;
                choice.Background = selected ? Accent : Paper;
                choice.BorderThickness = new Thickness(selected ? 0 : 1);
                choice.Foreground = selected ? Paper : Ink;
            }
            refreshing = false;
        }
        Refresh();
        return Refresh;
    }
}
