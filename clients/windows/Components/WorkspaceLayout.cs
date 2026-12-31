using System;

namespace Planner.Components;

// Use the client area (excluding the native window frame) for navigation,
// and the actual reading column for controls inside the pane.
readonly record struct WorkspaceLayout(int Sidebar, int Gutter)
{
    internal bool Compact => Sidebar == Design.RailWidth;
    internal int Inset => Compact ? Design.RailInset : Design.SidebarInset;
    internal static WorkspaceLayout At(double width) => width switch
    {
        < Design.SidebarThreshold => new(Design.RailWidth, 16),
        < Design.SidebarMedium => new(Design.SidebarWidth, 20),
        < Design.SidebarWide => new(Design.SidebarMediumWidth, 28),
        _ => new(Design.SidebarWideWidth, Design.DesktopGutter)
    };

    // The Action template has three units of transparent hit area per side.
    internal const int TransportTarget = Design.DesktopTarget + 6;
    internal static PlayerLayout PlayerAt(double columnWidth, double textWidth) =>
        columnWidth < 3 * TransportTarget + 40 + textWidth ? PlayerLayout.Stacked :
        columnWidth < Design.PlayerWrapWidth ? PlayerLayout.Compact : PlayerLayout.Standard;

    // WPF rounds the extent and viewport independently of the text offset.
    // ScrollToEnd can therefore leave a fraction of a DIP with no usable travel.
    internal static bool AtScrollEdge(double offset, double viewport, double extent, int wheelDelta) =>
        (wheelDelta > 0 ? offset : extent - viewport - offset) < 1;
}

enum PlayerLayout { Stacked, Compact, Standard }

// All three values depend only on the displayed frame, including during
// a drag or a reversal. Finish growing early enough to leave travel for
// the glyph even when the padded caption needs the entire expanded width.
static class TransportMotion
{
    internal static double Growth(double progress) => Math.Min(1, 2 * progress);

    internal static (double Icon, double Opacity) Reveal(double progress, double compact, double expanded, double required)
    {
        double fit = .5 * Math.Clamp((required - compact) / (expanded - compact), 0, 1);
        double reveal = (progress - fit) / (1 - fit);
        static double Ease(double value)
        {
            double x = Math.Clamp(value, 0, 1);
            return x * x * (3 - 2 * x);
        }
        // Keep the verb at its native position. Leave the full icon gap
        // before drawing any letters, including when traversing backwards.
        return (Ease(reveal / .6), Ease((reveal - .6) / .4));
    }
}
