# Camber native design system

Camber has four destinations in this order: **Today**, **Inbox**, **Upcoming**, **Progress**. Today always shows the current local day. Calendars belong in Upcoming. Keep one live timer available across destinations and preserve each page’s scroll position and draft.

## Using this guide

- [Design tokens](design.json) define colors, dimensions, type, motion, labels and presets. Color pairs list light first, dark second. Named brand colors come from [brand.json](brand.json).
- [Native components](Components.md) own layout, appearance, input and accessibility. Screens supply data, actions and state. Add shared measurements to the relevant `components` group and use the generated `Design` member in Swift, Kotlin and C#.
- [Phone motion](../clients/MobileMotion.md) covers gestures and intermediate layouts. Use [phone checks](../clients/MobileChecks.md) and [surface checks](../clients/Surfaces.md) to verify changes.

Use points on Apple platforms, effective pixels in WPF and dp on Android (sp for text). After editing tokens, run `python3 brand/design.py` and commit the generated files. `python3 brand/design.py --check` checks generated values, contrast and presets.

## Appearance and layout

Follow system appearance. Use a white canvas in light mode and true black with soft white text in dark mode. Keep large surfaces neutral. Use muted gray for supporting information, including time already logged.

| Role | Token | Light | Dark |
| --- | --- | --- | --- |
| Primary action, active timer and selection | `focusSignal` | `#115C3B` | `#83D5A6` |
| White symbols on green | `actionFill` | `#116B46` | `#116B46` |
| Ordinary Android task | `taskField` | `#F6F6F7` | `#141414` |
| Up next | `featuredField` | `#F1F8F3` | `#03180C` |
| App icon background | `primary` in `brand.json` | `#03180C` | `#03180C` |

### Scrolling and floating controls

The canvas extends to the physical screen edge. Let the list scroll behind fixed controls. Reserve enough space for the first and last items to rest fully in view. Count the keyboard and safe area once.

| Region | What the user should see |
| --- | --- |
| Header and phone status area | The resting canvas. Where rows pass underneath, use live blur with one 50% canvas tint. End the effect at the header boundary. Keep rows at full contrast right up to it, with no gradient or shadow. |
| Capture, focus shortcut, Undo, player and navigation dock | Clip blur, tint and fill to each control’s own shape. Keep the surrounding area transparent, including gaps, rounded corners and the space below the dock. Scrolling content stays sharp there. Never add a shared footer background or fade above the controls. |
| Bottom safe area on phones | Start the fade at the measured system inset and reach the canvas color at the physical edge. With zero inset, omit the fade. Keep it independent of the height and movement of the controls. Exclude the keyboard from backdrop sampling. |
| Accessibility and unavailable effects | Give the header and each floating control an opaque local fallback. Keep the spaces around floating controls transparent. Protect system gestures and prevent taps through controls. |

Use `barCanvasPercent` (25%) inside the bottom material before the control’s fill. Neutral floating controls use `surface` at 60% with a quiet outline. Keep foreground text and icons sharp. Use native SwiftUI material on Mac and WPF blur on Windows.

### Typography

Use Google Sans Regular (400) or the platform’s regular sans serif. Respect enlarged text. Align mixed sizes on their first baseline; center symbols and disclosures independently. Use tabular figures for changing times.

| Use | Size |
| --- | --- |
| Phone day heading / other page heading | 32–34 with tighter spacing and slight emphasis / 30 |
| Desktop toolbar heading | 24 semibold |
| Empty or finished day / summary | 28 / 20 |
| Task title | 18 on phones, 17 on desktop |
| Section / action / detail / short weekday | 16 / 15 / 14 / 13 |

### Icons and targets

Use rounded outline strokes of 1.4 on a 24-unit grid or the light native equivalent. Match the visible weight of adjacent checks, calendar details, chevrons, overflow dots and transports. Selection changes color and background; keep glyph size and stroke weight constant. Leave navigation icons unboxed.

- Play and Resume use a filled triangle, Pause two slender rounded bars, Finish task a check, End session a square and Skip break a triangle with an end bar. Use the plain calendar for dates and calendar-plus for scheduling.
- Preserve 48-unit phone and 44-unit desktop targets around smaller visuals. Wrap text and actions before shrinking targets. Keep keyboard focus distinct from hover and selection.
- Check rendered text at 4.5:1 and meaningful outlines at 3:1 against their backgrounds. Give every action an accessible name, including symbol-only controls. Pair color with a label or shape.

### Android focus and task highlights

