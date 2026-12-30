using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using IconPath = System.Windows.Shapes.Path;
using static Planner.Components.Theme;

namespace Planner.Components;

static partial class UI
{
    internal static TextBlock Text(string label, double size = Design.ActionLabelSize, Brush? color = null) => new()
    {
        Text = label,
        Foreground = color ?? Ink,
        FontSize = TypeSize(size),
        TextWrapping = TextWrapping.Wrap,
        VerticalAlignment = VerticalAlignment.Center,
        FontFamily = Body,
        FontWeight = FontWeights.Normal
    };

    internal static TextBlock SingleLine(string label, double size, Brush? color = null)
    {
        var text = Text(label, size, color);
        text.TextWrapping = TextWrapping.NoWrap;
        text.TextTrimming = TextTrimming.CharacterEllipsis;
        return text;
    }

    internal static void StyleAction(ButtonBase button)
    {
        button.Style = (Style)Application.Current.FindResource("Action");
        button.Cursor = Cursors.Hand;
        button.MinHeight = button.MinWidth = Design.DesktopTarget;
        button.FontSize = TypeSize(Design.ActionLabelSize);
        button.FontFamily = Body;
        button.FontWeight = FontWeights.Normal;
    }

    internal static Button Btn(object label, Action? action, Brush? fill = null, Brush? fg = null)
    {
        var button = new Button
        {
            Content = label,
            Foreground = fg ?? Ink,
            Background = fill ?? Secondary,
            BorderBrush = Edge,
            BorderThickness = new Thickness(fill == null || fill == Secondary || fill == Surface ? 1 : 0),
            Padding = new Thickness(14, 7, 14, 7)
        };
        StyleAction(button);
        if (action != null) button.Click += (_, _) => action();
        return button;
    }

    internal static Button SymbolButton(string icon, string name, Action? action, Brush fill, Brush ink,
        double size = Design.ActionLabelSize) => SymbolButton(icon, name, action, fill, ink, out _, size);

    internal static Button SymbolButton(string icon, string name, Action? action, Brush fill, Brush ink,
        out TextBlock caption, double size = Design.ActionLabelSize)
    {
        var button = Btn(IconLabel(icon, name, ink, out caption, size), action, fill, ink);
        AutomationProperties.SetName(button, name);
        return button;
    }

    internal static Button IconButton(string icon, string name, Action? action = null,
        Brush? ink = null, double size = 21, Brush? fill = null, string? shortcut = null)
    {
        var button = Btn(Glyph(icon, ink ?? Ink, size), action, fill ?? Brushes.Transparent, ink);
        button.Padding = new Thickness(0);
        button.ToolTip = shortcut == null ? name : $"{name} ({shortcut})";
        AutomationProperties.SetName(button, name);
        if (shortcut != null) AutomationProperties.SetAcceleratorKey(button, shortcut);
        return button;
    }

    internal static Button RowButton(UIElement content, Action? action, Thickness padding = default)
    {
        var button = Btn(content, action, Brushes.Transparent);
        button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        button.Padding = padding;
        return button;
    }

    internal readonly record struct MenuAction(string Caption, Action Run, string? Symbol = null);

    internal static void AttachMenu(Button button, params MenuAction[] options)
    {
        var menu = new ContextMenu { PlacementTarget = button, Placement = PlacementMode.Bottom,
            FontFamily = Body, FontSize = TypeSize(Design.ActionLabelSize), MinWidth = 180 };
        foreach (var (caption, run, icon) in options)
        {
            var item = new MenuItem { Header = caption, MinHeight = Design.DesktopTarget };
            if (icon != null) item.Icon = Glyph(icon, Muted, 18);
            item.Click += (_, _) => run();
            menu.Items.Add(item);
        }
        button.ContextMenu = menu;
        // Preserve the Windows context menu keys on icon-only actions. Open
        // beneath the actual button, with the first choice ready for Return.
        void OpenByKeyboard(KeyEventArgs e)
        {
            e.Handled = true;
            if (e.IsRepeat || menu.IsOpen) return;
            menu.IsOpen = true;
            menu.MoveFocus(new TraversalRequest(FocusNavigationDirection.First));
        }
        button.KeyUp += (_, e) =>
        {
            if (e.Key == Key.Apps) OpenByKeyboard(e);
        };
        button.PreviewKeyDown += (_, e) =>
        {
            if ((e.Key == Key.F10 || e.SystemKey == Key.F10) && Keyboard.Modifiers == ModifierKeys.Shift)
                OpenByKeyboard(e);
        };
        button.Unloaded += (_, _) => menu.IsOpen = false;
    }

    internal static Button MenuButton(string glyph, string name, Brush ink, params MenuAction[] options)
    {
        var button = IconButton(glyph, name, ink: ink, size: glyph == Symbol.Down ? Design.MobileIcon : 21);
        AttachMenu(button, options);
        button.Click += (_, _) => button.ContextMenu!.IsOpen = true;
        return button;
    }

    internal static Button BackToPlan(Action close)
    {
        var back = SymbolButton(Symbol.Down, Design.BackToPlan, close, Paper, Muted);
        back.HorizontalAlignment = HorizontalAlignment.Left;
        back.Margin = new Thickness(20, 14, 0, 4);
        return back;
    }

    internal static IconPath Chevron(bool open)
    {
        var arrow = Glyph(open ? Symbol.Down : Symbol.Right, Muted, 18);
        arrow.Margin = new Thickness(10, 0, 0, 0);
        return arrow;
    }

    internal static void HighlightArrow(Button button, IconPath arrow)
    {
        button.Tag = "Disclosure";
        button.MouseEnter += (_, _) => arrow.Stroke = Accent;
        button.MouseLeave += (_, _) => arrow.Stroke = Muted;
    }

    internal static Button Disclosure(string title, bool open, Action toggle, string detail = "")
    {
        var arrow = Chevron(open);
        var label = Text(title, Design.Metadata, Muted);
        var caption = detail.Length == 0 ? null : Text(detail, Design.Metadata, Muted);
        var button = RowButton(ReadingRow(label, label, caption, arrow), toggle);
        button.Margin = new Thickness(0, 8, 0, 0);
        HighlightArrow(button, arrow);
        AutomationProperties.SetName(button, detail.Length > 0 ? $"{title}, {detail}" : title);
        AutomationProperties.SetItemStatus(button, open ? "Expanded" : "Collapsed");
        return button;
    }
}
