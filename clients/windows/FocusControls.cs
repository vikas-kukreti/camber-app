using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Linq;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;

namespace Planner;

sealed partial class Agenda
{
    static void MarkChoice(Button choice, bool selected)
    {
        choice.Background = selected ? Accent : Paper;
        choice.BorderThickness = new Thickness(selected ? 0 : 1);
        choice.Foreground = selected ? Paper : Ink;
        AutomationProperties.SetItemStatus(choice, selected ? "Selected" : "");
    }

    void DescribeStart(Button button, int minutes, string? title = null)
    {
        var timing = FocusPlan.Preview(state!, minutes);
        button.ToolTip = title == null ? timing : $"{title}\n{timing}";
        AutomationProperties.SetHelpText(button, timing);
    }

    void DurationField(StackPanel body, TextBox duration, CheckBox? skip = null)
    {
        if (skip == null) Field(body, "Estimate · minutes (optional)", duration, Symbol.Clock);
        var presets = new UniformGrid { Rows = 1, Margin = new Thickness(-3, 6, -3, 0) };
        foreach (int n in new[] { 5, 15, 25, 45 })
        {
            var chip = Btn($"{n} min", () => duration.Text = n.ToString());
            chip.Padding = new Thickness(4);
            AutomationProperties.SetName(chip, $"{n} minutes");
            void Highlight() => MarkChoice(chip, int.TryParse(duration.Text, out var minutes) && minutes == n);
            duration.TextChanged += (_, _) => Highlight();
            Highlight();
            presets.Children.Add(chip);
        }
        body.Children.Add(presets);
        if (skip != null && (int)state!["rest"]! > 0) body.Children.Add(skip);
        var preview = Text("", Design.Metadata, Muted);
        if (skip != null) preview.TextAlignment = TextAlignment.Center;
        preview.Margin = new Thickness(0, 6, 0, 0);
        AutomationProperties.SetLiveSetting(preview, AutomationLiveSetting.Polite);
        void Refresh()
        {
            if (skip == null && string.IsNullOrWhiteSpace(duration.Text))
            {
                preview.Foreground = Muted;
                preview.Text = preferredMinutes == 0 ? "Play counts up until you stop." :
                    $"Play uses your default {preferredMinutes}-minute timer.";
                AutomationProperties.SetHelpText(duration, preview.Text);
                return;
            }
            bool valid = int.TryParse(duration.Text, out var minutes) && minutes is >= 1 and <= 1440;
            preview.Foreground = valid ? Muted : Danger;
            preview.Text = !valid ? Design.DurationRange :
                skip == null && preferredMinutes == 0 ? "Play counts up until you stop, even with an estimate." :
                FocusPlan.Preview(state!, minutes, skip?.IsChecked == true);
            AutomationProperties.SetHelpText(duration, preview.Text);
        }
        duration.TextChanged += (_, _) => Refresh();
        if (skip != null) skip.Click += (_, _) => Refresh();
        Refresh();
        body.Children.Add(preview);
    }

    Button DurationButton()
    {
        var button = Btn(Glyph(Symbol.Down, Ink), ChooseDuration, Surface);
        button.Padding = new Thickness(4);
        button.ToolTip = Design.FocusDuration;
        AutomationProperties.SetName(button, Design.FocusDuration);
        return button;
    }

    void ChooseDuration() => ChooseDuration(null);

