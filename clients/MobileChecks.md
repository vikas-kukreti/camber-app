# Phone regression checklist

Use with [Mobile layout and motion](MobileMotion.md) and [the native UI review map](Surfaces.md). These are acceptance criteria. Record actual coverage separately from scenarios that still require hardware.

## P0

- Scroll a long agenda and Settings slowly: rows pass under fixed elements and the final control clears the bottom area. Check short content, gesture and three-button navigation, cutouts, landscape, large text and both appearances.
- Open search, a nested editor and sync preferences. Move focus to the last field, hide the keyboard and return. Check insets, focus and drafts, including a remote timer start.
- Hold and reverse a tab swipe and predictive Back. Check one stationary Search and More, stable timer, coordinated title and indicator, correct date and preserved vertical positions. Check horizontal swipes on calendar dates separately.

## P1

- Hold the card at several intermediate positions, change direction, cancel, flick and tap. Keep the same clock running and ensure no unintended button fires. Check the reverse path, predictive Back, and screen-reader expand and collapse.
- Exercise a task, free timer, stopwatch, break, hidden time, an hour boundary, a long title, next step and leave-off note. Finish completes the task; ending focus alone leaves it open.
- Pause or replace a session remotely during motion. Check that input and visual state now belong to the current session. Verify privacy on lock and no extra session or completion after reconnect.

## P2

- Check date changes, week/month expansion, list rearrangement, entry bar and keyboard timing, pause/resume, hiding time and interruption during settling.
- With motion disabled, confirm equivalent actions, readable final states, retained focus and no invisible view intercepting a tap. Check screen readers, keyboard navigation and RTL.
