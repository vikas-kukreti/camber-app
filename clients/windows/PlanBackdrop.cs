using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Effects;
using static Planner.Components.Theme;

namespace Planner;

sealed partial class Agenda
{
    Action? refreshBackdrop;

    // Filter the overflow behind each fixed bar, leaving the native scrolling
    // area unobstructed for focus, keyboard paging and hit testing.
    void ScrollBackdrop(Grid pane, ScrollViewer scroll, StackPanel content,
        FrameworkElement top, FrameworkElement? bottom = null)
    {
        bool enabled = false;
        Action Slice(FrameworkElement bar)
        {
            const double radius = 36;
            var brush = new VisualBrush { AutoLayoutContent = false, ViewboxUnits = BrushMappingMode.Absolute };
            var sample = new Border
            {
                Background = brush, Margin = new Thickness(-radius),
                Effect = new BlurEffect { Radius = radius, RenderingBias = RenderingBias.Performance }
            };
            // Tint only the live sample. Both layers stay inside the existing
            // bar clip, below the controls and outside the scrolling viewport.
            var canvas = new Border
            {
                Background = Paper, Opacity = Design.BarCanvasPercent / 100d, IsHitTestVisible = false
            };
            var clip = new Grid { ClipToBounds = true, Background = Paper, Children = { sample, canvas } };
            Panel.SetZIndex(clip, -1);
            Grid.SetRow(clip, Grid.GetRow(bar));
            pane.Children.Add(clip);
            bar.SizeChanged += (_, _) => UpdateSlice();
            return UpdateSlice;
            void UpdateSlice()
            {
                bool overlaps = bar == top ? scroll.VerticalOffset > 0 :
                    scroll.VerticalOffset < scroll.ScrollableHeight;
                if (!enabled || !overlaps || clip.ActualHeight == 0 || !content.IsVisible ||
                    VisualTreeHelper.GetParent(content) is not UIElement host)
                {
                    brush.Visual = null;
                    sample.Visibility = canvas.Visibility = Visibility.Hidden;
                    return;
                }
                // Absolute VisualBrush coordinates already include the
                // content's scroll translation relative to its presenter.
                var origin = clip.TranslatePoint(new Point(-radius, -radius), host);
                brush.Viewbox = new Rect(origin.X, origin.Y,
                    clip.ActualWidth + 2 * radius, clip.ActualHeight + 2 * radius);
                brush.Visual = content;
                sample.Visibility = canvas.Visibility = Visibility.Visible;
            }
        }
        Action update = Slice(top);
        if (bottom != null) update += Slice(bottom);
        void Refresh()
        {
            enabled = !SystemParameters.HighContrast && RenderCapability.Tier > 0 &&
                Microsoft.Win32.Registry.GetValue(
                    @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize",
                    "EnableTransparency", 1) is not 0;
            if (scroll == viewport) CaptureFill.Opacity = CaptureEdge.Opacity = enabled ? .6 : 1;
            update();
        }
        // Settings is a temporary window. Keep it in sync with preference
        // changes only while mounted, without replacing the planner's handler.
        pane.Loaded += (_, _) =>
        {
            refreshBackdrop += Refresh;
            Refresh();
        };
        pane.Unloaded += (_, _) => refreshBackdrop -= Refresh;
        pane.IsVisibleChanged += (_, _) => update();
        pane.SizeChanged += (_, _) => update();
        scroll.ScrollChanged += (_, _) => update();
        pane.MouseWheel += (_, e) =>
        {
            if (e.OriginalSource == scroll || scroll.IsMouseOver || scroll.ScrollableHeight == 0) return;
            scroll.RaiseEvent(new MouseWheelEventArgs(e.MouseDevice, e.Timestamp, e.Delta)
                { RoutedEvent = Mouse.MouseWheelEvent });
            e.Handled = true;
        };
    }
}
