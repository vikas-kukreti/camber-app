using System;
using System.Globalization;
using System.Linq;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;

namespace Planner;

sealed partial class Agenda
{
    Action? refreshSearch;
    string? foundId;
    Button? foundRow;

    sealed record Match(JsonNode Task)
    {
        public string Title => Task["title"]!.ToString();
        public string Details
        {
            get
            {
                var day = Task["day"]!.ToString();
                var label = day == "" ? Design.Inbox : day == Today ? "Today" :
                    DateTime.ParseExact(day, "yyyy-MM-dd", CultureInfo.InvariantCulture).ToString("MMM d, yyyy");
                if (Task["minute"] is { } time) label += $" · {DateTime.Today.AddMinutes((int)time):HH:mm}";
                label += $" · {Task["minutes"]} min";
                var repeat = Task["repeat"]!.ToString();
                return repeat == "none" ? label : label + " · " + RepeatName(repeat);
            }
        }
        public override string ToString() => $"{Title}, {Details}";
    }

    void FindTask()
    {
        if (state == null || leaveSettings != null || state["breakPrompt"] != null) return;
        var body = new StackPanel();
        var dialog = Sheet(Design.SearchTasks, body);
        dialog.Width = 490;
        var query = new TextBox { Padding = new Thickness(8) };
        Field(body, Design.SearchHint, query);
        var count = Text("", Design.Metadata, Muted);
        count.Margin = new Thickness(0, 10, 0, 10);
        AutomationProperties.SetLiveSetting(count, System.Windows.Automation.AutomationLiveSetting.Polite);
        body.Children.Add(count);
        var results = new ListBox
        {
            Height = Math.Min(320, dialog.MaxHeight * .55),
            ItemTemplate = (DataTemplate)Application.Current.FindResource("TaskMatch")
        };
        ScrollViewer.SetHorizontalScrollBarVisibility(results, ScrollBarVisibility.Disabled);
        AutomationProperties.SetName(results, Design.SearchTasks);
        body.Children.Add(results);
        var cancel = Btn("Cancel", dialog.Close, Paper);
        cancel.IsCancel = true;
        cancel.HorizontalAlignment = HorizontalAlignment.Right;
        body.Children.Add(cancel);
        void Filter()
        {
            var term = query.Text.Trim();
            var matches = state["tasks"]!.AsArray().OfType<JsonNode>()
                .Where(t => !(bool)t["done"]! && t["title"]!.ToString().Contains(term, StringComparison.CurrentCultureIgnoreCase))
                .Select(t => new Match(t)).ToArray();
            results.ItemsSource = matches;
            count.Text = matches.Length > 0 ? $"{Design.SearchScope} · {matches.Length}" :
                state["tasks"]!.AsArray().Any(t => !(bool)t!["done"]!) ? Design.NoMatches : Design.NoOpenTasks;
        }
        query.TextChanged += (_, _) => Filter();
        void Open(Match task)
        {
            dialog.Close();
            var day = task.Task["day"]!.ToString();
            foundId = task.Task["id"]!.ToString();
            if (day == "") Draw();
            else SelectDay(DateTime.ParseExact(day, "yyyy-MM-dd", CultureInfo.InvariantCulture));
            foundId = null;
            var row = foundRow;
            foundRow = null;
            if (row != null) Dispatcher.InvokeAsync(() => { row.Focus(); row.BringIntoView(); });
        }
        results.PreviewMouseLeftButtonUp += (_, e) =>
        {
            if (ItemsControl.ContainerFromElement(results, e.OriginalSource as DependencyObject) is ListBoxItem { Content: Match item })
                Open(item);
        };
        dialog.PreviewKeyDown += (_, e) =>
        {
            if (results.Items.Count == 0) return;
            if (e.Key == Key.Down && query.IsKeyboardFocusWithin)
            {
                results.SelectedIndex = 0;
                results.Focus();
                e.Handled = true;
            }
            else if (e.Key == Key.Enter && !cancel.IsKeyboardFocused)
            {
                e.Handled = true;
                Open((Match)(results.SelectedItem ?? results.Items[0]));
            }
        };
        dialog.Loaded += (_, _) => query.Focus();
        refreshSearch = Filter;
        Filter();
        dialog.ShowDialog();
        refreshSearch = null;
    }
}
