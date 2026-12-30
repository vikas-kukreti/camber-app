#if os(iOS)
import QuartzCore
import SwiftUI

// One point of travel reveals one point of content. The two spans have
// different lengths: the measured heading and week, then five more weeks.
struct CalendarTravel {
    let week: CGFloat
    let extra: CGFloat

    func offset(_ position: CGFloat) -> CGFloat {
        min(position, 1) * week + max(0, position - 1) * extra
    }

    func position(from start: CGFloat, delta: CGFloat) -> CGFloat {
        let y = offset(start) + delta
        return y < week ? max(0, y / week) : min(2, 1 + (y - week) / extra)
    }

    func destination(from start: CGFloat, delta: CGFloat, velocity: CGFloat) -> CGFloat {
        let current = position(from: start, delta: delta)
        let projected = position(from: current, delta: min(56, max(-56, velocity * 0.11)))
        if abs(velocity) > 650 {
            return velocity > 0 ? min(2, floor(current) + 1) : max(0, ceil(current) - 1)
        }
        if start == start.rounded(), abs(projected - start) < 1 {
            guard abs(projected - start) >= 0.28 else { return start }
            return start + (projected > start ? 1 : -1)
        }
        return projected.rounded()
    }

    static func commitsDay(_ dx: CGFloat, velocity: CGFloat) -> Bool {
        let projected = dx + velocity * 0.1
        return abs(dx) >= 12 && dx * projected > 0 && abs(projected) > 26
    }
}

@MainActor @Observable
final class CalendarPull: NSObject {
    private(set) var visible = false
    private(set) var expanded = false
    private(set) var moving = false
    private(set) var mounted = false
    private var position: CGFloat = 0
    var reveal: CGFloat { min(1, position) }
    var progress: CGFloat { max(0, position - 1) }
    var heading = Design.controlTarget
    @ObservationIgnored private var origin: CGFloat?
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var start: CFTimeInterval = 0
    @ObservationIgnored private var travel = TimerTravel(from: 0, distance: 1)
    private var target: CGFloat { expanded ? 2 : visible ? 1 : 0 }
    private var spans: CalendarTravel {
        CalendarTravel(week: heading + Design.weekdayHeight + Design.controlTarget + 18,
                       extra: 5 * Design.controlTarget)
    }

    func begin() -> Bool {
        guard origin == nil else { return false }
        stop()
        origin = position
        moving = true
        mounted = true
        return true
    }

    func drag(_ delta: CGFloat, reduced: Bool) {
        guard let origin, !reduced else { return }
        position = spans.position(from: origin, delta: delta)
    }

    func finish(_ delta: CGFloat, velocity: CGFloat, reduced: Bool) {
        guard let origin else { return }
        drag(delta, reduced: reduced)
        settle(spans.destination(from: origin, delta: delta, velocity: velocity), reduced: reduced)
    }

    func cancel(reduced: Bool) {
        if moving { settle(target, reduced: reduced) }
    }

    func toggle(reduced: Bool) { settle(expanded ? 1 : 2, reduced: reduced) }
    func toggleVisibility(reduced: Bool = true) { settle(visible ? 0 : 1, reduced: reduced) }

    private func stop() {
        link?.invalidate()
        link = nil
        origin = nil
    }

    private func settle(_ end: CGFloat, reduced: Bool) {
        stop()
        visible = end > 0
        expanded = end == 2
        if reduced || end == position {
            position = end
            mounted = visible
            moving = false
            return
        }
        mounted = true
        moving = true
        travel = TimerTravel(from: position, distance: 1)
        start = CACurrentMediaTime()
        let display = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link = display
        display.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ display: CADisplayLink) {
        guard display === link else { return }
        let t = max(0, (display.targetTimestamp - start) / 0.22)
        if t >= 1 { settle(target, reduced: true) }
        else { position = travel.sample(CGFloat(t), to: target, slope: 1.6 * (target - travel.from)) }
    }
}

struct CalendarWindow: ViewModifier {
    let pull: CalendarPull
    func body(content: Content) -> some View {
        let progress = pull.reveal
        let height = pull.heading + Design.weekdayHeight + Design.controlTarget + 18
        content.padding(.bottom, 18).fixedSize(horizontal: false, vertical: true)
            .opacity(Double(progress))
            .frame(height: progress < 1 ? height * progress : nil, alignment: .bottom)
            .clipped().contentShape(Rectangle())
            .allowsHitTesting(pull.visible && !pull.moving)
            .accessibilityHidden(!pull.visible || pull.moving)
            .disabled(!pull.visible || pull.moving)
    }
}

struct CalendarChevron: ViewModifier {
    let pull: CalendarPull
    func body(content: Content) -> some View {
        content.rotationEffect(.degrees(180 * Double(pull.reveal))).accessibilityHidden(true)
    }
}

struct DateDrag: ViewModifier {
    let pull: CalendarPull
    let swipe: (CGFloat) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @GestureState private var touching = false
    @State private var horizontal: Bool?
    @State private var claimed = false
    @State private var shift: CGFloat = 0

    private func reset() {
        if claimed { pull.cancel(reduced: reduced) }
        horizontal = nil
        claimed = false
        withAnimation(reduced ? nil : Design.arrivalMotion) { shift = 0 }
    }

    func body(content: Content) -> some View {
        content
            .offset(x: shift).opacity(1 - Double(abs(shift)) / 80)
            .highPriorityGesture(DragGesture(minimumDistance: 12, coordinateSpace: .global)
                .updating($touching) { _, active, _ in active = true }
                .onChanged { drag in
                    let delta = drag.translation
                    if horizontal == nil {
                        horizontal = abs(delta.width) > abs(delta.height)
                        if horizontal == false { claimed = pull.begin() }
                    }
                    if claimed { pull.drag(delta.height, reduced: reduced) }
                    else if horizontal == true && !reduced { shift = min(20, max(-20, delta.width / 3)) }
                }
                .onEnded { drag in
                    if claimed {
                        pull.finish(drag.translation.height, velocity: drag.velocity.height, reduced: reduced)
                        claimed = false
                    } else if horizontal == true,
                              CalendarTravel.commitsDay(drag.translation.width, velocity: drag.velocity.width) {
                        swipe(drag.translation.width)
                    }
                    reset()
                })
            .onChange(of: touching) { _, active in if !active { reset() } }
            .onDisappear { reset() }
    }
}
#endif
