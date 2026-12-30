# Phone regression checklist

Use with [Mobile layout and motion](MobileMotion.md) and [the native UI review map](Surfaces.md). These are acceptance criteria. Record actual coverage separately from scenarios that still require hardware.

## P0

- Sample both ends of Up next for a uniform `#F1F8F3` in light mode and `#03180C` in dark mode. Compare the lightness and title contrast with an ordinary task row in each appearance. Check supporting text, the completion ring, solid play circle and caption. Start a different task and verify that the former suggestion regains ordinary row colors. Stop the timer and check the new suggestion.
- Open Today with only overdue work, then with a mix of past, current and completed tasks. Expect **Overdue · count** first or directly below Up next, with every pending row visible in the list. Check the static heading, original dates and screen-reader labels in light and dark mode. Completing, rescheduling, undoing and syncing must update the count. Check midnight, year boundaries and repeat previews. Returning from another date or restarting must never fold the group.
- Select each tab at 320dp and wider, including Upcoming, with normal and enlarged text. Check horizontal icon and label alignment, centered inactive icons, RTL and touch areas. Hold and reverse a swipe to check for clipped or overlapping labels.
- Scroll a long agenda and Settings slowly: rows pass under fixed elements and the final control clears the bottom area. Check short content, gesture and three-button navigation, cutouts, landscape, large text and both appearances.
- Compare clear areas behind the heading, between the lower controls and at both screen edges against the empty page. There should be no separate top or bottom band, including in the full timer. Scroll text behind both bars and verify that only the underlying text blurs. Repeat with reduced transparency or high contrast.
- In Upcoming, scroll a repeating task under the timer and dock until it reaches the home indicator. The same blur and tint must continue below the dock to the screen edge. Compare with high contrast or reduced transparency and with the keyboard open. Keep controls clear of system gestures.
- Tap Today → Progress and back. Check early, middle and late frames: one capsule moves continuously, the intervening destinations stay unselected and slim icons keep their weight. Interrupt and reverse before arrival. Repeat with adjacent tabs and larger type.
- Catch that jump from either side of the screen at 20%, 50% and 80%. Confirm the original two pages stay visible, the capture field and backdrop retrace their movement, and release or cancellation restores the correct draft. The field and glyphs keep their size. No prominent caption should sit outside the moving capsule. Check that the dock stays still and the last item on each page scrolls clear of the controls.
- Open search, a nested editor and sync preferences. Move focus to the last field, hide the keyboard and return. Check insets, focus and drafts, including a remote timer start.
- Hold and reverse a tab swipe and predictive Back. Check one stationary Search and More, stable timer, coordinated title and indicator, correct date and preserved vertical positions. Check horizontal swipes on calendar dates separately.
- Hold just before and after the midpoint in both directions. The outgoing title and date must fade out before the incoming title appears. Check the same handoff when jumping directly from Progress to Day.
- Move an overdue task to today, then undo. Check monthly dates at the end of February and verify that a remote edit prevents stale Undo. Complete the last task, toggle Completed twice, and restart on the finished day. Keep Pip and All done visible and Inbox history independent.
- In Upcoming, check the difference between an open repeat and a preview. Start a draft for tomorrow, switch pages, and return. Confirm that the destination is clear before saving, including from the timer menu.
- Select each Progress bar. Verify the date and day total, Show week, Open day and the weekly completion count. Change weeks, cross a year boundary and sync a running timer with another day selected.

## P1

- Hold the card at several intermediate positions, change direction, cancel, flick and tap. Keep the same clock running and ensure no unintended button fires. Check the reverse path, predictive Back, and screen-reader expand and collapse.
- Start a timed task. Check **Focusing**, the thin track and elapsed fill at the first movement, halfway, and just before arrival in both directions. Include pause/resume and a partially elapsed timer. Hide time during use and make sure no digits or progress reappear in transit.
- Check 3%, 8%, 12%, 18% and 25% expansion as the progress strip passes Pause. Look for a visible gap and an uninterrupted track. At accessibility sizes, check that Pause and Finish have space between their backgrounds throughout the move from side by side to stacked.
- Expand and collapse a title that fits on one compact line and two expanded lines, such as “Write the project brief”. Check it at 50%, 75%, 97% and just before arrival. Keep every word visible, with no last-frame reflow. The planner heading and actions should fade before the timer covers them, then return to the same scroll position.
- Record pause, resume and an immediate reversal at normal speed, both compact and fullscreen. Inspect individual frames as well. Check that the phase, action label and transport symbol change together, without two words or symbols superimposed.
- On Android, hold at 40%, 55%, 70% and 72% expansion. Interrupt both pause and resume after about 96 ms. Compare the last frame before reversal and the first after it: the task title and primary capsule must keep their bounds. Check a 45-minute task at 412dp and a 90-minute task at 329dp with 1.2× type. The clock must freeze on pause and count only running time after resume. Compare Start focus with the live controls in both appearances.
- Exercise a task, free timer, stopwatch, break, hidden time, an hour boundary, a long title, next step and resume note. Finish completes the task; ending focus alone leaves it open.
- Compare Pause and Resume while expanding and reversing the timer. Check both themes and large text. The icon must retain its shape and weight as the caption appears. Verify that the calendar, clock and repeat labels sit beside their icons, and that duration presets retain their selected style across sheets.
- Pause or replace a session remotely during motion. Check that input and visual state now belong to the current session. Verify privacy on lock and no extra session or completion after reconnect.

## P2

- Check date changes, week/month expansion, list rearrangement, entry bar and keyboard timing, pause/resume, hiding time and interruption during settling.
- Reverse a dock tap before it finishes. Then swipe between adjacent pages and use Back from Progress. Confirm Today shows the current local date. In Upcoming, drag the month halfway closed with Back and cancel. Check the selected day, scroll position and draft. Paging the calendar alone must leave the capture destination unchanged.
- Check adjacent single- and two-line rows in both themes. The gap spans the full row. Check the shape of a single task after completing or moving its neighbor. Scroll Completed above the dock and check the last action with the keyboard, Undo and compact timer visible.
- Start a task on the desktop while typing on the phone. Complete the draft, open the timer partway and pause remotely. Replace the session before lifting the finger. Confirm the original task stays open and the replacement has one working set of controls.
- With motion disabled, confirm equivalent actions, readable final states, retained focus and no invisible view intercepting a tap. Check screen readers, keyboard navigation and RTL.
