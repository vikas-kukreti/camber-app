import Accessibility
import SwiftUI

extension Session {
    var immersiveTopic: String {
        if resting { return Design.onBreak }
        let topic = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return task.isEmpty || topic.isEmpty ? "Focus" : topic
    }

    // A complete phrase also works when the countdown is private. Keep the
    // phase independent of both the task's name and the ticking clock.
    var immersivePhase: String {
        let state: String
        if preparing { state = resting ? "Preparing for a break" : "Preparing to focus" }
        else if resting { state = Design.onBreak }
        else { state = pause == nil ? Design.focusing : "Focus" }
        return pause == nil ? state : "\(state), \(Design.paused)"
    }

    func immersiveAccessibilityValue(seconds: Int?) -> String {
        var parts = [immersivePhase]
        // Break and free focus already have their topic in the phase. A real
        // task called "Break" must still be identified as the focus target.
        if !resting, !task.isEmpty, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("Task: \(immersiveTopic)")
        }
        if let seconds { parts.append(timeDescription(seconds)) }
        return parts.joined(separator: ", ")
    }
}

// Animate only the position within the available travel. Measuring with the
// current proposal keeps the pair inside the safe area even mid-rotation.
struct ImmersivePlacement: Layout {
    var animatableData: AnimatablePair<CGFloat, CGFloat>

    init(step: Int) {
        let route = Design.immersivePositions
        let cell = route[step % route.count]
        animatableData = .init(CGFloat(cell % 3) / 2, CGFloat(cell / 3) / 2)
    }

    func center(in bounds: CGRect, size: CGSize) -> CGPoint {
        CGPoint(x: bounds.midX + (animatableData.first - 0.5) * max(0, bounds.width - size.width),
                y: bounds.midY + (animatableData.second - 0.5) * max(0, bounds.height - size.height))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let pair = subviews.first else { return }
        // Reserve room for travel on both axes even with a very long title.
        let limit = ProposedViewSize(width: min(Design.desktopWidth, bounds.width * 0.84),
                                     height: bounds.height * 0.8)
        let size = pair.sizeThatFits(limit)
        pair.place(at: center(in: bounds, size: size), anchor: .center, proposal: limit)
    }
}

struct ImmersiveTimer: View {
    @ObservedObject var store: Store
    let root: String
    let exit: () -> Void
    private let reduced = ProcessInfo.processInfo.environment["TEST_CASE"] == "chain"
    @ScaledMetric(relativeTo: .title) private var topicSize = Design.mobileClock
    @ScaledMetric(relativeTo: .largeTitle) private var digitSize = Design.timerDigits
    @State private var step = 0
    #if os(macOS)
        // The plan's WindowFace stops when the fullscreen window covers it.
        // Subscribe to the same underlying tick as the status item instead.
        @EnvironmentObject private var clock: MenuClock
    #endif

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea().onTapGesture(perform: exit)
            if let session = store.plan.session, session.rootID == root {
                if store.hideTime {
                    face(session, seconds: nil)
                } else {
                    #if os(macOS)
                        face(session, seconds: session.seconds(clock.remaining))
                    #else
                        SessionTime(session: session, end: store.plan.clockEnd(session)) { remaining in
                            face(session, seconds: session.seconds(remaining))
                        }
                    #endif
                }
            }
        }
        .onChange(of: store.plan.session?.immersivePhase) { _, phase in
            guard let phase, store.plan.session?.rootID == root else { return }
            AccessibilityNotification.Announcement(phase).post()
        }
        .task {
            let period = Duration.seconds(Design.immersiveShiftSeconds)
            let clock = ContinuousClock()
            var next = clock.now + period
            while !Task.isCancelled {
                do { try await clock.sleep(until: next) } catch { return }
                step += 1
                next += period
            }
        }
        #if os(macOS) && FOCUS_SMOKE_TEST
            .onReceive(ClockRenderProbe.immersiveStep) { step = $0 }
        #elseif os(iOS) && IMMERSIVE_FIXTURE
            .onAppear { step = max(0, Int(ProcessInfo.processInfo.environment["TEST_STEP"] ?? "") ?? 0) }
        #endif
    }

    private func face(_ session: Session, seconds: Int?) -> some View {
        let topic = session.immersiveTopic
        let value = session.immersiveAccessibilityValue(seconds: seconds)
        return GeometryReader { proxy in
            let large = proxy.size.width >= 760 && proxy.size.height >= 500
            let title = min(topicSize * (large ? 1.3 : 1), proxy.size.height * 0.09, proxy.size.width * 0.125)
            let digits = min(digitSize * (large ? 2.2 : 1.5), proxy.size.height * 0.27, proxy.size.width * 0.34)
            ImmersivePlacement(step: step) {
                VStack(spacing: Design.controlGap) {
                    Text(verbatim: topic)
                        .font(.custom("GoogleSans-Regular", fixedSize: title))
                        .foregroundStyle(Design.immersiveTopic(.dark))
                        .multilineTextAlignment(.center)
                        .lineLimit(proxy.size.height < 400 ? 3 : 5).minimumScaleFactor(0.78)
                    if let seconds {
                        Text(verbatim: TimerStyle.clockText(seconds))
                            .font(.custom("GoogleSans-Regular", fixedSize: digits))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.15)
                            .foregroundStyle(Design.immersiveDigits(.dark))
                            .layoutPriority(1).contentTransition(.identity)
                            .transition(.identity)
                    }
                }
                .transaction { $0.animation = nil }
            }
            .animation(reduced ? nil : .easeInOut(duration: Double(Design.phaseMs) / 1000), value: step)
        }
        .padding(Design.immersiveInset)
        .contentShape(Rectangle()).onTapGesture(perform: exit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Design.exitImmersive)
        .accessibilityValue(Text(verbatim: value))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, exit)
        .accessibilityAction(.escape, exit)
    }
}
