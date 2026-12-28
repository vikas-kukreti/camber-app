using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;

namespace Planner;

sealed partial class Agenda
{
    static void MarkChoice(Button choice, bool selected)
    {
        choice.Background = selected ? ActionFill : Surface;
        choice.BorderThickness = new Thickness(selected ? 0 : 1);
        choice.Foreground = selected ? White : Ink;
        AutomationProperties.SetItemStatus(choice, selected ? "Selected" : "");
    }

    void DescribeStart(Button button, int minutes, string? title = null)
    {
        var timing = FocusPlan.Preview(state!, minutes);
        button.ToolTip = title == null ? timing : $"{title}\n{timing}";
        AutomationProperties.SetHelpText(button, timing);
    }

    void DurationField(StackPanel body, TextBox duration, bool quick = false)
    {
        Field(body, quick ? "Custom minutes" : Design.FocusDuration + " (min)", duration);
        var presets = new UniformGrid { Rows = 1 };
        foreach (int n in quick ? new[] { 15, 25, 45 } : Design.Presets)
        {
            var chip = Btn($"{n} min", () => duration.Text = n.ToString());
            AutomationProperties.SetName(chip, $"{n} minutes");
            void Highlight() => MarkChoice(chip, int.TryParse(duration.Text, out var minutes) && minutes == n);
            duration.TextChanged += (_, _) => Highlight();
            Highlight();
            presets.Children.Add(chip);
        }
        body.Children.Add(presets);
        var preview = Text("", Design.Metadata, Muted);
        preview.Margin = new Thickness(0, 6, 0, 0);
        AutomationProperties.SetLiveSetting(preview, AutomationLiveSetting.Polite);
        void Refresh()
        {
            bool valid = int.TryParse(duration.Text, out var minutes) && minutes is >= 1 and <= 1440;
            preview.Foreground = valid ? Muted : Danger;
            preview.Text = valid ? FocusPlan.Preview(state!, minutes) : Design.DurationRange;
            AutomationProperties.SetHelpText(duration, preview.Text);
        }
        duration.TextChanged += (_, _) => Refresh();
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

    void ChooseDuration()
    {
        var body = new StackPanel();
        var duration = new TextBox { Text = Design.DefaultMinutes.ToString() };
        DurationField(body, duration, quick: true);
        var actions = new WrapPanel { HorizontalAlignment = HorizontalAlignment.Right };
        var dialog = Sheet(Design.FocusDuration, body, this, actions);
        var cancel = Btn("Cancel", null, Surface);
        cancel.IsCancel = true;
        actions.Children.Add(cancel);
        int minutes = 0;
        var start = Btn(Design.StartFocus, () =>
        {
            if (int.TryParse(duration.Text, out minutes) && minutes is >= 1 and <= 1440)
                dialog.DialogResult = true;
            else { duration.Focus(); duration.SelectAll(); }
        }, ActionFill, White);
        start.IsDefault = true;
        actions.Children.Add(start);
        dialog.Loaded += (_, _) => { duration.Focus(); duration.SelectAll(); };
        if (dialog.ShowDialog() == true) StartPomodoro(minutes);
    }

    Action FocusSettings(StackPanel body)
    {
        Action refresh = () => { };
        void BreakLength()
        {
            var group = new UniformGrid { Rows = 1 };
            Field(body, Design.BreakAfter, group);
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
            body.Children.Add(ReadingRow(label, label, box));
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
            var control = new CheckBox
            {
                Content = label, MinHeight = Design.DesktopTarget, VerticalContentAlignment = VerticalAlignment.Center,
                Foreground = Ink, FontSize = 15
            };
            bool saving = false;
            void Update()
            {
                if (!saving) control.IsChecked = (bool?)state![op] == true;
                control.IsEnabled = op != "intervals" || (int)state!["rest"]! > 0;
            }
            control.Click += async (_, _) =>
            {
                if (saving) return;
                saving = true;
                await Send(new { op, value = control.IsChecked == true });
                saving = false;
                Update();
            };
            refresh += Update;
            body.Children.Add(control);
            if (hint == null) return;
            AutomationProperties.SetHelpText(control, hint);
            var detail = Text(hint, Design.Metadata, Muted);
            detail.Margin = new Thickness(0, 0, 0, 6);
            body.Children.Add(detail);
        }
        BreakLength();
        ToggleSetting("intervals", "Break every 30 min", "Choose a break length above. Longer sessions resume automatically between breaks.");
        ToggleSetting("keepOpen", "Keep tasks open", "When time runs out, leave the task open until you finish it.");
        Goal();
        ToggleSetting("sounds", Design.TimerSounds);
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
        }, Paper, Accent);
        open.Padding = new Thickness(0);
        open.HorizontalAlignment = HorizontalAlignment.Left;
        body.Children.Add(open);
        body.Children.Add(Text($"Choose quiet hours in Windows. {Brand.Name} can’t switch {feature} on or off automatically.",
            Design.Metadata, Muted));
    }
}
