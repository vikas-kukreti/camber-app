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
    void ScrollBackdrop(Grid pane, StackPanel content, FrameworkElement top, FrameworkElement bottom)
    {
        var scroll = viewport;
        bool accelerated = false, enabled = false;
        Action Slice(FrameworkElement bar)
        {
            const double radius = 36;
            var brush = new VisualBrush { AutoLayoutContent = false, ViewboxUnits = BrushMappingMode.Absolute };
            var sample = new Border
            {
                Background = brush, Margin = new Thickness(-radius),
                Effect = new BlurEffect { Radius = radius, RenderingBias = RenderingBias.Performance }
            };
            // Paper behind the filtered layer prevents sharp text bleeding
            // through its transparent areas. The tint sits above the blur.
            var canvas = new Border
            {
                Background = Paper,
                Opacity = (bar == top ? Design.HeaderCanvasPercent : Design.BarCanvasPercent) / 100d
            };
            var filtered = new Grid { Background = Paper, Children = { sample, canvas } };
            var clip = new Grid { ClipToBounds = true, IsHitTestVisible = false };
            if (bar == bottom)
            {
                // Continue the unfiltered list through all margins and corners.
                // Both projections share the same live, overscanned viewbox.
                clip.Children.Add(new Border { Background = brush, Margin = sample.Margin });
                var feedback = new RectangleGeometry();
                var timer = new RectangleGeometry();
                filtered.Clip = new GeometryGroup { Children = { feedback, timer } };
                void Fit(RectangleGeometry shape, Border? surface)
                {
                    if (surface?.Visibility != Visibility.Visible || !surface.IsDescendantOf(pane))
                    {
                        shape.Rect = Rect.Empty;
                        return;
                    }
                    shape.Rect = new Rect(surface.TranslatePoint(new Point(), clip), surface.RenderSize);
                    shape.RadiusX = shape.RadiusY = surface.CornerRadius.TopLeft;
                }
                void FitControls()
                {
                    Fit(feedback, notice);
                    Fit(timer, timerRow.Child as Border);
                }
                clip.SizeChanged += (_, _) => FitControls();
                clip.IsVisibleChanged += (_, _) => FitControls();
                notice.SizeChanged += (_, _) => FitControls();
                player.SizeChanged += (_, _) => FitControls();
                bottom.SizeChanged += (_, _) => FitControls();
            }
            clip.Children.Add(filtered);
            Panel.SetZIndex(clip, -1);
            Grid.SetRow(clip, Grid.GetRow(bar));
            pane.Children.Add(clip);
            clip.SizeChanged += (_, _) => UpdateSlice();
            return UpdateSlice;
            void UpdateSlice()
            {
                bool overlaps = bar == top ? scroll.VerticalOffset > 0 :
                    scroll.VerticalOffset < scroll.ScrollableHeight;
                // The bottom gaps use a plain VisualBrush even on tier zero.
                // Only the header has no visible list when blur is disabled.
                if ((!enabled && bar == top) || !overlaps || clip.ActualHeight == 0 || !content.IsVisible ||
                    VisualTreeHelper.GetParent(content) is not UIElement host)
                {
                    brush.Visual = null;
                    filtered.Visibility = Visibility.Hidden;
                    return;
                }
                // Absolute VisualBrush coordinates already include the
                // content's scroll translation relative to its presenter.
                var origin = clip.TranslatePoint(new Point(-radius, -radius), host);
                brush.Viewbox = new Rect(origin.X, origin.Y,
                    clip.ActualWidth + 2 * radius, clip.ActualHeight + 2 * radius);
                brush.Visual = content;
                // With transparency off the solid controls still leave the
                // unfiltered projection visible between their rounded edges.
                sample.Visibility = canvas.Visibility = enabled ? Visibility.Visible : Visibility.Hidden;
                filtered.Visibility = Visibility.Visible;
            }
        }
        Action update = Slice(top);
        update += Slice(bottom);
        void Refresh()
        {
            accelerated = RenderCapability.Tier > 0;
            enabled = accelerated && !SystemParameters.HighContrast &&
                Microsoft.Win32.Registry.GetValue(
                    @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize",
                    "EnableTransparency", 1) is not 0;
            SidebarMaterial(enabled);
            CaptureFill.Opacity = CaptureEdge.Opacity = NoticeFill.Opacity = playerField.Opacity = enabled ? .6 : 1;
            update();
        }
        pane.Loaded += (_, _) =>
        {
            refreshBackdrop += Refresh;
            Refresh();
        };
        pane.Unloaded += (_, _) => refreshBackdrop -= Refresh;
        content.IsVisibleChanged += (_, _) => update();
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
