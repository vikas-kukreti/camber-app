#if os(iOS)
import QuartzCore
import SwiftUI

struct CalendarTravel {
    static func commitsPage(_ dx: CGFloat, velocity: CGFloat) -> Bool {
        let projected = dx + velocity * 0.1
        return abs(dx) >= 12 && dx * projected > 0 && abs(projected) > 26
    }
}

// Week is the lower bound. Catch a settling month at its displayed height;
// cancelling a gesture returns to the last committed size.
@MainActor @Observable
final class CalendarPull: NSObject {
    private(set) var expanded = false
    private(set) var moving = false
    private(set) var progress: CGFloat = 0
    private(set) var shift: CGFloat = 0
    @ObservationIgnored private var origin: TimerTravel?
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var start: CFTimeInterval = 0
    @ObservationIgnored private var travel = TimerTravel(from: 0, distance: 1)
    private var target: CGFloat { expanded ? 1 : 0 }

    func pageDrag(_ dx: CGFloat, reduced: Bool) {
        if !reduced { shift = max(-24, min(24, dx / 3)) }
    }

    func endPage(reduced: Bool) {
        withAnimation(reduced ? nil : Design.arrivalMotion) { shift = 0 }
    }

    func begin() -> Bool {
        guard origin == nil else { return false }
        stop()
        origin = TimerTravel(from: progress, distance: 5 * Design.controlTarget)
        moving = true
        return true
    }

    func drag(_ delta: CGFloat, reduced: Bool) {
        guard let origin, !reduced else { return }
        progress = origin.fraction(up: delta)
    }

    func finish(_ delta: CGFloat, velocity: CGFloat, reduced: Bool) {
        guard let origin else { return }
        drag(delta, reduced: reduced)
        let open = origin.opens(up: delta, velocity: velocity, wasOpen: expanded)
        settle(open, reduced: reduced)
    }

    func cancel(reduced: Bool) {
        if moving { settle(expanded, reduced: reduced) }
        endPage(reduced: reduced)
    }

    func toggle(reduced: Bool) { settle(!expanded, reduced: reduced) }

    private func stop() {
        link?.invalidate()
        link = nil
        origin = nil
    }

    private func settle(_ open: Bool, reduced: Bool) {
        stop()
        expanded = open
        if reduced || target == progress {
            progress = target
            moving = false
            return
        }
        moving = true
        travel = TimerTravel(from: progress, distance: 1)
        start = CACurrentMediaTime()
        let display = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link = display
        display.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ display: CADisplayLink) {
        guard display === link else { return }
        let t = max(0, (display.targetTimestamp - start) / 0.22)
        if t >= 1 { settle(expanded, reduced: true) }
        else { progress = travel.sample(CGFloat(t), to: target, slope: 1.6 * (target - travel.from)) }
    }
}
#endif
