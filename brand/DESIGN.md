# Camber native design system

Edit `design.json` for semantic colors, layout, type sizes, action labels and focus choices. The palette lists the light value first and the dark value second. Named colors come from `brand.json`. Sizes use native units: points on Apple, effective pixels in WPF and dp (sp for text) on Android.

Run `python3 brand/design.py` and commit the Swift, Kotlin and C# output. `python3 brand/generate.py` also includes this step when rebuilding artwork. CI runs `python3 brand/design.py --check` to verify the generated files, minimum 4.5:1 text contrast and preset consistency.

## Interaction rules

- **One agenda:** The date and week strip change the day in place. Show Today as a shortcut only when another date is selected. Include overdue work only on the current day.
- **Inbox:** Keep undated tasks beside the agenda on desktop. On phones, show an Inbox count in the header and replace the calendar with Inbox when opened. Keep the selected day for the calendar action on each task. Exclude undated tasks from the day's totals.
- **Capture:** Use one quick entry bar on desktop. Command-N or Ctrl-N focuses the title. Add task and quick entry use the selected day. Add to Inbox saves without a date. Tapping the empty-day prompt starts capture.
- **Repeat:** Show Repeat and time controls even for undated drafts. Choosing either supplies a start day. Moving to Inbox clears the time and repeat rule. Desktop quick entry keeps the draft when opening details and resets Repeat after saving.
- **Duration:** Opening the quick-entry menu shows minute choices immediately. Mark the selected value. Choosing a duration preserves the draft and returns focus to the title. Editors expose the common presets directly and accept 1–1,440 minutes. Use `25m` on compact chips and `25 min` in menus and task details.
- **Tasks:** Group the day by Overdue, Schedule, Anytime, then Completed. Keep completed Inbox tasks in a separate collapsed group. Start with the completion button, put the editable title and metadata in the middle, and put play on the right. Show Undo after scheduling or completion and View for the next occurrence.
- **Day progress:** Keep the task list directly below the week and a thin progress line. Put Start focus on the first open task when space allows.
- **Focus:** Open the timer on a local start. Show a break when focus ends in the active app. Keep the canvas neutral and use green, amber and blue accents for focus, pause and break. Always label the state. Back to plan leaves the timer in a compact strip with a single add button on phones. Finish task completes the task. End session and switching focus leave it open. Confirm before switching. Use the native clock and respect reduced motion.
- **Android Live Updates:** Request promotion for a focus session or break, never for idle sync. Use the leading icon for the remaining arc and pause state. Prefer the system countdown. On phones that show only text, supply the remaining time while the screen is on. Keep the task title and finish time in the expanded card. Automatically restore a dismissed timer notification while the same session is active or paused.
- **Android updates:** Settings and the agenda share one check and download. Show progress as it arrives and offer installation only after verification.

## Visual review

Check an empty plan, populated list, open editor, active timer and paused fullscreen view in both themes. Check narrow layouts and large text. Preserve platform keyboard, screen reader and calendar behavior. Compare roles, hierarchy and the number of steps for each action rather than matching font rasterization.
