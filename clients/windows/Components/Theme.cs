using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Documents;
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

    // Bind templates directly to these brushes. WPF can freeze a brush
    // resolved through DynamicResource in a template, breaking RefreshTheme.
    public static readonly SolidColorBrush Paper = Swatch(Design.Canvas), Muted = Swatch(Design.Muted),
        Accent = Swatch(Design.FocusSignal);
    internal static readonly SolidColorBrush Ink = Swatch(Design.Ink),
        CalendarMuted = Swatch(Design.CalendarMuted), Surface = Swatch(Design.Surface),
        Edge = Swatch(Design.Edge), Danger = Swatch(Design.Danger),
        TaskDetail = Swatch(Design.TaskDetail), TaskField = Swatch(Design.TaskField),
        TaskSeparator = Swatch(Design.TaskSeparator),
        TaskPlay = Swatch(Design.TaskPlay), TaskPlayInk = Swatch(Design.TaskPlayInk),
        Secondary = Swatch(Design.Selection), ActionFill = Swatch(Design.ActionFill),
        White = Brushes.White,
        Paused = Swatch(Design.PauseSignal), Resting = Swatch(Design.BreakSignal),
        FocusField = Swatch(Design.FocusField), PauseField = Swatch(Design.PauseField), BreakField = Swatch(Design.BreakField);
    internal static readonly SolidColorBrush FeaturedField = Swatch(Design.FeaturedField),
        FeaturedInk = Swatch(Design.FeaturedInk), FeaturedDetail = Swatch(Design.FeaturedDetail),
        FeaturedSignal = Swatch(Design.FeaturedSignal), FeaturedPlayInk = Swatch(Design.FeaturedPlayInk);
    internal static readonly SolidColorBrush ImmersiveTopic = Swatch(Design.ImmersiveTopic),
        ImmersiveDigits = Swatch(Design.ImmersiveDigits);
    // Separate brushes keep the input, glyphs and focus ring fully opaque.
    internal static readonly SolidColorBrush CaptureFill = Swatch(Design.Surface), CaptureEdge = Swatch(Design.Edge),
        NoticeFill = Swatch(Design.Selection);
    internal static readonly SolidColorBrush SidebarSelection = Swatch(Design.FocusSignal, .13);
    internal static readonly SolidColorBrush ComposerPaper = Swatch(dark => dark ? Design.Surface(true) : Design.Canvas(false)),
        ComposerFill = Swatch(dark => dark ? Design.Selection(true) : Design.Surface(false)),
        ComposerSelection = Swatch(Design.FocusSignal, .11);

    internal static readonly FontFamily Body = new(new Uri("pack://application:,,,/"), "./font/#Google Sans, Segoe UI");

    // WPF scales DIPs for display DPI. Explicit font sizes also need to
    // respect the independent Windows Accessibility → Text size preference.
    static double ReadScale() => Microsoft.Win32.Registry.GetValue(
        @"HKEY_CURRENT_USER\Software\Microsoft\Accessibility", "TextScaleFactor", 100) is int percent
        ? Math.Clamp(percent, 100, 225) / 100d : 1;
    static double textScale = ReadScale();
    internal static double TypeSize(double size) => size * textScale;

    // A resource per base size updates all mounted windows, including sheets
    // and menus, without replacing a text host, selection or focused control.
    readonly record struct SizeKey(double Size);
    static readonly HashSet<SizeKey> sizes = new();
    static SizeKey FontKey(double size)
    {
        var key = new SizeKey(size);
        if (sizes.Add(key)) Application.Current.Resources[key] = TypeSize(size);
        return key;
    }
    internal static T Sized<T>(T view, double size) where T : FrameworkElement
    {
        view.SetResourceReference(TextElement.FontSizeProperty, FontKey(size));
        return view;
    }
    internal static void SizeRun(Run run, double size) =>
        run.SetResourceReference(TextElement.FontSizeProperty, FontKey(size));

    // Only layout calculations (reserved widths, breakpoints etc.) need
    // callbacks. Detach them with the owning view, including recycled rows.
    static event Action? TypeChanged;
    internal static void OnTypeChange(FrameworkElement view, Action update)
    {
        var applied = textScale;
        void Apply()
        {
            applied = textScale;
            update();
        }
        view.Loaded += (_, _) =>
        {
            TypeChanged -= Apply;
            TypeChanged += Apply;
            if (applied != textScale) Apply();
        };
        view.Unloaded += (_, _) => TypeChanged -= Apply;
    }
    internal static void RefreshType()
    {
        var scale = ReadScale();
        if (scale == textScale) return;
        textScale = scale;
        foreach (var key in sizes) Application.Current.Resources[key] = TypeSize(key.Size);
        TypeChanged?.Invoke();
    }
}
