# Camber component library

Start with the native control for the interaction. Supply content, state, an accessible name and the action to perform. The component owns appearance, sizing, feedback and response to appearance changes. The screen owns navigation, persistence, validation and the user's draft. The engine owns the running session.

The shared [specification](design.json) generates `Design` for SwiftUI, Android Views and WPF. `metrics` holds dimensions used across the app. `components` holds dimensions specific to a control family. `palette` supplies semantic colors in both appearances. `motion` defines durations. `focus` separates saved estimates from session and break choices. Run `python3 brand/design.py` after a change and `python3 brand/design.py --check` before committing.

## Choose a control

| Family | Shared behavior | Native variants |
| --- | --- | --- |
| Navigation | Today, Inbox, Upcoming, Progress in that order. Selection, keyboard focus and hover remain distinguishable. | On phones, one moving selection in a fixed dock. On desktop, a system material sidebar with an opaque fallback, an icon rail, a trailing Inbox count and bottom utilities. |
| Actions | A primary action uses the focus accent, a secondary action a quiet surface, a destructive action the danger color. Preserve names and hit areas when showing just the symbol. | Touch targets are at least 48. Desktop targets are at least 44 with keyboard focus, shortcuts and hover feedback. |
| Task group | Align the separator with the title and inset it 16 units at the trailing edge. Keep the 2-unit canvas gaps and the solid Up next fill. | Android uses `taskField` on each row and a 1dp `divider`. iPhone and desktop keep the canvas and a one-pixel `divider` or `taskSeparator` respectively. Desktop keeps the running occurrence first on Today. |
| Capture | The name field takes the remaining width. Changing destination preserves each draft. | On desktop, the toolbar action and keyboard shortcut open a floating card with a submit arrow and date, estimate and details controls. Phones keep capture near the dock. On Android inset the submit circle inside its full 48dp target so the field outline surrounds it without touching. |
| Player | Reserve both action widths through phase changes. Change the glyph and verb together. Keep focus, break, pause and hidden-time states distinct. Interpolate between measured layouts. | Compact desktop controls use icons with tooltips and accessible names. Expand the player inside the existing window to reveal the labels. |
| Immersive timer | Present the current session over pure black. The topic and clock share one position. Move once every `immersiveShiftSeconds` through `immersivePositions`. Never reveal hidden digits. | Hide native chrome for the presentation only. Tap, click, Escape, Back or the accessible exit restores the timer. |
| Form | Show a label, current value and any validation. Keep the primary action reachable as content grows. Use system pickers and menus. | Desktop supports Tab, Escape, Return and resize. On phones allow scrolling above the keyboard, respecting the bottom safe area. |
| Presets | `presets` = 15, 25, 45 and 60 minutes for task estimates. `focusPresets` = 5, 15, 25 and 45 minutes for a session. `breakPresets` = Off, 5 and 10 minutes. | Wrap choices when needed. A focus override leaves the estimate unchanged. Keep selection readable by assistive technology. |
| Backdrop | Draw live blur, a single `canvas` layer at `headerCanvasPercent` (50%) for the header or `barCanvasPercent` (25%) for other tinted surfaces, then sharp controls. Block clicks through controls. | Clip the bottom material to each floating surface. On Android fade the list into the canvas before text can show between controls. On iPhone fade the bottom system inset to canvas. Use a separate system material for the desktop sidebar. Keep opaque accessibility fallbacks. |

## Native implementations

| Use | [SwiftUI](../clients/apple/App/Components) | [Android Views](../clients/android/app/src/main/java/app/focuscore/planner) | [WPF](../clients/windows/Components) |
| --- | --- | --- | --- |
| Destination and action | `NavigationItem`, `SidebarButton`, `IconButton`, `Press` | `PlanDock`, `navigationButton`, `SymbolButton`, `primaryButton` | `NavigationPane`, `NavigationItem`, `Btn`, `IconButton` |
| Task and search result | `TaskRow`, `GroupedRowSurface`, `DetailRow` | `TaskSeparator`, `CompletionButton`, `DetailRow`, `ActionRow` | `TaskRow`, `TaskRowBorder`, `GroupRow`, `ReadingRow` |
| Capture and focus shortcut | `MacComposer`, `QuickCapture`, `floatingCapsule` | `CaptureBar`, `floatingControls` | `ComposerTitle`, `ComposerChip`, `ComposerField` |
| Timer | `MobilePlayer`, `TimerActions`, `PlayerRow`, `TimerProgress` | `TimerHandle`, `TimerPanel`, `TimerChange` | `PlayerStrip`, `TransportButtons`, `ClockLine`, `ElapsedBar` |
| Immersive timer | `ImmersiveMode`, `ImmersiveTimer`, `ImmersivePlacement` | `ImmersiveTimer`, `SessionClock` | `ImmersiveWindow`, `ImmersiveLayout` |
| Editor and settings | `fieldSurface`, `DurationPresets`, `ChoiceSegments`, `PageControls` | `field`, `PresetGroup`, `switchRow`, `validationFor` | `Field`, `MinutePresets`, `SettingSwitch`, `Sheet` |
| Scrolling backdrop | `ScrollStage`, `MacBarMaterial`, `BarCanvas` | `BarFrame`, `PlanFrost` | `ScrollBackdrop` in `PlanBackdrop.cs` |

