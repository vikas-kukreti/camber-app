# Native UI review map

For phone layout changes, follow [Mobile layout and motion](MobileMotion.md) and the [phone regression checklist](MobileChecks.md).

Use this map when changing a screen, modal, or session transition. Each row describes a review case, not a claim that all variants have been recorded. A screenshot verifies appearance; actions, timing, focus restoration and remote changes need separate checks.

## Shared checks

- Start with [the design specification](../brand/design.json). Run `python3 brand/design.py --check` to verify generated clients, text contrast and presets. Native pickers, menus and system prompts keep their platform conventions.
- Check changes to [shared controls](../brand/Components.md) in each host. Compare a long task in Today, Inbox, Upcoming and Suggestions. Compare primary, secondary, disabled and focused actions in the timer, editor, Settings and focus duration. Verify selected presets and labels through a system theme change.
- Check the white canvas in light mode and black in dark mode, muted metadata, green selection and distinct destructive actions. Use regular weight for ordinary text, restrained emphasis for Today, the featured task and primary action, thin outline icons and tabular countdowns. Test narrow windows, long titles, large text, software keyboards and a day longer than the viewport.
- Check meaningful names, roles, enabled/selected states, keyboard or swipe order and the return destination. Test Escape/Back, system dismissal and cancellation while an edit or session is active. Verify hidden surfaces don't absorb input.
- Compare hover (130 ms), arrival (190 ms), phase (260 ms), full tab travel (340 ms) and dial (480 ms) against the shared motion tokens. Keep ordinary taps quiet: no ripple, bounce or tap haptic. Interactive paging, IME and predictive gestures follow the finger or OS. Reduced motion must leave the final state legible. Only the affected content should animate.
- Compare adjacent icons at their actual size in both appearances. Match the optical weight of a slim rounded 1.4/24 outline. Check selected tabs against their idle icons, Pause against Finish, and Search against More. Preserve hit areas independently of glyph size.
- Sample both clocks from the same native frames. Check entry, pause, resume, switching, expiry and the hour boundary. Count missing samples separately. Compare equivalent scrolling and phase changes with recording off; distinguish app CPU, layout, draw and compositor waits.

## State inventory

Platforms: **all** = Android, iPhone, Mac and Windows; **phone** = Android and iPhone; **desktop** = Mac and Windows; **Apple** = iPhone and Mac. The last column is the observable requirement for each case.