    void ChooseDuration(JsonNode? suggested)
    {
        if (state == null || session != null) return;
        var body = new StackPanel();
        var heading = Text(Design.FocusDuration, Design.SummaryTitle);
        heading.TextAlignment = TextAlignment.Center;
        body.Children.Add(heading);
        var duration = new TextBox { Text = Design.DefaultMinutes.ToString(), FontSize = 38,
            FontFamily = Body, TextAlignment = TextAlignment.Center, MinHeight = 62 };
        AutomationProperties.SetName(duration, "Focus duration in minutes");
        var counter = new StackPanel { Width = 146, Margin = new Thickness(12, 0, 12, 0) };
        counter.Children.Add(InputFrame(duration));
        var unit = Text("minutes", Design.Metadata, Muted);
        unit.TextAlignment = TextAlignment.Center;
        counter.Children.Add(unit);
        void Adjust(int by)
        {
            int current = int.TryParse(duration.Text, out var n) ? Math.Clamp(n, 1, 1440) : Design.DefaultMinutes;
            duration.Text = Math.Clamp(current + by, 1, 1440).ToString();
            duration.SelectAll();
        }
        Button Step(int by)
        {
            var control = Btn(Glyph(by > 0 ? Symbol.Add : Symbol.Minus, Accent), () => Adjust(by), Surface, Accent);
            control.Padding = new Thickness(5);
            control.VerticalAlignment = VerticalAlignment.Center;
            control.ToolTip = by > 0 ? "Add 5 minutes" : "Subtract 5 minutes";
            AutomationProperties.SetName(control, control.ToolTip.ToString());
            return control;
        }
        duration.PreviewKeyDown += (_, e) =>
        {
            if (Keyboard.Modifiers != ModifierKeys.None || e.Key is not (Key.Up or Key.Down)) return;
            Adjust(e.Key == Key.Up ? 5 : -5);
            e.Handled = true;
        };
        var timed = new StackPanel();
        var adjust = ReadingRow(counter, Step(-5), counter, Step(5));
        adjust.HorizontalAlignment = HorizontalAlignment.Center;
        adjust.Margin = new Thickness(0, 16, 0, 12);
        timed.Children.Add(adjust);
        var skip = new CheckBox { Content = "Skip breaks for this session", Foreground = Ink,
            VerticalContentAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center,
            MinHeight = Design.DesktopTarget, FontSize = 15 };
        DurationField(timed, duration, skip);
        var countUp = new CheckBox { Content = "Count up until I stop", IsChecked = preferredMinutes == 0, MinHeight = Design.DesktopTarget,
            Foreground = Ink, VerticalContentAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
        body.Children.Add(countUp);
        var durationGroup = GroupFrame(timed);
        body.Children.Add(durationGroup);
        var hint = Text("Starts immediately. No time limit or automatic breaks.", Design.Metadata, Muted);
        void ShowMode()
        {
            durationGroup.Visibility = countUp.IsChecked == true ? Visibility.Collapsed : Visibility.Visible;
            hint.Visibility = countUp.IsChecked == true ? Visibility.Visible : Visibility.Collapsed;
        }
        countUp.Click += (_, _) => ShowMode();
        ShowMode();
        body.Children.Add(hint);
        var tasks = FocusPlan.Choices(state["tasks"]!.AsArray().OfType<JsonNode>(), Today, suggested?["id"]?.ToString()).ToList();
        var picker = new ComboBox { VerticalContentAlignment = VerticalAlignment.Center };
        picker.Items.Add("Without a task");
        foreach (var task in tasks)
            picker.Items.Add($"{task["title"]}" + ((int)task["minutes"]! > 0 ? $" · {task["minutes"]} min" : "") +
                (task["day"]!.ToString() == Today ? "" : " · " + (task["day"]!.ToString() == "" ? Design.Inbox : task["day"])));
        picker.SelectionChanged += (_, _) =>
        {
            var fallback = preferredMinutes == 0 ? Design.DefaultMinutes : preferredMinutes;
            duration.Text = picker.SelectedIndex > 0 ? FocusPlan.Minutes(tasks[picker.SelectedIndex - 1], fallback).ToString()
                : fallback.ToString();
        };
        int index = suggested == null ? 0 : 1 + tasks.FindIndex(t => t["id"]!.ToString() == suggested["id"]!.ToString());
        if (suggested != null && index == 0)
        {
            ShowProblem("This task is no longer available today.", Design.FocusDuration);
            return;
        }
        picker.SelectedIndex = index;
        Field(body, "Task", picker);
        var actions = new DockPanel();
        var dialog = Sheet(Design.FocusDuration, body, this, actions);
        var cancel = Btn("Cancel", null, Surface);
        cancel.IsCancel = true;
        Docked(actions, cancel, Dock.Left);
        bool busy = false;
        dialog.Closing += (_, e) => e.Cancel = busy;
        var start = SymbolButton(Symbol.Play, Design.StartFocus, async () =>
        {
            if (busy) return;
            bool unlimited = countUp.IsChecked == true;
            int minutes = 0;
            if (!unlimited && (!int.TryParse(duration.Text, out minutes) || minutes is < 1 or > 1440))
            { duration.Focus(); duration.SelectAll(); return; }
            var task = picker.SelectedIndex > 0 ? tasks[picker.SelectedIndex - 1] : null;
            bool skipBreaks = skip.IsChecked == true;
            busy = true;
            body.IsEnabled = actions.IsEnabled = false;
            bool success = unlimited
                ? task == null ? await Send(new { op = "free", countUp = true, today = Today })
                : await Send(new { op = "start", target = task["id"], version = task["version"], countUp = true, today = Today })
                : task == null
                ? await Send(new { op = "free", minutes, skipBreaks, today = Today })
                : await Send(new { op = "start", target = task["id"], version = task["version"], minutes, skipBreaks, today = Today });
            busy = false;
            body.IsEnabled = actions.IsEnabled = true;
            if (success) dialog.DialogResult = true;
        }, Accent, Paper);
        start.MinHeight = 50;
        start.IsDefault = true;
        actions.Children.Add(start);
        dialog.Loaded += (_, _) =>
        {
            if (countUp.IsChecked == true) countUp.Focus();
            else { duration.Focus(); duration.SelectAll(); }
        };
        dialog.ShowDialog();
    }

    static Border GroupFrame(StackPanel content) => new()
    {
        Child = content, Background = Surface, CornerRadius = new CornerRadius(Design.CardRadius),
        Padding = new Thickness(16, 10, 16, 14), Margin = new Thickness(0, 0, 0, 14)
    };

    static StackPanel SettingsGroup(StackPanel body)
    {
        var group = new StackPanel();
        body.Children.Add(GroupFrame(group));
        return group;
    }

    static void Rule(StackPanel group) => group.Children.Add(new Border
    {
        Height = 1, Margin = new Thickness(0, 7, 0, 7), Background = Edge, Opacity = .7
    });

    static CheckBox SettingSwitch(string label) => new()
    {
        Content = label, MinHeight = Design.DesktopTarget, Foreground = Ink, FontSize = 15,
        HorizontalAlignment = HorizontalAlignment.Stretch,
        Background = Accent, BorderBrush = Muted, VerticalContentAlignment = VerticalAlignment.Center,
        Template = (ControlTemplate)Application.Current.FindResource("SettingSwitch")
    };

    Action FocusSettings(StackPanel root)
    {
        var body = SettingsGroup(root);
        Action refresh = () => { };
        void BreakLength()
        {
            var group = new UniformGrid { Rows = 1, Margin = new Thickness(-3, 6, -3, 0) };
            var title = Text(Design.BreakAfter);
            body.Children.Add(title);
            body.Children.Add(group);
            bool saving = false;
            foreach (var minutes in new[] { 0, 5, 10 })
            {
                var label = minutes == 0 ? "Off" : $"{minutes} min";
                var choice = Btn(label, async () =>
                {
                    if (saving || (int)state!["rest"]! == minutes) return;
                    saving = true;
                    await Send(new { op = "rest", minutes });
                    saving = false;
                });
                AutomationProperties.SetName(choice, $"{Design.BreakAfter}, {label}");
                group.Children.Add(choice);
                refresh += () => MarkChoice(choice, (int)state!["rest"]! == minutes);
            }
        }
        void Goal()
        {
            int Selected() => (int?)state!["goal"] ?? 0;
            var goals = new[] { 0, 25, 30, 60, 90, 120, 180, 240, Selected() }.Distinct().Order();
            var box = new ComboBox
            {
                ItemsSource = goals.Select(n => new { Value = n, Label = n == 0 ? "Off" : $"{n} min" }),
                DisplayMemberPath = "Label", SelectedValuePath = "Value", SelectedValue = Selected(),
                MinHeight = Design.DesktopTarget, MinWidth = 130, VerticalContentAlignment = VerticalAlignment.Center
            };
            AutomationProperties.SetName(box, FocusPlan.Goal);
            var label = Text(FocusPlan.Goal);
            body.Children.Add(ReadingRow(label, label, PickerFrame(box)));
            bool saving = false;
            box.SelectionChanged += async (_, _) =>
            {
                if (saving || box.SelectedValue is not int minutes || minutes == Selected()) return;
                saving = true;
                await Send(new { op = "goal", minutes });
                box.SelectedValue = Selected();
                saving = false;
            };
            refresh += () => { if (!saving) box.SelectedValue = Selected(); };
        }
        void ToggleSetting(string op, string label, string? hint = null)
        {
            var control = SettingSwitch(label);
            bool saving = false;
            void Update()
            {
                if (!saving) control.IsChecked = (bool?)state![op] == true;
                control.IsEnabled = op != "intervals" || (int)state!["rest"]! > 0;
            }
            // UI Automation's Toggle pattern changes IsChecked without
            // raising Click. Ignore refreshes that reflect the saved value.
            async void Changed(object sender, RoutedEventArgs e)
            {
                if (saving || control.IsChecked == ((bool?)state![op] == true)) return;
                saving = true;
                await Send(new { op, value = control.IsChecked == true });
                saving = false;
                Update();
            }
            control.Checked += Changed;
            control.Unchecked += Changed;
            refresh += Update;
            body.Children.Add(control);
            if (hint == null) return;
            AutomationProperties.SetHelpText(control, hint);
            var detail = Text(hint, Design.Metadata, Muted);
            detail.Margin = new Thickness(0, 0, 0, 6);
            body.Children.Add(detail);
        }
        var defaults = new ComboBox
        {
            ItemsSource = DefaultChoices.Select(n => new { Value = n, Label = n == 0 ? "Count up" : $"{n} min" }),
            DisplayMemberPath = "Label", SelectedValuePath = "Value", SelectedValue = preferredMinutes,
            VerticalContentAlignment = VerticalAlignment.Center, MinWidth = 130, MinHeight = Design.DesktopTarget
        };
        AutomationProperties.SetName(defaults, "Default timer");
        var timerLabel = Text("Default timer");
        body.Children.Add(ReadingRow(timerLabel, timerLabel, PickerFrame(defaults)));
        var description = Text("", Design.Metadata, Muted);
        description.Margin = new Thickness(0, 6, 0, 4);
        void Describe()
        {
            description.Text = preferredMinutes == 0 ?
                "On this device, Play counts up even for tasks with estimates. No automatic breaks." :
                "On this device, Play uses the task’s total focus estimate. Without an estimate, it starts this timer.";
            AutomationProperties.SetHelpText(defaults, description.Text);
        }
        Describe();
        body.Children.Add(description);
        defaults.SelectionChanged += (_, _) =>
        {
            if (defaults.SelectedValue is not int value) return;
            preferredMinutes = value;
            StoreTimerPreference("PreferredMinutes", value);
            Describe();
            needsDraw = true;
        };
        Rule(body);
        var hide = SettingSwitch("Hide timer digits");
        hide.IsChecked = hideTime;
        hide.Checked += (_, _) => { if (!hideTime) ToggleTime(); };
        hide.Unchecked += (_, _) => { if (hideTime) ToggleTime(); };
        body.Children.Add(hide);
        Rule(body);
        BreakLength();
        ToggleSetting("intervals", "Break every 30 min", "Choose a break length above. Longer sessions resume automatically between breaks.");
        Rule(body);
        ToggleSetting("keepOpen", "Keep tasks open", "When time runs out, leave the task open until you finish it.");
        body = SettingsGroup(root);
        ToggleSetting("sounds", Design.TimerSounds);
        Rule(body);
        WindowsNotifications(body);
        body = SettingsGroup(root);
        Goal();
        Rule(body);
        ReminderSetting(body);
        return refresh;
    }

    void WindowsNotifications(StackPanel body)
    {
        // FocusSessionManager.TryStartFocusSession requires a Microsoft
        // Limited Access Feature token. Leave Windows settings under user control.
        bool windows11 = OperatingSystem.IsWindowsVersionAtLeast(10, 0, 22000);
        string feature = windows11 ? "Do not disturb" : "Focus assist";
        var open = Btn($"Open Windows {feature} settings", () =>
        {
            try
            {
                Process.Start(new ProcessStartInfo(windows11 ? "ms-settings:notifications" : "ms-settings:quiethours")
                    { UseShellExecute = true });
            }
            catch (Exception e) when (e is Win32Exception or InvalidOperationException)
            {
                ShowProblem("Open Windows Settings → System → " + (windows11 ? "Notifications." : "Focus assist."), feature);
            }
        }, Brushes.Transparent, Accent);
        open.Padding = new Thickness(0);
        open.HorizontalAlignment = HorizontalAlignment.Left;
        body.Children.Add(open);
        body.Children.Add(Text($"Choose quiet hours in Windows. {Brand.Name} can’t switch {feature} on or off automatically.",
            Design.Metadata, Muted));
    }
}
