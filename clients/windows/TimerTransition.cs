using System;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using Planner.Components;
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
        FrameworkElement? Clock, Grid? Strip, Button Primary, Button Finish, FrameworkElement[] Extras,
        StackPanel? Summary = null, StackPanel? Secondary = null, TextBlock? Timing = null, Button? Note = null);

    void Expand()
    {
        if (session == null || compactParts == null || overlay != null) return;
        timerOpener = Keyboard.FocusedElement as Control;
        overlay = new Border { Child = TimerCard(session, true), Background = Paper };
        EnableTimerDrag(overlay);
        stage.Children.Add(overlay);
        TimerVisibility();
        MoveTimer(true);
    }

    // Keep the existing pull-down gesture. The scroll view gets first
    // refusal when a long note is away from its top edge.
    void EnableTimerDrag(Border page)
    {
        Point? origin = null;
        page.PreviewMouseLeftButtonDown += (_, e) =>
        {
            origin = null;
            for (var node = e.OriginalSource as Visual; node != null; node = VisualTreeHelper.GetParent(node) as Visual)
                if (node is ButtonBase or ScrollBar or ScrollViewer { VerticalOffset: > 0 }) return;
            origin = e.GetPosition(stage);
        };
        page.PreviewMouseLeftButtonUp += (_, e) =>
        {
            if (!SystemParameters.ClientAreaAnimation && origin is Point start)
            {
                var delta = e.GetPosition(stage) - start;
                if (delta.Y > Math.Max(Math.Abs(delta.X), .23 * stage.ActualHeight)) CollapseTimer();
            }
            origin = null;
        };
        page.PreviewMouseMove += (_, e) =>
        {
            if (origin is not Point start || e.LeftButton != MouseButtonState.Pressed || travel != null ||
                !SystemParameters.ClientAreaAnimation) return;
            var delta = e.GetPosition(stage) - start;
            if (delta.Length < SystemParameters.MinimumVerticalDragDistance) return;
            origin = null;
            if (delta.Y <= Math.Abs(delta.X)) return;
            BeginTravel(false);
            travel?.Drag(start);
        };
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
        if (travel == null) BeginTravel(open);
        travel?.Settle(open);
    }

    void BeginTravel(bool open)
    {
        if (overlay == null) return;
        travel = new TimerFrame(this) { Focusable = true, Position = open ? 0 : 1 };
        stage.Children.Add(travel);
        plan.Visibility = Visibility.Visible;
        TimerVisibility();
        plan.IsHitTestVisible = overlay.IsHitTestVisible = false;
        timerRow.BeginAnimation(OpacityProperty, null);
        timerRow.Opacity = overlay.Opacity = 0;
        travel.Focus();
        stage.UpdateLayout();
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

    // A short-lived drawing layer. VisualBrush reads native
    // glyphs and live clock content; no time reading is cached as a bitmap.
    sealed class TimerFrame(Agenda owner) : FrameworkElement
    {
        static readonly DependencyProperty PositionProperty = DependencyProperty.Register(
            nameof(Position), typeof(double), typeof(TimerFrame),
            new FrameworkPropertyMetadata(0d, FrameworkPropertyMetadataOptions.AffectsRender));
        internal double Position
        {
            get => (double)GetValue(PositionProperty);
            set => SetValue(PositionProperty, value);
        }
        bool opening;
        int generation;

        public void Settle(bool open)
        {
            double from = Position;
            var current = ++generation;
            if (IsMouseCaptured) ReleaseMouseCapture();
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

        internal void Drag(Point start)
        {
            if (!CaptureMouse()) { Settle(true); return; }
            void Follow(Point point) => Position = 1 - Math.Clamp((point.Y - start.Y) / ActualHeight, 0, 1);
            Follow(Mouse.GetPosition(this));
            MouseMove += (_, e) => { if (IsMouseCaptured) Follow(e.GetPosition(this)); };
            MouseLeftButtonUp += (_, e) =>
            {
                if (!IsMouseCaptured) return;
                e.Handled = true;
                Follow(e.GetPosition(this));
                bool keep = Position > .77;
                Settle(keep);
            };
            LostMouseCapture += (_, _) => { if (generation == 0) Settle(true); };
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
            static double Mix(double a, double b, double ratio) => a + (b - a) * ratio;
            Rect Bounds(FrameworkElement element) => element.TransformToAncestor(owner.stage)
                .TransformBounds(new Rect(element.RenderSize));
            static Rect Between(Rect a, Rect b, double horizontal, double vertical, double size) =>
                new(Mix(a.X, b.X, horizontal), Mix(a.Y, b.Y, vertical), Mix(a.Width, b.Width, size), Mix(a.Height, b.Height, size));
            void Paint(FrameworkElement element, Rect target, double opacity = 1, Brush? tint = null)
            {
                if (opacity <= 0 || !element.IsVisible || target.IsEmpty || element.ActualWidth <= 0 || element.ActualHeight <= 0) return;
                var ink = VisualTreeHelper.GetDescendantBounds(element);
                if (ink.IsEmpty) return;
                var sx = target.Width / element.ActualWidth;
                var sy = target.Height / element.ActualHeight;
                dc.PushOpacity(opacity);
                var brush = new VisualBrush(element) { AutoLayoutContent = false };
                if (tint != null) dc.PushOpacityMask(brush);
                dc.DrawRectangle(tint ?? brush, null, new Rect(target.X + ink.X * sx, target.Y + ink.Y * sy, ink.Width * sx, ink.Height * sy));
                if (tint != null) dc.Pop();
                dc.Pop();
            }
            dc.DrawRectangle(Brushes.Transparent, null, new Rect(RenderSize));
            owner.plan.Opacity = 1 - Math.Min(1, t * 2);
            // Give each row vertical clearance before expanding its width or
            // crossing the next column. Use the same paths in both directions.
            double lift = t + Math.Min(t, .17) * (1 - t);
            double spread = Math.Max(0, (t - .23) / .77);
            double widen = Math.Max(0, (t - .39) / .61);
            var surface = Between(Bounds(small.Surface), Bounds(big.Surface), t, lift, t);
            surface.Height += (lift - t) * (Bounds(small.Surface).Y - Bounds(big.Surface).Y);
            var radius = Design.CardRadius * (1 - t);
            dc.DrawRoundedRectangle(Paper, null, surface, radius, radius);
            // Start at the compact tint; the phase brush itself stays opaque.
            dc.PushOpacity((1 - t) * Mix(owner.playerField.Opacity, 1, Math.Min(1, t * 6)));
            dc.DrawRoundedRectangle(owner.phaseField, null, surface, radius, radius);
            dc.Pop();
            var departure = Math.Max(0, 1 - 6 * t);
            foreach (var element in small.Extras) Paint(element, Bounds(element), departure);
            if (small.Note is { } note)
            {
                var box = Bounds(note);
                box.Y += surface.Y - Bounds(small.Surface).Y;
                Paint(note, box, departure);
            }
            foreach (var element in big.Extras) Paint(element, Bounds(element), Math.Max(0, 3 * t - 2));

            Rect Label(TextBlock a, TextBlock b)
            {
                var start = Bounds(a);
                var end = Bounds(b);
                var natural = end.Width * a.FontSize / b.FontSize;
                if (a.Text == b.Text && natural <= start.Width + 1 && end.Height <= b.FontSize * 1.6)
                {
                    var target = Between(new Rect(start.X, start.Y, natural, start.Height), end, spread, lift, spread);
                    Paint(b, target);
                    return target;
                }
                // Long or different labels (e.g. break preview → break title)
                // change at zero opacity, never printing over one another.
                var box = Between(start, end, spread, lift, spread);
                Paint(a, new Rect(box.TopLeft, start.Size), Math.Max(0, 1 - 3 * t));
                // Reveal a wrapped or previously truncated title as space
                // opens up. Keep the glyph proportions of the final layout.
                var scale = Math.Min(Mix(a.FontSize / b.FontSize, 1, spread), box.Width / Math.Max(1, end.Width));
                dc.PushClip(new RectangleGeometry(box));
                var y = box.Y + Math.Max(0, box.Height - end.Height * scale) / 2;
                Paint(b, new Rect(box.X, y, end.Width * scale, end.Height * scale), Math.Clamp(3 * t - 1, 0, 1));
                dc.Pop();
                return box;
            }
            var summary = big.Summary!;
            var scroll = (ScrollViewer)summary.Parent;
            var clip = Between(Bounds(small.Surface), Bounds(scroll), t, lift, t);
            clip.Height = Mix(Bounds(small.Surface).Bottom, Bounds(scroll).Bottom, t) - clip.Y;
            var clockBox = small.Clock != null && big.Clock != null
                ? Between(Bounds(small.Clock), Bounds(big.Clock), spread, t, spread) : Rect.Empty;
            if (!clockBox.IsEmpty && t > .33)
                clip.Height = Math.Clamp(clockBox.Top - clip.Y - 2, 0, clip.Height);
            dc.PushClip(new RectangleGeometry(clip));
            Label(small.Phase, big.Phase);
            var topic = Label(small.Topic, big.Topic);
            var arrival = Math.Max(0, 3 * t - 2);
            foreach (var element in summary.Children.OfType<FrameworkElement>().Skip(2))
            {
                var box = Bounds(element);
                box.Y += scroll.VerticalOffset > 0 ? clip.Bottom - Bounds(scroll).Bottom :
                    topic.Bottom - Bounds(big.Topic).Bottom;
                Paint(element, box, arrival);
            }
            dc.Pop();
            if (!clockBox.IsEmpty && big.Clock is { } digits)
            {
                var signal = owner.phaseInk.Color;
                var tint = new SolidColorBrush(signal + (Ink.Color - signal) * (float)t);
                Paint(digits, clockBox, tint: tint);
            }
            if (small.Strip is { } strip && big.Strip is { } bar)
            {
                var rail = Between(Bounds(strip), Bounds(bar), widen, t, widen);
                Paint(bar, rail);
                if (big.Timing is { } timing)
                {
                    var box = Bounds(timing);
                    box.Y += rail.Y - Bounds(bar).Y;
                    Paint(timing, box, arrival);
                }
            }
            // Widen around the join so the two faces always retain their
            // gap. Move the pair together if a narrow pane runs out of room.
            var growth = TransportMotion.Growth(widen);
            var primary = Between(Bounds(small.Primary), Bounds(big.Primary), widen, t * t, growth);
            var finish = Between(Bounds(small.Finish), Bounds(big.Finish), widen, t * t, growth);
            finish.X = Math.Min(finish.X, surface.Right - Design.ControlGap - finish.Width);
            primary.X = finish.Left - primary.Width;
            void Transport(Button a, Button b, Rect rectangle)
            {
                rectangle.Inflate(-3, -3);
                dc.DrawRoundedRectangle(b.Background, null, rectangle, 26, 26);
                if (a.BorderThickness.Left > 0)
                {
                    dc.PushOpacity(1 - widen);
                    dc.DrawRoundedRectangle(null, new Pen(a.BorderBrush, a.BorderThickness.Left), rectangle, 26, 26);
                    dc.Pop();
                }
                var pair = (StackPanel)b.Content;
                var icon = (FrameworkElement)pair.Children[0];
                var label = (TextBlock)pair.Children[1];
                var end = Bounds(b);
                var required = pair.ActualWidth + b.Padding.Left + b.Padding.Right;
                var (offset, opacity) = TransportMotion.Reveal(widen, a.ActualWidth - 6, end.Width - 6, required);
                double x = rectangle.X + rectangle.Width / 2, y = rectangle.Y + rectangle.Height / 2;
                double dx = x - (end.X + end.Width / 2), dy = y - (end.Y + end.Height / 2);
                var glyph = Bounds(icon);
                glyph.X = Mix(x - glyph.Width / 2, glyph.X + dx, offset);
                glyph.Y += dy;
                Paint(icon, glyph);
                var text = Bounds(label);
                text.Offset(dx, dy);
                Paint(label, text, opacity);
            }
            Transport(small.Primary, big.Primary, primary);
            Transport(small.Finish, big.Finish, finish);
            var secondary = Bounds(big.Secondary!);
            secondary.Y += primary.Bottom - Bounds(big.Primary).Bottom;
            // Stacked secondary actions can still be crossing the bottom
            // edge when the first row is clear. Fade the group in together.
            var clearance = Math.Clamp((surface.Bottom - secondary.Bottom) / Design.ControlGap, 0, 1);
            Paint(big.Secondary!, secondary, arrival * clearance);
        }
    }
}
