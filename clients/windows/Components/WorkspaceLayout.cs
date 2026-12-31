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
}

enum PlayerLayout { Stacked, Compact, Standard }
