using System;
using System.ComponentModel;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace Planner;

// Dialogs keep their native owner and chrome. A full-screen page moves its
// content instead, so a drag never restores or repositions the window.
sealed class SlideWindow : Window
{
    public bool Animate { get; init; } = true;
    public Action? PreviewChanged { get; init; }
    public bool Previewing { get; private set; }
    readonly TranslateTransform slide = new();
    bool closing, finished;
    Point? origin;
    bool FullScreen => WindowStyle == WindowStyle.None;

    public static SlideWindow FullPage(UIElement content, Action? previewChanged = null) => new()
    {
        WindowStyle = WindowStyle.None,
        WindowState = WindowState.Maximized,
        AllowsTransparency = true,
        Background = new SolidColorBrush(Color.FromArgb(1, 0, 0, 0)),
        PreviewChanged = previewChanged,
        Content = content
    };

    public SlideWindow()
    {
        Loaded += (_, _) =>
        {
            if (Animate && SystemParameters.ClientAreaAnimation) Move(false, entering: true);
        };
    }

    protected override void OnContentChanged(object oldContent, object newContent)
    {
        base.OnContentChanged(oldContent, newContent);
        if (FullScreen && newContent is UIElement card) card.RenderTransform = slide;
    }

    void Move(bool exit, bool entering = false)
    {
        var duration = TimeSpan.FromMilliseconds(Design.ArrivalMs);
        DoubleAnimation Tween(double from, double to) => new(from, to, duration)
        {
            EasingFunction = new QuadraticEase { EasingMode = EasingMode.EaseOut },
            FillBehavior = exit ? FillBehavior.HoldEnd : FillBehavior.Stop
        };
        if (FullScreen)
        {
            if (exit) Preview(true);
            var start = entering ? ActualHeight : slide.Y;
            slide.Y = 0;
            slide.BeginAnimation(TranslateTransform.YProperty, Tween(start, exit ? ActualHeight : 0));
        }
        else if (double.IsFinite(Top))
        {
            var offset = Math.Min(ActualHeight / 4, 96);
            BeginAnimation(TopProperty, exit ? Tween(Top, Top + offset) : Tween(Top + offset, Top));
        }
        var fade = Tween(entering ? 0 : Opacity, exit ? 0 : 1);
        if (exit) fade.Completed += (_, _) => { finished = true; Close(); };
        else if (FullScreen) fade.Completed += (_, _) => Preview(false);
        BeginAnimation(OpacityProperty, fade);
    }

    void Preview(bool visible)
    {
        if (Previewing == visible) return;
        Previewing = visible;
        PreviewChanged?.Invoke();
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        if (finished) return;
        if (closing) { e.Cancel = true; return; }
        // Let the editor or Settings protect a pending write/dirty draft once.
        base.OnClosing(e);
        if (e.Cancel || !Animate || !IsVisible || !SystemParameters.ClientAreaAnimation) return;
        e.Cancel = closing = true;
        IsEnabled = false;
        Move(true);
    }

    protected override void OnPreviewMouseLeftButtonDown(MouseButtonEventArgs e)
    {
        base.OnPreviewMouseLeftButtonDown(e);
        origin = null;
        if (!FullScreen || closing) return;
        for (var node = e.OriginalSource as Visual; node != null; node = VisualTreeHelper.GetParent(node) as Visual)
            if (node is ButtonBase or TextBoxBase or PasswordBox or ScrollBar or ScrollViewer { VerticalOffset: > 0 }) return;
        origin = e.GetPosition(this);
    }

    protected override void OnPreviewMouseMove(MouseEventArgs e)
    {
        base.OnPreviewMouseMove(e);
        if (origin is not Point start || closing || e.LeftButton != MouseButtonState.Pressed) return;
        var delta = e.GetPosition(this) - start;
        if (!IsMouseCaptured)
        {
            if (delta.Length < SystemParameters.MinimumVerticalDragDistance) return;
            if (delta.Y <= Math.Abs(delta.X) || !CaptureMouse()) { origin = null; return; }
            if (!SystemParameters.ClientAreaAnimation) return;
            Preview(true);
            slide.BeginAnimation(TranslateTransform.YProperty, null);
        }
        if (SystemParameters.ClientAreaAnimation) slide.Y = Math.Max(0, delta.Y);
    }

    protected override void OnPreviewMouseLeftButtonUp(MouseButtonEventArgs e)
    {
        base.OnPreviewMouseLeftButtonUp(e);
        if (origin is not Point start) return;
        origin = null;
        if (!IsMouseCaptured) return;
        if (e.GetPosition(this).Y - start.Y > Math.Min(120, ActualHeight / 5)) Close();
        ReleaseMouseCapture();
    }

    protected override void OnLostMouseCapture(MouseEventArgs e)
    {
        base.OnLostMouseCapture(e);
        if (e.OriginalSource != this || closing) return;
        origin = null;
        if (Previewing) Move(false);
    }
}
