# Mobile layout and motion

Follow these priorities in order when revisiting phone interactions. Keep the native Android Views and SwiftUI implementations. The shared engine owns sessions and sync; drawing or reversing a gesture must never submit a session command.

## P0 — Content and navigation

1. Give scrollable content the whole available surface, including the space behind the status bar, header, floating actions, compact player, dock and navigation area. Measure the obstruction on each edge. Put the clearance on the scrolling content so its first and last controls can rest fully in view. Include breathing room (roughly 12–16 at the top and 16–20 at the bottom). A sheet uses its own bounds.
2. Keep controls clear of cutouts, home gestures and the keyboard. Use the larger of keyboard and bottom system insets, counting each overlay once. Preserve the draft and scroll position while the dock yields to text entry. Prevent taps through covered areas.
3. Apply this to all four tabs, Settings and its details, search, editors, choices and focus. Settings has its own Back and title and no planner dock. Respect system pickers and menus.
4. Keep one phone header outside the pager. Search and More keep their coordinates. Interpolate title, date, count and contextual actions with a short directional offset and fading. The calendar stays with Upcoming and owns date swipes. The dock selection follows the same reversible transition. Android Back previews the destination directly when returning across tabs.
5. Center the selected tab’s icon and single-line label side by side. Reserve the measured label width and share the remaining space among the other three icons. Keep a full 48-point or 48dp target per tab. Keep the dock stationary and fade the words through the midpoint without changing their type size. Move one selection capsule over the entire page transition, even from Today to Progress. Let the pager supply easing once. Aim for about a third of a second for a full tap; a swipe follows the finger and settles over its remaining distance. Never select skipped tabs.
6. Use the same full-width live blur behind the planner heading and bottom controls. Draw one uniform 50% canvas layer over that blur, exactly within its moving bounds. Continue through the status and gesture areas, including the gaps between controls. Over an empty list, unobstructed pixels should match the canvas within two RGB levels. Give Add task, the focus shortcut and the shared dock rounded neutral surfaces at 60% opacity. Keep the selection capsule distinct. Only controls and scroll clearance consume the system insets. Avoid sampling the keyboard and retain opaque contrast fallbacks.
7. When Progress enters or leaves, use the same page fraction for quick capture, its exposed height and the top edge of the filtered footer. Slide and clip the field without scaling its text or icons. Keep the dock still and fade tab captions as their symbol and text leave the selection. Each page keeps its own scroll clearance. Catch a jump from Today to Progress at 20%, 50% and 80% and drag back: the same pages and selection must retrace their path without introducing an intermediate page.

On iPhone, animate the book, lamp rays and check within the illustration’s current bounds. Anchor the book at the desk line (125 of 144 artwork units). The header and footer can change size during the first layout. All layers must adopt the new bounds together so the book stays on the desk.

When Today changes between an illustration and a list of tasks, fade out the old content in the first half of the 260 ms transition. Fade in the new content in the second half. Keep task movement within each layout so a completing task cannot travel through the heading. Leave the dock and Undo outside this transition. With Reduce Motion, switch directly.

## P1 — One timer from compact to fullscreen

The expanded timer’s eye enters immersive mode. Keep the topic and clock together as one measured group over an edge-to-edge black canvas. Move the group once per minute through the shared nine positions, using the same quick transition for both labels. With reduced motion, change positions immediately. The clock must continue from the same session. Never animate hidden digits back into view. End the presentation when the session ends or is replaced.

Measure the compact surface and the expanded layout. Drive the surface, title, live tabular digits, controls and progress from one opening fraction. During drag, track the finger directly. On release, settle from that exact position using distance and velocity. Pull down at the top, use Back, or tap the chevron to reverse. Preserve tap-to-expand and prevent a drag from triggering a button. Cancel stale gestures on session replacement.

On iOS, collect the surface bounds alongside all child anchors. Replacing the child preferences leaves the moving surface empty. Leave room for the progress strip to pass the controls. When buttons stack, separate the rows before widening the buttons. Keep both symbols visible throughout the motion. Fade the heading and dock together, then the remaining planner content, before the timer reaches the heading. Keep the planner mounted so reversing restores the same view.