For example, [SwiftUI search](../clients/apple/App/Inbox.swift) and [Upcoming](../clients/apple/App/Upcoming.swift) supply group positions to the same row surface. [Android task and focus pages](../clients/android/app/src/main/java/app/focuscore/planner/TaskPages.kt) supply the appropriate options to `PresetGroup`. [Windows capture](../clients/windows/TaskComposer.cs) uses the same [composer controls](../clients/windows/Components/Composer.cs) for dates, estimates and details. Keep these variants together when adding a new state.

## Sizing and accessibility

Treat type sizes as defaults. Use the platform’s text scaling, native line height and baseline metrics. For the desktop toolbar, use `desktopHeadingSize` semibold and place the date at `metadata` below Today. On phones use `dayTitle` (32 in a compact layout) and `pageTitle`. Set actions at `actionLabelSize`. Allow the title, metadata, inline validation and action rows to grow independently. A minimum hit area never limits text height.

Measure the widest applicable phase, clock and icon targets before placing the task title. At 520 units use regular spacing. Below that, remove surplus gaps. Fit one row at 448 units at regular type. If larger type needs more room, put the actions on their own line. Expose the entire title and action names to assistive technology.

| Interaction | Semantics and recovery |
| --- | --- |
| Destination | Expose label, selected state and Inbox count. Keyboard focus is independent of selection. Suggestions preserves selection. Desktop Settings takes selection and remembers the prior destination and draft. |
| Task | Give completion, edit, scheduling and start separate controls named for the task. Read in visual order. Keep the same title column when actions change. An active task can expand its player. A preview opens its real occurrence. A completed task offers reopening. Recompute corners after a move. |
| Focus | Give Start focus and Focus duration separate names, stops and targets. Disclosure only opens choices. Offer a visible or accessible equivalent to hold, drag or swipe for duration, timer, calendar and dismissal. Cancelling a gesture sends no command. |
| Timer | Expose phase changes once and read remaining time on request. A tick must not interrupt speech. Remove private time, progress and timing hints from both rendering and accessibility immediately when hidden. |
| Immersive timer | Name the eye **Immersive mode** and the fullscreen exit **Exit immersive mode**. Measure the topic and clock together before mapping `immersivePositions` to the safe area. Preserve the session and restore the opener when the user exits. |
| Preset | Announce one selected option in a named group. A custom value deselects any conflicting preset. Keyboard and pointer use the same selection handler. |
| Edit | Associate the error with the affected field. Keep the draft, explanation and recovery visible above the keyboard. Reject repeated submissions while saving. Return focus to the opener or the next surviving task on dismissal. |
| Notice | Offer Undo separately from View. Keep typing focus in place. Invalidate Undo when its target changes and leave any newer edit intact. |

Desktop Save, Start focus, Pause/Resume and selected duration presets use `focusSignal` with `canvas` ink. On phones, Save and selected form presets use white on `actionFill`. Use the native form treatment for a sheet submission. Live primary timer controls use `canvas` on `focusSignal` in both appearances. Keep destructive actions separate. Reserve `edge` for decorative outlines; use a distinct focus indicator with at least 3:1 contrast against its rendered surroundings. Check body text at 4.5:1 after translucency is applied.

## Review a change

1. Exercise the component in at least two places with light and dark appearances. Compare alignment, stroke weight, colors, padding and type against [the design system](DESIGN.md).
2. Check keyboard and touch input, hover, press, focus, selection, disabled and error states where applicable. Give a focused selected item a visible outline. Verify both the action and its accessible name when the label is hidden.
3. Try the longest realistic title, a large count, enlarged type and the smallest window. Cross each [desktop width boundary](../clients/Surfaces.md) with a draft and timer running. Ensure the action remains stationary through phase changes at a fixed width.
4. Inspect intermediate and reversed transitions, the reduced-motion path and the opaque fallback. Follow the [phone checks](../clients/MobileChecks.md) and [motion rules](../clients/MobileMotion.md) for gestures, privacy and keyboard insets.