| Area | Surface or state | Platforms | Check |
|---|---|---|---|
| App icon | System appearance change | all | Switch between light and dark with the standard icon style. Check the same solid `#03180C` background, soft white dial and mint check in the launcher, Dock, taskbar, installers, site header and favicon. Check user-selected system tints separately. |
| Plan | Empty day | all | Pip looks across the book as the lamp lights up. Verify light and dark themes, still pose with reduced motion, hint and working entry action |
| Plan | Today with open tasks | all | Static date, solid pale green Up next in light mode and deep forest green in dark mode, one solid play button when idle, Add task and quiet secondary start actions. Check a short timer, a long estimate and Count up: the caption changes, the button stays the same. No date picker on the heading |
| Plan | Agenda alignment | all | Align featured and ordinary titles. Compare resting rows on the bare canvas in both themes. Check for one fewer hairline than rows in each nonempty group, including after completion and Undo. Each line is one physical pixel from the title start to 16 units inside the trailing edge. Verify RTL, fractional scaling and unchanged 2-unit gaps, margins, controls and wrapping. Repeat previews have a bare repeat icon with space before the title |
| Plan | Upcoming overview | all | Check empty, single and multiple dates. The empty message or first dated group follows the header directly. Verify no month, week, arrows, hidden calendar targets or reserved space. Check Tomorrow, weekday and year across New Year. Check timed tasks first, group totals and repeat previews. |
| Plan | Choose date | all | Check the month containing tomorrow on every fresh picker opening, including by shortcut. In a short window, reach the last week. Browse and cancel. Verify list position, focus, draft, live player and tomorrow capture. Open the same date from its group and from the calendar. Test a date without tasks and a past day with focus history. |
| Plan | Calendar keyboard focus | desktop | Use Escape to return to **Choose date**, then reopen it from the keyboard. After selecting a date, keep focus in its agenda. Returning from a group restores its heading and scroll position. Leave at least 6 units between a group’s focus outline and both its text and chevron. At enlarged sizes, check clearance around the month text and selected day circle. |
| Plan | Selected day and return | all | Check the week, selected circle, task dots, local week start and month expansion on a single day. Page across a month boundary without changing capture. Check date-specific capture and past-date review. All upcoming restores the list. Return to Search and Progress from their respective links. Today stays on the current date. |
| Plan | Task hierarchy | all | Up next caption above the title. Remove the active and featured rows before testing whether Schedule and Anytime both need headings. Keep overdue dates readable with and without other details. |
| Plan | Move to today | all | Undo restores the original date, monthly anchor, notes and checks. Confirm the second device sees both changes. Edit remotely before Undo and verify the edit survives. |
| Plan | Capture destination | all | Switch between Today, another date, Inbox and populated Upcoming with drafts. Check the hint and saved date from both the idle plan and active timer. |
| Progress | Week and day | all | Check a week spanning New Year, ordinary and repeating completions, free focus and a running timer. Tap a bar, verify the filtered total and rows survive a refresh, then test repeat tap, Show week, previous/next and Open day. |
| Focus | Action hierarchy | all | At minimum and default widths, Pause and Resume have primary emphasis, Finish task and End session stay separate. Check task, free focus, stopwatch and break states in both appearances. |
| Plan | Overdue | all | Always expanded on Today below Up next, or first without it. Heading, count and date highlighted, including on tasks with no time, estimate or notes. Check that today's tasks are distinct from overdue work during a timer. Verify Start, Move to today, Complete and Undo. No empty state while work remains |
| Plan | Left sidebar | desktop | Resize across 700, 900 and 1100 with a draft and active timer. Verify centered icons and tooltips below 700, labels and Inbox count above, a single rounded selection fill without a vertical marker, distinct keyboard focus and no bottom navigation. Check Upcoming → task and Progress → previous week during sync. Expanded focus covers navigation; returning restores it. |
| Plan | Responsive sidebar | desktop | Check 699/700, 899/900 and 1099/1100 client widths. Expect 80, 187, 221 and 240 for the four sidebar sizes. Check the icons line up at the center of the rail, with the three Mac window buttons fully inside it. Compare Suggestions, Settings and a large Inbox count. Verify the first, middle and last controls, window controls and focus outline all fit. Resize through 583/584 and 631/632 client units (471/472 and 519/520 available) during an hour-long timer. Confirm all actions remain reachable and the draft stays intact. |
| Plan | Sidebar utilities | desktop | Open Suggestions for Today and Settings using the bottom two controls at wide and compact widths. Check exactly one selected row when Settings fills the pane and the running timer remains usable. Test keyboard shortcuts, sync recovery, protected edits, return focus, selection, scroll and draft. Keep Search aligned across Today, Upcoming and Progress when a scrollbar appears. |
| Plan | Day totals | Windows | Open totals from the goal ring, then disable the goal and open them from the info button. Check both mixed and overdue-only days. Distinguish tasks scheduled for today from overdue work in the visible totals and accessible name. Dismiss with Escape. |
| Plan | Schedule and Anytime | all | Group order, counts, times and durations |
| Plan | Overnight slot | all | End says next day; duration is unchanged |
| Plan | Long agenda | all | Scroll without replaying unrelated rows or losing selection |
| Plan | All tasks completed | all | On phones, finish the last task and reload a finished day. Completed opens automatically; toggling it keeps Pip and All done visible. Preserve an explicit collapse through refresh. Desktop starts with a compact disclosure. |
| Plan | Completed expanded or folded | all | Count, disclosure state and reopen where permitted |
| Plan | Future repeat preview | all | View task leads to actual occurrence; no phantom completion |
| Inbox | Empty | all | Distinct from empty day; clear destination for new work |
| Inbox | Open items and count | all | Unscheduled items stay out of the selected day |
| Inbox | Completed items | all | Toggle history without affecting the day list |
| Inbox | Schedule and Undo | all | Uses selected date; Undo returns the original item |
| Inbox | Multiple tasks | Android | Align check and date around the whole row. Stay in Inbox after scheduling until no open tasks remain. Undo preserves notes and checks |
| Inbox | Back to day | all | Restore selected day, including after search |
| Inbox | Desktop | desktop | Escape restores the day. Search and the new task shortcut respect the visible list |
| Search | No open tasks | all | Explain how to add work |
| Search | All open tasks | all | Show scope and count, date or Inbox, duration and recurrence |
| Search | Filtered results | all | Match titles, notes and subtasks. Ignore case, trim whitespace and omit completed tasks |
| Search | No matches | all | Recovery hint, clear and keyboard focus |
| Search | Reveal result | all | Scroll to and distinguish the actual row |
| Search | Cancel or clear | all | Clear keeps editing; cancel preserves the previous plan |
| Entry | Add task | desktop | Click Add or use Command-N on Mac or Ctrl-N or Ctrl-K on Windows. Verify a single floating card with name focus. Check the destination, estimate, details, repeated Return and arrow submission. Type “Read the briefing at 9am daily” and verify that time and repeat are visible before saving. Check a manual change, invalid estimate and recovery. Use Escape to close a choice and again to dismiss. Check draft restoration and focus return. Confirm that background commands are blocked and the player stays still. |
| Entry | Scrolling and validation | desktop | At enlarged type in a short window, enter an invalid estimate. Keep the field and explanation together, then correct it without moving the title. Open Details, enter several lines and scroll to the final subtask. Check that the wheel scrolls the form when a field reaches either end, including with fractional scaling on Windows. Keep the submit arrow visible and confirm the saved notes and subtasks. |
| Entry | Narrow window | desktop | Keep details and submit reachable; retain the draft |
| Editor | New dated task | all | Name focused, submit directly or reveal date, time, duration and repeat from the date and duration summary |
| Editor | New Inbox task | all | No date, time or repeat by default |
| Editor | Edit existing task | all | Preserve title, date, slot, repeat and duration |
| Editor | Notes and subtasks | all | Add multiline notes, rename, check and remove steps. Save and reopen, or clear all. Verify discard and save-copy include the checklist |
| Editor | Repeat checklist | all | Keep notes and reset checks on the next occurrence. Undo restores prior progress |
| Editor | Date or Inbox choice | all | Moving to Inbox clears time and recurrence |
| Editor | Time slot picker | all | Choose, change or clear start without losing other input |
| Editor | Repeat picker | all | None, daily, weekdays, weekly, monthly and yearly |
| Editor | Duration presets | all | 15, 25, 45 and 60 minutes; selected value is identifiable |
| Editor | Custom duration | all | Numeric edit, select existing value and retain valid range |
| Editor | Invalid duration or time | all | Explain valid format and allow correction |
| Editor | Empty or oversized name | all | Guard save; preserve text for correction |
| Editor | Discard task changes | all | Keep editing retains draft; discard closes it |
| Editor | Stale or deleted task | all | Offer Save as new task without overwriting the original |
| Editor | Failed write | all | Explain error, unlock save and retain draft |
| Editor | Delete task | all | Distinguish destructive action and cancel |
| Editor | Delete repeating task | all | Explain future repeats and retained history |
| Editor | Delete active task | all | Explain that deletion ends focus |
| Feedback | Saved or moved to another date | all | View opens destination |
| Feedback | Completion and Undo | all | Reopen correct task; other completed rows stay untouched |
| Feedback | Repeat completed | all | Next date, View, Undo only for an untouched successor |
| Feedback | End session | all | Distinguish task left open from time saved |
| Feedback | General error | all | Readable error with a way back to the task |
| Timer | Pomodoro shortcut | all | Start 25 minutes with one tap and offer another interval after a break |
| Timer | Five-second countdown | all | Before focus and each automatic break, show five seconds separately. Pause, restore or stop without counting preparation as work or reducing the interval. |
| Timer | Timer sounds | all | Soft, distinct cues for focus, break and completion, paired with light phase haptics where supported. Toggle in Settings on one device without muting the others. |
| Timer | Menu bar | Mac | Template progress ring, fixed-width task name and monospaced countdown; **Break** during breaks, pause bars while paused, steady width and accessible phase, title and remaining time. |
| Timer | Menu dismissal | Mac | With wallpaper reveal enabled, compare bare wallpaper clicks with clicks dismissing Camber’s native menu. Test Camber in front and another app in front, including with the plan minimized or closed. Repeat idle, ticking and paused. Record any window movement, focus change or command triggered on dismissal. Check the next click, Escape, a second status-item click and keyboard selection. Test Capture to Inbox and the temporary timer alert separately. |
| Timer | Reference menus | Mac | Run `swift clients/apple/Diagnostics/MenuDismissal.swift` to compare SwiftUI and AppKit on the same desktop. This probe runs as an accessory app. Repeat in Camber with the same foreground app, windows and click position. Preserve the user’s wallpaper setting and normal Dock behavior. |
| Timer | Expanded focus | all | Center the dial, task and controls. On Mac keep the window frame, Space and menu bar timer through expansion, Escape and Back to plan |
| Timer | Paused focus | all | Amber badge and Resume; freeze digits and arc |
| Timer | Back to plan and expand | all | Rise from the bottom strip. Cancel a short downward drag, then pull down to return to the same running or paused session. Scrolling a long timer takes priority. |
| Timer | Action consistency | all | Compare Pause and Resume in the bottom player, mid-drag and fullscreen. Check glyph weight, size, contrast and placement, including Android’s lock screen. Finish task, End session and Skip break must stay distinct. Check compact desktop icons, tooltips and accessible names, then the verbs revealed during expansion. The readout still expands by click and keyboard with the leading chevron removed. |
| Timer | Action labels | desktop | Inspect opening and closing frames at the same progress, including a reversal and large, stacked controls. Check that each verb appears whole after the capsule has room and never collides with its icon. Scroll an enlarged note past the fixed actions and check that no digits or text show through their gaps. |
| Timer | Immersive presentation | all | Activate the eye from a task, a free timer and a break. Capture the full screen at entry, after a minute and on exit. Only the topic and visible clock may remain over pure black. Test paused relocation, an hour boundary, large text, long titles, hidden digits, reduced motion, assistive exit and remote replacement. Check for stale ticks and input passing through to the timer. |
| Timer | Immersive transitions | all | Start a long session with automatic breaks. During the break and the following interval, verify that the topic and time update together and the next move still occurs on the original minute boundary. A replacement session must close the presentation. Announce the break state once, preserve a task named “Break” and omit hidden durations. |
| Timer | Keyboard return and long notes | desktop | Enter immersive mode by keyboard, then press Escape. Check for one focus outline on the original control. At enlarged text, read the first and final lines of a long resume note, scroll to Next step and back, and confirm the timer actions stay in place. |
| Timer | Fullscreen measurements | desktop | Change the text size while the clock is visible and again with time hidden. Check the inset and travel after resizing. On Mac compare window and full-display captures taken within one tick. Verify the app window separately from the system recording indicator. |
| Timer | Fullscreen restoration | desktop | From normal, maximized and fullscreen windows on each display, check the menu bar, Dock, taskbar, frame and idle pointer are hidden. Click or press Escape and verify the correct screen, original window bounds, keyboard focus and live timer. Switch apps and repeat after display removal. |
| Plan | Desktop toolbar | desktop | Compare light and dark Today at minimum width, 740, 900 and 1100. Check that the full heading and the date below it align at the leading edge, commands stay centered and the first row starts 68–80 units from the client’s top at regular type. Test a long date and enlarged type. Verify window controls, dragging and both focus targets. Switch between all four pages and Settings with a running timer and then with a dated draft. Pause and Resume should stay within one unit of the same position at each window size. |
| Timer | Click to expand | desktop | Click the player and interrupt expansion with Escape. Check early, middle and late frames on both paths for continuous motion of phase, topic, digits, progress and actions. Verify one live reading, no clipping, stable window bounds, restored focus and no duplicate actions. Repeat with hidden time, reduced motion and an enlarged hour-long timer. Test immersive mode separately. |
| Timer | Compact running | all | Task, phase, remaining time and reachable actions |
| Timer | Local quick starts | Apple | From Inbox, try the preferred clock, its menu equivalent, a five-minute session, Count up and a custom duration. Each selection should open exactly one timer with the expected duration. Cancel a menu or form without starting. Return to the same destination and draft. |
| Plan | Enlarged desktop labels | desktop | With enlarged text, check a four-digit Inbox count, all six sidebar labels, capture prompts and a selected January date across the year boundary. Keep words intact and the focused control clear of adjacent actions. Check that the player uses one line wherever the longest phase, time and actions fit. |
| Timer | One active task on Today | desktop | Start an overdue daily task, return to the plan, pause, resume and switch tabs. Keep the occurrence visible once at the top of Today with its original details. The four destinations share one bottom player. Add a second task during focus, then remove it. Check that the player stays put. End leaves the occurrence open and Finish completes it. Check a free timer and a break separately. |
| Timer | Focus from another list | desktop | Start from Inbox and then from a future date. Each time, return to Today and press Down. Select the active task first. Its source and day totals must stay unchanged. Check a later preview of the same series and keep its action separate from the running task. |
| Plan | Desktop spacing | desktop | At minimum width, 735–740 and wide, check the compact divider clears the entire Mac window control cluster, idle focus shortcut is centered with space at the edge and keyboard focus remains distinct. Check Suggestions with a long repeating task, date, estimate and Move to today. Verify wrapping and Undo. |
| Plan | Scrolling behind controls | desktop | In both appearances scroll a long day under the header, a notice and the player. Compare two offsets: keep the 50% header tint and clip the 25% bottom tint and blur to each control. Verify sharp rows between controls, around rounded corners and below the player. Check no band when idle, wheel routing, no clicks through controls, and full clearance at each end. Repeat in Settings and with transparency disabled. |
| Plan | Software rendering | Windows | With WPF rendering tier zero, verify opaque surfaces and an unfiltered view of the scrolling rows in the 10-unit gap, around rounded corners and below the player. Repeat after restoring hardware acceleration. |
| Plan | Sidebar material | desktop | Compare active and inactive windows against a colored desktop, with a narrow rail and a labeled sidebar. Check macOS sidebar material and Windows 11 Mica where supported; keep the agenda opaque. Check selection, focus, enlarged type and contrast, transitions through all widths, timer expansion, and opaque fallback with reduced transparency or increased contrast. |
| Plan | Mac text over live blur | macOS | In both appearances check the Settings heading as a switch passes under the toolbar. Check the date and entry prompts over live and opaque surfaces. Measure at least 4.5:1 between solid glyphs and adjacent background in the window capture. Click the prompt, type and clear a draft; VoiceOver should announce the field label once. |
| Plan | Stationary appearance changes | macOS | Hold Up next halfway under the header and switch light → dark → light without scrolling. Check that the header and each visible floating control update their colors, the covered play circle remains diffuse and the gaps stay sharp. Repeat in Settings at 223, 245 and 255 pt. |
| Plan | Restore live blur | macOS | From opaque mode restore transparency and move Up next fully behind the header. Hold that offset through dark → light → dark. Verify the diffuse play peak moves with the row. Check the same row in the clear gap and behind the player. Maintain ≥4.5:1 contrast for the date and capture prompt. |
| Plan | Secondary pages and sheets | desktop | Scroll Settings past the heading and back with a draft open. Check that the heading stays sharp, the passing text becomes diffuse and the empty backdrop returns to the canvas color. Close Settings and check the draft and keyboard focus. On Mac repeat in Suggestions and the editor, checking Done, Delete task and Save over moving content. |
| Timer | Phase and layout | desktop | Compare the phase on the first task and player through preparation, focus, an interval break, pause and resumption. Check intermediate frames for a clean label change and a stationary scheduling button. Keep the active occurrence visible through the break. Check that Continue this task stays accessible without shifting Pause. Check 1:00:00 at 520 units of content width. Confirm the duration preview clears Start focus and its last line remains reachable with enlarged text. |
| Timer | Compact paused | all | Same frozen time; only active task shows pause |
| Timer | Long notes and phase changes | desktop | Pause with a multiline resume note and an unchecked step. In a short window with enlarged text, check the first and last lines and scroll the step clear of the controls. On Mac, the actions stay fixed. Pause during preparation with the time hidden, then during a break with it visible. Distinguish the two pauses and check that the break clock stays aligned. |
| Timer | Mac phase colors | macOS | Keep app and window appearance fixed across Pause and Resume. In the dark 735 × 628 fixture, sample the same point clear of text and icons. Check that both intermediate reds fall strictly between the settled colors of the running and paused player. |
| Timer | Resume | all | No skipped seconds, stale overlay or replay of the whole list |
| Timer | Hour boundary | all | 1:00:00 to 59:59 with no clipping |
| Timer | Pomodoro active | all | End session saves time without a task completion |
| Timer | Switch from a task | all | Identify destination, explain end, preserve old task |
| Timer | Switch from Pomodoro | all | Explain saved time, no reference to an open task |
| Timer | Switch from break | all | Explain break ends and selected task starts |
| Timer | Finish task | all | Complete only the displayed session and version, even after restarting the same task; return to plan |
| Timer | Natural focus expiry | all | Complete automatically; start break only if configured |
| Timer | Break running | all | Check the mint badge, break hint, non-actionable Up next preview, remaining time and Skip break. On desktop, verify “Stretch or rest your eyes.” below the expanded heading at minimum width and with enlarged text. Pause and resume without moving the clock or primary action. |
| Timer | Break paused | all | Amber pause, break context, Resume and Skip break |
| Timer | Skip break | all | Return to plan without a stale next-task prompt |
| Timer | What's next with tasks | all | Start focus on the suggested task first, Choose another task reveals the rest, untitled focus, Add task and Back to plan |
| Timer | What's next empty | all | Empty hint, Add task and Back to plan |
| Timer | Restart or remote session change | all | Correct phase, guarded actions and restored time |
| History | Time on each task | all | Daily total excludes pauses and breaks and survives Undo |
| History | Other and repeat snapshots | all | Separate untitled work; edit the series from a snapshot |
| History | Midnight or time zone change | all | Split at local midnight and update Today |
| Settings | Open and close | all | Verify the selected date and timer on return. Android uses the shared Back arrow. iPhone uses the timer’s Back to plan control. Mac and Windows keep Settings in the sidebar. |
| Settings | Break after focus | all | Off, 5 and 10 minutes; persist selection |
| Settings | Sync devices | all | Status, detail, server URL and protected token |
| Settings | Filled sync fields | all | Field purpose remains visible; never expose saved token |
| Settings | Discard sync changes | all | Keep editing, reset or leave deliberately |
| Settings | Sync saving or failure | all | Guard duplicate submissions and preserve failed input |
| Settings | Connected or disconnecting | all | Only two blank fields disconnect; reject partial credentials and preserve the connection |
| Settings | Listen in background | Android | Opt-in reflects saved server and effective state |
| Settings | Timer notifications | Android | Off, Standard or Live; on Android 16 check text fallback |
| Updates | Checking, current or failed | Android, Mac, Windows | Visible result and retry where supported |
| Updates | Download, verify and install | Android | Check automatic download and progress in Settings. Show the initial permission explanation on Today and keep other lists stable. Hand the verified build to Android once when the planner is active and idle. Check permission return, denial, cancellation, relaunch and manual retry in Settings. Require system approval. |
| Updates | Interruption and recovery | Android | Finish the download during focus, date selection, editing, backgrounding and lock. Keep work intact and defer installer prompts. Verify a failed check or missing cache recovers automatically. Reject invalid metadata, digests, signers, package IDs and build numbers. |
| Updates | Download and restart | Mac | Status below the plan, Sparkle dialog and restart or later |
| Updates | Ready on exit | Windows | Tray feedback, Settings result and staged upgrade |
| Updates | Preview available | iPhone | Release link and signing requirement |
| System | Notification permission | phone | Allow or decline without interrupting focus |
| System | Live Update and shade | Android | Active, paused, text fallback, actions and swipe restoration |
| System | Recents | Android | Switch to another app before inspecting the saved card. Verify an ordinary planner and visible timer preview on both sides of Android 13. Check hidden time, private content, Sync credentials, lock and return to a normal preview. Reopen and verify the selected page, scroll position and session. |
| System | Locked fullscreen timer | Android | Lock from fullscreen, wake to the same timer visibility, pause and resume. No task details or completion actions. Hide timer and expiry leave the keyguard in place; unlocking restores the app. Locking from the plan or another app leaves the normal lock screen |
| System | Break and completion alerts | all | Open the next-task picker after a break; after focus without a break show the checked row with Reopen and no stale timer. On Mac only the brief popup's action takes clicks; keep the frontmost app active |
| System | Today widget | Android | Empty, next task, focus, pause and break |
| System | Lock Screen Live Activity | iPhone | Phase, title and countdown or frozen value |
| System | Dynamic Island | iPhone | Phase symbol and compact countdown; expanded task, next transition and progress; frozen pause |
| System | Idle menu bar or tray | desktop | Open plan and quit; Mac offers today's open-task count and tasks |
| System | Active menu bar or tray | desktop | Updating time, phase, pause, resume, finish, end and skip |
| System | Hidden or minimized plan | desktop | No invisible plan redraw loop; visible timer controls stay live |
| Interaction | Keyboard focus and dismissal | phone | Field-to-field transfer, accessible save and a tappable search result above the keyboard in landscape |
| Interaction | Predictive Back | Android | Preview, reverse and commit month, editor, Search, Settings, Inbox and focus. Return from a selected date to the source, then from the overview to Today. Root Back leaves the app. Pages slide horizontally, sheets and the timer vertically. |
| Interaction | Page navigation | Android | Keep the four tabs free of redundant Back arrows when the dock is visible. Settings and its subpages share Today’s background and use the same Back arrow. Task and duration sheets follow the keyboard and keep the underlying plan visible. |
| Interaction | Expanded sheets | Android | Search has rounded upper corners and a trailing Cancel. The timer uses the full canvas with Back to plan, Capture thought and Hide time or Show time. Pull down from the top to dismiss. Verify readable status icons and content clear of cutouts. |
| Interaction | Long lists and nested forms | Android | Keep navigation visible while scrolling. Rotate during custom duration and Sync; verify text, selection and return destination. Typing and clearing a search keeps the field in place. |
| Interaction | Keyboard shortcuts | desktop | New, search, Settings, submit, Escape and focus restoration |
| Interaction | Light and dark appearance | all | Readable status bars, sheet edges, badges and inactive text |
| Interaction | Large text or narrow layout | all | No clipped clock, critical labels or unreachable actions |
| Interaction | Reduced motion | all | Final state with no decorative motion or hidden controls |
| Interaction | Assistive navigation | all | Logical order, text alternatives, roles and changing values |
| Launch | Opening, unreadable plan and retry | all | Avoid a false empty day, preserve the file on failure and let the user retry without restarting |
| Launch | Return from background or rotation | phone | Restore destination, draft and search selection; reconcile elapsed time |
| Sync | On device, Sending, Live or Offline | all | Explain which changes are local; preserve pending edits on restart |
| Sync | Conflicting version, older relay or invalid credentials | all | Explain safe recovery and withhold unsupported Undo |
| Editor | Saving, disabled and retry | all | One submission; re-enable on failure and preserve the user's text |
| Editor | Custom minutes Cancel | Android | Return to the existing selection without losing the task |
| Interaction | Hover, focus, selected and disabled | all | Distinguish each state without relying on hover; check keyboard rings |
| Interaction | Screen reader or keyboard while a modal is open | all | Keep focus inside the topmost sheet and return it to its invoker |
| Interaction | Long titles and text wrapping | all | Keep task identity and actions accessible in prompts, lists and timers |
| Interaction | Drag, scroll and interrupted gesture | phone | No accidental save, task completion or lost typing |
| System | Standard foreground timer | Android | Running, paused, restored and ended; no obsolete notification |
| System | Live Updates blocked | Android | Link to channel or promotion settings; refresh on return |
| System | Install permission denied | Android | Explain permission, preserve verified package and allow retry |
| System | Desktop package and first launch | desktop | Drag to Applications or install per user; reopen the existing plan |
| System | Settings during a session | all | Keep session state; restore current phase and time on return |
| Updates | Idle, checking, available, preparing and cancelled | Mac | Only show actions allowed by Sparkle; hide a dismissed update |
| Updates | Verification failed or network unavailable | Android, Mac, Windows | Do not stage a corrupt package; show actionable manual retry |
| Updates | Preview current or unsupported | iPhone | Leave the update section out when no newer preview is available |