Measure both player layouts during travel. At rest, remove inactive controls and retain their measured space where the planner needs it for scroll clearance. This keeps the draft and scroll position intact without exposing a second clock or transport to assistive technology. Check the first frame after reversing from either endpoint.

On iPhone, remove the expanded scroll view once the compact player lands. A transparent native container above the dock can still block taps. For the next opening, use the planner’s safe bounds minus the timer header height until the expanded view supplies its measurement. Keep both sets of anchors through a reversal and use the same collapse path for the chevron and accessibility escape.

Carry the phase (for example, **Focusing**) and the entire progress strip, including its track, through the transition. Interpolate position, width and opacity continuously. Fade elements that exist at just one endpoint. Follow the displayed fraction in either direction without a first-frame disappearance or final-frame pop. Animate phase and layout changes while keeping the live clock accurate. Respect reduced motion and immediate time hiding.

On Android, reserve the wider of the running and paused phase labels when routing the title. Use spare space at the leading edge for the crossing. If the pair cannot fit, fade the phase through the change of position. Keep the primary capsule at its measured size on a phase update, including a reversal. Update the verb and symbol together while the tint settles.

Keep the canvas quiet. Use a small colored phase label, task title, dominant clock, thin timed progress and one useful caption. Give the current step or resume note its own space. Make Pause/Resume primary, Finish task secondary, and put less common actions in More. End session keeps the task open. Retain separate free timer and break actions. When hidden, center task context and omit time, progress and time-derived captions throughout the transition.

The gesture settles after 23% travel or a deliberate flick. On Android, `TimerHandle` claims vertical movement after touch slop, cancels the button press and hands the fraction to `Slide`. `TimerPanel` draws the shared parts using live view measurements; the same path runs backwards on a pull or predictive Back. On iPhone, `PlayerGesture` drives `PlayerMotion`, and `MobilePlayer` uses the two layouts’ anchors. Keep the title above the digits in both visible-time layouts so they never cross.

## P2 — Continuity and interruptions

Polish calendar expansion, dock selection, keyboard and capture changes, pause/resume, row moves, hidden time and predictive Back. Interpolate changes with spatial meaning. Keep digits stable between ticks. Handle cancellation, re-entry, large text, RTL, reduced motion, keyboard focus and screen readers. Expose one active destination and one set of timer actions at a time.

- On Android, `TabPager` owns the visible pair of pages. Reverse from their displayed positions. When a third destination is selected, change the pair at the shared page. `WeekStrip` owns horizontal paging on dates. Back collapses the month to one week, then returns from a selected day to its source.
- On iPhone, keep `CalendarPan` attached during expansion. The week stays visible when collapsed. An upward swipe in a short window must still reach the last week.
- Keep backdrop filtering behind stationary controls. Verify it follows the list during an interrupted swipe without blurring icons or leaving duplicate text. Keep the opaque fallback usable at high contrast or with reduced transparency.
- The keyboard covers the dock before displacing capture. Keep the editor mounted as its actions change, including a remote timer start. Preserve a draft per destination.
- Move visible rows by task identity within each page. Keep projected repeats distinct. On a pause or sync update, preserve scroll and control focus when the session is unchanged. On replacement, discard the old gesture and reject stale actions.
- Remove time readings immediately when hidden. Reposition the remaining content without keeping an image of the previous screen. A cancelled or interrupted gesture must leave no duplicate controls or hidden tap targets.

See [the verification checklist](MobileChecks.md) before release. References: [Android edge-to-edge](https://developer.android.com/develop/ui/views/layout/edge-to-edge), [SwiftUI scroll margins](https://developer.apple.com/videos/play/wwdc2023/10159/?time=121), and Mornye’s [interactive player](https://github.com/mornyeapp/Mornye/blob/main/lib/routes/player_morph.dart) for gesture continuity.
