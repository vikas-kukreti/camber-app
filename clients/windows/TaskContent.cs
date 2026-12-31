using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Text.Json.Nodes;

namespace Planner;

sealed record Subtask(string title, bool done);

static class TaskContent
{
    public const int MaxSubtasks = 64;
    public static bool NameTooLong(string name) => Encoding.UTF8.GetByteCount(name.Trim()) > 1024;
    public static bool NotesTooLong(string notes) => Encoding.UTF8.GetByteCount(notes) > 16384;

    // Keep Windows line breaks from consuming extra bytes in a synced note.
    public static string CleanNotes(string notes) => notes.Trim().Replace("\r\n", "\n");
    public static Subtask[] CleanSubtasks(IEnumerable<Subtask> items) => items
        .Where(item => !string.IsNullOrWhiteSpace(item.title))
        .Select(item => new Subtask(item.title.Trim(), item.done)).ToArray();
    public static Subtask[] CaptureSubtasks(string text) =>
        CleanSubtasks(text.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries)
            .Select(step => new Subtask(step, false)));

    public static bool Matches(JsonNode task, string term)
    {
        bool Contains(JsonNode? value) => value?.ToString().Contains(term, StringComparison.CurrentCultureIgnoreCase) == true;
        return Contains(task["title"]) || Contains(task["notes"]) || Contains(task["resumeNote"]) ||
            task["subtasks"] is JsonArray items && items.Any(item => Contains(item?["title"]));
    }

    public static string Describe(JsonNode task, string description, bool showResume = true)
    {
        void Append(string text) => description = description.Length == 0 ? text : $"{description} · {text}";
        if (task["subtasks"] is JsonArray { Count: > 0 } items)
        {
            int done = items.Count(item => (bool?)item?["done"] == true);
            Append($"{done}/{items.Count} " + (items.Count == 1 ? "subtask" : "subtasks"));
        }
        if (!string.IsNullOrWhiteSpace(task["notes"]?.ToString())) Append("Notes");
        if (showResume && !string.IsNullOrWhiteSpace(task["resumeNote"]?.ToString())) Append("Resume note");
        return description;
    }
}
