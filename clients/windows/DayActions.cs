using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

namespace Planner;

sealed partial class Agenda
{
    // Keep the same editing control across sync updates. Navigation parks
    // drafts with their original destination, including the undated Inbox.
    readonly Dictionary<string, string> drafts = new();
    readonly TextBox captureTitle = new() { FontSize = 16, FontFamily = Body };
    string? captureDay;
    bool adding;
    Grid? actionsBar;
    Button? quickFocus;
    Border? focusActions;
    TextBlock? placeholder;

    void ClearDraft(string target, string original)
    {
        if (drafts.GetValueOrDefault(target) != original) return;
        drafts.Remove(target);
        if (captureDay == target) SetDraft("");
    }

    void SetDraft(string text)
    {
        // Ctrl+Z must never restore a different day's input.
        captureTitle.IsUndoEnabled = false;
        captureTitle.Text = text;
        captureTitle.IsUndoEnabled = true;
        captureTitle.CaretIndex = text.Length;
    }

    async void QuickAdd()
    {
        if (adding || captureDay is not { } target) return;
        var original = captureTitle.Text;
        var title = original.Trim();
        captureTitle.Focus();
        if (title.Length == 0) return;
        if (TaskContent.NameTooLong(title)) { ShowProblem(Design.ShortenTitle, Design.AddTask); return; }
        adding = captureTitle.IsReadOnly = true;
        var task = new { id = "", version = "", title, day = target, minute = (int?)null,
            minutes = Design.DefaultMinutes, repeat = "none" };
        bool saved = await Send(new { op = "save", task });
        adding = captureTitle.IsReadOnly = false;
        if (!saved) return;
        ClearDraft(target, original);
        if (captureDay == target && plannerVisible)
            ShowNotice(target == "" ? "Added to Inbox" : "Task added");
    }

    Grid CaptureBar()
    {
        var plus = Btn(Glyph(Symbol.Add, Accent), () =>
        {
            if (string.IsNullOrWhiteSpace(captureTitle.Text)) Editor(null, capture: inboxOpen);
            else QuickAdd();
        }, Brushes.Transparent, Accent);
        var details = Btn(Glyph(Symbol.Edit, Muted), () => Editor(null, capture: inboxOpen), Brushes.Transparent);
        plus.Padding = details.Padding = new Thickness(4);
        plus.ToolTip = "Open full task editor (Ctrl+N)";
        AutomationProperties.SetName(plus, Design.AddTask);
        details.ToolTip = "Open full task editor (Ctrl+N)";
        details.Visibility = Visibility.Collapsed;
        AutomationProperties.SetName(details, Design.NewTask);
        AutomationProperties.SetHelpText(details, details.ToolTip.ToString());
        captureTitle.Template = (ControlTemplate)Application.Current.FindResource("FramedInput");
        captureTitle.Background = Brushes.Transparent;
        captureTitle.Foreground = captureTitle.CaretBrush = Ink;
        captureTitle.BorderThickness = new Thickness(0);
        captureTitle.VerticalContentAlignment = VerticalAlignment.Center;
        captureTitle.MinHeight = Design.DesktopTarget;
        placeholder = Text("", 16, Muted);
        placeholder.IsHitTestVisible = false;
        placeholder.TextWrapping = TextWrapping.NoWrap;
        placeholder.TextTrimming = TextTrimming.CharacterEllipsis;
        var input = new Grid { Children = { placeholder, captureTitle } };
        var frame = new Border
        {
            Child = ReadingRow(input, plus, input, details), Background = Surface, BorderBrush = Brushes.Transparent,
            BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(Design.FieldRadius)
        };
        frame.IsKeyboardFocusWithinChanged += (_, _) => frame.BorderBrush = frame.IsKeyboardFocusWithin ? Accent : Brushes.Transparent;
        captureTitle.TextChanged += (_, _) =>
        {
            if (captureDay == null) return;
            placeholder.Visibility = captureTitle.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
            bool ready = !string.IsNullOrWhiteSpace(captureTitle.Text);
            details.Visibility = ready ? Visibility.Visible : Visibility.Collapsed;
            plus.ToolTip = ready ? "Add task (Enter)" : details.ToolTip;
            if (captureTitle.Text.Length == 0) drafts.Remove(captureDay);
            else drafts[captureDay] = captureTitle.Text;
        };
        captureTitle.KeyDown += (_, e) =>
        {
            if (e.Key != Key.Enter || Keyboard.Modifiers != ModifierKeys.None) return;
            e.Handled = true;
            if (!e.IsRepeat) QuickAdd();
        };
        quickFocus = Btn(IconLabel(Symbol.Clock, Design.QuickFocus, Accent), StartPomodoro, Brushes.Transparent, Accent);
        quickFocus.Padding = new Thickness(9, 4, 9, 4);
        AutomationProperties.SetName(quickFocus, Design.Pomodoro);
        var setup = DurationButton();
        setup.Background = Brushes.Transparent;
        setup.BorderThickness = new Thickness(0);
        var divider = new Border { Width = 1, Height = 18, Background = Divider };
        focusActions = new Border
        {
            Background = Surface, CornerRadius = new CornerRadius(Design.FieldRadius),
            Margin = new Thickness(Design.ControlGap, 0, 0, 0),
            Child = new StackPanel { Orientation = Orientation.Horizontal, Children = { quickFocus, divider, setup } }
        };
        var bar = ReadingRow(frame, frame, focusActions);
        bar.Margin = new Thickness(Design.DesktopGutter, 10, Design.DesktopGutter, 18);
        return bar;
    }

