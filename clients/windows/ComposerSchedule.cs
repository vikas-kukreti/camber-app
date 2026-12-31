using System;

namespace Planner;

// The preview and the save command read the same values, including a manual
// change to a date, time or estimate originally inferred from the title.
readonly record struct ComposerSchedule(int? Minute, int Minutes, string Repeat, bool InvalidTime)
{
    internal static ComposerSchedule Read(string start, string estimate, string repeat)
    {
        int? minute = null;
        bool invalidTime = false;
        if (!string.IsNullOrWhiteSpace(start))
        {
            if (TimeOnly.TryParse(start.Trim(), out var time) && time.Ticks % TimeSpan.TicksPerMinute == 0)
                minute = time.Hour * 60 + time.Minute;
            else invalidTime = true;
        }
        int minutes = string.IsNullOrWhiteSpace(estimate) ? 0 :
            int.TryParse(estimate, out var value) && value is >= 1 and <= 1440 ? value : -1;
        return new(minute, minutes, repeat, invalidTime);
    }

    internal string Preview
    {
        get
        {
            static string Clock(int minute) => $"{minute / 60 % 24:00}:{minute % 60:00}";
            var range = "";
            if (Minute is int start)
            {
                range = Clock(start);
                if (Minutes > 0)
                {
                    int end = start + Minutes;
                    range += $"–{Clock(end)}" + (end >= 1440 ? $" {Design.NextDay}" : "");
                }
            }
            if (Repeat == "none") return range;
            return (range.Length == 0 ? "" : range + " · ") + char.ToUpperInvariant(Repeat[0]) + Repeat[1..];
        }
    }
}
