using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Effects;

namespace Planner;

sealed partial class Agenda
{
    Action? refreshBackdrop;

    // Sample the two strips just outside the ScrollViewer's clip. Keeping
    // the real viewport between the controls also gives BringIntoView,
    // keyboard paging and hit testing the exact unobstructed bounds.
    void PlanBackdrop(Grid pane, StackPanel content, StackPanel top, StackPanel bottom)
    {
        bool enabled = false;
        Action Slice(int row)
        {
            const double radius = 36;
            var brush = new VisualBrush { AutoLayoutContent = false, ViewboxUnits = BrushMappingMode.Absolute };
            var sample = new Border
            {
                Background = brush, Margin = new Thickness(-radius),
                Effect = new BlurEffect { Radius = radius, RenderingBias = RenderingBias.Performance }
            };
            var clip = new Grid { ClipToBounds = true, Background = Paper, Children = { sample } };
            Panel.SetZIndex(clip, -1);
            Grid.SetRow(clip, row);
            pane.Children.Add(clip);
            return () =>
            {
                bool overlaps = row == 0 ? viewport.VerticalOffset > 0 :
                    viewport.VerticalOffset < viewport.ScrollableHeight;
                if (!enabled || !overlaps || clip.ActualHeight == 0 || !content.IsVisible ||
                    VisualTreeHelper.GetParent(content) is not UIElement host)
                {
                    brush.Visual = null;
                    sample.Visibility = Visibility.Hidden;
                    return;
                }
                // Absolute VisualBrush coordinates already include the
                // content's scroll translation relative to its presenter.
                var origin = clip.TranslatePoint(new Point(-radius, -radius), host);
                brush.Viewbox = new Rect(origin.X, origin.Y,
                    clip.ActualWidth + 2 * radius, clip.ActualHeight + 2 * radius);
                brush.Visual = content;
                sample.Visibility = Visibility.Visible;
            };
        }
        Action update = Slice(0);
        update += Slice(2);
        refreshBackdrop = () =>
        {
            enabled = !SystemParameters.HighContrast && RenderCapability.Tier > 0 &&
                Microsoft.Win32.Registry.GetValue(
                    @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize",
                    "EnableTransparency", 1) is not 0;
            CaptureFill.Opacity = CaptureEdge.Opacity = enabled ? .6 : 1;
            update();
        };
        pane.Loaded += (_, _) => refreshBackdrop();
        pane.IsVisibleChanged += (_, _) => update();
        pane.SizeChanged += (_, _) => update();
        top.SizeChanged += (_, _) => update();
        bottom.SizeChanged += (_, _) => update();
        viewport.ScrollChanged += (_, _) => update();
        pane.MouseWheel += (_, e) =>
        {
            if (e.OriginalSource == viewport || viewport.IsMouseOver || viewport.ScrollableHeight == 0) return;
            viewport.RaiseEvent(new MouseWheelEventArgs(e.MouseDevice, e.Timestamp, e.Delta)
                { RoutedEvent = Mouse.MouseWheelEvent });
            e.Handled = true;
        };
    }
}
