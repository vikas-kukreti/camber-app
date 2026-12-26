# Camber native design system

Edit `design.json` for semantic colors, layout, type sizes, action labels and focus choices. The palette lists the light value first and the dark value second. Named colors come from `brand.json`. Sizes use native units: points on Apple, effective pixels in WPF and dp (sp for text) on Android.

Run `python3 brand/design.py` and commit the Swift, Kotlin and C# output. `python3 brand/generate.py` also includes this step when rebuilding artwork. CI runs `python3 brand/design.py --check` to verify the generated files, minimum 4.5:1 text contrast and preset consistency.

## App icon: Minute (C1)

<img src="../assets/icon.png" alt="Camber’s open C, five minute marks and mint check on midnight navy" width="112" height="112">

The open **C** stands for Camber. Five minute marks follow its right edge, and the check inside represents a completed task. Keep the opening clear. The two short outer marks fade to 40% opacity, the next pair to 62%, and the middle mark stays at full strength.

Use [`mark.svg`](mark.svg) as the original artwork. Its 512 × 512 view box contains three layers: `background` (solid midnight navy `#061220`), `dial` (white to ice blue) and `check` (turquoise to mint). The C has a 57-unit stroke, the check 43 and the marks 18. Center the combined bounds of the C and minute marks at (256, 256). Use round ends and joins. Keep the background uniform, without a glow or shadow behind the mark. The icon palette is independent of the agenda’s action and timer colors.

- **Android:** Supply separate 108 dp background and foreground layers. Keep all foreground pixels inside the central 66 dp circle. The launcher chooses the mask and uses the monochrome vector for themed icons. Use the compact single-color mark for notifications.
- **iOS and macOS:** The shared `AppIcon.icon` gives the dial and check separate transparent layers. Preserve the solid navy field in both appearances and let the system apply tint, clear effects and corner masks. Xcode generates compatibility icons for earlier releases. The idle Mac menu bar uses a template image.
- **Windows:** Use the multi-size `App.ico` for the app, taskbar, tray and installer. Keep the silhouette legible at 16 px.
- **Web:** Use the rounded SVG for the favicon and site header. Use the full-bleed square PNG for maskable shortcuts, Apple touch icons and the Play Store.

After changing the artwork, install `brand/requirements.txt` and run `python3 brand/generate.py`. Commit the generated icons with the source. Check the right-hand marks and the space around the check at small sizes, under circular and rounded-square masks, and with system tint applied.

## Appearance and layout

Follow system appearance across Android, iOS, macOS, Windows and the website. Use white in light mode and true black with soft white text in dark mode. Use muted gray for details, including logged time. Reserve blue for actions, selected states and active focus. Use rounded outline symbols with a 1.3–1.5 stroke on a 24-unit grid, or light native equivalents.

Keep controls compact within full-sized targets (48 on phones and 44 on desktop). Use subtly translucent neutral fills and fine `edge` borders on secondary controls. Leave navigation icons unboxed. Use consistent insets for fields, dialogs, settings and overlays, with a distinct focus outline for keyboard navigation.

On Mac and Windows, center one agenda up to 650 units wide with 32-unit side gutters. Keep the date on the left and Search, Inbox and Settings on the right. Open Inbox in place and return to the selected day with **Back to day** or Escape. Center **Focus 25 min** and **Add task** together at the bottom. On phones, use 18-unit side gutters and let the two actions sit at opposite ends.

On Android, use the same plain background and outline play icon for every idle task. Keep repeat icons unfilled and align preview titles with the other titles. Match the visible outer margins of the date heading and Settings icon while preserving 48dp touch targets. On Apple and Windows, when there’s no active session, give the first actionable task a faint tint (`taskField`) and a solid blue **Start focus** button. Use an outline play icon for the other tasks.

On empty and finished days, **Add task** becomes the primary action. On a finished day on phones, show Pip at the top, followed by **All done**, any focused time total, then **Completed** with its count and rows already visible. Collapsing the rows leaves Pip and the heading in place. On desktop, the summary under **All done** opens the history.

