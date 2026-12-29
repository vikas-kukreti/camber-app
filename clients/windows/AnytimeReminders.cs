using System;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace Planner;

sealed partial class Agenda
{
    readonly DispatcherTimer reminder = new();
    DateTime? armed, reminded;
    string? morningId;
    bool reminderBalloon;

    // NotifyIcon has one click event for the whole tray icon. Replace the
    // destination whenever another notification takes the reminder's place.
    void Notify(string title, string text, int timeout = 5000, bool warning = false, bool anytime = false)
    {
        reminderBalloon = anytime;
        tray.ShowBalloonTip(timeout, title, text, warning ? Forms.ToolTipIcon.Warning : Forms.ToolTipIcon.Info);
    }

    void OpenNotification()
    {
        bool morning = reminderBalloon;
        reminderBalloon = false;
        Restore();
        if (morning) OpenToday();
    }

    async void OpenToday()
    {
        // Never discard a pending editor or Settings draft to show Today.
        if (OwnedWindows.OfType<Window>().FirstOrDefault(w => w.IsVisible) is { } dialog)
        {
            dialog.Closed += (_, _) => Dispatcher.InvokeAsync(OpenToday);
            dialog.Activate();
            return;
        }
        if (overlay != null)
        {
            overlay.Closed += (_, _) => Dispatcher.InvokeAsync(OpenToday);
            overlay.Close();
            return;
        }
        if (state?["breakPrompt"] is { } target && !await Send(new { op = "dismissBreak", target })) return;
        if (state == null) return;
        calendarOpen = monthOpen = false;
        var task = FocusPlan.MorningTask(state, Today);
        morningId = task?["id"]?.ToString();
        RevealTask(morningId, DateTime.Today);
    }

    void PowerChanged(object sender, PowerModeChangedEventArgs args)
    {
        if (args.Mode == PowerModes.Resume) Dispatcher.InvokeAsync(() =>
        {
            ScheduleReminder();
            RecheckSync();
        });
    }

    // Independent of the visible clock: closing the window keeps the tray running.
    void ScheduleReminder()
    {
        reminder.Stop();
        var previous = armed;
        armed = null;
        if (state == null || (int)state["reminder"]! < 0) return;
        int minute = (int)state["reminder"]!;
        var counts = state["anytime"]!.AsObject();
        var now = DateTimeOffset.Now;
        var today = now.Date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
        foreach (var entry in counts.Where(e => string.CompareOrdinal(e.Key, today) >= 0).OrderBy(e => e.Key))
        {
            var date = DateTime.ParseExact(entry.Key, "yyyy-MM-dd", CultureInfo.InvariantCulture);
            if (date == reminded) continue;
            var target = date.AddMinutes(minute);
            if (target <= now.DateTime)
            {
                // A task added after today's time should not trigger a late alert.
                if (previous == target)
                {
                    reminded = date;
                    int count = (int)entry.Value!;
                    Notify(count == 1 ? "1 Anytime task today" : $"{count} Anytime tasks today",
                        "Open Today for a suggested task.", anytime: true);
                }
                continue;
            }
            armed = target;
            var delay = new DateTimeOffset(target) - now;
            // Revisit long intervals daily and stay within DispatcherTimer's range.
            reminder.Interval = TimeSpan.FromSeconds(Math.Clamp(delay.TotalSeconds, 1, 86400));
            reminder.Start();
            return;
        }
    }

    void ReminderSetting(StackPanel body)
    {
        int minute = (int)state!["reminder"]!;
        var row = new DockPanel { LastChildFill = false, Margin = new Thickness(0, 6, 0, 0) };
        var enabled = new CheckBox
        {
            Content = Design.AnytimeReminder, Foreground = Ink, FontSize = 15,
            VerticalContentAlignment = VerticalAlignment.Center, IsChecked = minute >= 0
        };
        row.Children.Add(enabled);
        ComboBox Picker(string label, int size, int index)
        {
            var box = new ComboBox
            {
                ItemsSource = Enumerable.Range(0, size).Select(n => n.ToString("00")),
                SelectedIndex = index, IsEnabled = minute >= 0, MinWidth = 68, MinHeight = Design.DesktopTarget,
                VerticalContentAlignment = VerticalAlignment.Center
            };
            System.Windows.Automation.AutomationProperties.SetName(box, label);
            Docked(row, box, Dock.Right);
            return box;
        }
        int initial = minute < 0 ? 540 : minute;
        var minutes = Picker("Reminder minute", 60, initial % 60);
        var colon = Text(" : ");
        colon.VerticalAlignment = VerticalAlignment.Center;
        Docked(row, colon, Dock.Right);
        var hours = Picker("Reminder hour (24-hour clock)", 24, initial / 60);
        bool updating = false;
        async void Save(object sender, RoutedEventArgs args)
        {
            if (updating) return;
            updating = true;
            row.IsEnabled = false;
            int value = enabled.IsChecked == true ? hours.SelectedIndex * 60 + minutes.SelectedIndex : -1;
            await Send(new { op = "reminder", minute = value });
            minute = (int)state["reminder"]!;
            enabled.IsChecked = hours.IsEnabled = minutes.IsEnabled = minute >= 0;
            if (minute >= 0)
            {
                hours.SelectedIndex = minute / 60;
                minutes.SelectedIndex = minute % 60;
            }
            row.IsEnabled = true;
            updating = false;
        }
        enabled.Click += Save;
        hours.SelectionChanged += Save;
        minutes.SelectionChanged += Save;
        body.Children.Add(row);
    }
}
