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
    sealed class TaskFields
    {
        readonly TextBox notes = new() { AcceptsReturn = true, TextWrapping = TextWrapping.Wrap,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Height = 96 };
        readonly List<(TextBox Title, CheckBox Check, Button Remove)> entries = new();
        readonly StackPanel list = new();
        readonly Button heading = Btn("", null, Paper, Muted);
        readonly TextBlock progress = Text("", Design.Metadata, Muted);
        readonly System.Windows.Shapes.Path arrow = Chevron(true);
        readonly Button add;
        readonly Action<Control> reveal;
        readonly Action<Control> clearError;

        public string Notes => TaskContent.CleanNotes(notes.Text);
        public Subtask[] Subtasks => TaskContent.CleanSubtasks(entries.Select(row =>
            new Subtask(row.Title.Text, row.Check.IsChecked == true)));

        public TaskFields(StackPanel body, JsonNode? task, Action<Control> reveal, Action<Control> clearError)
        {
            this.reveal = reveal;
            this.clearError = clearError;
            var noteField = new StackPanel();
            notes.Text = task?["notes"]?.ToString() ?? "";
            Field(noteField, "Notes", notes);
            notes.VerticalContentAlignment = VerticalAlignment.Top;
            notes.Padding = new Thickness(10, 8, 10, 8);
            notes.TextChanged += (_, _) => clearError(notes);
            body.Children.Add(noteField);

            heading.Padding = new Thickness(0);
            heading.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            heading.Content = ReadingRow(progress, progress, arrow);
            HighlightArrow(heading, arrow);
            heading.Click += (_, _) =>
            {
                Expand(list.Visibility != Visibility.Visible);
                reveal(heading);
            };
            body.Children.Add(heading);
            body.Children.Add(list);

            static Button AddButton(string name)
            {
                var button = Btn(IconLabel(Symbol.Add, name, Accent), null, Paper, Accent);
                button.Padding = new Thickness(4, 4, 10, 4);
                AutomationProperties.SetName(button, name);
                return button;
            }
            var actions = new WrapPanel();
            var addNotes = AddButton("Add notes");
            void ShowNotes(bool show)
            {
                noteField.Visibility = show ? Visibility.Visible : Visibility.Collapsed;
                addNotes.Visibility = show ? Visibility.Collapsed : Visibility.Visible;
            }
            ShowNotes(notes.Text.Length != 0);
            addNotes.Click += (_, _) => { ShowNotes(true); reveal(notes); };
            actions.Children.Add(addNotes);
            add = AddButton("Add subtask");
            ToolTipService.SetShowOnDisabled(add, true);
            add.Click += (_, _) => Add();
            actions.Children.Add(add);
            body.Children.Add(actions);

            if (task?["subtasks"] is JsonArray items)
                foreach (var item in items.OfType<JsonNode>())
                    Append(item["title"]!.ToString(), (bool?)item["done"] == true);
            Expand(true);
            RefreshRows();
        }

        void Expand(bool open)
        {
            list.Visibility = open ? Visibility.Visible : Visibility.Collapsed;
            arrow.Data = Geometry.Parse(open ? Symbol.Down : Symbol.Right);
            AutomationProperties.SetHelpText(heading, open ? "Hide subtasks" : "Show subtasks");
        }

        void RefreshRows()
        {
            heading.Visibility = entries.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
            foreach (var (index, row) in entries.Index())
            {
                AutomationProperties.SetName(row.Title, $"Subtask {index + 1}");
                LabelActions(row.Title, row.Check, row.Remove);
            }
            RefreshProgress();
        }

        static void LabelActions(TextBox title, CheckBox check, Button remove)
        {
            var name = string.IsNullOrWhiteSpace(title.Text) ? AutomationProperties.GetName(title) : title.Text;
            AutomationProperties.SetName(check, name);
            AutomationProperties.SetName(remove, "Remove " + name);
        }

        void RefreshProgress()
        {
            int total = 0, done = 0;
            foreach (var row in entries)
            {
                if (string.IsNullOrWhiteSpace(row.Title.Text)) continue;
                total++;
                if (row.Check.IsChecked == true) done++;
            }
            add.IsEnabled = total < TaskContent.MaxSubtasks;
            add.ToolTip = add.IsEnabled ? null : $"Limit of {TaskContent.MaxSubtasks} subtasks";
            progress.Text = total == 0 ? "Subtasks" : $"Subtasks · {done}/{total}";
            AutomationProperties.SetName(heading, progress.Text);
        }

        void Add()
        {
            Expand(true);
            var empty = entries.FirstOrDefault(row => string.IsNullOrWhiteSpace(row.Title.Text)).Title;
            if (empty != null) { reveal(empty); return; }
            if (!add.IsEnabled) return;
            Append("", false);
            RefreshRows();
            reveal(entries[^1].Title);
        }

        void Append(string value, bool done)
        {
            var check = new CheckBox
            {
                Template = (ControlTemplate)Application.Current.FindResource("SubtaskCheck"),
                Width = Design.DesktopTarget, MinWidth = Design.DesktopTarget, Height = Design.DesktopTarget,
                Cursor = Cursors.Hand,
                Background = Paper, Foreground = Accent, BorderBrush = Muted,
                Content = Glyph(Symbol.Check, Accent, 16), IsChecked = done
            };
            var title = new TextBox { Text = value, MinHeight = Design.DesktopTarget };
            var input = InputFrame(title);
            var remove = Btn(Glyph(Symbol.Close, Muted, 18), null, Paper, Muted);
            remove.Padding = new Thickness(4);
            remove.ToolTip = "Remove subtask";
            var line = ReadingRow(input, check, input, remove);
            line.Margin = new Thickness(0, 0, 0, 4);
            list.Children.Add(line);
            entries.Add((title, check, remove));
            check.Checked += (_, _) => RefreshProgress();
            check.Unchecked += (_, _) => RefreshProgress();
            title.TextChanged += (_, _) =>
            {
                clearError(title);
                LabelActions(title, check, remove);
                RefreshProgress();
            };
            title.PreviewKeyDown += (_, e) =>
            {
                if (e.Key != Key.Enter || Keyboard.Modifiers != ModifierKeys.None) return;
                e.Handled = true;
                var index = list.Children.IndexOf(line);
                if (index + 1 < entries.Count) reveal(entries[index + 1].Title);
                else Add();
            };
            remove.Click += (_, _) =>
            {
                clearError(title);
                var index = list.Children.IndexOf(line);
                entries.RemoveAt(index);
                list.Children.RemoveAt(index);
                RefreshRows();
                reveal(entries.Count == 0 ? add : entries[Math.Min(index, entries.Count - 1)].Title);
            };
        }

        public bool Validate(Action<Control, string> invalid)
        {
            if (TaskContent.NotesTooLong(Notes))
            {
                invalid(notes, "Notes are too long. Shorten them to 16 KB or less.");
                return false;
            }
            foreach (var row in entries)
            {
                if (!TaskContent.NameTooLong(row.Title.Text)) continue;
                Expand(true);
                invalid(row.Title, "Subtask name too long. Shorten it and try again.");
                return false;
            }
            return true;
        }
    }
}
