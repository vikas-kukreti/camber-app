#if os(iOS) && IMMERSIVE_FIXTURE
import SwiftUI

// Simulator-only: build Phone with SWIFT_ACTIVE_COMPILATION_CONDITIONS=IMMERSIVE_FIXTURE.
// Pass TEST_IMMERSIVE=timer, expanded or compact and optional TEST_CASE and
// TEST_STEP via SIMCTL_CHILD_. The ordinary production presenter owns the window.
@MainActor
func runImmersiveFixture(_ store: Store, expanded: Binding<Bool>) async {
    let environment = ProcessInfo.processInfo.environment
    guard let mode = environment["TEST_IMMERSIVE"] else { return }
    let kind = environment["TEST_CASE"] ?? "running"
    let long = "Review the annotated research notes and prepare the final presentation for the product design workshop"
    let now = Int64(Date.now.timeIntervalSince1970 * 1000) + store.plan.offset
    let resting = kind == "break"
    var session = Session(id: "fixture", title: kind == "long" ? long : "Write the project brief",
                          task: kind == "free" ? "" : "fixture-task", start: now - 321_000,
                          end: now + (resting ? 245_000 : kind == "long" ? 4_200_000 : 1_179_000),
                          pause: kind == "paused" ? now : nil, resting: resting,
                          preparing: false, countdown: true, rest: 5)
    session.countUp = kind == "count-up"
    store.hideTime = kind == "hidden"
    store.displayFixtureSession(session)
    expanded.wrappedValue = mode != "compact"
    if mode == "timer" {
        try? await Task.sleep(for: .milliseconds(550))
        guard !Task.isCancelled else { return }
        let previousIdle = UIApplication.shared.isIdleTimerDisabled
        store.immersive.present(store, session: session)
        if kind == "chain" {
            let origin = ContinuousClock.now
            func change(_ id: String, resting: Bool) {
                let start = Int64(Date.now.timeIntervalSince1970 * 1000) + store.plan.offset
                var next = Session(id: id, title: "Write the project brief", task: "fixture-task",
                                   start: start, end: start + (resting ? 300_000 : 900_000), pause: nil,
                                   resting: resting, preparing: false, countdown: true, rest: 5)
                next.remainingFocus = resting ? 15 : 0
                store.displayFixtureSession(next)
            }
            try? await Task.sleep(until: origin.advanced(by: .seconds(13)), clock: .continuous)
            change("fixture-rest", resting: true)
            precondition(store.immersive.isPresented && UIApplication.shared.isIdleTimerDisabled)
            try? await Task.sleep(until: origin.advanced(by: .seconds(32)), clock: .continuous)
            change("fixture:15", resting: false)
            precondition(store.immersive.isPresented && UIApplication.shared.isIdleTimerDisabled)
            try? await Task.sleep(until: origin.advanced(by: .seconds(70)), clock: .continuous)
            change("replacement", resting: false)
            precondition(!store.immersive.isPresented && UIApplication.shared.isIdleTimerDisabled == previousIdle)
        }
    }
}
#endif
