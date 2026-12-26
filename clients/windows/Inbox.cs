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
            hint.Children.Add(Text(Design.EmptyInbox, 14, Ink, true));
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
        heading.Children.Add(Text($"Completed · {tasks.Count - count}", 14, Accent, true));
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
        var line = new DockPanel();
        var check = Btn(new Border
        {
            BorderBrush = done ? ActionFill : Muted, Background = done ? ActionFill : Brushes.Transparent,
            BorderThickness = new Thickness(1.5), CornerRadius = new CornerRadius(10), Height = 20, Width = 20,
            Child = done ? Glyph(Symbol.Check, White, 16) : null
        }, () => Toggle(task), Brushes.Transparent);
        check.Padding = new Thickness(1);
        AutomationProperties.SetName(check, (done ? "Reopen " : "Complete ") + title);
        Docked(line, check, Dock.Left);
        var label = Text(title, Design.SectionTitle, done ? Muted : Ink, true);
        label.MaxHeight = 92;
        label.TextTrimming = TextTrimming.CharacterEllipsis;
        if (done) label.TextDecorations = TextDecorations.Strikethrough;
        var edit = Btn(label, () => Editor(task), Brushes.Transparent);
        TrackTask(edit, task);
        if (foundId == task["id"]!.ToString()) foundRow = edit;
        edit.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        edit.Padding = new Thickness(0);
        edit.ToolTip = title;
        AutomationProperties.SetName(edit, "Edit " + title);
        line.Children.Add(edit);
        var body = new StackPanel();
        body.Children.Add(line);
        if (!done)
        {
            string target = selected == DateTime.Today ? "Today" : selected.ToString("MMM d");
            var details = new DockPanel { Margin = new Thickness(12, 0, 7, 5) };
            var schedule = Btn("+ " + target, () => Schedule(task, target));
            schedule.Padding = new Thickness(10, 4, 10, 4);
            schedule.ToolTip = "Add to " + target;
            AutomationProperties.SetName(schedule, $"Schedule {title} for {target}");
            Docked(details, schedule, Dock.Right);
            details.Children.Add(Text($"{task["minutes"]} min", Design.Metadata, Muted));
            body.Children.Add(details);
        }
        rows.Children.Add(new Border {
            Child = body, CornerRadius = new CornerRadius(Design.DayRadius), Margin = new Thickness(0, 0, 0, 8),
            Background = session != null && !(bool)session["resting"]! &&
                session["task"]!.ToString() == task["id"]!.ToString() ? SessionField(session) : Paper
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
