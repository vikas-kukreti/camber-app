using System;
using System.Collections.Generic;
using System.Windows.Media;

namespace Planner.Components;

static class Theme
{
    // Update shared brushes in place so an open editor keeps its draft and focus.
    static bool SystemDark() => Microsoft.Win32.Registry.GetValue(
        @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme", 1) is 0;
    internal static bool Dark { get; private set; } = SystemDark();
    static readonly List<(SolidColorBrush brush, Func<bool, string> role)> palette = new();
    static SolidColorBrush Swatch(Func<bool, string> role, double opacity = 1)
    {
        var brush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(role(Dark))) { Opacity = opacity };
        palette.Add((brush, role));
        return brush;
    }

    internal static bool RefreshTheme()
    {
        var next = SystemDark();
        if (Dark == next) return false;
        Dark = next;
        foreach (var (brush, role) in palette) brush.Color = (Color)ColorConverter.ConvertFromString(role(Dark));
        return true;
    }

    internal static readonly SolidColorBrush Paper = Swatch(Design.Canvas), Ink = Swatch(Design.Ink),
        Muted = Swatch(Design.Muted), CalendarMuted = Swatch(Design.CalendarMuted), Surface = Swatch(Design.Surface),
        Edge = Swatch(Design.Edge), Danger = Swatch(Design.Danger),
        TaskDetail = Swatch(Design.TaskDetail), TaskField = Swatch(Design.TaskField),
        TaskPlay = Swatch(Design.TaskPlay), TaskPlayInk = Swatch(Design.TaskPlayInk),
        Secondary = Swatch(Design.Selection), ActionFill = Swatch(Design.ActionFill),
        White = Brushes.White, Accent = Swatch(Design.FocusSignal),
        Paused = Swatch(Design.PauseSignal), Resting = Swatch(Design.BreakSignal),
        FocusField = Swatch(Design.FocusField), PauseField = Swatch(Design.PauseField), BreakField = Swatch(Design.BreakField);
    internal static readonly SolidColorBrush FeaturedField = Swatch(Design.FeaturedField),
        FeaturedInk = Swatch(Design.FeaturedInk), FeaturedDetail = Swatch(Design.FeaturedDetail),
        FeaturedSignal = Swatch(Design.FeaturedSignal), FeaturedPlayInk = Swatch(Design.FeaturedPlayInk);
    internal static readonly SolidColorBrush ImmersiveTopic = Swatch(Design.ImmersiveTopic),
        ImmersiveDigits = Swatch(Design.ImmersiveDigits);
    // Separate brushes keep the input, glyphs and focus ring fully opaque.
    internal static readonly SolidColorBrush CaptureFill = Swatch(Design.Surface), CaptureEdge = Swatch(Design.Edge);
    // The selected break preset can scroll directly behind Back in narrow windows.
    internal static readonly SolidColorBrush BackFill = Swatch(Design.Canvas, .84);

    internal static readonly FontFamily Body = new(new Uri("pack://application:,,,/"), "./font/#Google Sans, Segoe UI");

    // WPF scales DIPs for display DPI. Explicit font sizes also need to
    // respect the independent Windows Accessibility → Text size preference.
    static readonly double textScale = Microsoft.Win32.Registry.GetValue(
        @"HKEY_CURRENT_USER\Software\Microsoft\Accessibility", "TextScaleFactor", 100) is int percent
        ? Math.Clamp(percent, 100, 225) / 100d : 1;
    internal static double TypeSize(double size) => size * textScale;
}
