using System;
using System.Globalization;
using System.Linq;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using static Planner.Components.Theme;
using static Planner.Components.UI;

namespace Planner;

sealed partial class Agenda
{
    Action? refreshSearch;
    string? foundId;
    Button? foundRow;

    void RevealTask(string? id, DateTime? destination, bool reminder = false)
    {
        foundId = id;
        if (reminder) Navigate(Page.Today);
        else OpenDestination(destination);
        foundId = null;
        var row = foundRow;
        foundRow = null;
        if (row != null) Dispatcher.InvokeAsync(() => { row.Focus(); row.BringIntoView(); });
    }

    sealed record Match(JsonNode Task)
    {
        public bool HasNext { get; set; } = true;
        public string Title => Task["title"]!.ToString();
        public string Details => TaskDetails(Task, true);
        public override string ToString() => $"{Title}, {Details}";
    }

    void FindTask()
    {
        if (state == null || state["breakPrompt"] != null) return;
        var body = new StackPanel();
        var cancel = CancelButton();
        cancel.HorizontalAlignment = HorizontalAlignment.Right;
        var dialog = Sheet(Design.SearchTasks, body, this, cancel, animate: true);
        dialog.Width = 490;
        var query = new TextBox();
        var clear = IconButton(Symbol.Close, Design.ClearSearch, () => { query.Clear(); query.Focus(); }, Muted);
        var search = InlineInput(query, null, clear);
        Field(body, Design.SearchHint, search);
        AutomationProperties.SetName(query, Design.SearchHint);
        var count = Text("", Design.Metadata, Muted);
        count.Margin = new Thickness(0, 10, 0, 10);
        AutomationProperties.SetLiveSetting(count, System.Windows.Automation.AutomationLiveSetting.Polite);
        body.Children.Add(count);
        var results = new ListBox
        {
            Height = Math.Min(320, dialog.MaxHeight * .55),
            Background = System.Windows.Media.Brushes.Transparent, Foreground = Ink, BorderThickness = new Thickness(0),
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            ItemTemplate = (DataTemplate)Application.Current.FindResource("TaskMatch")
        };
        results.Resources["TaskHeading"] = Body;
        void SizeResults()
        {
            results.Resources["TaskHeadingSize"] = TypeSize(Design.TaskTitle);
            results.Resources["TaskDetailSize"] = TypeSize(Design.Metadata);
        }
        SizeResults();
        OnTypeChange(results, SizeResults);
        ScrollViewer.SetHorizontalScrollBarVisibility(results, ScrollBarVisibility.Disabled);
        AutomationProperties.SetName(results, Design.SearchTasks);
        body.Children.Add(results);
        void Filter()
        {
            var selected = (results.SelectedItem as Match)?.Task["id"]?.ToString();
            var term = query.Text.Trim();
            var matches = state["tasks"]!.AsArray().OfType<JsonNode>()
                .Where(t => !(bool)t["done"]! && TaskContent.Matches(t, term))
                .Select(t => new Match(t)).ToArray();
            if (matches.Length > 0) matches[^1].HasNext = false;
            results.ItemsSource = matches;
            // Preserve the dialog's height while typing, without presenting an
            // empty white field or a dead keyboard stop below the recovery hint.
            results.Visibility = matches.Length == 0 ? Visibility.Hidden : Visibility.Visible;
            if (selected != null)
                results.SelectedItem = matches.FirstOrDefault(m => m.Task["id"]?.ToString() == selected);
            count.Text = matches.Length > 0 ? $"{Design.SearchScope} · {matches.Length}" :
                state["tasks"]!.AsArray().Any(t => !(bool)t!["done"]!) ? Design.NoMatches : Design.NoOpenTasks;
        }
        query.TextChanged += (_, _) => Filter();
        void Open(Match task)
        {
            dialog.Closed += (_, _) => Reveal(task);
            dialog.Close();
        }
        void Reveal(Match task)
        {
            var day = task.Task["day"]!.ToString();
            RevealTask(task.Task["id"]!.ToString(), day == "" ? null :
                DateTime.ParseExact(day, "yyyy-MM-dd", CultureInfo.InvariantCulture));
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
                results.ScrollIntoView(results.SelectedItem);
                results.UpdateLayout();
                (results.ItemContainerGenerator.ContainerFromIndex(0) as ListBoxItem)?.Focus();
                e.Handled = true;
            }
            else if (e.Key == Key.Up && results.SelectedIndex == 0 && results.IsKeyboardFocusWithin)
            {
                query.Focus();
                e.Handled = true;
            }
            else if (e.Key == Key.Enter && (query.IsKeyboardFocused || results.IsKeyboardFocusWithin))
            {
                e.Handled = true;
                Open((Match)(query.IsKeyboardFocused ? results.Items[0] : results.SelectedItem ?? results.Items[0]));
            }
        };
        dialog.Loaded += (_, _) => query.Focus();
        refreshSearch = Filter;
        Filter();
        dialog.ShowDialog();
        refreshSearch = null;
    }
}
