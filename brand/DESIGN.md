# Camber native design system

Edit `design.json` for semantic colors, layout, type sizes, action labels and focus choices. The palette lists the light value first and the dark value second. Named colors come from `brand.json`. Sizes use native units: points on Apple, effective pixels in WPF and dp (sp for text) on Android.

Run `python3 brand/design.py` and commit the Swift, Kotlin and C# output. `python3 brand/generate.py` also includes this step when rebuilding artwork. CI runs `python3 brand/design.py --check` to verify the generated files, minimum 4.5:1 text contrast and preset consistency.

## Interaction rules

- **Navigation:** Today, Plan and Inbox, in that order. Use a sidebar on desktop and a bottom bar on phones. The current section uses `selection` with forest text in light mode and lime text in dark mode. The selected day uses forest with white text.
- **Capture:** Offer one Add task control per screen. Keep it in the desktop header or beside the phone tabs. An empty plan keeps the same control. Desktop quick entry stays below the list; Enter saves a valid title.
- **Duration:** Opening the quick-entry menu shows minute choices immediately. Mark the selected value. Choosing a duration preserves the draft and returns focus to the title. Editors expose the common presets directly and accept 1–1,440 minutes. Use `25m` on compact chips and `25 min` in menus and task details.
- **Tasks:** Group by Overdue, Schedule, Anytime or Unscheduled, then Completed. Start with the completion button, put the editable title and metadata in the middle, and put play on the right. Show Undo after completion or View for the next occurrence.
- **Focus:** Lime marks the running state and the primary timer action. Back to plan leaves the session running or paused. Finish task completes it. Use the native clock and respect reduced motion.

## Visual review

Check an empty plan, populated list, open editor, active timer and paused fullscreen view in both themes. Check narrow layouts and large text. Preserve platform keyboard, screen reader and calendar behavior. Compare roles, hierarchy and the number of steps for each action rather than matching font rasterization.
