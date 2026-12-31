using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Effects;
using Planner.Components;
using static Planner.Components.Theme;
using static Planner.Components.UI;

namespace Planner;

sealed partial class Agenda
{
    enum CaptureOption { Date, Estimate, Details }
    sealed record Draft(DateTime? Day, string Title = "", string Start = "", string Repeat = "none",
        string Minutes = "", string Notes = "", string Steps = "", bool Manual = false);

    // Keep the composer outside the replaceable agenda. A sync, timer tick or
    // resize must never recreate a focused field or change its destination.
    readonly Dictionary<string, Draft> drafts = new();
    readonly Grid capturePanel = new() { Visibility = Visibility.Collapsed,
        Background = new SolidColorBrush(Color.FromArgb(31, 0, 0, 0)) };
    readonly Grid captureCard = new() { MaxWidth = 504, VerticalAlignment = VerticalAlignment.Top };
    readonly ScrollViewer captureScroll = new() { Focusable = false, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    readonly TextBox captureTitle = Sized(new TextBox { FontFamily = Body }, Design.MobileTaskTitle);
    readonly DatePicker capturePicker = new();
    readonly ComboBox captureRepeat = new();
    readonly TextBox captureTime = new(), captureMinutes = new(), captureNotes = new(), captureSteps = new();
    readonly TextBlock captureSchedule = Text("", Design.Metadata, Muted);
    readonly TextBlock captureError = Text("", Design.Metadata, Danger);
    readonly Dictionary<Control, StackPanel> captureFields = new();
    Control? invalidField;
    readonly Dictionary<CaptureOption, (ComposerChip Chip, StackPanel Panel)> captureOptions = new();
    readonly Dictionary<int, ComposerChip> minuteChips = new();
    readonly Dictionary<string, ComposerChip> dayChips = new();
    CaptureOption? activeOption;
    Control? captureOpener;
    string captureDay = "";
    Draft emptyDraft = new(null);
    JsonNode? parsedCapture;
    bool loadingCapture, manualSchedule, adding;
    string? invalidCaptureDate;

    void BuildCapture()
    {
        stage.Children.Add(capturePanel);
        capturePanel.Children.Add(captureCard);
        AutomationProperties.SetName(captureCard, Design.NewTask);
        AutomationProperties.SetAutomationId(captureCard, "composer");
        KeyboardNavigation.SetTabNavigation(capturePanel, KeyboardNavigationMode.Cycle);
        KeyboardNavigation.SetControlTabNavigation(capturePanel, KeyboardNavigationMode.Cycle);
        KeyboardNavigation.SetDirectionalNavigation(capturePanel, KeyboardNavigationMode.Contained);
        capturePanel.MouseLeftButtonDown += (_, e) =>
        {
            if (e.OriginalSource != capturePanel) return;
            e.Handled = true;
            HideCapture();
        };
        capturePanel.SizeChanged += (_, _) => FitCapture();
        viewport.SizeChanged += (_, _) => FitCapture();

        // Apply the native shadow to the backing shape only. Text and the
        // edit caret stay on the normal WPF text rendering path.
        var radius = new CornerRadius(20);
        captureCard.Children.Add(new Border { CornerRadius = radius, Background = ComposerPaper,
            Effect = new DropShadowEffect { Direction = 270, ShadowDepth = 12, BlurRadius = 36, Opacity = .12 } });
        // Keep the title and submit target stationary while the fields scroll,
        // including when an inline error introduces a vertical scrollbar.
        var heading = ComposerTitle(captureTitle, () => QuickAdd(false));
        heading.Margin = new Thickness(19, 12, 12, 0);
        var form = new StackPanel { Margin = new Thickness(19, 0, 12, 10) };
        captureScroll.Content = form;
        captureCard.Children.Add(new Border { Background = ComposerPaper, BorderBrush = Edge, BorderThickness = new Thickness(1),
            CornerRadius = radius, Child = ReadingColumn(captureScroll, heading, captureScroll) });
        AutomationProperties.SetAutomationId(captureError, "composerError");
        AutomationProperties.SetLiveSetting(captureError, AutomationLiveSetting.Assertive);
        captureError.Visibility = Visibility.Collapsed;
        captureError.Margin = new Thickness(0, 5, 0, 0);
        captureFields[captureTitle] = new StackPanel { Children = { captureError } };
        form.Children.Add(captureFields[captureTitle]);
        StackPanel Input(string name, Control field, string? hint = null, int lines = 1) =>
            captureFields[field] = ComposerField(name, field, hint, lines);
        var options = new WrapPanel { Margin = new Thickness(0, 2, 0, 0) };
        form.Children.Add(options);
        captureSchedule.Visibility = Visibility.Collapsed;
        captureSchedule.Margin = new Thickness(0, 0, 7, 0);
        AutomationProperties.SetAutomationId(captureSchedule, "composerSchedule");
        AutomationProperties.SetLiveSetting(captureSchedule, AutomationLiveSetting.Polite);
        form.Children.Add(captureSchedule);
        StackPanel Option(CaptureOption option, string icon)
        {
            var chip = new ComposerChip(option.ToString(), () => SetOption(activeOption == option ? null : option), icon);
            AutomationProperties.SetAutomationId(chip, $"composer{option}");
            options.Children.Add(chip);
            var fields = new StackPanel { Visibility = Visibility.Collapsed, Margin = new Thickness(0, 7, 7, 7) };
            fields.Children.Add(new Border { Background = Edge, Height = 1, Margin = new Thickness(0, 0, 0, 9) });
            form.Children.Add(fields);
            captureOptions.Add(option, (chip, fields));
            return fields;
        }
        var dates = Option(CaptureOption.Date, Symbol.Calendar);
        var estimates = Option(CaptureOption.Estimate, Symbol.Clock);
        var details = Option(CaptureOption.Details, Symbol.Checklist);
        var days = new WrapPanel { Margin = new Thickness(0, 0, 0, Design.ControlGap) };
        foreach (var label in new[] { "Today", "Tomorrow", Design.Inbox })
        {
            var chip = new ComposerChip(label, () =>
            {
                invalidCaptureDate = null;
                capturePicker.SelectedDate = label == Design.Inbox ? null : DateTime.Today.AddDays(label == "Today" ? 0 : 1);
                ChangeSchedule(capturePicker);
            });
            dayChips.Add(label, chip);
            days.Children.Add(chip);
        }
        dates.Children.Add(days);
        captureRepeat.ItemsSource = RepeatRules.Select(rule => new { Value = rule, Label = rule == "none" ? "Never" : RepeatName(rule) });
        captureRepeat.DisplayMemberPath = "Label";
        captureRepeat.SelectedValuePath = "Value";
        var date = Input("Date", capturePicker);
        var time = Input("Time", captureTime, "HH:mm");
        var repeat = Input("Repeat", captureRepeat);
        var fields = new WrapPanel { Margin = new Thickness(0, 0, -Design.ControlGap, -Design.ControlGap),
            Children = { date, time, repeat } };
        foreach (FrameworkElement field in fields.Children) field.Margin = new Thickness(0, 0, Design.ControlGap, Design.ControlGap);
        void FitDate()
        {
            int columns = fields.ActualWidth >= TypeSize(3 * 138) ? 3 : fields.ActualWidth >= TypeSize(2 * 138) ? 2 : 1;
            fields.ItemWidth = Math.Max(1, Math.Floor(fields.ActualWidth / columns));
        }
        fields.SizeChanged += (_, e) => { if (e.WidthChanged) FitDate(); };
        OnTypeChange(fields, FitDate);
        dates.Children.Add(fields);
        var presets = new WrapPanel { Margin = days.Margin };
        foreach (var value in Design.Presets.Prepend(0))
        {
            var chip = new ComposerChip(value == 0 ? "None" : $"{value}m", () =>
            {
                captureMinutes.Text = value == 0 ? "" : value.ToString();
                ChangeSchedule(captureMinutes);
                SetOption(null);
                captureTitle.Focus();
            });
            minuteChips.Add(value, chip);
            presets.Children.Add(chip);
        }
        estimates.Children.Add(presets);
        estimates.Children.Add(Input("Custom minutes", captureMinutes, "1–1,440"));
        var notes = Input("Notes", captureNotes, lines: 2);
        notes.Margin = days.Margin;
        details.Children.Add(notes);
        details.Children.Add(Input("Subtasks", captureSteps, "One step per line", 3));
        // At either end of a multiline field, let the same wheel gesture
        // continue through the card instead of trapping it in the text box.
        foreach (var input in new[] { captureNotes, captureSteps })
            input.PreviewMouseWheel += (_, e) =>
            {
                if (e.Delta > 0 ? input.VerticalOffset > 0 : input.VerticalOffset + input.ViewportHeight < input.ExtentHeight)
                    return;
                e.Handled = true;
                captureScroll.RaiseEvent(new MouseWheelEventArgs(e.MouseDevice, e.Timestamp, e.Delta)
                    { RoutedEvent = Mouse.MouseWheelEvent });
            };
        foreach (var (field, id) in new (Control, string)[] { (captureTitle, "Title"), (capturePicker, "Day"),
            (captureTime, "Time"), (captureRepeat, "Repeat"), (captureMinutes, "Minutes"),
            (captureNotes, "Notes"), (captureSteps, "Subtasks") })
            AutomationProperties.SetAutomationId(field, $"composer{id}");

        captureTitle.TextChanged += (_, _) =>
        {
            if (loadingCapture) return;
            if (!manualSchedule) ParseSchedule();
            CaptureChanged(captureTitle);
        };
        captureNotes.TextChanged += (_, _) => CaptureChanged(captureNotes);
        captureSteps.TextChanged += (_, _) => CaptureChanged(captureSteps);
        captureMinutes.TextChanged += (_, _) => ChangeSchedule(captureMinutes);
        captureTime.TextChanged += (_, _) => ChangeSchedule(captureTime);
        captureRepeat.SelectionChanged += (_, _) => ChangeSchedule(captureRepeat);
        capturePicker.SelectedDateChanged += (_, _) =>
        {
            if (loadingCapture) return;
            invalidCaptureDate = null;
            if (!capturePicker.SelectedDate.HasValue)
            {
                loadingCapture = true;
                captureRepeat.SelectedValue = "none";
                captureTime.Clear();
                loadingCapture = false;
            }
            ChangeSchedule(capturePicker);
        };
        capturePicker.DateValidationError += (_, e) =>
        {
            e.ThrowException = false;
            // DatePicker restores its last valid text on focus loss. Block the
            // submit that caused the focus loss so it can't save a stale day.
            invalidCaptureDate = e.Text;
            ShowCaptureError(capturePicker, "Check the date or choose Inbox.");
        };
        capturePicker.Loaded += (_, _) =>
        {
            if (capturePicker.Template?.FindName("PART_TextBox", capturePicker) is TextBox input)
                AutomationProperties.SetLabeledBy(input, AutomationProperties.GetLabeledBy(capturePicker));
        };
    }

    void FitCapture()
    {
        if (capturePanel.Visibility != Visibility.Visible) return;
        var gutter = WorkspaceLayout.At(stage.ActualWidth).Gutter;
        var left = sidebar.Visibility == Visibility.Visible ? sidebar.ActualWidth : 0;
        captureCard.Margin = new Thickness(left + gutter, Math.Max(12, stage.ActualHeight * .36 - 57), gutter, 12);
    }

    void ShowCapture()
    {
        if (adding) return;
        if (capturePanel.Visibility != Visibility.Visible)
        {
            captureOpener = Keyboard.FocusedElement as Control ?? addTask;
            captureDay = inboxOpen ? "" : DayKey(captureDate);
            emptyDraft = new Draft(inboxOpen ? null : captureDate);
            LoadCapture(drafts.GetValueOrDefault(captureDay, emptyDraft));
            // Disable background commands, including automation, without
            // applying a second dimming layer to every action in the plan.
            plan.Resources["DisabledActionOpacity"] = 1d;
            plan.IsEnabled = false;
            capturePanel.Visibility = Visibility.Visible;
            FitCapture();
            Appear(capturePanel);
            capturePanel.UpdateLayout();
        }
        captureTitle.Focus();
    }

    void HideCapture()
    {
        if (adding || capturePanel.Visibility != Visibility.Visible) return;
        capturePanel.Visibility = Visibility.Collapsed;
        plan.IsEnabled = true;
        plan.Resources.Remove("DisabledActionOpacity");
        var opener = captureOpener;
        captureOpener = null;
        if (opener?.IsVisible != true || !opener.Focus()) addTask?.Focus();
    }

    void CaptureKey(KeyEventArgs e)
    {
        if (capturePicker.IsDropDownOpen || captureRepeat.IsDropDownOpen) return;
        var modifiers = Keyboard.Modifiers;
        if (e.Key == Key.Escape && modifiers == ModifierKeys.None)
        {
            e.Handled = true;
            if (e.IsRepeat || adding) return;
            if (activeOption is { } option)
            {
                SetOption(null);
                captureOptions[option].Chip.Focus();
            }
            else HideCapture();
        }
        else if (e.Key == Key.Enter && (modifiers == ModifierKeys.Control ||
            modifiers == ModifierKeys.None && captureTitle.IsKeyboardFocused))
        {
            e.Handled = true;
            if (!e.IsRepeat) QuickAdd(modifiers == ModifierKeys.None);
        }
        else if (modifiers == ModifierKeys.Control && e.Key is Key.K or Key.N)
        {
            e.Handled = true;
            captureTitle.Focus();
        }
    }

    void SetOption(CaptureOption? option)
    {
        activeOption = option;
        foreach (var (key, value) in captureOptions)
            value.Panel.Visibility = option == key ? Visibility.Visible : Visibility.Collapsed;
        RefreshChips();
        if (option == null) captureScroll.ScrollToTop();
        else if (option == CaptureOption.Details) captureNotes.Focus();
    }

    ComposerSchedule CurrentSchedule() => ComposerSchedule.Read(captureTime.Text, captureMinutes.Text,
        captureRepeat.SelectedValue?.ToString() ?? "none");

    void RefreshChips()
    {
        var day = capturePicker.SelectedDate;
        var label = day == null ? Design.Inbox : day == DateTime.Today ? "Today" :
            day == DateTime.Today.AddDays(1) ? "Tomorrow" : day.Value.ToString("MMM d, yyyy");
        var schedule = CurrentSchedule();
        var minutes = schedule.Minutes;
        foreach (var (name, chip) in dayChips) chip.Update(label == name);
        foreach (var (value, chip) in minuteChips) chip.Update(minutes == value);
        foreach (var (key, value) in captureOptions)
        {
            string text = key switch
            {
                CaptureOption.Date => label,
                CaptureOption.Estimate when minutes > 0 => $"{minutes}m",
                _ => key.ToString()
            };
            value.Chip.Update(activeOption == key, text, activeOption == key ? "Expanded" : "Collapsed");
        }
        var preview = schedule.Preview;
        if (captureSchedule.Text == preview) return;
        captureSchedule.Text = preview;
        captureSchedule.Visibility = preview.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        if (invalidField != captureTitle) AutomationProperties.SetItemStatus(captureTitle, preview);
        AutomationProperties.SetHelpText(captureOptions[CaptureOption.Date].Chip, preview);
        if (captureSchedule.IsVisible && AutomationPeer.ListenerExists(AutomationEvents.LiveRegionChanged))
            UIElementAutomationPeer.CreatePeerForElement(captureSchedule)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
    }

    void LoadCapture(Draft draft)
    {
        loadingCapture = true;
        manualSchedule = draft.Manual;
        invalidCaptureDate = null;
        parsedCapture = null;
        // Undo history belongs to a single task and destination.
        foreach (var (input, value) in new[] { (captureTitle, draft.Title), (captureTime, draft.Start),
            (captureMinutes, draft.Minutes), (captureNotes, draft.Notes), (captureSteps, draft.Steps) })
        {
            input.IsUndoEnabled = false;
            input.Text = value;
            input.IsUndoEnabled = true;
            input.CaretIndex = value.Length;
        }
        capturePicker.SelectedDate = draft.Day;
        captureRepeat.SelectedValue = draft.Repeat;
        loadingCapture = false;
        if (!manualSchedule && draft.Title.Length > 0) ParseSchedule();
        ClearCaptureError();
        SetOption(null);
    }

    void ParseSchedule()
    {
        parsedCapture = Call(new { op = "parseCapture", title = captureTitle.Text, day = captureDay, today = Today });
        if (parsedCapture["error"] != null) return;
        loadingCapture = true;
        capturePicker.SelectedDate = DateTime.TryParseExact(parsedCapture["day"]?.ToString(), "yyyy-MM-dd",
            CultureInfo.InvariantCulture, DateTimeStyles.None, out var date) ? date : null;
        captureTime.Text = parsedCapture["minute"] is { } slot ? DateTime.Today.AddMinutes((int)slot).ToString("HH:mm") : "";
        captureMinutes.Text = (int?)parsedCapture["minutes"] > 0 ? parsedCapture["minutes"]!.ToString() : "";
        captureRepeat.SelectedValue = parsedCapture["repeat"]?.ToString() ?? "none";
        loadingCapture = false;
    }

    void ChangeSchedule(Control field)
    {
        if (loadingCapture) return;
        loadingCapture = true;
        // Once an explicit choice overrides a parsed suffix, materialize the
        // cleaned title and keep all remaining choices under manual control.
        if (parsedCapture?["title"] is { } name) captureTitle.Text = name.ToString();
        parsedCapture = null;
        manualSchedule = true;
        if (captureRepeat.SelectedIndex > 0 || !string.IsNullOrWhiteSpace(captureTime.Text))
            capturePicker.SelectedDate ??= DateTime.Today;
        loadingCapture = false;
        CaptureChanged(field);
    }

    void CaptureChanged(Control field)
    {
        if (loadingCapture) return;
        if (invalidField == captureMinutes ? CurrentSchedule().Minutes >= 0 :
            invalidField == captureTime ? !CurrentSchedule().InvalidTime : field == invalidField)
            ClearCaptureError();
        var draft = new Draft(capturePicker.SelectedDate, captureTitle.Text, captureTime.Text,
            captureRepeat.SelectedValue?.ToString() ?? "none", captureMinutes.Text, captureNotes.Text, captureSteps.Text,
            manualSchedule);
        if (draft with { Manual = false } == emptyDraft) drafts.Remove(captureDay);
        else drafts[captureDay] = draft;
        RefreshChips();
    }

    void ClearCaptureError()
    {
        if (invalidField == null) return;
        AutomationProperties.SetItemStatus(invalidField, invalidField == captureTitle ? captureSchedule.Text : "");
        invalidField = null;
        captureError.Visibility = Visibility.Collapsed;
        captureError.Text = "";
    }

    void ShowCaptureError(Control field, string message)
    {
        ClearCaptureError();
        invalidField = field;
        AutomationProperties.SetItemStatus(field, message);
        var host = captureFields[field];
        if (captureError.Parent != host)
        {
            ((StackPanel)captureError.Parent).Children.Remove(captureError);
            host.Children.Add(captureError);
        }
        captureError.Text = message;
        captureError.Visibility = Visibility.Visible;
        if (captureError.IsVisible && AutomationPeer.ListenerExists(AutomationEvents.LiveRegionChanged))
            UIElementAutomationPeer.CreatePeerForElement(captureError)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
    }

    void CaptureInvalid(Control field, string message, CaptureOption? option = null)
    {
        if (activeOption != option) SetOption(option);
        ShowCaptureError(field, message);
        captureCard.UpdateLayout();
        field.Focus();
        // Reveal the whole field, including its explanation. For very tall
        // multiline editors prefer the lower edge over the caption.
        var host = captureFields[field];
        double bottom = host.ActualHeight + Design.ControlGap;
        double top = Math.Max(0, bottom - captureScroll.ViewportHeight);
        host.BringIntoView(new Rect(0, top, host.ActualWidth, bottom - top));
    }

    async void QuickAdd(bool again)
    {
        if (adding || capturePanel.Visibility != Visibility.Visible) return;
        var title = parsedCapture?["title"]?.ToString() ?? captureTitle.Text.Trim();
        if (title.Length == 0) { captureTitle.Focus(); return; }
        if (parsedCapture?["error"] is { } issue) { CaptureInvalid(captureTitle, issue.ToString()); return; }
        if (TaskContent.NameTooLong(title)) { CaptureInvalid(captureTitle, Design.ShortenTitle); return; }
        if (capturePicker.IsKeyboardFocusWithin) captureTitle.Focus();
        if (invalidCaptureDate is { } invalid)
        {
            invalidCaptureDate = null;
            CaptureInvalid(capturePicker, "Check the date or choose Inbox.", CaptureOption.Date);
            if (capturePicker.Template?.FindName("PART_TextBox", capturePicker) is TextBox input)
            {
                input.Text = invalid;
                input.SelectAll();
            }
            return;
        }
        var date = capturePicker.SelectedDate;
        var (minute, minutes, repeat, invalidTime) = CurrentSchedule();
        if (invalidTime)
        { CaptureInvalid(captureTime, "Enter a start time like 09:30.", CaptureOption.Date); return; }
        if (!date.HasValue && (minute.HasValue || repeat != "none"))
        { CaptureInvalid(capturePicker, "Choose a date for a time or repeat.", CaptureOption.Date); return; }
        if (minutes < 0)
        { CaptureInvalid(captureMinutes, Design.DurationRange, CaptureOption.Estimate); return; }
        var notes = TaskContent.CleanNotes(captureNotes.Text);
        if (TaskContent.NotesTooLong(notes))
        { CaptureInvalid(captureNotes, "Shorten notes to 16 KB or less.", CaptureOption.Details); return; }
        var subtasks = TaskContent.CaptureSubtasks(captureSteps.Text);
        if (subtasks.Length > TaskContent.MaxSubtasks)
        { CaptureInvalid(captureSteps, $"Use up to {TaskContent.MaxSubtasks} subtasks.", CaptureOption.Details); return; }
        if (subtasks.Any(step => TaskContent.NameTooLong(step.title)))
        { CaptureInvalid(captureSteps, "Shorten the subtask name and try again.", CaptureOption.Details); return; }
        if (date < DateTime.Today && !Confirm(this, "Add an overdue task?",
            $"“{title}” will be scheduled for {date:D}.", Design.AddTask, Design.KeepEditing))
        { SetOption(CaptureOption.Date); capturePicker.Focus(); return; }
        var destination = date.HasValue ? DayKey(date.Value) : "";
        var task = new { title, day = destination, minute, minutes, repeat, notes, subtasks };
        adding = true;
        captureCard.IsEnabled = false;
        JsonNode result;
        try { result = await Task.Run(() => Call(new { op = "save", task })); }
        finally { adding = false; captureCard.IsEnabled = true; }
        if (result["error"] is { } error) { CaptureInvalid(captureTitle, error.ToString()); return; }
        Accept(result);
        drafts.Remove(captureDay);
        LoadCapture(emptyDraft);
        if (again) captureTitle.Focus();
        else HideCapture();
        if (state?["breakPrompt"] != null) return;
        if (destination == captureDay) ShowNotice(destination == "" ? "Added to Inbox" : "Task added");
        else if (destination == "") ShowNotice("Saved to Inbox", "View", () => OpenDestination(null));
        else Destination(destination);
    }
}
