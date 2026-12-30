#if os(iOS)
import QuartzCore
import SwiftUI

// Each page owns a share of the viewport. A direct jump gives the skipped
// pages zero width. Retargeting can start from any mix already on screen.
struct TabFrame {
    private var shares: [CGFloat]

    init(_ page: Destination) {
        shares = Destination.allCases.map { $0 == page ? 1 : 0 }
    }

    subscript(_ page: Destination) -> CGFloat { shares[Destination.allCases.firstIndex(of: page)!] }

    func toward(_ page: Destination, by amount: CGFloat) -> Self {
        let t = min(1, max(0, amount))
        var result = Self(page)
        for i in shares.indices {
            result.shares[i] = shares[i] * (1 - t) + result.shares[i] * t
        }
        return result
    }

    // The title and the dock words hand off through zero at the midpoint.
    func opacity(_ page: Destination) -> Double {
        let x = max(0, 2 * self[page] - 1)
        return Double(x * (2 - x))
    }

    func leading(_ page: Destination) -> CGFloat {
        shares.prefix(Destination.allCases.firstIndex(of: page)!).reduce(0, +)
    }

    func offset(_ page: Destination) -> CGFloat {
        2 * leading(page) + self[page] - 1
    }

    // Interpolate the actual bounds of one capsule and all four hit targets.
    // Each endpoint reserves its measured label and divides the rest equally.
    func dock(width: CGFloat, selectedWidths: [CGFloat]) -> (tabs: [CGFloat], selection: CGRect) {
        var tabs = Array(repeating: CGFloat.zero, count: shares.count)
        var x: CGFloat = 0
        var w: CGFloat = 0
        let others = CGFloat(shares.count - 1)
        for i in shares.indices where shares[i] > 0 {
            let active = min(selectedWidths[i], width - others * Design.mobileTarget)
            let idle = (width - active) / others
            for j in tabs.indices { tabs[j] += shares[i] * (i == j ? active : idle) }
            x += shares[i] * CGFloat(i) * idle
            w += shares[i] * active
        }
        return (tabs, CGRect(x: x, y: 0, width: w, height: Design.mobileTarget))
    }
}

// Only the page offsets, titles and dock subscribe to display frames. Taps,
// swipes and reversals use one clock and never animate the task rows.
@MainActor @Observable
final class TabDrag: NSObject {
    private(set) var frame = TabFrame(.day)
    @ObservationIgnored private var origin = TabFrame(.day)
    @ObservationIgnored private var target = Destination.day
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var start: CFTimeInterval = 0
    @ObservationIgnored private var duration: CFTimeInterval = 0
    @ObservationIgnored private var tracking = false

    func begin() {
        link?.invalidate()
        link = nil
        origin = frame
        tracking = true
    }

    func drag(to page: Destination, fraction: CGFloat) {
        guard tracking else { return }
        let distance = 1 - origin[page]
        frame = distance > 0 ? origin.toward(page, by: fraction / distance) : origin
    }

    func settle(_ page: Destination, animated: Bool) {
        link?.invalidate()
        link = nil
        tracking = false
        let remaining = 1 - frame[page]
        guard animated, remaining > 0 else {
            frame = TabFrame(page)
            return
        }
        origin = frame
        target = page
        duration = Double(Design.tabMs) / 1000 * sqrt(Double(remaining))
        start = CACurrentMediaTime()
        let display = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link = display
        display.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ display: CADisplayLink) {
        guard display === link else { return }
        let t = CGFloat(max(0, (display.targetTimestamp - start) / duration))
        if t >= 1 { settle(target, animated: false) }
        else { frame = origin.toward(target, by: t * t * (3 - 2 * t)) }
    }
}

private struct PageSlice: Shape {
    let leading: CGFloat
    let share: CGFloat
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX + leading * rect.width, y: rect.minY,
                    width: share * rect.width, height: rect.height))
    }
}

struct TabOffset: ViewModifier {
    let drag: TabDrag
    let page: Destination
    let width: CGFloat
    let rtl: Bool

    func body(content: Content) -> some View {
        let frame = drag.frame
        let share = frame[page]
        let leading = frame.leading(page)
        return content.offset(x: (rtl ? -width : width) * frame.offset(page))
            .clipShape(PageSlice(leading: rtl ? 1 - leading - share : leading, share: share))
    }
}

struct TabHeading: ViewModifier {
    let drag: TabDrag
    let page: Destination
    let rtl: Bool

    func body(content: Content) -> some View {
        let frame = drag.frame
        return content.opacity(frame.opacity(page)).offset(x: (rtl ? -12 : 12) * frame.offset(page))
    }
}
#endif