Pip reads between a lamp and a potted plant. The desk spans the content width up to 480 units at a 10:3 aspect ratio. Use thin ink outlines, the canvas color and blue accents from the active theme. Keep the desk still while Pip looks across the pages and the lamp lights up. On completion the book closes, Pip nods and the check appears. Play once, then settle. Respect reduced motion by showing the final pose immediately. The compact desktop heading uses a still crop of Pip with the book. Keep the artwork out of the timer. Rebuild the transparent layers for both themes with `python3 brand/companions.py` after editing `companions.svg` or the palette.

## Typography

Use Google Sans Regular (400) or the platform’s regular sans serif throughout, including headings and buttons. Create hierarchy with size, spacing and contrast. Use normal letter spacing. Set page titles at 30, empty and finished day headings at 28, summary headings at 20, task titles at 17, sections at 16 and actions at 15. Keep secondary text at 14, with 13 for short weekday labels. Use tabular figures for changing times.

Align mixed-size text on the first baseline. Center icons and disclosure arrows on their row, independently of the text.

Use `calendarMuted` for weekday labels and dates outside the displayed month, including their task dots. Keep the usual highlights for today and the selected date.

The static face in `clients/shared/font` comes from [Google Sans](https://github.com/google/fonts/tree/main/ofl/googlesans) under the [SIL Open Font License](../clients/shared/raw/google_sans_ofl.txt). To reproduce it, use `fonttools varLib.instancer 'GoogleSans[GRAD,opsz,wght].ttf' opsz=18 GRAD=0 wght=400 --update-name-table -o clients/shared/font/google_sans_400.ttf`. Source SHA-256: `d0a87d835a944b8b40d0e82a5651bb59ab97b936a2aeed5946eb57e7b2a3a90a`.

## Interaction rules

- **One agenda:** Open on Today with the week between the date heading and tasks. A downward swipe or the date heading expands the month. Swipe up or use the same heading to return to the selected week. Keep the chevron in sync with the calendar and announce its action to screen readers. Omit a separate mode button. Keep a shortcut back to Today when another date is selected. Include overdue work only on the current day.
- **Search:** The magnifying glass (Command-F or Ctrl-F on desktop) finds open tasks by name across all dates and Inbox. Show the date or Inbox and duration so people can distinguish similar names. Show a repeating task only once, on its next open date. Choosing a result reveals the task in context; cancelling preserves the current day.
- **Editing:** Keep drafts on validation and write failures. Confirm before discarding changed task fields. If the original changed on another device, offer to save a new task without replacing the latest version. Explain the scope of a deletion before removing a repeating task or ending its timer.
- **Inbox:** Show an Inbox count in the header and replace the agenda with Inbox when opened. Keep the selected day for the calendar action on each task. Exclude undated tasks from the day's totals.
- **Capture:** Use one editor. Add task, Command-N and Ctrl-N open it on the selected day. Add to Inbox saves without a date. New tasks need only a name; the date and duration summary opens the full controls. Open existing tasks with all fields visible.
- **Repeat:** Keep Repeat and time controls in the details even for undated drafts. Choosing either supplies a start day. Moving to Inbox clears the time and repeat rule.
- **Duration:** Editors expose the common presets directly and accept 1–1,440 minutes. Use `25m` on compact chips and `25 min` in task details.
- **Tasks:** Group the day by Overdue, Schedule, Anytime, then Completed. Keep completed Inbox tasks in a separate collapsed group. Start with the completion button, put the editable title and metadata in the middle, and put play on the right. Show Undo after scheduling or completion and View for the next occurrence. For a manual repeat completion, offer Undo alongside View if local or supported by the relay. Undo restores the scheduled date and keeps focus time. Editing, starting or completing the successor invalidates the action.
- **Day progress:** Keep **Focus 25 min** available for untitled work. Omit a lone Schedule or Anytime heading and the summary for one open task with no completions. Start with Completed collapsed while tasks remain open. On phones, expanded history shows titles and actual focus times, followed by any untitled work. Keep estimates and repeat settings in the editor. Desktop history also shows yesterday's time on Today when available.
- **After a break:** Show a non-actionable **Up next** task preview during a break when open work exists. On **What’s next?**, lead with **Start focus** on that task and keep any others behind **Choose another task**. Follow the engine's task order so the suggestion matches the agenda. Place untitled focus and adding a task below the suggestion.
- **History:** Show the day's `displayMs` on each task, including completed tasks. Preserve the time for deleted or moved tasks. Record untitled Pomodoros under Other. The checked button asks before reopening. A finished repeat's title opens the series editor and leaves its snapshot intact.
- **Navigation:** On Android, Search, Inbox, Settings and editors share Today’s canvas, with a leading Back arrow and horizontal transitions. Keep Save in the header and let the form scroll above the keyboard. Reserve dialogs for pickers and confirmations. The expanded timer retains its vertical transition and **Back to plan** control. On Apple and Windows, Settings follows the expanded timer. Protect unsaved changes and respect reduced motion.
- **Android Back and typing:** Focus new task names, search and custom minutes on entry. Keep existing tasks and Sync ready to inspect without a keyboard. Move directly between fields; tapping a preset or the background ends typing. System Back hides the keyboard first. The next swipe previews the underlying page. Reversing the swipe preserves the current screen, selection and timer. Only a committed dismissal can prompt to discard edits.
- **Focus:** Open the timer on a local start. Show a break when focus ends in the active app. Use blue, amber and mint accents for focus, pause and break. Always label the state. Back to plan leaves the timer in a compact strip with a single add button. Finish task completes the task. End session and switching focus leave it open. Confirm before switching. Use the native clock and respect reduced motion.
- **Timer motion:** Put the phase icon and label in a tinted capsule above the clock. At an hour, switch from `MM:SS` to `H:MM:SS`. The shrinking arc and its endpoint always show actual time remaining. Twelve marks move outward once on entry and on a phase change, with longer marks at the quarter. Keep the compact ring plain. No continuous decorative animations, and no moving clock or ring while paused. Use the shared motion durations in milliseconds.
- **Mac menu bar:** Show a template progress ring, the task name truncated to a fixed width and the monospaced countdown. During a break show **Break**; while paused draw pause bars in the ring and freeze both the arc and digits. Keep the width steady across ticks and speak the phase, title and remaining duration through accessibility.
- **Feedback:** Let the changed content confirm a tap or click. Avoid ripples, press animations, click sounds and haptics on routine actions. Preserve keyboard focus outlines, hover and selected states. Reserve light haptics for automatic timer transitions and respect system settings. Show session results in the plan, clear them on the next start and keep View and Undo separate. Wrap actions and duration presets when space is tight.
- **Live timers:** Keep the compact pill to a phase symbol and the time remaining. In the expanded view, show the task, progress and the next transition, for example **5 min break at 11:30**. If breaks are off, show the finish time. During a break show **Up next** with the first open task, falling back to the completed task. Pause freezes both time and progress and hides the projected finish. Keep the preparation countdown separate from time worked.
- **Android Live Updates:** Request promotion only for a timer. Use a shrinking arc around a focus dot, pause bars or a sun. Prefer the system countdown. On text-only phones, show compact units (`24m`, `55s`) and update only while the screen is on. Keep Pause or Resume first and show only actions the session supports. Tapping the notification opens the active timer. Restore a dismissed card while the same session is active or paused.
- **iPhone Live Activity:** Keep the compact countdown in a stable width with tabular digits. Use the same phase symbol in the minimal island. The expanded island and Lock Screen share the task, timing detail and a system-driven progress bar. Use phase colors against the island’s black background and follow the system appearance on the Lock Screen.
- **Android updates:** Settings and the agenda share one check and download. Show progress as it arrives and offer installation only after verification.

## Visual review

Check an empty plan, populated list, open editor, active timer and paused fullscreen view in both themes. Check narrow layouts and large text. Preserve platform keyboard, screen reader and calendar behavior. Compare roles, hierarchy and the number of steps for each action rather than matching font rasterization.
