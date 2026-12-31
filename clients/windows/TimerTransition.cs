using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using static Planner.Components.Theme;

namespace Planner;

sealed partial class Agenda
{
    // Keep both layouts in the original client area. Only the eye creates a
    // separate presentation window. Hidden preserves the plan's measurements.
    readonly Grid stage = new() { Background = Paper, ClipToBounds = true };
    Grid plan = null!;
    Border? overlay;
    TimerFrame? travel;
    Control? timerOpener;
    Button? backToPlan;
    Action? afterCollapse;
    TimerParts? compactParts, expandedParts;
    sealed record TimerParts(FrameworkElement Surface, TextBlock Phase, TextBlock Topic,
        FrameworkElement? Clock, Grid? Strip, Button Primary, Button Finish, FrameworkElement[] Extras);

    void Expand()
    {
        if (session == null || compactParts == null || overlay != null) return;
        timerOpener = Keyboard.FocusedElement as Control;
        overlay = new Border { Child = TimerCard(session, true), Background = Paper };
        stage.Children.Add(overlay);
        TimerVisibility();
        MoveTimer(true);
    }

    void CollapseTimer(Action? then = null)
    {
        afterCollapse = then ?? afterCollapse;
        MoveTimer(false);
    }

    void MoveTimer(bool open)
    {
        if (overlay == null) return;
        if (!SystemParameters.ClientAreaAnimation || session == null)
        {
            FinishTravel(open);
            return;
        }
        if (travel == null)
        {
            travel = new TimerFrame(this) { Focusable = true };
            stage.Children.Add(travel);
            plan.Visibility = Visibility.Visible;
            TimerVisibility();
            plan.IsHitTestVisible = overlay.IsHitTestVisible = false;
            timerRow.Opacity = overlay.Opacity = 0;
            travel.Focus();
            stage.UpdateLayout();
        }
        travel.Settle(open);
    }

    void FinishTravel(bool open)
    {
        if (overlay == null) return;
        if (travel != null) stage.Children.Remove(travel);
        travel = null;
        plan.Opacity = timerRow.Opacity = overlay.Opacity = 1;
        plan.IsHitTestVisible = overlay.IsHitTestVisible = true;
        plan.Visibility = open ? Visibility.Hidden : Visibility.Visible;
        if (open)
        {
            afterCollapse = null;
            backToPlan?.Focus();
        }
        else
        {
            stage.Children.Remove(overlay);
            overlay = null;
            expandedParts = null;
            backToPlan = null;
            refreshOverlaySync = null;
            focusProgress = null;
            largeClock = null;
            TimerVisibility();
            if (IsActive) (timerOpener?.IsVisible == true ? timerOpener : expandTimer)?.Focus();
            timerOpener = null;
            if (afterCollapse is { } next) Dispatcher.InvokeAsync(next, DispatcherPriority.Input);
            afterCollapse = null;
        }
    }

    // A short-lived, noninteractive drawing layer. VisualBrush reads native
    // glyphs and live clock content; no time reading is cached as a bitmap.
    sealed class TimerFrame(Agenda owner) : FrameworkElement
    {
        static readonly DependencyProperty PositionProperty = DependencyProperty.Register(
            nameof(Position), typeof(double), typeof(TimerFrame),
            new FrameworkPropertyMetadata(0d, FrameworkPropertyMetadataOptions.AffectsRender));
        internal double Position => (double)GetValue(PositionProperty);
        bool opening;
        int generation;

        public void Settle(bool open)
        {
            double from = generation == 0 ? (open ? 0 : 1) : Position;
            var current = ++generation;
            opening = open;
            double to = open ? 1 : 0;
            var animation = new DoubleAnimation(from, to, TimeSpan.FromMilliseconds(Design.TabMs * Math.Abs(to - from)))
            {
                EasingFunction = new QuadraticEase { EasingMode = EasingMode.EaseInOut }
            };
            animation.Completed += (_, _) =>
            {
                if (owner.travel == this && generation == current) owner.FinishTravel(open);
            };
            BeginAnimation(PositionProperty, animation);
        }

