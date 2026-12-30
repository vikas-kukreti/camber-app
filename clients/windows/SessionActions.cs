using System;
using System.IO;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Microsoft.Win32;
using static Planner.Components.Theme;
using static Planner.Components.UI;

namespace Planner;

sealed partial class Agenda
{
    const string EndAndKeepOpen = Design.EndSession + " (keep task open)";

    // Bind completion to the session that produced this row, including
    // when a remote edit or switch arrives before the click is handled.
    Button TaskCheck(JsonNode task, bool active, bool featured = false)
    {
        var shown = active ? session : null;
        bool between = shown != null && (bool)shown["resting"]!;
        bool done = (bool)task["done"]!;
        var verb = between ? "On break: " : active ? "Finish " : done ? "Reopen " : "Complete ";
        var check = IconButton(done ? Symbol.Checked : Symbol.Ring, verb + task["title"],
            between ? null : shown != null ? () => FinishTask(shown) : () => Toggle(task),
            featured ? FeaturedDetail : done ? Muted : TaskDetail);
        check.IsEnabled = !between;
        TrackFocus(check, (task["id"]!.ToString(), "toggle"));
        check.ToolTip = between ? "Finish when focus resumes" : active ? Design.FinishTask : done ? "Reopen task" : "Complete task";
        ToolTipService.SetShowOnDisabled(check, between);
        return check;
    }

    TextBlock ActivePhase(JsonNode shown)
    {
        var label = Text(Phase(shown), Design.Metadata, phaseInk);
        // Keep scheduling still even when the phase changes to “Break paused”.
        label.MinWidth = WidestLabel(Design.Metadata, "Starting focus", "Starting break", "Break paused", "Counting up");
        label.TextAlignment = TextAlignment.Right;
        label.Margin = new Thickness(Design.GroupActionGap, 0, 10, 0);
        return label;
    }

    Button ScheduleButton(JsonNode task, bool overdue)
    {
        var button = SymbolButton(Symbol.Schedule, overdue ? Design.MoveToToday : "Today",
            overdue ? () => MoveToToday(task) : () => Schedule(task), Brushes.Transparent, Accent, out var caption);
        var fullWidth = Math.Max(Design.PlayerWrapWidth, 200 + TypeSize(250));
        OnArrangePlan(() => caption.Visibility = viewport.ActualWidth < fullWidth
            ? Visibility.Collapsed : Visibility.Visible);
        TrackFocus(button, (task["id"]!.ToString(), "move"));
        button.Padding = new Thickness(8, 6, 8, 6);
        button.Margin = new Thickness(0, 0, 4, 0);
        button.ToolTip = overdue ? Design.MoveToToday : "Add to Today";
        AutomationProperties.SetName(button, overdue ? $"{Design.MoveToToday}: {task["title"]}" : $"Schedule {task["title"]} for Today");
        return button;
    }

    FrameworkElement TaskStart(JsonNode task, int? featuredMinutes = null)
    {
        bool primary = featuredMinutes.HasValue;
        var triangle = Glyph(Symbol.Play, primary ? FeaturedPlayInk : TaskPlayInk, primary ? 24 : 17);
        var face = new Border { Width = 36, Height = 36,
            CornerRadius = new CornerRadius(24), Background = primary ? FeaturedSignal : TaskPlay, Child = triangle };
        var play = Btn(face, () => Act("start", task), Brushes.Transparent, Accent);
        if (primary)
        {
            OnArrangePlan(() =>
            {
                play.Width = play.Height = compactPlan ? 66 : 80;
                face.Width = face.Height = compactPlan ? Design.CompactPlay : Design.FeaturedPlay;
                triangle.LayoutTransform = compactPlan ? new ScaleTransform(.875, .875) : Transform.Identity;
            });
        }
        else
        {
            // Align the centers of featured and regular play circles while
            // leaving space for the scrollbar at the trailing edge.
            OnArrangePlan(() => play.Width = compactPlan ? 62 : 76);
        }
        TrackFocus(play, (task["id"]!.ToString(), "play"));
        play.Padding = new Thickness(primary ? 2 : 1);
        var name = (session == null ? "Start " : "Switch focus to ") + task["title"];
        DescribeStart(play, featuredMinutes ?? StartMinutes(task), name);
        AutomationProperties.SetName(play, name);
        var choices = new System.Collections.Generic.List<MenuAction>
        {
            new("Start for 5 min", () => Act("start", task, minutes: 5)),
            new("Count up", () => Act("start", task, countUp: true))
        };
        if (session == null) choices.Add(new("Choose duration…", () => ChooseDuration(task), Symbol.Clock));
        AttachMenu(play, choices.ToArray());
        const string hint = "Right-click or press Shift+F10 for focus options.";
        play.ToolTip += "\n" + hint;
        AutomationProperties.SetHelpText(play, AutomationProperties.GetHelpText(play) + " " + hint);
        AutomationProperties.SetName(play.ContextMenu!, $"Focus options for {task["title"]}");
        return play;
    }