Use a single rounded 1dp outline for Add task, other focused fields, keyboard controls and temporarily highlighted tasks. Mix `focusSignal` with `canvas` in sRGB, using 75% green in light mode and 65% in dark mode. Draw the result opaque so underlying content can’t change its contrast. Keep the caret, icons and primary actions at their usual strength. With increased contrast, use the full accent at 2dp.

Keep keyboard focus visible until it moves. When a tap reveals a task from Search or Upcoming, briefly outline the whole row. When the keyboard opens the same result, outline only the editable body. Clear the temporary highlight without moving the row.

## Tasks and lists

### Row geometry

Align the titles, captions and details of featured and ordinary tasks. Put the completion control first, the editable body in the middle and the action at the trailing edge. On phones use 18-unit gutters. Center the completion ring and capture plus 28 units inside the leading gutter, and the play circles 32 units inside the trailing gutter. Mirror the layout in RTL.

- **Android:** Give each ordinary agenda row its own flat `taskField` fill. Use 16dp outer corners and 3dp corners facing another row. The **2dp canvas gap is the only separator**. Leave every row borderless, including repeat previews and Later groups. Keep focus outlines separate from the resting fill.
- **iPhone and desktop:** On the canvas, draw one physical pixel between tasks from the title start to 16 units inside the trailing edge. Use `divider` on iPhone and `taskSeparator` on desktop. Omit the line after the last task and around Up next.
- **Details:** Keep short phrases together, for example **Daily · Focused 00:12**. On Android wrap between phrases, dropping the joining dot at a line break. Keep each duration value with its unit. Show note and checklist indicators alongside the estimate.

### Today

1. **Up next.** When idle, feature one task using the same local-time recommendation as Suggestions. Exclude overdue work and repeat previews. Use solid `featuredField`, `featuredInk` for the title and `featuredDetail` for details and the completion ring. Put **Up next · 25 min** or **Up next · Count up** above the title. Distinguish a different saved estimate from the timer duration.
2. **Active task.** On phones the running occurrence lives in the player. On desktop show it once at the top of Today through preparation, focus and intermediate breaks. Match the player’s phase, omit a duplicate clock or start action and leave at least 12 units between scheduling and phase.
3. **Overdue · count.** Place this static accessible heading immediately below the featured or active task, or first when neither is present. Keep every pending task expanded. Use `danger` for the heading, count and original date. Show **Yesterday**, a short date this year or a date with year for older work. Announce the overdue state and full date. Keep the remaining text and actions in their usual colors. Exclude the active task. Remove the heading when empty.
4. **Current tasks.** Put timed work first. Use **Schedule** and **Anytime** headings only when both groups have rows. On Android, when a single current group follows Overdue, label it **Today**, including during a paused session. Place headings outside the fills.
5. **Completed.** Start collapsed while work remains. On a finished day on phones, show Pip, **All done**, any focused time and the expanded group with count. Folding the rows leaves the heading and illustration in place. On desktop the summary opens history. Overdue work prevents an empty or finished day.

Use one solid `featuredSignal` play circle with a slightly right-centered `featuredPlayInk` triangle. Match the caption to the circle. Use 48 units, 42 in compact rows or 40 in short Android windows, retaining the full target. Reserve progress rings for active sessions and goals. Ordinary start and enabled Android switch actions use `taskPlayInk` on `taskPlay`. Confirm a switch and keep the previous task open.

### Inbox, Upcoming and Progress

**Inbox** shows the open count, a direct action to schedule for Today and a separate collapsed completed group. Undated tasks do not count toward a day’s totals. On Android put the count by the heading, center the check and date action against the whole text block, and keep **Add to Inbox** centered below. Stay in Inbox after scheduling while open tasks remain.

**Upcoming** starts with tomorrow as the capture destination. Selecting a date changes it; paging a week or month preserves it. Put timed work first. Pair **Tomorrow** or the weekday with a quieter date. Avoid repeating a lone estimate in the heading. Preserve past focus history.

- **Phone:** Open on tomorrow’s expandable week. Put the disclosure by the month name and paging arrows at the trailing edge. Follow the calendar with the selected date, tasks and history or a short empty message. Keep **Later** groups in the same scrolling list. Tap a date or group heading to select it. Reserve calendar swipes for dates.
- **Calendar:** Use `calendarMuted` for weekday names and out-of-month dates and dots. Distinguish today’s ring from the selected fill. On Android align 4dp activity dots on a common baseline at least 3dp below the date shapes. Offer **Show dates as a list** when enlarged text limits the grid.
- **Desktop:** Lead with a chronological overview. Open a group or use **Choose date** to reach any day. Start the picker in the month containing tomorrow. The chosen agenda has an expandable week. **All upcoming** restores the list.
- **Android repeats:** Mark projected occurrences with the repeat symbol. In the selected day, use one group caption such as **Daily previews** for matching previews and individual labels in mixed groups. Give each preview one full-row action and a trailing disclosure. Announce its task, estimate, frequency, preview status and action. Reveal the matching next open occurrence by ID, clear of the dock. Enter opens the editor. Back restores the date and scroll position.