        protected override void OnMouseLeftButtonDown(MouseButtonEventArgs e)
        {
            e.Handled = true;
            Settle(!opening);
        }

        protected override void OnRender(DrawingContext dc)
        {
            if (owner.travel != this || owner.compactParts is not { } small || owner.expandedParts is not { } big) return;
            double t = Position;
            double Mix(double a, double b) => a + (b - a) * t;
            Rect Bounds(FrameworkElement element) => element.TransformToAncestor(owner.stage)
                .TransformBounds(new Rect(element.RenderSize));
            Rect Between(Rect a, Rect b) => new(Mix(a.X, b.X), Mix(a.Y, b.Y), Mix(a.Width, b.Width), Mix(a.Height, b.Height));
            void Paint(FrameworkElement element, Rect target, double opacity = 1)
            {
                if (opacity <= 0 || !element.IsVisible || target.IsEmpty || element.ActualWidth <= 0 || element.ActualHeight <= 0) return;
                var ink = VisualTreeHelper.GetDescendantBounds(element);
                if (ink.IsEmpty) return;
                var sx = target.Width / element.ActualWidth;
                var sy = target.Height / element.ActualHeight;
                dc.PushOpacity(opacity);
                dc.DrawRectangle(new VisualBrush(element) { AutoLayoutContent = false }, null,
                    new Rect(target.X + ink.X * sx, target.Y + ink.Y * sy, ink.Width * sx, ink.Height * sy));
                dc.Pop();
            }
            dc.DrawRectangle(Brushes.Transparent, null, new Rect(RenderSize));
            owner.plan.Opacity = 1 - Math.Min(1, t * 2);
            var surface = Between(Bounds(small.Surface), Bounds(big.Surface));
            var radius = Design.CardRadius * (1 - t);
            dc.DrawRoundedRectangle(Paper, null, surface, radius, radius);
            dc.PushOpacity(1 - t);
            dc.DrawRoundedRectangle(owner.phaseField, null, surface, radius, radius);
            dc.Pop();
            foreach (var element in small.Extras) Paint(element, Bounds(element), Math.Max(0, 1 - 6 * t));
            foreach (var element in big.Extras) Paint(element, Bounds(element), Math.Max(0, 3 * t - 2));

            void Label(TextBlock a, TextBlock b)
            {
                var start = Bounds(a);
                var end = Bounds(b);
                var natural = end.Width * a.FontSize / b.FontSize;
                if (a.Text == b.Text && natural <= start.Width + 1 && end.Height <= b.FontSize * 1.6)
                {
                    Paint(b, Between(new Rect(start.X, start.Y, natural, start.Height), end));
                    return;
                }
                // Long or different labels (e.g. break preview → break title)
                // change at zero opacity, never printing over one another.
                var box = Between(start, end);
                Paint(a, new Rect(box.TopLeft, start.Size), Math.Max(0, 1 - 3 * t));
                Paint(b, box, Math.Clamp(3 * t - 1, 0, 1));
            }
            Label(small.Phase, big.Phase);
            Label(small.Topic, big.Topic);
            if (small.Clock is { } clock && big.Clock is { } digits)
                Paint(digits, Between(Bounds(clock), Bounds(digits)));
            if (small.Strip is { } strip && big.Strip is { } bar)
            {
                var rail = Between(Bounds(strip), Bounds(bar));
                var primary = Between(Bounds(small.Primary), Bounds(big.Primary));
                if (rail.Bottom > primary.Top - 2) rail.Width = Math.Max(0, Math.Min(rail.Width, primary.Left - rail.Left - 2));
                Paint(bar, rail);
            }
            void Transport(Button a, Button b)
            {
                var rectangle = Between(Bounds(a), Bounds(b));
                rectangle.Inflate(-3, -3);
                dc.DrawRoundedRectangle(b.Background, null, rectangle, 26, 26);
                var iconLabel = (FrameworkElement)b.Content;
                Paint(iconLabel, Between(Bounds((FrameworkElement)a.Content), Bounds(iconLabel)));
            }
            Transport(small.Primary, big.Primary);
            Transport(small.Finish, big.Finish);
        }
    }
}