    const string TimerPreferences = @"HKEY_CURRENT_USER\Software\app.focuscore.planner";
    static readonly int[] DefaultChoices = [5, 10, 15, 20, 25, 30, 45, 60, 90, 0];
    int preferredMinutes = Registry.GetValue(TimerPreferences, "PreferredMinutes", Design.DefaultMinutes)
        is int saved && Array.IndexOf(DefaultChoices, saved) >= 0 ? saved : Design.DefaultMinutes;
    bool hideTime = Registry.GetValue(TimerPreferences, "HideTime", 0) is 1;
    bool editingSession;

    void StoreTimerPreference(string key, int value)
    {
        try { Registry.SetValue(TimerPreferences, key, value); }
        catch (Exception e) when (e is UnauthorizedAccessException or IOException or System.Security.SecurityException)
        {
            ShowProblem("This preference will reset when you restart Camber.", "Timer settings");
        }
    }

    int StartMinutes(JsonNode task) => preferredMinutes == 0 ? 0 : FocusPlan.Minutes(task, preferredMinutes);
    string TimeAction => hideTime ? "Show time" : "Hide time";

    void ToggleTime()
    {
        hideTime = !hideTime;
        StoreTimerPreference("HideTime", hideTime ? 1 : 0);
        RefreshTrayTitle();
        if (overlay != null && session != null) overlay.Content = TimerCard(session, true, false);
        needsDraw = true;
        TimerVisibility();
    }

    static string ResumeNoteAction(JsonNode task) => string.IsNullOrWhiteSpace(task["resumeNote"]?.ToString())
        ? Design.AddResumeNote : Design.EditResumeNote;

    // Keep a paused task's place separate from its permanent notes. A captured
    // distraction goes straight to the Inbox without interrupting the timer.
    void SessionEntry(JsonNode? task = null)
    {
        if (editingSession) return;
        var note = task != null;
        var title = task != null ? ResumeNoteAction(task) : "Capture a distraction";
        var body = new StackPanel();
        var actions = new DockPanel();
        var dialog = Sheet(title, body, (Window?)overlay ?? this, actions);
        var original = task?["resumeNote"]?.ToString() ?? "";
        var input = new TextBox { Text = original, AcceptsReturn = note, TextWrapping = TextWrapping.Wrap,
            MaxHeight = 220, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Field(body, note ? task!["title"]!.ToString() : "Save for later in Inbox", input);
        if (note) input.MinHeight = 100;
        Docked(actions, CancelButton(quiet: true), Dock.Left);
        bool saving = false;
        dialog.Closing += (_, e) =>
        {
            if (dialog.DialogResult == true) return;
            e.Cancel = saving || (TaskContent.CleanNotes(input.Text) != TaskContent.CleanNotes(original) &&
                !Confirm(dialog, Design.DiscardChanges, "", "Discard", Design.KeepEditing, true));
        };
        var save = Btn(note ? "Save note" : Design.AddToInbox, async () =>
        {
            if (saving) return;
            var value = TaskContent.CleanNotes(input.Text);
            if (!note && value.Length == 0) { input.Focus(); return; }
            if (note ? TaskContent.NotesTooLong(value) : TaskContent.NameTooLong(value))
            {
                ShowProblem(note ? "Shorten the resume note to 16 KB or less." : Design.ShortenTitle, title);
                input.Focus();
                return;
            }
            saving = true;
            input.IsReadOnly = true;
            actions.IsEnabled = false;
            bool saved = note
                ? await Send(new { op = "resumeNote", target = task!["id"], version = task["version"], value })
                : await Send(new { op = "save", task = new { title = value, day = "", minutes = 0, repeat = "none" } });
            saving = false;
            input.IsReadOnly = false;
            actions.IsEnabled = true;
            if (saved) dialog.DialogResult = true;
        }, Accent, Paper);
        save.IsDefault = true;
        actions.Children.Add(save);
        dialog.PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.Enter || Keyboard.Modifiers != ModifierKeys.Control) return;
            e.Handled = true;
            if (!e.IsRepeat && !saving) save.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        };
        dialog.Loaded += (_, _) => { input.Focus(); input.CaretIndex = input.Text.Length; };
        editingSession = true;
        try
        {
            if (dialog.ShowDialog() == true && overlay == null)
                ShowNotice(note ? "Resume note saved" : "Added to Inbox");
        }
        finally
        {
            editingSession = false;
            if (session == null) overlay?.Close();
        }
    }
}
