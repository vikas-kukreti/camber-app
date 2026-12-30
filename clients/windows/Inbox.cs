using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;

namespace Planner;

sealed partial class Agenda
{
    void DrawInbox(List<JsonNode> tasks, JsonNode? pinned)
    {
        int count = tasks.Count(t => !(bool)t["done"]!);
        rows.Children.Add(SectionLabel($"Unscheduled · {count} open"));
        if (tasks.Count == 0)
        {
            var hint = new StackPanel { Margin = new Thickness(14) };
            hint.Children.Add(Text(Design.EmptyInbox, Design.SectionTitle));
            var subtitle = Text(Design.InboxHint, 13, Muted);
            subtitle.Margin = new Thickness(0, 5, 0, 0);
            hint.Children.Add(subtitle);
            rows.Children.Add(hint);
        }
        foreach (var (index, task) in tasks.Where(t => !(bool)t["done"]!).OrderByDescending(t => t == pinned).Index())
            InboxRow(task, index, count, task == pinned);
        if (count == tasks.Count) return;
        var heading = new DockPanel();
        var arrow = Chevron(!inboxFolded);
        Docked(heading, arrow, Dock.Right);
        heading.Children.Add(Text($"Completed · {tasks.Count - count}", Design.Metadata, Muted));
        var toggle = Btn(heading,
            () => { inboxFolded = !inboxFolded; Draw(); }, Paper);
        HighlightArrow(toggle, arrow);
        toggle.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        System.Windows.Automation.AutomationProperties.SetName(toggle, $"Completed · {tasks.Count - count}");
        rows.Children.Add(toggle);
        if (!inboxFolded)
            foreach (var (index, task) in tasks.Where(t => (bool)t["done"]!).Index()) InboxRow(task, index, tasks.Count - count);
    }

    void InboxRow(JsonNode task, int index, int count, bool active = false)
    {
        var title = task["title"]!.ToString();
        bool done = (bool)task["done"]!;
        var line = new DockPanel();
        var check = Btn(TaskMark(done), active ? FinishAction(session!) : () => Toggle(task), Brushes.Transparent);
        check.Padding = new Thickness(1);
        AutomationProperties.SetName(check, (active ? "Finish " : done ? "Reopen " : "Complete ") + title);
        Docked(line, check, Dock.Left);
        var label = Text(title, Design.TaskTitle, done ? Muted : Ink);
        label.MaxHeight = 92;
        label.TextTrimming = TextTrimming.CharacterEllipsis;
        if (done) label.TextDecorations = TextDecorations.Strikethrough;
        var body = new StackPanel();
        body.Children.Add(label);
        var meta = TaskDetails(task, false, compact: true);
        if (meta.Length != 0)
        {
            label.Margin = new Thickness(0, 0, 0, 4);
            body.Children.Add(Text(meta, Design.Metadata, TaskDetail));
        }
        var edit = Btn(body, () => Editor(task), Brushes.Transparent);
        TrackTask(edit, task, active: active);
        if (foundId == task["id"]!.ToString()) foundRow = edit;
        edit.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        edit.Padding = new Thickness(6, 3, 9, 3);
        var details = TaskDetails(task, false);
        edit.ToolTip = details.Length == 0 ? title : $"{title} · {details}";
        AutomationProperties.SetName(edit, "Edit " + title);
        AutomationProperties.SetHelpText(edit, details);
        if (!done)
        {
            var schedule = Btn(IconLabel(Symbol.Schedule, "Today", Accent), () => Schedule(task), Brushes.Transparent);
            schedule.Padding = new Thickness(10, 4, 10, 4);
            schedule.ToolTip = "Add to Today";
            AutomationProperties.SetName(schedule, $"Schedule {title} for Today");
            Docked(line, schedule, Dock.Right);
            Docked(line, active ? ActivePhase(session!) : TaskStart(task), Dock.Right);
        }
        line.Children.Add(edit);
        line.Margin = new Thickness(6, 8, 10, 8);
        rows.Children.Add(TaskRow(line, index, count));
    }

    async void Schedule(JsonNode source)
    {
        var task = source.DeepClone();
        var destination = Today;
        task["day"] = destination;
        if (!await Send(new { op = "save", task })) return;
        var updated = state!["tasks"]!.AsArray().OfType<JsonNode>()
            .FirstOrDefault(t => t["id"]!.ToString() == source["id"]!.ToString());
        if (updated == null || updated["day"]!.ToString() != destination || (bool)updated["done"]!
            || updated["minute"] != null || updated["repeat"]!.ToString() != "none") return;
        var original = updated.DeepClone();
        original["day"] = "";
        Navigate(Page.Today);
        ShowNotice("Added to Today", "Undo", async () =>
        {
            if (await Send(new { op = "save", task = original })) Navigate(Page.Inbox);
        });
    }
}
