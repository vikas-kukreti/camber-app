using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using static Planner.Components.Theme;
using static Planner.Components.UI;

namespace Planner;

sealed partial class Agenda
{
    readonly Border timerRow = new() { Margin = new Thickness(0, 0, 0, 12) };
    Button? addTask;

    Button TimerOptions() => MenuButton(Symbol.Down, "Timer options", Muted,
        new("Start for 5 min", () => _ = Send(new { op = "free", minutes = 5, today = Today })),
        new("Count up", () => _ = Send(new { op = "free", countUp = true, today = Today })),
        new("Choose duration or task…", ChooseDuration));

    void DescribeFreeTimer(Button button)
    {
        var start = preferredMinutes == 0 ? "Start counting up without a task" : $"Start {preferredMinutes} min without a task";
        AutomationProperties.SetName(button, start);
        AutomationProperties.SetAcceleratorKey(button, "Ctrl+Shift+P");
        DescribeStart(button, preferredMinutes, start + " (Ctrl+Shift+P)");
    }

    void SetActions()
    {
        timerRow.Child = session == null ? null : TimerCard(session, false);
        // A tab change can rebuild the player between ticks, or while
        // paused with no future tick. Paint progress and status immediately.
        if (session != null) UpdateClock();
        player.Child = session == null ? null : timerRow;
        if (addTask == null) return;
        var name = inboxOpen ? Design.AddToInbox : location.PlanningTomorrow ? Design.AddToTomorrow :
            page == Page.Today ? Design.AddTask : captureDate.Year == DateTime.Today.Year
                ? $"Add to {captureDate:MMM d}" : $"Add to {captureDate:MMM d, yyyy}";
        addTask.ToolTip = $"{name} (Ctrl+N or Ctrl+K)";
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
        var close = CancelButton("Close");
        close.HorizontalAlignment = HorizontalAlignment.Right;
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
            body.Children.Add(Card(feature, FeaturedField, radius: Design.RowOuter));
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
                var info = DetailLabel(label, TaskDetails(task, overdue, compact: true), out var detail);
                var verb = start ? Design.StartFocus : overdue ? Design.MoveToToday : "Add to Today";
                var action = SymbolButton(start ? Symbol.Play : Symbol.Schedule, verb, null, TaskPlay, TaskPlayInk);
                action.Padding = new Thickness(10, 6, 10, 6);
                action.VerticalAlignment = VerticalAlignment.Center;
                action.ToolTip = verb;
                AutomationProperties.SetName(action, $"{action.ToolTip}: {label}");
                JsonNode? undoMove = null;
                body.Children.Add(GroupRow(ActionRow(info, action), index, section.Count, GroupPadding, taskTitle: info));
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