## Where to check

| Area | Android | Apple | Windows |
|---|---|---|---|
| Plan, Inbox, feedback | `Agenda.kt`, `WeekStrip.kt` | `Planner.swift`, `Inbox.swift`, `Controls.swift` | `Program.cs`, `Workspace.cs`, `Inbox.cs` |
| Add task | `TaskPages.kt` | `MacComposer.swift`, `Planner.swift` | `TaskComposer.cs`, `Components/Composer.cs`, `ComposerSchedule.cs` |
| Navigation and page selection | `PlanDock.kt`, `Agenda.kt`, `PlanFrost.kt` | `AgendaSections.swift`, `Planner.swift`, `Upcoming.swift`, `ScrollStage.swift` | `Sidebar.cs`, `PlanNavigation.cs`, `PlanViews.cs`, `Program.cs` |
| Search and editing | `TaskSearch.kt`, `TaskPages.kt`, `PlannerPage.kt`, `Surfaces.kt` | `Inbox.swift`, `Editor.swift`, `MacControls.swift` | `TaskSearch.cs`, `Program.cs`, `Controls.xaml` |
| Timer and history | `Focus.kt`, `ProgressRing.kt` | `TimerStyle.swift`, `Controls.swift`, `Store.swift` | `Program.cs`, `Workspace.cs` |
| System surfaces | `DayApp.kt`, `TimerCard.kt`, `BackMotion.kt` | `Planner.swift`, `LiveTimer.swift` | `Program.cs` |
| Settings and updates | `TaskPages.kt`, `UpdatePanel.kt`, `Updates.kt` | `Editor.swift`, `MacUpdates.swift`, `PreviewUpdates.swift` | `Program.cs`, `Updates.cs` |
| Install and reopen | `Updates.kt` | `dmg.py`, `brand/generate.py` | `Installer.iss`, `brand/generate.py` |