    void SetActions()
    {
        player.MaxWidth = Design.DesktopWidth + (session == null ? 2 * Design.DesktopGutter : 0);
        if (session != null) { player.Child = TimerCard(session, false); return; }
        actionsBar ??= CaptureBar();
        string target = inboxOpen ? "" : day;
        if (captureDay != target)
        {
            captureDay = target;
            SetDraft(drafts.GetValueOrDefault(target, ""));
        }
        var name = inboxOpen ? Design.AddToInbox : selected == DateTime.Today ? "Add a task" : $"Add to {selected:MMM d}";
        placeholder!.Text = name;
        AutomationProperties.SetName(captureTitle, name);
        AutomationProperties.SetHelpText(captureTitle, "Enter to add. Ctrl+N for details.");
        focusActions!.Visibility = inboxOpen ? Visibility.Collapsed : Visibility.Visible;
        DescribeStart(quickFocus!, Design.DefaultMinutes, Design.Pomodoro + " (Ctrl+Shift+P)");
        if (player.Child != actionsBar) player.Child = actionsBar;
    }

    void Suggestions()
    {
        if (state == null) return;
        var body = new StackPanel();
        var close = Btn("Close", null, Surface);
        close.HorizontalAlignment = HorizontalAlignment.Right;
        close.IsCancel = true;
        var dialog = Sheet("Suggestions", body, this, close);
        dialog.Width = 470;
        var today = Today;
        var open = state["tasks"]!.AsArray().OfType<JsonNode>().Where(t =>
            !(bool)t["done"]! && t["id"]!.ToString() != session?["task"]?.ToString()).ToList();
        bool saving = false;
        dialog.Closing += (_, e) => e.Cancel = saving;
        JsonNode? focus = null;
        void Section(string name, IEnumerable<JsonNode> tasks, bool start = false)
        {
            bool first = true;
            foreach (var task in tasks)
            {
                if (first)
                {
                    var title = Text(name, Design.SectionTitle);
                    title.Margin = new Thickness(0, body.Children.Count == 0 ? 0 : 16, 0, 6);
                    body.Children.Add(title);
                    first = false;
                }
                var label = task["title"]!.ToString();
                var info = new StackPanel();
                info.Children.Add(Text(label, Design.TaskTitle));
                var detail = Text(TaskDetails(task, task["day"]!.ToString() != today), Design.Metadata, Muted);
                info.Children.Add(detail);
                var action = Btn(Glyph(start ? Symbol.Play : Symbol.Add, Accent), null, Surface, Accent);
                action.Padding = new Thickness(6);
                action.ToolTip = start ? Design.StartFocus : "Add to Today";
                AutomationProperties.SetName(action, $"{action.ToolTip}: {label}");
                var row = ReadingRow(info, info, action);
                row.Margin = new Thickness(0, 5, 0, 5);
                body.Children.Add(row);
                action.Click += async (_, _) =>
                {
                    if (saving) return;
                    if (today != Today) { dialog.Close(); return; }
                    if (start) { focus = task; dialog.Close(); return; }
                    saving = true;
                    bool added;
                    if (task["day"]!.ToString() == "")
                    {
                        var copy = task.DeepClone();
                        copy["day"] = today;
                        added = await Send(new { op = "save", task = copy });
                    }
                    else added = await Send(new { op = "moveToday", target = task["id"], version = task["version"], today });
                    saving = false;
                    if (!added) return;
                    action.MoveFocus(new TraversalRequest(FocusNavigationDirection.Next));
                    detail.Text = "Added to Today";
                    detail.Foreground = Accent;
                    action.IsEnabled = false;
                    action.Content = Glyph(Symbol.Check, Accent);
                    action.ToolTip = "Added to Today";
                    AutomationProperties.SetName(action, $"Added to Today: {label}");
                };
            }
        }
        Section("Overdue", open.Where(t => t["day"]!.ToString() != "" && string.CompareOrdinal(t["day"]!.ToString(), today) < 0));
        Section(Design.Inbox, open.Where(t => t["day"]!.ToString() == ""));
        if (session == null) Section("Focus today", open.Where(t => t["day"]!.ToString() == today).Take(3), start: true);
        if (body.Children.Count == 0) body.Children.Add(Text("No suggestions for today.", 16, Muted));
        dialog.ShowDialog();
        if (focus != null) ChooseDuration(focus);
    }
}
