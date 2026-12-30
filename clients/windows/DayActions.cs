using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading.Tasks;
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
    readonly StackPanel capturePanel = new();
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
        if (IsPast(target) || IsPast(destination))
        {
            Editor(null, capture: inboxOpen);
            return;
        }
        adding = captureTitle.IsReadOnly = true;
        bool saved = await Send(new { op = "save", task });
        adding = captureTitle.IsReadOnly = false;
        if (!saved) return;
        ClearDraft(target, original);
        if (captureDay != target || !plannerVisible || page == Page.Progress) return;
        if (destination != target) Destination(destination);
        else ShowNotice(target == "" ? "Added to Inbox" : "Task added");
    }

    static bool IsPast(string date) => FocusPlan.IsOverdue(date, Today);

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
        var plus = Btn(Glyph(Symbol.Add, Accent, Design.MobileIcon), () =>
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
            Child = ReadingRow(input, plus, input, details), Background = CaptureFill, BorderBrush = CaptureEdge,
            BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(Design.MobileTarget / 2)
        };
        frame.IsKeyboardFocusWithinChanged += (_, _) => frame.BorderBrush = frame.IsKeyboardFocusWithin ? Accent : CaptureEdge;
        var preview = Text("", Design.Metadata, Accent);
        preview.TextWrapping = TextWrapping.NoWrap;
        preview.TextTrimming = TextTrimming.CharacterEllipsis;
        preview.Margin = new Thickness(0, 6, 0, 0);
        preview.Visibility = Visibility.Collapsed;
        AutomationProperties.SetLiveSetting(preview, AutomationLiveSetting.Polite);
        captureTitle.TextChanged += (_, _) =>
        {
            if (captureDay == null) return;
            placeholder.Visibility = captureTitle.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
            bool ready = !string.IsNullOrWhiteSpace(captureTitle.Text);
            details.Visibility = ready ? Visibility.Visible : Visibility.Collapsed;
            plus.ToolTip = ready ? IsPast(captureDay) ? "Review task (Enter)" : "Add task (Enter)" : details.ToolTip;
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
        quickFocus = Btn(Glyph(Symbol.Clock, Ink, Design.MobileIcon), StartPomodoro, Brushes.Transparent);
        quickFocus.Padding = new Thickness(0);
        var options = TimerOptions();
        options.Content = Glyph(Symbol.Down, Muted, Design.MobileIcon);
        quickFocus.Width = options.Width = Design.DesktopTarget;
        focusActions = new Border
        {
            Background = CaptureFill, BorderBrush = CaptureEdge, BorderThickness = new Thickness(1),
            CornerRadius = frame.CornerRadius, Margin = new Thickness(Design.ControlGap, 0, 0, 0),
            Child = new StackPanel { Orientation = Orientation.Horizontal, Children = { quickFocus, options } }
        };
        var bar = ReadingRow(frame, frame, focusActions);
        bar.Margin = new Thickness(0, 10, 0, 0);
        capturePanel.Children.Add(preview);
        capturePanel.Children.Add(bar);
        // Keep transport controls at the same coordinates when capture
        // grows to show a parsed draft or disappears on Progress.
        return new StackPanel { Margin = new Thickness(0, 0, 0, 18), Children = { capturePanel, timerRow } };
    }

    void SetActions()
    {
        actionsBar ??= CaptureBar();
        timerRow.Child = session == null ? null : TimerCard(session, false);
        // A tab change can rebuild the player between ticks, or while
        // paused with no future tick. Paint progress and status immediately.
        if (session != null) UpdateClock();
        player.Child = page == Page.Progress && session == null ? null : actionsBar;
        capturePanel.Visibility = page == Page.Progress ? Visibility.Collapsed : Visibility.Visible;
        focusActions!.Visibility = session == null && location.OffersFocusShortcut ? Visibility.Visible : Visibility.Collapsed;
        if (page == Page.Progress) return;
        string target = inboxOpen ? "" : DayKey(captureDate);
        if (captureDay != target)
        {
            captureDay = target;
            SetDraft(drafts.GetValueOrDefault(target, ""));
        }
        var name = inboxOpen ? Design.AddToInbox : location.Overview ? Design.AddToTomorrow :
            page == Page.Today ? Design.AddTask : captureDate.Year == DateTime.Today.Year
                ? $"Add to {captureDate:MMM d}" : $"Add to {captureDate:MMM d, yyyy}";
        placeholder!.Text = session == null ? name + "  ·  Ctrl+K" : name;
        AutomationProperties.SetName(captureTitle, name);
        captureTitle.ToolTip = IsPast(target) ? "Enter to review the past date before saving." :
            "Try “Read every night 20m”. Enter to add. Ctrl+N for details. Start with \\ for a literal title.";
        AutomationProperties.SetHelpText(captureTitle, captureTitle.ToolTip.ToString());
        DescribeFreeTimer(quickFocus!);
    }

    static JsonNode SuggestFocus(DateTime now) => Call(new
    {
        op = "suggestFocus", today = DayKey(now),
        from = new DateTimeOffset(now.Date).ToUnixTimeMilliseconds(), minute = now.Hour * 60 + now.Minute
    });

    static string? SuggestedTask() => SuggestFocus(DateTime.Now)["task"]?.ToString();

    JsonNode? noticeMove;
    Action? refreshSuggestionMoves;
    bool MoveIsCurrent(JsonNode original)
    {
        var id = original["id"]!.ToString();
        var version = original["version"]!.ToString();
        return state!["tasks"]!.AsArray().OfType<JsonNode>()
            .Any(t => t["id"]!.ToString() == id && t["version"]!.ToString() == version);
    }

    async Task<JsonNode?> MoveOverdue(JsonNode source, string today)
    {
        var id = source["id"]!.ToString();
        var result = await Task.Run(() => Call(new { op = "moveToday", target = id, version = source["version"], today }));
        if (!Accept(result)) return null;
        // The sync listener can deliver a newer edit before this continuation.
        // Only the move's own version may authorize restoring the original task.
        var moved = result["tasks"]!.AsArray().OfType<JsonNode>()
            .FirstOrDefault(t => t["id"]!.ToString() == id);
        if (moved?["day"]?.ToString() != today || moved["version"]?.ToString() is not { Length: > 0 } version) return null;
        var original = source.DeepClone();
        original["version"] = version;
        return MoveIsCurrent(original) ? original : null;
    }

    async void MoveToToday(JsonNode source)
    {
        if (await MoveOverdue(source, Today) is not { } original) return;
        ShowNotice(Design.MovedToToday, undo: () => _ = UndoMove(original));
        noticeMove = original;
    }

    Task<bool> UndoMove(JsonNode original) => Send(new { op = "save", task = original, restoreAnchor = true });

    void Suggestions()
    {
        if (state == null) return;
        var body = new StackPanel();
        var close = Btn("Close", null, Surface);
        close.HorizontalAlignment = HorizontalAlignment.Right;
        close.IsCancel = true;
        var dialog = Sheet("Suggestions", body, this, close);
        dialog.Width = 540;
        body.Margin = new Thickness(24, 22, 24, 8);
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
            if (page == Page.Today && session == null) Draw(suggestion);
            var heading = Text("Suggested for today", Design.Metadata, Accent);
            heading.Margin = new Thickness(0, 0, 0, 6);
            var feature = new StackPanel { Children = { heading, Text(recommended["title"]!.ToString(), Design.SummaryTitle) } };
            var reason = Text(suggestion["reason"]?.ToString() ?? "", Design.Metadata, Muted);
            reason.Margin = new Thickness(0, 5, 0, 10);
            feature.Children.Add(reason);
            var start = SymbolButton(Symbol.Play, $"Start for {minutes} min", () =>
            {
                if (saving) return;
                if (Today == today) { focus = recommended; recommendedMinutes = minutes; }
                dialog.Close();
            }, Accent, Paper);
            DescribeStart(start, minutes);
            start.HorizontalAlignment = HorizontalAlignment.Left;
            feature.Children.Add(start);
            body.Children.Add(new Border { Background = FeaturedField, CornerRadius = new CornerRadius(Design.RowOuter),
                Child = feature, Padding = new Thickness(16, 14, 16, 12) });
        }
        void Section(string name, IEnumerable<JsonNode> tasks, bool start = false)
        {
            var section = tasks.ToList();
            if (section.Count == 0) return;
            var title = Text(name, Design.SectionTitle, name == Design.Overdue ? Danger : Ink);
            title.Margin = new Thickness(0, body.Children.Count == 0 ? 0 : 20, 0, 10);
            body.Children.Add(title);
            foreach (var (index, task) in section.Index())
            {
                var overdue = !start && task["day"]!.ToString() != "";
                var label = task["title"]!.ToString();
                var info = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 12, 0) };
                info.Children.Add(Text(label, Design.TaskTitle));
                var detail = Text(TaskDetails(task, overdue, compact: true), Design.Metadata, TaskDetail);
                detail.Margin = new Thickness(0, 4, 0, 0);
                if (detail.Text.Length == 0) detail.Visibility = Visibility.Collapsed;
                info.Children.Add(detail);
                var verb = start ? Design.StartFocus : overdue ? Design.MoveToToday : "Add to Today";
                var action = Btn(IconLabel(start ? Symbol.Play : Symbol.Schedule, verb, TaskPlayInk, Design.Metadata),
                    null, TaskPlay, TaskPlayInk);
                action.Padding = new Thickness(10, 6, 10, 6);
                action.VerticalAlignment = VerticalAlignment.Center;
                action.ToolTip = verb;
                AutomationProperties.SetName(action, $"{action.ToolTip}: {label}");
                JsonNode? undoMove = null;
                var row = ReadingRow(info, info, action);
                row.MinHeight = Design.DesktopTarget;
                row.Margin = new Thickness(16, 12, 16, 12);
                body.Children.Add(TaskRow(row, index, section.Count));
                action.Click += async (_, _) =>
                {
                    if (saving) return;
                    if (undoMove == null && today != Today) { dialog.Close(); return; }
                    if (start) { focus = task; dialog.Close(); return; }
                    saving = true;
                    if (overdue && undoMove == null)
                    {
                        undoMove = await MoveOverdue(task, today);
                        saving = false;
                        if (undoMove == null) return;
                        // The modal sheet covers the planner's usual Undo notice.
                        detail.Text = Design.MovedToToday;
                        detail.Foreground = Accent;
                        action.Content = action.ToolTip = "Undo";
                        AutomationProperties.SetName(action, $"Undo move to today: {label}");
                        refreshSuggestionMoves += () =>
                        {
                            if (!action.IsEnabled || MoveIsCurrent(undoMove)) return;
                            action.IsEnabled = false;
                            detail.Text = "Task changed";
                            action.Visibility = Visibility.Collapsed;
                        };
                        return;
                    }
                    bool saved;
                    if (undoMove != null)
                    {
                        action.IsEnabled = false;
                        saved = await UndoMove(undoMove);
                        action.IsEnabled = true;
                        if (!saved) refreshSuggestionMoves?.Invoke();
                    }
                    else
                    {
                        var copy = task.DeepClone();
                        copy["day"] = today;
                        saved = await Send(new { op = "save", task = copy });
                    }
                    saving = false;
                    if (!saved) return;
                    action.MoveFocus(new TraversalRequest(FocusNavigationDirection.Next));
                    var message = undoMove != null ? "Move undone" : "Added to Today";
                    detail.Text = message;
                    detail.Visibility = Visibility.Visible;
                    detail.Foreground = Accent;
                    action.IsEnabled = false;
                    action.Content = Glyph(Symbol.Check, Accent);
                    action.ToolTip = message;
                    AutomationProperties.SetName(action, $"{message}: {label}");
                };
            }
        }
        Section(Design.Overdue, open.Where(t => t["day"]!.ToString() != "" && string.CompareOrdinal(t["day"]!.ToString(), today) < 0));
        Section(Design.Inbox, open.Where(t => t["day"]!.ToString() == ""));
        if (session == null) Section("Focus today", open.Where(t => t != recommended && t["day"]!.ToString() == today).Take(3), start: true);
        if (body.Children.Count == 0) body.Children.Add(Text("No suggestions for today.", 16, Muted));
        dialog.Loaded += (_, _) => close.Focus();
        dialog.ShowDialog();
        refreshSuggestionMoves = null;
        if (focus != null && recommendedMinutes.HasValue) Act("start", focus, minutes: recommendedMinutes);
        else if (focus != null) ChooseDuration(focus);
    }
}