## Reading the measurements

Use the platform column to select the cases for a client. A case can require more than one check: a visible alert, its activation and the resulting task action are different observations. Record a screen-reader walkthrough separately from an accessibility-tree query. Verify system placement on the actual system surface.

- [Mac menu dismissal](https://github.com/vikas-kukreti/camber-app/actions/runs/52961039934): on macOS 26.7.3 with another app frontmost, clicking the wallpaper to dismiss Camber’s menu revealed the desktop in all four trials, idle and running. With Camber frontmost, all four left the windows in place. The [accessory app](https://github.com/vikas-kukreti/camber-app/actions/runs/52958830014) kept windows stationary, but a [comparison in the same Camber process](https://github.com/vikas-kukreti/camber-app/actions/runs/52962947614) reproduced desktop reveal once each with SwiftUI `MenuBarExtra(.menu)`, AppKit `NSStatusItem.menu` and `NSMenu.popUp` while idle with another app frontmost. Keep the native menu. Switching APIs alone did not resolve the issue.
- [Activation policy comparison](https://github.com/vikas-kukreti/camber-app/actions/runs/52962706043): with another app frontmost, both standalone menus revealed the desktop under `.regular` and kept windows stationary under `.accessory`, with and without a visible window. [Accessory mode](https://developer.apple.com/documentation/appkit/nsapplication/activationpolicy-swift.enum/accessory) removes the app’s Dock icon and main menu, so keep Camber’s regular activation policy.
- [Dismissal methods](https://github.com/vikas-kukreti/camber-app/actions/runs/52963870419): with another app frontmost, Escape and a second click on the menu bar item kept the windows stationary and the other app active across idle, running, paused, minimized and closed-plan scenarios. Both quick and ordinary wallpaper clicks revealed the desktop and brought Finder forward in all five scenarios.

- **Assistive navigation (102, 110):** Start a 25-minute task. Pair screenshots with native accessibility snapshots for two running ticks, two paused readings and Resume. Check the selected date and its open-task value, task actions in visible order, remaining duration, then Pause or Resume before Finish. In the editor, change the duration, cancel and choose Keep editing. Verify that the draft survives, focus stays in the topmost dialog while traversing its controls, and dismissal returns to the opener. Record the active keyboard control and screen-reader cursor separately.
- [Calendar strip](https://github.com/vikas-kukreti/camber-app/actions/runs/49489095253): in Upcoming, start on a date with a repeating task. Pull down from the dates, hold halfway, then reverse. The headings stay put. Check all six weeks, including dimmed adjacent-month dates. Verify that only seven dates are accessible when collapsed. Repeat with the month heading and reduced motion. Select January 31, page to February and back, then collapse. January 31 must still be visible and selected.
- [Short calendar and Back](https://github.com/vikas-kukreti/camber-app/actions/runs/49489774608): with the month open, reverse a system edge swipe. Verify the original row positions, then commit another swipe to collapse. Expand and rotate into landscape. Scroll to the last week and select the last date. Rotate back and check the selected date and draft. Back should collapse an expanded month before returning to the overview.
- [Windows pointer and keyboard](https://github.com/vikas-kukreti/camber-app/actions/runs/49493198425): hold a drag in both directions. The clipped height should match the starting height plus pointer displacement, clamped to 44–264 units, including the first move after pointer capture. Click a revealed day, collapse, reopen it, then focus another day. Return selects it and Escape collapses the month. Check the focus outline after each action.
- [Mac agenda width](https://github.com/vikas-kukreti/camber-app/actions/runs/49493681750): use a window where the week fits but the month needs a scrollbar. Compare all seven weekday labels before, during and after opening, selecting and closing. With the scrollbar sharing the trailing margin, the labels stayed at the same pixel bounds in seven captures.
- [iPhone calendar](https://github.com/vikas-kukreti/camber-app/actions/runs/49494100678): pull down from the list, tap a newly revealed day, then drag up from the grid. Verify seven date buttons when collapsed and 42 when expanded. Reopen, select by accessibility label and collapse to the chosen week. In landscape scroll to the last row, rotate back and page horizontally across the year boundary.
- [Android landscape search](https://github.com/vikas-kukreti/camber-app/actions/runs/49485881870): rotate with a mixed-case query and keyboard open. Tap the result without closing the keyboard. Search again, go Home and return. Check the title and duration above the keyboard as well as the destination.
- [Android launcher](https://github.com/vikas-kukreti/camber-app/actions/runs/49491960688): use Widgets → Browse → Camber Preview → Add. Check empty, next task, running, paused and restored break. Bracket each widget and status chip read with device timestamps. Exclude intervals crossing a displayed second. In 57 stable samples the widget matched the saved deadline every time. The system chip matched the six paused readings but was one second low in 46 of 51 running samples. Recheck on hardware.
- [Mac dual clock capture](https://github.com/vikas-kukreti/camber-app/actions/runs/49449816400): 16 exits from fullscreen, six consecutive changes after each Resume. Both clocks showed the new second in the same captured frame 71 times and one frame apart 25 times. For a repeat, record both clocks together at 60 Hz. Mark missing intermediate samples inconclusive; a timestamp from a render callback alone does not measure visible pixels.
- [Desktop dial capture](https://github.com/vikas-kukreti/camber-app/actions/runs/49478104820): use the first new arc color as the reference frame. In six animated Windows changes the three major marks away from the endpoint reached 90% of their settled contrast after 385–416 ms. With Reduce Motion, all six Mac changes showed the final marks in the first frame. These samples measure visible changes, not time from user input. Also check that the menu advances while the Mac window is minimized and both clocks agree on return.
- [Mac phase and visibility](https://github.com/vikas-kukreti/camber-app/actions/runs/49481479867): sample the text, symbol and description separately from the badge fill. The outgoing and incoming labels must never overlap. With app motion enabled on the test host, marks reached 90% after 367–383 ms. During three five-second intervals (visible, minimized, restored), the clock and Focus time each rendered 5, 0 and 5 times while the menu kept ticking. `FocusRestart.swift` checks that the window stops receiving ticks and catches up when restored.
- [Desktop installation](https://github.com/vikas-kukreti/camber-app/actions/runs/49482014598): open the built DMG in Finder and check that the direction cue, both icons and their labels fit without scrolling. Verify the Applications link, copy and check the signature. On Windows use the installer’s Install and Finish actions. Start with an existing plan and verify the same task and duration in the installed app and file.
- [Windows upgrade](https://github.com/vikas-kukreti/camber-app/actions/runs/49495718098): run an older release in a disposable account, compare the staged setup digest to the current release and close the window. Confirm the old process stays alive until Quit in the tray. Check the installed file version, reopen the plan and verify the task. In Settings, repeat Check for updates after restoring access to an unavailable update cache.
- [Mac upgrade](https://github.com/vikas-kukreti/camber-app/actions/runs/49495987657): start an older test build with an unavailable update feed. Restore the public feed and check again. Choose Remind Me Later, check again, then install and relaunch. Verify the signature, new process, version and previously saved task.
- [iPhone form targets](https://github.com/vikas-kukreti/camber-app/actions/runs/49477864879): tap 23 points above and below the center of Repeat. Both taps should open the choices. Check the new value, interrupt the draft, keep editing and then discard it. Measuring the enclosing form row alone missed a 34-point button.
- [Windows minimum height](https://github.com/vikas-kukreti/camber-app/actions/runs/49475051171): at 740 × 510 check the first task's complete bounds against the scrolling viewport at offset zero with the timer both running and paused. Resize while Search has keyboard focus. Confirm the same control keeps focus and the compact timer still accepts keyboard input.
- [Android timer transitions](https://github.com/vikas-kukreti/camber-app/actions/runs/49466888275): with 31 tasks, Pause and Resume rebuilt one row instead of 31. Across 24 changes per build, median plan-render CPU fell from 24.77 to 4.17 ms. Check that unaffected controls retain identity, that fullscreen entry skips hidden plan work and that paused and hidden clocks schedule no visible ticks.
- [Android scrolling](https://github.com/vikas-kukreti/camber-app/actions/runs/49470260173): with recording off, median UI work fell from 0.86 to 0.74 ms. Missed deadlines were 217/228 before, 216/221 after and 244/246 in Android Settings. The emulator used KVM with software graphics. Repeat on a GPU-backed phone before drawing conclusions about smoothness or battery life.

For the scroll comparison, use the same device, display settings and 31-task plan. Run builds in A B B A B A A B order. In each block, reset `dumpsys gfxinfo` for the app, perform three pairs of opposite 540 ms swipes, and collect `framestats`. Repeat the swipes in system Settings after each pair of blocks. Report the aggregate missed-deadline counters separately from unflagged, complete frame samples. Compare median and p95 for `HandleInputStart` to `SyncQueued` (UI work), `SyncQueued` to `SyncStart` (wait), `IssueDrawCommandsStart` to `SwapBuffers` (draw commands), and `IntendedVsync` to `FrameCompleted` (total). These elapsed intervals are not CPU measurements.