**Progress** shows the week range and paging controls, focus total, completed count and seven dated bars together. Count each completed occurrence once. Select a bar to filter **Focus by task** and see the day total alongside the weekly totals. Select it again, use **Show week** or page to clear. Only **Open day** navigates to the agenda. Keep running entries live.

## Capture, editing and feedback

| Destination | Capture prompt |
| --- | --- |
| Today | Add task |
| Inbox | Add to Inbox |
| Upcoming | Add to tomorrow, then Add to [date] |
| Progress | Omit idle capture; keep the active timer |

A name is enough to save a task. Review new past-dated tasks in the editor first. Preserve drafts by destination through navigation, rotation and failed writes. Open existing tasks with saved details visible. Let long forms scroll above fixed actions. Confirm before discarding changes. If another device changed the task, offer to save a copy. Explain the scope of deleting a repeat or ending its timer.

- **Details:** Keep notes and subtasks in the task draft. Reveal fields on demand. Start each repeat with unchecked boxes; Undo restores the previous checks. Keep the temporary **Resume note** separate from permanent notes.
- **Scheduling:** Choosing Time or Repeat for an undated task supplies a date. Moving it to Inbox clears time and repeat. Keep estimates independent of focus overrides. Use shared [presets](Components.md), `25m` on compact choices and `25 min` in task details. Custom estimates and sessions accept 1–1,440 minutes. Holding play on an idle Android task opens its focus setup; Cancel preserves the plan.
- **Search:** Search open titles, notes and subtasks across dates and Inbox with the magnifier or Command-F/Ctrl-F. Show destination and duration. List each repeat once at its next open date. Reveal the chosen result in context and restore the source on Back. Cancel preserves the current day.
- **Undo:** **Move to today** shows **Moved to today** with Undo. Restore the date and repeat details only for the version produced by the move. Preserve recorded time. Keep Undo available after scheduling or completion. For manual repeat completion, show **View** for the successor and a separate **Undo** when supported. Editing, starting or completing the successor invalidates Undo.
- **History:** Sum explicit estimates for open tasks. Show day totals in the day menu or the Windows goal ring or info button. Show actual `displayMs` per task, retaining time for moved and deleted tasks. Group untitled Pomodoros under Other. Confirm reopening. A completed repeat opens the series editor without altering the snapshot.
- **Feedback:** After a successful mobile completion use a light haptic and animated check. Respect system settings. Keep session results until the next start. Show progress for slow operations. Confirm a server exchange before showing Live. Keep healthy sync status in Settings and expose recovery on the plan for offline, rejected credentials or prolonged sending.

## Phone navigation

Keep Search and More at the trailing edge of a fixed header outside the pager. Animate the changing title, date, count and contextual actions. Keep the dock stationary. Move one selection capsule for the full transition, including first-to-last jumps. Pass skipped icons without selecting them. Follow swipes directly and reverse from the displayed position.

On Android measure the widest label once for the capsule. Keep inactive icons on fixed centers where space permits. On narrow layouts or at large type, let the selected label use the remaining space beside three full targets. Hide the dock during text entry. Give quick capture the remaining width beside the focus shortcut. Keep the Android submit circle at 36dp inside its 48dp target, with at least 4dp clear of the continuous focus outline.

**Android sheets and Back.** Settings and its subpages share the plan canvas and slide horizontally. Search rises over a neutral surface; keep Clear inside the field and Cancel reachable. Offer to add a typed name when there are no open tasks. Task and duration sheets follow the keyboard, with Cancel and Save or Set above scrolling fields. Extend the dimmed backdrop behind status icons. Leave 8dp between editor icons and labels in either reading direction.

Focus new names, search and custom minutes on entry. Open existing tasks and Sync ready to inspect. Back hides the keyboard first, then previews dismissal. Close an editor or expanded month before leaving a day. Reversing preserves the current screen, selection and timer. Only a committed dismissal can prompt to discard edits. Keep unfinished pairing credentials in memory only.

## Desktop navigation

