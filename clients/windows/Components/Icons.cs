using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using IconPath = System.Windows.Shapes.Path;
using static Planner.Components.Theme;

namespace Planner.Components;

static partial class UI
{
    // The owning control supplies the accessible name. Use a 24-unit drawing
    // area so the outlines keep their spacing even on older Windows versions.
    internal static class Symbol
    {
        public const string Add = "M12,3V21 M3,12H21", Close = "M5,5L19,19 M5,19L19,5",
            Submit = "M12,20V4 M5,11L12,4 19,11",
            Checklist = "M2,6L4,8 8,4 M11,6H21 M2,12L4,14 8,10 M11,12H21 M2,18L4,20 8,16 M11,18H21",
            More = "M3.25,12h0.01 M12,12h0.01 M20.75,12h0.01",
            Calendar = "M6.5,5H17.5Q21,5 21,8.5V17.5Q21,21 17.5,21H6.5Q3,21 3,17.5V8.5Q3,5 6.5,5Z M8,3V7 M16,3V7 M3,10H21",
            Schedule = Calendar + " M9.5,15.5H14.5 M12,13V18",
            Progress = "M3,20H21 M6,16V10 M12,16V4 M18,16V7",
            Minus = "M3,12H21", Edit = "M4,16L16,4Q18,2 20,4Q22,6 20,8L8,20L3,21Z M14,6L18,10",
            Bulb = "M9,16C9,13 5.5,12.5 5.5,8A6.5,6.5 0 1 1 18.5,8C18.5,12.5 15,13 15,16Z M9.5,19H14.5 M11,22H13",
            Check = "M5,12L9.5,16.5 19,7", Play = "M6,5Q6,3 8,4L20,11Q21.5,12 20,13L8,20Q6,21 6,19Z",
            Ring = "M12,1.5A10.5,10.5 0 1 0 12,22.5A10.5,10.5 0 1 0 12,1.5Z",
            Checked = Ring + " M6.5,12L10,15.5 17.5,8",
            Pause = "M8,5V19 M16,5V19", Down = "M6,9L12,15 18,9", Up = "M6,15L12,9 18,15",
            Stop = "M6,5H18Q19,5 19,6V18Q19,19 18,19H6Q5,19 5,18V6Q5,5 6,5Z",
            Skip = "M4,5Q4,4 5,4.5L16,11.25Q17,12 16,12.75L5,19.5Q4,20 4,19Z M20,5V19",
            Eye = "M1,12Q12,-4 23,12Q12,28 1,12Z M8,12A4,4 0 1 1 16,12A4,4 0 1 1 8,12Z",
            Left = "M15,6L9,12 15,18", Right = "M9,6L15,12 9,18",
            Clock = "M12,2.5A9.5,9.5 0 1 0 12,21.5A9.5,9.5 0 1 0 12,2.5Z M12,6.5V12.5L16,16",
            Info = "M12,2.5A9.5,9.5 0 1 0 12,21.5A9.5,9.5 0 1 0 12,2.5Z M12,7.5V7.7 M12,11V16.5",
            Search = "M18,10.5A7.5,7.5 0 1 1 3,10.5A7.5,7.5 0 1 1 18,10.5Z M16,16L21,21",
            Inbox = "M3,13L5.5,6Q6,4.5 8,4.5H16Q18,4.5 18.5,6L21,13V17Q21,20 18,20H6Q3,20 3,17Z M3,13H8L10,16H14L16,13H21",
            Repeat = "M4,11V9Q4,6 7,6H20 M17,3L20,6 17,9 M20,13V15Q20,18 17,18H4 M7,15L4,18 7,21",
            Sun = "M12,7A5,5 0 1 0 12,17A5,5 0 1 0 12,7 M12,2V4 M12,20V22 M2,12H4 M20,12H22 M5,5L6.5,6.5 M19,19L17.5,17.5 M5,19L6.5,17.5 M19,5L17.5,6.5",
            Settings = "M3,7H7 M13,7H21 M3,17H12 M18,17H21 M7,7A3,3 0 1 0 13,7A3,3 0 1 0 7,7 M12,17A3,3 0 1 0 18,17A3,3 0 1 0 12,17";
    }

    internal static IconPath Glyph(string symbol, Brush color, double size = 21) => new()
    {
        Data = Geometry.Parse(symbol), Stroke = color, Fill = symbol is Symbol.Play or Symbol.Skip ? color : null,
        StrokeThickness = symbol switch { Symbol.More => 2.2, Symbol.Pause => 2.4, _ => 1.4 },
        StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round, StrokeLineJoin = PenLineJoin.Round,
        Width = 24, Height = 24, LayoutTransform = new ScaleTransform(size / 24, size / 24),
        VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center
    };

    static StackPanel IconLabel(string icon, string title, Brush color, out TextBlock label, double textSize)
    {
        var panel = new StackPanel { Orientation = Orientation.Horizontal };
        panel.Children.Add(Glyph(icon, color));
        label = Text(title, textSize, color);
        label.Margin = new Thickness(6, 0, 0, 0);
        panel.Children.Add(label);
        return panel;
    }
}
