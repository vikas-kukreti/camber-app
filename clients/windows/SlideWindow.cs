using System;
using System.ComponentModel;
using System.Windows;
using System.Windows.Media.Animation;

namespace Planner;

// Native dialogs keep their owner and standard window controls.
sealed class SlideWindow : Window
{
    public bool Animate { get; init; } = true;
    bool closing, finished;

    public SlideWindow()
    {
        Loaded += (_, _) =>
        {
            if (Animate && SystemParameters.ClientAreaAnimation) Move(false, entering: true);
        };
    }

    void Move(bool exit, bool entering = false)
    {
        var duration = TimeSpan.FromMilliseconds(Design.ArrivalMs);
        DoubleAnimation Tween(double from, double to) => new(from, to, duration)
        {
            EasingFunction = new QuadraticEase { EasingMode = EasingMode.EaseOut },
            FillBehavior = exit ? FillBehavior.HoldEnd : FillBehavior.Stop
        };
        if (double.IsFinite(Top))
        {
            var offset = Math.Min(ActualHeight / 4, 96);
            BeginAnimation(TopProperty, exit ? Tween(Top, Top + offset) : Tween(Top + offset, Top));
        }
        var fade = Tween(entering ? 0 : Opacity, exit ? 0 : 1);
        if (exit) fade.Completed += (_, _) => { finished = true; Close(); };
        BeginAnimation(OpacityProperty, fade);
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        if (finished) return;
        if (closing) { e.Cancel = true; return; }
        // Let the editor protect a pending write or changed draft once.
        base.OnClosing(e);
        if (e.Cancel || !Animate || !IsVisible || !SystemParameters.ClientAreaAnimation) return;
        e.Cancel = closing = true;
        IsEnabled = false;
        Move(true);
    }

}