Keep a stationary sidebar on Mac and Windows. Show selection with a quiet rounded fill and accent icon and text, without a leading bar. Keep hover neutral and keyboard focus distinct. Show the open Inbox count at the trailing edge. Put **Suggestions for Today** and Settings at the bottom. Suggestions is temporary; Settings selects its row and fills the pane. Remember the previous destination.

| Client width | Sidebar | Main pane gutters |
| --- | ---: | ---: |
| Under 700 | 80, icons with tooltips | 16 |
| 700–899 | 187 | 20 |
| 900–1099 | 221 | 28 |
| 1100 and up | 240 | 32 |

- Center the agenda in the space beside the sidebar, up to 840 units. Align heading, calendar, rows, timer and capture. Use 16-unit rail insets, 12 with labels and 10 between icon and label. Fit the Mac window controls inside the rail and keep the Windows caption clear.
- Match the resting dock with 60% `surface` over `canvas` (about `#FAFAFA` light and `#111112` dark). Mix in sRGB. Use a subtle contribution from AppKit sidebar material or Windows 11 Mica and preserve the neutral reference in opaque mode.
- Put the date below Today. Center commands against both lines with Search last. Shorten dates and use a compact plus before truncating a title. Separate the focus clock from its duration chevron. Give Suggestions rows 12 units above and below the text, 16 on each side and 12 before the action.
- **Quick capture:** Add or its shortcut opens one centered card with a focused name, circular submit arrow and destination, estimate and details controls. Keep the list and player in place. Return saves for another entry. The arrow saves and closes. Escape closes a choice first, then dismisses and restores focus.
- **Mac editor:** Fit the collapsed notes, schedule and estimate in a 480 × 500 sheet at regular type. Use a 20-point inset. Group Date, Time and Repeat. Offer None, the four estimate presets and Custom, showing minutes only for Custom. Keep Delete task separate from Cancel and Save.

## Focus timer

Open the expanded timer on a local start. **Back to plan** leaves the session running in one compact player. Use green for focus, amber for pause and teal for break. Always label and announce the phase. Show **Next step** for the first unchecked subtask inside the phone app and the saved resume note when paused.

### Compact and expanded layouts

- Keep phase, title, tabular clock and timed progress in that order. Switch from `MM:SS` to `H:MM:SS` at an hour. Reserve the empty track during preparation. Start the fill with work or rest. Pause freezes time and progress. Omit elapsed progress for count-up sessions.
- **Android:** In the bottom player, left-align the phase, title, clock and any note with the start of the progress track. Mirror that edge in RTL and keep digits in reading order. Keep the alignment when time is hidden or the actions stack below. At regular height use a 14sp phase, 17sp title, 24sp clock and 3dp track. Reserve space for the longest preparation label. Keep a paused card neutral, with amber phase and progress and a green Resume action. Place Add, editing, notes and End session in More for a task timer.
- **Desktop:** Keep the player across all destinations and Settings. Fit one row at 448 units at regular type, wrapping actions as needed. Use named compact symbols with tooltips. Expand inside the same window and restore keyboard focus on Escape.
- **Actions:** Keep Pause or Resume primary with `focusSignal` behind `canvas` symbols. Reserve space for both states. Ignore duplicate submissions from the same button and allow immediate reversal when its replacement appears. Finish task completes the task. End session leaves it open. Show End session directly for a free timer and Skip break during a break.
- **Motion:** Expand from the title or clock. Move the surface, phase, title, digits, entire progress strip and actions together between measured layouts. Follow the finger and reverse from the displayed frame. Reveal labels only when they fit. Give enlarged Android captions at least 8dp clearance from moving actions. Update the verb and glyph together. Respect reduced motion and keep the clock live.
- **Expanded:** Center the readout on a plain canvas with one useful timing caption. In short, wide windows place actions beside the clock. Use a downward chevron to return on phones. **Hide time** immediately hides digits, progress and timing details through every transition, including resuming and collapsing.
- **Breaks:** Show the break when focus ends in the foreground. Preview the next unfinished interval, a task kept open for continuation or the engine recommendation. On **What’s next?**, lead with **Start focus** and keep alternatives under **Choose another task**.

### Immersive mode

The eye opens a pure black fullscreen presentation on the current display. Show only the topic in `immersiveTopic` and larger tabular clock in `immersiveDigits`. Use **Focus** for a free timer and **Break** during rest. Honor hidden time immediately.

Measure the pair together inside the safe area and `immersiveInset`. Start centered and move once per minute, including during pause, using the nine positions in `immersivePositions`. Respect reduced motion. Hide system controls where supported while preserving system gestures.

