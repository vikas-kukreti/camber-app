using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using static Planner.Components.Theme;
using static Planner.Components.UI;

namespace Planner.Components;

// The quiet capsule sits inside a full-height native button. Keep the label,
// keyboard focus and automation peer when a choice changes its caption.
sealed class ComposerChip : Button
{
    readonly TextBlock caption;
    readonly System.Windows.Shapes.Path? icon;
    readonly Border face;

    internal ComposerChip(string text, Action choose, string? symbol = null)
    {
        StyleAction(this);
        Margin = new Thickness(-3, 0, Design.ControlGap - 3, 0);
        Background = Brushes.Transparent;
        BorderThickness = Padding = new Thickness(0);
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        if (symbol != null)
        {
            icon = Glyph(symbol, Muted, 17);
            icon.Margin = new Thickness(0, 0, 6, 0);
            row.Children.Add(icon);
        }
        caption = SingleLine(text, Design.Metadata);
        row.Children.Add(caption);
        face = new Border { Child = row, CornerRadius = new CornerRadius(16),
            MinHeight = 30, Padding = new Thickness(11, 1, 11, 1) };
        Content = face;
        Click += (_, _) => choose();
        Update(false);
    }

    internal void Update(bool selected, string? text = null, string? status = null)
    {
        if (text != null) caption.Text = text;
        face.Background = selected ? ComposerSelection : ComposerFill;
        Foreground = caption.Foreground = selected ? Accent : Muted;
        if (icon != null) icon.Stroke = Foreground;
        AutomationProperties.SetName(this, caption.Text);
        AutomationProperties.SetItemStatus(this, status ?? (selected ? "Selected" : ""));
    }
}

static partial class UI
{
    static Grid WithHint(TextBox field, string hint, int size, Thickness inset)
    {
        var label = SingleLine(hint, size, Muted);
        label.Margin = inset;
        label.VerticalAlignment = field.AcceptsReturn ? VerticalAlignment.Top : VerticalAlignment.Center;
        label.IsHitTestVisible = false;
        void Refresh() => label.Visibility = field.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        field.TextChanged += (_, _) => Refresh();
        Refresh();
        return new Grid { Children = { label, field } };
    }

    internal static Grid ComposerTitle(TextBox input, Action submit)
    {
        PrepareInput(input);
        input.Padding = new Thickness(0);
        input.CaretBrush = Accent;
        AutomationProperties.SetName(input, "Task name");
        AutomationProperties.SetHelpText(input, "Enter adds another task. Use a leading \\ to keep a literal title.");
        var title = WithHint(input, Design.TitleHint, Design.MobileTaskTitle, new Thickness(0));
        title.Margin = new Thickness(0, 0, Design.ControlGap, 0);
        var arrow = new Border { Width = 36, Height = 36, CornerRadius = new CornerRadius(18),
            Background = Accent, Child = Glyph(Symbol.Submit, Paper, Design.MobileIcon) };
        var button = Btn(arrow, submit, Brushes.Transparent, Accent);
        button.Padding = new Thickness(0);
        button.Width = button.Height = Design.DesktopTarget;
        button.ToolTip = "Add task (Ctrl+Enter)";
        AutomationProperties.SetName(button, Design.AddTask);
        AutomationProperties.SetAutomationId(button, "composerSubmit");
        AutomationProperties.SetAcceleratorKey(button, "Ctrl+Enter");
        button.IsEnabled = false;
        input.TextChanged += (_, _) => button.IsEnabled = !string.IsNullOrWhiteSpace(input.Text);
        return ReadingRow(title, title, button);
    }

    internal static StackPanel ComposerField(string name, Control field, string? hint = null, int lines = 1)
    {
        var caption = Text(name, Design.Metadata, Muted);
        caption.Margin = new Thickness(0, 0, 0, 5);
        AutomationProperties.SetLabeledBy(field, caption);
        var frame = field is TextBox ? InputFrame(field) : PickerFrame(field, grouped: false);
        frame.Background = ComposerFill;
        frame.CornerRadius = new CornerRadius(12);
        field.FontFamily = Body;
        Sized(field, Design.Metadata);
        field.MinHeight = Design.DesktopTarget - 2;
        if (field is TextBox input)
        {
            if (lines > 1)
            {
                input.AcceptsReturn = true;
                input.TextWrapping = TextWrapping.Wrap;
                input.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
                input.VerticalContentAlignment = VerticalAlignment.Top;
                input.Padding = new Thickness(9);
                void SizeLines()
                {
                    input.MinHeight = TypeSize(18 * lines) + 18;
                    input.MaxHeight = TypeSize(18 * 6) + 18;
                }
                SizeLines();
                OnTypeChange(input, SizeLines);
            }
            if (hint != null)
            {
                frame.Child = null;
                frame.Child = WithHint(input, hint, Design.Metadata, input.Padding);
                AutomationProperties.SetHelpText(input, hint);
            }
        }
        return new StackPanel { Children = { caption, frame } };
    }
}
