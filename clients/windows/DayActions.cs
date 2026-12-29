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
    StackPanel? actionsBar;
    readonly Border timerRow = new();
    Button? quickFocus;
    Border? focusActions;
    TextBlock? placeholder;

    static JsonNode ParseCapture(string title, string day) =>
        Call(new { op = "parseCapture", title, day, today = Today });

    static string CaptureSummary(JsonNode parsed) => parsed["error"]?.ToString() ??
        ((bool?)parsed["parsed"] == true ? $"{parsed["title"]} · {TaskDetails(parsed, true)}" : "");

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
        var task = ParseCapture(title, target);
        if (task["error"] is { } error) { ShowProblem(error.ToString(), Design.AddTask); return; }
        if (TaskContent.NameTooLong(task["title"]!.ToString())) { ShowProblem(Design.ShortenTitle, Design.AddTask); return; }
        var destination = task["day"]!.ToString();
        adding = captureTitle.IsReadOnly = true;
        bool saved = await Send(new { op = "save", task });
        adding = captureTitle.IsReadOnly = false;
        if (!saved) return;
        ClearDraft(target, original);
        if (captureDay != target || !plannerVisible) return;
        if (destination != target) Destination(destination);
        else ShowNotice(target == "" ? "Added to Inbox" : "Task added");
    }

    Button TimerOptions() => MenuButton(Symbol.Down, "Timer options",
        ("Start for 5 min", () => _ = Send(new { op = "free", minutes = 5, today = Today })),
        ("Count up", () => _ = Send(new { op = "free", countUp = true, today = Today })),
        ("Choose duration or task…", ChooseDuration));

    void DescribeFreeTimer(Button button)
    {
        var start = preferredMinutes == 0 ? "Start counting up without a task" : $"Start {preferredMinutes} min without a task";
        AutomationProperties.SetName(button, start);
        AutomationProperties.SetAcceleratorKey(button, "Ctrl+Shift+P");
        DescribeStart(button, preferredMinutes, start + " (Ctrl+Shift+P)");
    }

    StackPanel CaptureBar()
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
            Child = ReadingRow(input, plus, input, details), Background = Surface, BorderBrush = Edge,
            BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(Design.FieldRadius)
        };
        frame.IsKeyboardFocusWithinChanged += (_, _) => frame.BorderBrush = frame.IsKeyboardFocusWithin ? Accent : Edge;
        var preview = Text("", Design.Metadata, Accent);
        preview.TextWrapping = TextWrapping.NoWrap;
        preview.TextTrimming = TextTrimming.CharacterEllipsis;
        preview.Margin = new Thickness(Design.DesktopGutter, 6, Design.DesktopGutter, 0);
        preview.Visibility = Visibility.Collapsed;
        AutomationProperties.SetLiveSetting(preview, AutomationLiveSetting.Polite);
        captureTitle.TextChanged += (_, _) =>
        {
            if (captureDay == null) return;
            placeholder.Visibility = captureTitle.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
            bool ready = !string.IsNullOrWhiteSpace(captureTitle.Text);
            details.Visibility = ready ? Visibility.Visible : Visibility.Collapsed;
            plus.ToolTip = ready ? "Add task (Enter)" : details.ToolTip;
            preview.Text = ready ? CaptureSummary(ParseCapture(captureTitle.Text, captureDay)) : "";
            preview.ToolTip = preview.Text;
            preview.Visibility = preview.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
            if (captureTitle.Text.Length == 0) drafts.Remove(captureDay);
            else drafts[captureDay] = captureTitle.Text;
        };
        captureTitle.KeyDown += (_, e) =>
        {
            if (e.Key != Key.Enter || Keyboard.Modifiers != ModifierKeys.None) return;
            e.Handled = true;
            if (!e.IsRepeat) QuickAdd();
        };
        quickFocus = Btn(Glyph(Symbol.Clock, Muted), StartPomodoro, Brushes.Transparent, Muted);
        quickFocus.Padding = new Thickness(4);
        focusActions = new Border
        {
            Margin = new Thickness(Design.ControlGap, 0, 0, 0),
            Child = new StackPanel { Orientation = Orientation.Horizontal, Children = { quickFocus, TimerOptions() } }
        };
        var bar = ReadingRow(frame, frame, focusActions);
        bar.Margin = new Thickness(Design.DesktopGutter, 10, Design.DesktopGutter, 18);
        return new StackPanel { Children = { timerRow, preview, bar } };
    }

    void SetActions(bool emptyDay = false)
    {
        player.MaxWidth = Design.DesktopWidth + 2 * Design.DesktopGutter;
        actionsBar ??= CaptureBar();
        timerRow.Child = session == null ? null : TimerCard(session, false);
        string target = inboxOpen ? "" : day;
        if (captureDay != target)
        {
            captureDay = target;
            SetDraft(drafts.GetValueOrDefault(target, ""));
        }
        var name = inboxOpen ? Design.AddToInbox : selected == DateTime.Today ? "Add a task" : $"Add to {selected:MMM d}";
        placeholder!.Text = name + (session == null ? "  ·  Ctrl+K" : "  ·  Keep focusing");
        AutomationProperties.SetName(captureTitle, name);
        captureTitle.ToolTip = "Try “Read every night 20m”. Enter to add. Ctrl+N for details. Start with \\ for a literal title.";
        AutomationProperties.SetHelpText(captureTitle, captureTitle.ToolTip.ToString());
        focusActions!.Visibility = emptyDay || inboxOpen || session != null ? Visibility.Collapsed : Visibility.Visible;
        DescribeFreeTimer(quickFocus!);
        if (player.Child != actionsBar) player.Child = actionsBar;
    }

    static JsonNode SuggestFocus(DateTime now) => Call(new
    {
        op = "suggestFocus", today = DayKey(now),
        from = new DateTimeOffset(now.Date).ToUnixTimeMilliseconds(), minute = now.Hour * 60 + now.Minute
    });

    static string? SuggestedTask() => SuggestFocus(DateTime.Now)["task"]?.ToString();

    void Suggestions()
    {
        if (state == null) return;
        var body = new StackPanel();
        var close = Btn("Close", null, Surface);
        close.HorizontalAlignment = HorizontalAlignment.Right;
        close.IsCancel = true;
        var dialog = Sheet("Suggestions", body, this, close);
        dialog.Width = 470;
        var now = DateTime.Now;
        var today = DayKey(now);
        var open = state["tasks"]!.AsArray().OfType<JsonNode>().Where(t =>
            !(bool)t["done"]! && t["id"]!.ToString() != session?["task"]?.ToString()).ToList();
        bool saving = false;
        dialog.Closing += (_, e) => e.Cancel = saving;
        JsonNode? focus = null;
        int? recommendedMinutes = null;
        var suggestion = SuggestFocus(now);
        var recommended = open.FirstOrDefault(task => task["id"]!.ToString() == suggestion["task"]?.ToString() &&
            task["day"]!.ToString() == today);
        if (recommended != null && (int?)suggestion["minutes"] is int minutes and >= 5 and <= 60)
        {
            // An idle plan can stay open past the next scheduled start.
            // Reuse this answer so Today and the sheet agree without polling.
            if (!inboxOpen && session == null && selected == now.Date) Draw(suggestion);
            body.Children.Add(SectionLabel("Suggested for today"));
            body.Children.Add(Text(recommended["title"]!.ToString(), Design.SummaryTitle));
            var reason = Text(suggestion["reason"]?.ToString() ?? "", Design.Metadata, Muted);
            reason.Margin = new Thickness(0, 5, 0, 8);
            body.Children.Add(reason);
            var start = Btn($"Start for {minutes} min", () =>
            {
                if (saving) return;
                if (Today == today) { focus = recommended; recommendedMinutes = minutes; }
                dialog.Close();
            }, ActionFill, White);
            DescribeStart(start, minutes);
            start.HorizontalAlignment = HorizontalAlignment.Left;
            body.Children.Add(start);
        }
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
        Section("Earlier tasks", open.Where(t => t["day"]!.ToString() != "" && string.CompareOrdinal(t["day"]!.ToString(), today) < 0));
        Section(Design.Inbox, open.Where(t => t["day"]!.ToString() == ""));
        if (session == null) Section("Focus today", open.Where(t => t != recommended && t["day"]!.ToString() == today).Take(3), start: true);
        if (body.Children.Count == 0) body.Children.Add(Text("No suggestions for today.", 16, Muted));
        dialog.ShowDialog();
        if (focus != null && recommendedMinutes.HasValue) Act("start", focus, minutes: recommendedMinutes);
        else if (focus != null) ChooseDuration(focus);
    }
}
