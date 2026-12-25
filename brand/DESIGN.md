# Camber native design system

Edit `design.json` for semantic colors, layout, type sizes, action labels and focus choices. The palette lists the light value first and the dark value second. Named colors come from `brand.json`. Sizes use native units: points on Apple, effective pixels in WPF and dp (sp for text) on Android.

Run `python3 brand/design.py` and commit the Swift, Kotlin and C# output. `python3 brand/generate.py` also includes this step when rebuilding artwork. CI runs `python3 brand/design.py --check` to verify the generated files, minimum 4.5:1 text contrast and preset consistency.

## Typography

Use Manrope ExtraBold for page titles (34) and completion headings (20), SemiBold for task titles (17) and sections (16). Keep secondary text at 14, with 13 for short weekday labels. Use the system text face for details, editing and clocks, with tabular figures for changing times.

Align mixed-size text on the first baseline. Center icons and disclosure arrows on their row, independently of the text.

The two static faces in `clients/shared/font` come from [Manrope](https://github.com/google/fonts/tree/main/ofl/manrope) under the [SIL Open Font License](../clients/shared/raw/manrope_ofl.txt). To reproduce them, use `fonttools varLib.instancer 'Manrope[wght].ttf' wght=600 --update-name-table -o clients/shared/font/manrope_600.ttf` and repeat for 800. Source SHA-256: `3ae11c49db0455a3cc33e37d380f20fdb8c7f8b41dc07625c177e3d87a9d6ae6`.

## Interaction rules

- **One agenda:** The month heading and its chevron toggle the week strip in place. Show Today as a shortcut only when another date is selected. Include overdue work only on the current day.
- **Search:** The magnifying glass (Command-F or Ctrl-F on desktop) finds open tasks by name across all dates and Inbox. Show the date or Inbox and duration so people can distinguish similar names. Show a repeating task only once, on its next open date. Choosing a result reveals the task in context; cancelling preserves the current day.
- **Editing:** Keep drafts on validation and write failures. Confirm before discarding changed task fields. If the original changed on another device, offer to save a new task without replacing the latest version. Explain the scope of a deletion before removing a repeating task or ending its timer.
- **Inbox:** Keep undated tasks beside the agenda on desktop. On phones, show an Inbox count in the header and replace the calendar with Inbox when opened. Keep the selected day for the calendar action on each task. Exclude undated tasks from the day's totals.
- **Capture:** Use one editor. Add task, Command-N and Ctrl-N open it on the selected day. Add to Inbox saves without a date.
- **Repeat:** Show Repeat and time controls even for undated drafts. Choosing either supplies a start day. Moving to Inbox clears the time and repeat rule.
- **Duration:** Editors expose the common presets directly and accept 1–1,440 minutes. Use `25m` on compact chips and `25 min` in task details.
- **Tasks:** Group the day by Overdue, Schedule, Anytime, then Completed. Keep completed Inbox tasks in a separate collapsed group. Start with the completion button, put the editable title and metadata in the middle, and put play on the right. Show Undo after scheduling or completion and View for the next occurrence. For a manual repeat completion, offer Undo alongside View if local or supported by the relay. Undo restores the scheduled date and keeps focus time. Editing, starting or completing the successor invalidates the action.
- **Day progress:** Keep the task list directly below the week and a thin progress line. Put Start focus on the first open task when space allows. When every task is done, replace the counts and time left with **All done** and the day's focused time. On Today, show yesterday's focused time beneath the summary when it is greater than zero.
- **After a break:** Show a non-actionable **Up next** task preview during a break when open work exists. On **What’s next?**, lead with one **Suggested** task and keep any others behind **Choose another task**. Follow the engine's task order so the suggestion matches the agenda.
- **History:** Show the day's `displayMs` on each task, including completed tasks. Preserve the time for deleted or moved tasks. Record untitled Pomodoros under Other. The checked button asks before reopening. A finished repeat's title opens the series editor and leaves its snapshot intact.
- **Navigation:** Open Settings in a modal on desktop with Sync fields visible. Use a page and system back on phones. Keep motion brief and respect reduced motion.
- **Android Back and typing:** Follow the keyboard’s actual position. Focus new task names, search and custom minutes on entry. Keep existing tasks and Sync ready to inspect without a keyboard. Move directly between fields; tapping a preset or the background ends typing. Back hides the keyboard first. The next swipe previews the underlying page or moves a sheet down. Reversing the swipe preserves the current screen, selection and timer. Only a committed dismissal can prompt to discard edits.
- **Focus:** Open the timer on a local start. Show a break when focus ends in the active app. Keep the canvas neutral and use green, amber and blue accents for focus, pause and break. Always label the state. Back to plan leaves the timer in a compact strip with a single add button on phones. Finish task completes the task. End session and switching focus leave it open. Confirm before switching. Use the native clock and respect reduced motion.
- **Timer motion:** Put the phase icon and label in a tinted capsule above the clock. At an hour, switch from `MM:SS` to `H:MM:SS`. The shrinking arc and its endpoint always show actual time remaining. Twelve marks move outward once on entry and on a phase change, with longer marks at the quarter. Keep the compact ring plain. No continuous decorative animations, and no moving clock or ring while paused. Use the shared motion durations in milliseconds.
- **Mac menu bar:** Show a template progress ring, the task name truncated to a fixed width and the monospaced countdown. During a break show **Break**; while paused draw pause bars in the ring and freeze both the arc and digits. Keep the width steady across ticks and speak the phase, title and remaining duration through accessibility.
- **Feedback:** Show session results in the plan, clear them on the next start and leave timer controls unobstructed. Give View and Undo separate touch targets. Move actions or duration presets to another row when larger text needs more space. Pair timer starts, breaks and completions with distinct light haptics where the platform provides them; user actions use a quieter tick, and system haptic and sound settings are respected. A silent timer still uses haptic cues.
- **Android Live Updates:** Request promotion for a focus session or break, never for idle sync. Use the leading icon for the remaining arc and pause state. Prefer the system countdown. On phones that show only text, supply the remaining time while the screen is on. Keep the task title and finish time in the expanded card. Automatically restore a dismissed timer notification while the same session is active or paused.
- **Android updates:** Settings and the agenda share one check and download. Show progress as it arrives and offer installation only after verification.

## Visual review

Check an empty plan, populated list, open editor, active timer and paused fullscreen view in both themes. Check narrow layouts and large text. Preserve platform keyboard, screen reader and calendar behavior. Compare roles, hierarchy and the number of steps for each action rather than matching font rasterization.
