# Camber component library

Start with the native control for the interaction. Supply content, state, an accessible name and the action to perform. The component owns appearance, sizing, feedback and response to appearance changes. The screen owns navigation, persistence, validation and the user's draft. The engine owns the running session.

The shared [specification](design.json) generates `Design` for SwiftUI, Android Views and WPF. `metrics` holds dimensions used across the app. `components` holds dimensions specific to a control family. `palette` supplies semantic colors in both appearances. `motion` defines durations. `focus` separates saved estimates from session and break choices. Run `python3 brand/design.py` after a change and `python3 brand/design.py --check` before committing.

## Choose a control

| Family | Shared behavior | Native variants |
| --- | --- | --- |
| Navigation | Today, Inbox, Upcoming, Progress in that order. Selection, keyboard focus and hover remain distinguishable. | On phones, one moving selection in a fixed dock. On desktop, a solid sidebar with an icon rail, a trailing Inbox count and bottom utilities. |
| Actions | A primary action uses the focus accent, a secondary action a quiet surface, a destructive action the danger color. Preserve names and hit areas when showing just the symbol. | Touch targets are at least 48. Desktop targets are at least 44 with keyboard focus, shortcuts and hover feedback. |
| Task group | The same title and detail columns serve ordinary, active, overdue, repeating, completed and featured tasks. Give each item its own fill. Only the outside corners use the large radius. | Use the phone's 18-unit title and the desktop's 17-unit title. Desktop keeps the running occurrence first on Today. |
| Capture | The text field takes remaining width. Clock and disclosure have separate targets. Changing destination preserves each draft. | Tap or use the desktop shortcut. A desktop keyboard hint stays at the trailing edge. Keep a draft above the live player. |
| Player | Reserve both action widths through phase changes. Change the glyph and verb together. Keep focus, break, pause and hidden-time states distinct. | Phones interpolate between two measured layouts. On desktop, use standard, compact or stacked controls according to the available width. |
| Form | Show a label, current value and any validation. Keep the primary action reachable as content grows. Use system pickers and menus. | Desktop supports Tab, Escape, Return and resize. On phones allow scrolling above the keyboard, respecting the bottom safe area. |
| Presets | `presets` = 15, 25, 45 and 60 minutes for task estimates. `focusPresets` = 5, 15, 25 and 45 minutes for a session. `breakPresets` = Off, 5 and 10 minutes. | Wrap choices when needed. A focus override leaves the estimate unchanged. Keep selection readable by assistive technology. |
| Backdrop | Filter only the content behind the controls. Over an empty canvas, leave the canvas color unchanged. Cover the full bar and block clicks through it. | Extend through phone safe areas. On desktop limit the filter to the main pane. Honor high contrast and reduced transparency immediately. |

## Review a change

1. Exercise the component in at least two places with light and dark appearances. Compare alignment, stroke weight, colors, padding and type against [the design system](DESIGN.md).
2. Check keyboard and touch input, hover, press, focus, selection, disabled and error states where applicable. Give a focused selected item a visible outline. Verify both the action and its accessible name when the label is hidden.
3. Try the longest realistic title, a large count, enlarged type and the smallest window. Cross each [desktop width boundary](../clients/Surfaces.md) with a draft and timer running. Ensure the action remains stationary through phase changes at a fixed width.
4. Inspect intermediate and reversed transitions, the reduced-motion path and the opaque fallback. Follow the [phone checks](../clients/MobileChecks.md) and [motion rules](../clients/MobileMotion.md) for gestures, privacy and keyboard insets.
