# Communication

- Work independently. Keep progress, routine test results, and background job updates internal.
- Do the review and verification yourself. Don’t generate reports, galleries, or walkthroughs for the user unless requested.
- Interrupt only for a critical issue that requires the user’s decision, credentials, or manual action. State exactly what is needed.
- Report once the requested goal is complete. For a release, verify publication first, then send the version and direct release link. Keep it brief and let the user provide feedback after trying it.

# Product design

- Before changing any interface, read [the Camber design system](brand/DESIGN.md), its [shared tokens](brand/design.json) and the relevant [surface checks](clients/Surfaces.md). Product designers and implementers follow the same rules. For phone work also read [motion](clients/MobileMotion.md) and [phone checks](clients/MobileChecks.md). Include these paths when delegating.
- Keep Today on the current date and calendars in Upcoming. Give each task its own quiet fill and narrow canvas gap. Use one solid play circle for Up next with duration in the caption. Keep the four destinations, fixed navigation, reversible actions and live timer consistent across clients.
- Keep the app icon and featured **Up next** task flat, with a solid very dark forest green background (`#03180C`) in both appearances. Match the lightness and text contrast of ordinary dark task rows. No gradients on either. Use forest green for primary actions, selection and focus, with a lighter green accent on dark surfaces for contrast. Source artwork from `brand/mark.svg` and colors from `brand/brand.json` and `brand/design.json`; regenerate all native, installer and web assets when these change.
- Use **slim, rounded outline icons** with a common optical weight: 1.4 on a 24-unit grid, or light native equivalents. Match the visible strokes of adjacent symbols including checks, chevrons, calendar, overflow and timer actions. Selection changes color and background, never stroke weight. Keep the filled play triangle and slender rounded pause bars. Preserve full hit targets and accessible contrast.
- Extend the phone backdrop blur and tint continuously behind floating controls **through the bottom safe area** to the physical edge. Inset controls and list clearance only. Protect system gestures, keyboard, legibility and opaque accessibility fallbacks.
- Animate every visible part of a layout change from its current position through its destination, including the timer phase, progress strip, labels and actions. A single selection capsule travels the whole route between any two phone tabs, including direct jumps. Keep the dock stationary, use the full transition, follow interactive gestures and reverse from the displayed frame. Respect reduced motion and hide private information immediately.
- Check light and dark appearances, enlarged type, narrow layouts and **intermediate frames** as well as endpoints. Verify scrolling rows beneath the gesture area, first-to-last tab changes, reversal, timer expansion/collapse and phase changes. Document important decisions and regression checks in the linked Markdown files.

# Releases

- After completing and verifying Camber changes, publish a patch release by default without waiting for another request. Increment the build number too. Follow any explicit version or hold instructions from the user.
