# Communication

- Work independently. Keep progress, routine test results, and background job updates internal.
- Personally verify the integrated changes as well as using the review process below. Don’t generate reports, galleries, or walkthroughs for the user unless requested.
- Interrupt only for a critical issue that requires the user’s decision, credentials, or manual action. State exactly what is needed.
- Report once the requested goal is complete. For a release, verify publication first, then send the version and direct release link. Keep it brief and let the user provide feedback after trying it.

# Design and engineering review

- For every Camber change, pair a senior product designer subagent with an independent senior engineer subagent. Choose a fresh pairing at random for each change. Keep the same designer for every review round on that change.
- Ask the designer to review desktop and mobile with the judgment of a top senior product designer at a leading product company. Supply the design references below, the user’s goals, current renders and relevant interaction evidence. Ask for a score out of 10, specific issues and acceptance criteria. The designer owns the score and must identify gaps in verification.
- Give the feedback to the senior engineer to implement and test. Route follow-up fixes to that engineer. Verify the integration, send fresh evidence to the original designer and repeat until the designer independently awards **10/10**. Never prescribe a score or waive an issue to get approval. If blocked, hold publication and identify what is needed.

# Product design

- Before changing any interface, read [the Camber design system](brand/DESIGN.md), its [shared tokens](brand/design.json) and the relevant [surface checks](clients/Surfaces.md). Product designers and implementers follow the same rules. For phone work also read [motion](clients/MobileMotion.md) and [phone checks](clients/MobileChecks.md). Include these paths when delegating.
- Keep Today on the current date and calendars in Upcoming. Give each task its own quiet fill and narrow canvas gap. Use one solid play circle for Up next with duration in the caption. Keep the four destinations, fixed navigation, reversible actions and live timer consistent across clients.
- On desktop, show selection with a quiet rounded fill and accent text and icon. Omit the vertical marker. Keep keyboard focus distinct.
- Give **Up next** a flat pale green fill (`#F1F8F3`) in light mode and very dark forest green (`#03180C`) in dark mode. Match the lightness and text contrast of ordinary task rows in each appearance. Always use a solid dark forest green (`#03180C`) app icon background in both appearances on every platform. Use forest green for primary actions, selection and focus, with a lighter green accent on dark surfaces for contrast. Source artwork from `brand/mark.svg` and colors from `brand/brand.json` and `brand/design.json`; regenerate all native, installer and web assets when these change.
- Use **slim, rounded outline icons** with a common optical weight: 1.4 on a 24-unit grid, or light native equivalents. Match the visible strokes of adjacent symbols including checks, chevrons, calendar, overflow and timer actions. Selection changes color and background, never stroke weight. Keep the filled play triangle and slender rounded pause bars. Preserve full hit targets and accessible contrast.
- Keep top and bottom bars transparent over the canvas. Use matching live blur where content scrolls beneath them, with no separate colored bands. Extend the phone backdrop continuously behind floating controls **through the bottom safe area** to the physical edge. Inset controls and list clearance only. Protect system gestures, keyboard, legibility and opaque canvas-colored accessibility fallbacks.
- Animate every visible part of a layout change from its current position through its destination, including the timer phase, progress strip, labels and actions. A single selection capsule travels the whole route between any two phone tabs, including direct jumps. Keep the dock stationary, use the full transition, follow interactive gestures and reverse from the displayed frame. Respect reduced motion and hide private information immediately.
- Check light and dark appearances, enlarged type, narrow layouts and **intermediate frames** as well as endpoints. Verify scrolling rows beneath the gesture area, first-to-last tab changes, reversal, timer expansion/collapse and phase changes. Document important decisions and regression checks in the linked Markdown files.

# Releases

- After the designer awards 10/10 and verification passes, publish a patch release by default without waiting for another request. Increment the build number too. Follow any explicit version or hold instructions from the user.
