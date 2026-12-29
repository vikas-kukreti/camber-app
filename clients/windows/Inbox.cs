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
    void ShowInbox(bool open)
    {
        DismissNotice();
        inboxOpen = open;
        Draw();
        viewport.ScrollToTop();
        header.MoveFocus(new System.Windows.Input.TraversalRequest(System.Windows.Input.FocusNavigationDirection.First));
    }

    FrameworkElement InboxHeading()
    {
        var back = Btn(IconLabel(Symbol.Left, Design.BackToDay, Accent), () => ShowInbox(false), Paper, Accent);
        back.Padding = new Thickness(0);
        back.HorizontalAlignment = HorizontalAlignment.Left;
        AutomationProperties.SetName(back, Design.BackToDay);
        return ReadingRow(back, back, Tools(0));
    }

    void DrawInbox(List<JsonNode> tasks)
    {
        int count = tasks.Count(t => !(bool)t["done"]!);
        rows.Children.Add(Text(Design.Inbox, Design.PageTitle));
        rows.Children.Add(Text($"Unscheduled · {count} open", Design.Metadata, Muted));
        if (tasks.Count == 0)
        {
            var hint = new StackPanel { Margin = new Thickness(14) };
            hint.Children.Add(Text(Design.EmptyInbox, Design.SectionTitle));
            var subtitle = Text(Design.InboxHint, 13, Muted);
            subtitle.Margin = new Thickness(0, 5, 0, 0);
            hint.Children.Add(subtitle);
            rows.Children.Add(hint);
        }
        foreach (var task in tasks.Where(t => !(bool)t["done"]!)) InboxRow(task);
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
            foreach (var task in tasks.Where(t => (bool)t["done"]!)) InboxRow(task);
    }

    void InboxRow(JsonNode task)
    {
        var title = task["title"]!.ToString();
        bool done = (bool)task["done"]!;
        bool active = !done && session != null && !(bool)session["resting"]! &&
            session["task"]!.ToString() == task["id"]!.ToString();
        var line = new DockPanel();
        var check = active ? Btn(Glyph(session!["pause"] != null ? Symbol.Pause : Symbol.Clock, SessionSignal(session)),
            Expand, Brushes.Transparent) : Btn(new Border
        {
            BorderBrush = done ? Muted : TaskDetail,
            BorderThickness = new Thickness(1.5), CornerRadius = new CornerRadius(10), Height = 20, Width = 20,
            Child = done ? Glyph(Symbol.Check, Muted, 16) : null
        }, () => Toggle(task), Brushes.Transparent);
        check.Padding = new Thickness(1);
        AutomationProperties.SetName(check, (active ? Design.ExpandTimer + ": " : done ? "Reopen " : "Complete ") + title);
        Docked(line, check, Dock.Left);
        var label = Text(title, Design.TaskTitle, done ? Muted : Ink);
        label.MaxHeight = 92;
        label.TextTrimming = TextTrimming.CharacterEllipsis;
        if (done) label.TextDecorations = TextDecorations.Strikethrough;
        var body = new StackPanel();
        body.Children.Add(label);
        var meta = TaskDetails(task, false, compact: true);
        if (meta.Length != 0) body.Children.Add(Text(meta, Design.Metadata, TaskDetail));
        var edit = Btn(body, () => Editor(task), Brushes.Transparent);
        TrackTask(edit, task, active: active);
        if (foundId == task["id"]!.ToString()) foundRow = edit;
        edit.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        edit.Padding = new Thickness(0);
        var details = TaskDetails(task, false);
        edit.ToolTip = $"{title} · {details}";
        AutomationProperties.SetName(edit, "Edit " + title);
        AutomationProperties.SetHelpText(edit, details);
        if (!done)
        {
            string target = selected == DateTime.Today ? "Today" : selected.ToString("MMM d");
            var schedule = Btn(IconLabel(Symbol.Add, target, Accent), () => Schedule(task, target), Brushes.Transparent);
            schedule.Padding = new Thickness(10, 4, 10, 4);
            schedule.ToolTip = "Add to " + target;
            AutomationProperties.SetName(schedule, $"Schedule {title} for {target}");
            Docked(line, schedule, Dock.Right);
        }
        line.Children.Add(edit);
        rows.Children.Add(new Border {
            Child = line, CornerRadius = new CornerRadius(Design.FieldRadius), Margin = new Thickness(0, 6, 0, 0),
            Padding = new Thickness(6, 6, 8, 6),
            Background = active ? TaskField : done ? Paper : Surface
        });
    }

    async void Schedule(JsonNode source, string target)
    {
        var task = source.DeepClone();
        var destination = day;
        task["day"] = destination;
        if (!await Send(new { op = "save", task })) return;
        var updated = state!["tasks"]!.AsArray().OfType<JsonNode>()
            .FirstOrDefault(t => t["id"]!.ToString() == source["id"]!.ToString());
        if (updated == null || updated["day"]!.ToString() != destination || (bool)updated["done"]!
            || updated["minute"] != null || updated["repeat"]!.ToString() != "none") return;
        var original = updated.DeepClone();
        original["day"] = "";
        ShowInbox(false);
        ShowNotice($"Added to {target}", "Undo", async () =>
        {
            if (await Send(new { op = "save", task = original })) ShowInbox(true);
        });
    }
}
