using System;
using System.Windows;
using System.Windows.Controls;
using static Planner.Components.Theme;

namespace Planner.Components;

static partial class UI
{
    internal static Button CancelButton(string title = "Cancel", bool quiet = false)
    {
        var button = Btn(title, null, quiet ? Paper : Surface);
        button.IsCancel = true;
        return button;
    }

    internal static Window Sheet(string title, StackPanel body, Window owner, FrameworkElement footer, bool animate = false)
    {
        footer.Margin = new Thickness(20, 12, 20, 16);
        body.Margin = new Thickness(24, 14, 24, 4);
        var scroll = new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        var dialog = Sized(new SlideWindow
        {
            Animate = animate,
            Owner = owner,
            Title = title,
            Width = Math.Max(440, TypeSize(260)), MinWidth = 400, MinHeight = 200,
            SizeToContent = SizeToContent.Height,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Content = ReadingColumn(scroll, scroll, footer),
            MaxHeight = SystemParameters.WorkArea.Height * .92,
            Background = Paper, Foreground = Ink, FontFamily = Body
        }, Design.SectionTitle);
        OnTypeChange(dialog, () => dialog.Width = Math.Max(dialog.Width, TypeSize(260)));
        return dialog;
    }

    internal static bool Confirm(Window owner, string question, string detail, string action,
        string cancel = "Cancel", bool destructive = false)
    {
        var body = new StackPanel();
        body.Children.Add(Text(question, Design.SummaryTitle));
        if (detail.Length > 0)
        {
            var message = Text(detail, 15, Muted);
            message.Margin = new Thickness(0, 10, 0, 0);
            body.Children.Add(message);
        }
        var actions = new WrapPanel { HorizontalAlignment = HorizontalAlignment.Right };
        var dialog = Sheet(action, body, owner, actions);
        var keep = CancelButton(cancel);
        actions.Children.Add(keep);
        actions.Children.Add(Btn(action, () => dialog.DialogResult = true, destructive ? Danger : ActionFill,
            destructive ? Paper : White));
        dialog.Loaded += (_, _) => keep.Focus();
        return dialog.ShowDialog() == true;
    }
}
