using System;

namespace Planner.Components;

static class ImmersiveLayout
{
    // Offsets are from the center of the screen. Cap travel for short
    // titles, and use only the measured spare space on constrained displays.
    internal static (double X, double Y) Offset(int step, double width, double height, double groupWidth, double groupHeight)
    {
        static double Travel(double extent, double content) =>
            Math.Max(0, Math.Min(extent / 4, (extent - content) / 2 - Design.ImmersiveInset));
        int position = Design.ImmersivePositions[step % Design.ImmersivePositions.Length];
        return ((position % 3 - 1) * Travel(width, groupWidth), (position / 3 - 1) * Travel(height, groupHeight));
    }
}
