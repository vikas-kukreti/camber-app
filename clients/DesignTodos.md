# Camber cross-platform design checklist

## P0 · Safe actions and accessibility

- [x] Keep phone footer gaps transparent, clip live blur to each control and fade to canvas only through the bottom system inset. Check the opaque fallback. Keep the header free of gradients.
- [x] Show safe Android Recents previews and defer update prompts during focus, date selection and editing.
- [x] Prioritize Pause and Resume in Windows compact and expanded timers. Keep Finish task and End session distinct.
- [x] Offer Move to today with immediate Undo on every client. Preserve dates, repeat details and history, and protect intervening edits.
- [x] Check selected-state contrast, goal rings, Mac settings, and control targets. Make the current desktop destination recognizable without relying on color.

## P1 · Consistent flows

- [x] Keep the active task at the top of Today on desktop and use the same compact player across all four pages.
- [x] Fit the Mac window controls in the 80-unit icon sidebar. Keep Settings and the live timer available at compact widths. Check timer expansion, reversal and keyboard focus.

- [x] Give Progress one weekly summary, date range, focused time, completion count, chart dates and Focus by task. Select a day to filter; offer Show week and Open day.
- [x] Put Up next above its title. Keep Overdue expanded and label Schedule and Anytime when both groups remain.
- [x] On phones, show completed rows after the last task and retain Pip and All done when history is toggled.
- [x] Identify projected repeat previews in Upcoming.
- [x] Make capture destinations explicit, including tomorrow on populated Upcoming. Preserve per-destination drafts.
- [x] Keep Today on the local date. Open Upcoming on tomorrow’s week on phones and as a grouped list on desktop. Preserve the selection, capture destination and draft when paging. Review new past-dated tasks before saving.
- [x] Keep active timers available in Progress and remove idle capture there. Test return from Open day and search results.

## P2 · Polish

- [x] Align heading, task and metadata hierarchy and accommodate enlarged text.
- [x] Keep tab selections legible through reversible swipes, direct jumps and reduced motion.
- [x] Separate Android task fills with a narrow canvas gap alone. Keep faint inset lines for iPhone and desktop. Keep Up next solid and show duration in its caption.
- [x] Keep moving content legible under the fixed phone controls with backdrop filtering and opaque fallbacks.

## Release gate

Before publishing, check generated design values, all native builds, interaction tests, desktop and phone layouts, timer continuity and two-device sync. See [native regression cases](Surfaces.md) and [phone checks](MobileChecks.md).