Tap, click, Escape, Back or a named accessible exit restores the prior timer and window without changing the session. Release keep-awake requests, restore system controls and protect private content on interruption, lock or session replacement.

### System surfaces and privacy

- **Live timers:** Keep compact status to a phase symbol and time remaining. In expanded views show task, progress and the next transition or finish time. Freeze paused progress and hide projected finish times. Keep preparation separate from time worked.
- **Android Live Updates:** Request promotion only for timers. Use a shrinking arc around a focus dot, pause bars or sun. Prefer the system countdown. On text-only devices show compact units and update only with the screen on. Put Pause or Resume first. Tapping opens the timer. Restore a dismissed notification while that session is active or paused.
- **Android lock screen:** On wake from a fullscreen timer show phase and Pause or Resume. Keep task titles, next steps, notes, next tasks and destructive actions private. Respect hidden time. Use system authentication to unlock. Never wake the display or cover another app. Close when the session and automatic break end or another session replaces it.
- **Android alerts and previews:** Give background transitions one action: View break, Choose next or View plan. Keep task details private and avoid duplicate foreground alerts. Recents can show the unlocked planner and visible timer. Protect Sync credentials, private notes, hidden time, immersive content and the locked screen. Restore previews after a clean frame.
- **Android updates and sync:** Show download progress and retry in Settings. Explain missing installation permission there and on Today. Request system confirmation once per verified build while idle. Preserve browsing, drafts and sessions. Background listening requires an explicit choice and working timer notifications.
- **iPhone Live Activity:** Use system countdown rings beside the Lock Screen task and around the Dynamic Island phase symbol. Keep the ring full during preparation and freeze it when paused. Keep digits stable. Use phase colors on the black island and system appearance on the Lock Screen.
- **Mac menu bar:** Use a template progress ring, fixed-width task name and monospaced countdown. Show Break during rest. Show pause bars and freeze the ring and clock while paused. Announce phase, title and remaining time.

## Artwork and assets

### App icon

<img src="../assets/icon.png" alt="Camber’s open C, five minute marks and mint check on forest green" width="112" height="112">

Use [mark.svg](mark.svg) as the source. Keep the solid forest green background in both appearances, soft white dial and mint check. The 512 × 512 artwork uses rounded strokes: 57 for the C, 43 for the check and 18 for the marks. Center the C and five marks together at (256, 256). The outer marks use 40% opacity, the inner pair 62% and the center 100%. Keep the layers flat.

- **Android:** Supply 108dp adaptive layers with the foreground inside the central 66dp circle. Include the monochrome themed icon and compact notification mark.
- **Apple:** Share `AppIcon.icon` with separate dial and check layers on solid forest green. Let the system apply tint and corner masks.
- **Windows:** Use the multi-size `App.ico` for the app, taskbar, tray and installer. Check at 16px.
- **Web:** Use the rounded SVG for the favicon and header and the full-bleed square PNG for maskable shortcuts, Apple touch icons and the Play Store.

Install `brand/requirements.txt` and run `python3 brand/generate.py` after changes to artwork or brand colors. Commit all generated assets. Check small sizes, circular and rounded-square masks and system tint.

### Illustration, type and sound

- **Pip:** Use the desk scene up to 480 units wide at 10:3. Keep the desk still while Pip reads and the lamp lights up. On completion close the book, nod and show the check once. Show the final pose immediately for reduced motion. Desktop uses a still crop. Rebuild both appearances with `python3 brand/companions.py` after changes to `companions.svg` or the palette.
- **Font:** The [Google Sans](https://github.com/google/fonts/tree/main/ofl/googlesans) static face uses the [SIL Open Font License](../clients/shared/raw/google_sans_ofl.txt). Source SHA-256: `d0a87d835a944b8b40d0e82a5651bb59ab97b936a2aeed5946eb57e7b2a3a90a`. Reproduce with `fonttools varLib.instancer 'GoogleSans[GRAD,opsz,wght].ttf' opsz=18 GRAD=0 wght=400 --update-name-table -o clients/shared/font/google_sans_400.ttf`.
- **Timer sounds:** Keep routine actions silent. Use a felt tap for focus, a softer falling sound for rest and a brighter answering tap for completion. Rebuild the three shared WAV files with `python3 brand/cues.py`.

## Visual review

Check empty and populated plans, editing, scrolling, active and paused timers in both themes. Include narrow windows, large text, RTL, keyboard focus, screen readers and opaque fallbacks. On phones, trace a row past the header, through the spaces around the controls and into the bottom inset. Inspect intermediate frames and reversals when switching directly between the first and last tabs, expanding the player and changing phase.
