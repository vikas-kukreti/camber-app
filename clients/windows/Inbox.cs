using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using static Planner.Components.Theme;
using static Planner.Components.UI;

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
        rows.Children.Add(Disclosure($"Completed · {tasks.Count - count}", !inboxFolded,
            () => { inboxFolded = !inboxFolded; Draw(); }));
        if (!inboxFolded)
            foreach (var (index, task) in tasks.Where(t => (bool)t["done"]!).Index()) InboxRow(task, index, tasks.Count - count);
    }

    void InboxRow(JsonNode task, int index, int count, bool active = false)
    {
        var title = task["title"]!.ToString();
        bool done = (bool)task["done"]!;
        var label = Text(title, Design.TaskTitle, done ? Muted : Ink);
        label.MaxHeight = TypeSize(92);
        OnTypeChange(label, () => label.MaxHeight = TypeSize(92));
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
        var edit = TaskButton(body, () => Editor(task), task, active: active);
        var details = TaskDetails(task, false);
        edit.ToolTip = details.Length == 0 ? title : $"{title} · {details}";
        AutomationProperties.SetName(edit, "Edit " + title);
        AutomationProperties.SetHelpText(edit, details);
        Button? schedule = null;
        FrameworkElement? trailing = null;
        if (!done)
        {
            schedule = ScheduleButton(task, false, edit, meta);
            trailing = active ? ActivePhase(session!) : TaskStart(task);
        }
        rows.Children.Add(TaskRow(index, count, TaskCheck(task, active), edit, schedule, trailing));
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
