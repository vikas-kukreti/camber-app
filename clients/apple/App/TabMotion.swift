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

    // A drag starts from the two pages under the finger. Only a settled
    // viewport can introduce a neighbour in the direction of travel.
    func endpoint(forward: Bool) -> Destination? {
        let pages = Destination.allCases
        let first = shares.firstIndex { $0 > 0 }!
        let last = shares.lastIndex { $0 > 0 }!
        if first != last { return pages[forward ? last : first] }
        let index = first + (forward ? 1 : -1)
        return pages.indices.contains(index) ? pages[index] : nil
    }

    // Preserve the departing draft all the way to Progress, even when its
    // page is less than half visible. Between drafts only changing parts fade.
    var capture: (page: Destination, visibility: CGFloat)? {
        let visible = 1 - self[.progress]
        guard visible > 0,
              let page = Destination.allCases.filter({ $0 != .progress }).max(by: { self[$0] < self[$1] })
        else { return nil }
        return (page, visible)
    }

    func captureOpacity(matching: (Destination) -> Bool) -> Double {
        let visible = 1 - self[.progress]
        guard visible > 0 else { return 0 }
        let shared = Destination.allCases.reduce(CGFloat.zero) { sum, page in
            page != .progress && self[page] > 0 && matching(page) ? sum + self[page] : sum
        }
        let emphasis = min(1, max(0, 2 * shared / visible - 1))
        return Double(emphasis * (2 - emphasis))
    }

    // The capsule travels farther than either icon on a direct jump. Fade
    // the word as the nearer edge approaches the icon-and-word group. All
    // coordinates are logical, so the same distances apply in RTL.
    func captionOpacity(_ page: Destination, tab: CGRect, capsule: CGRect,
                        iconWidth: CGFloat, extra: CGFloat) -> Double {
        let start = tab.midX - (iconWidth + self[page] * extra) / 2
        let end = start + iconWidth + extra
        let clearance = min(start - capsule.minX, capsule.maxX - end, tab.maxX - end)
        let inset = min(10, max(4, (capsule.width - iconWidth - extra) / 2))
        return min(opacity(page), Double(max(0, clearance / inset)))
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

// Taps, swipes and reversals use one clock and never animate the task rows.
@MainActor @Observable
final class TabDrag: NSObject {
    private(set) var frame = TabFrame(.day)
    private(set) var intercepting = false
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

    // Signed distance from begin(), in pages, positive toward Progress.
    // Always resolve from the frozen origin, including after clamping at an
    // endpoint or crossing back through the gesture's starting position.
    func drag(by fraction: CGFloat) {
        guard tracking else { return }
        guard let page = origin.endpoint(forward: fraction > 0) else { frame = origin; return }
        drag(to: page, fraction: abs(fraction))
    }

    func landing(translation: CGFloat, velocity: CGFloat, width: CGFloat) -> Destination? {
        guard tracking, width > 0 else { return nil }
        let projected = (translation + velocity * 0.16) / width
        guard let page = origin.endpoint(forward: projected > 0) else { return nil }
        if origin[page] > 0 {
            return origin[page] + abs(projected) > 0.5 ? page : origin.endpoint(forward: projected <= 0)
        }
        guard abs(translation) > 20, translation * projected > 0, abs(projected) > 0.3 else { return nil }
        return page
    }

    func settle(_ page: Destination, animated: Bool) {
        link?.invalidate()
        link = nil
        tracking = false
        let remaining = 1 - frame[page]
        guard animated, remaining > 0 else {
            intercepting = false
            frame = TabFrame(page)
            return
        }
        intercepting = true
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

// During a tap animation the newly active scroll view may occupy only a
// sliver of the viewport. Catch a pan anywhere on the pair without enabling
// the outgoing page's buttons, keyboard shortcuts or calendar recognizer.
struct TabCatch: UIViewRepresentable {
    let swipe: (UIPanGestureRecognizer) -> Void

    final class Surface: UIView {
        var swipe: ((UIPanGestureRecognizer) -> Void)?

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: window)
            return abs(velocity.x) > 1.35 * abs(velocity.y)
        }

        @objc func handle(_ pan: UIPanGestureRecognizer) { swipe?(pan) }
    }

    func makeUIView(context: Context) -> Surface {
        let surface = Surface()
        let pan = UIPanGestureRecognizer(target: surface, action: #selector(Surface.handle(_:)))
        pan.maximumNumberOfTouches = 1
        surface.addGestureRecognizer(pan)
        return surface
    }

    func updateUIView(_ surface: Surface, context: Context) { surface.swipe = swipe }
}

// Keep the full measured row in layout, so the dock, scroll margins and
// empty-page layouts don't move. Only the visible row and frost recede.
struct TabCapture<Row: View>: View {
    let drag: TabDrag
    let destination: Destination
    @Binding var height: CGFloat
    @ViewBuilder let row: (Destination, TabFrame) -> Row

    var body: some View {
        let frame = drag.frame
        if let capture = frame.capture {
            let active = capture.page == destination && frame[destination] == 1
            row(capture.page, frame)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                // Slide the full-sized field behind the stationary dock.
                // Clipping after translation reveals exactly its page share.
                .offset(y: height * frame[.progress]).clipped()
                .opacity(Double(capture.visibility))
                .disabled(!active).allowsHitTesting(active).accessibilityHidden(!active)
        } else {
            Color.clear.frame(height: height).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

struct TabNoticeOffset: ViewModifier {
    let drag: TabDrag
    let height: CGFloat
    func body(content: Content) -> some View {
        content.offset(y: height * drag.frame[.progress])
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
    @Environment(\.progressClearance) private var progressClearance

    func body(content: Content) -> some View {
        let frame = drag.frame
        let share = frame[page]
        let leading = frame.leading(page)
        return Group {
            if page == .progress {
                content.contentMargins(.bottom, progressClearance, for: .scrollContent)
                    .contentMargins(.bottom, progressClearance, for: .scrollIndicators)
            } else { content }
        }.offset(x: (rtl ? -width : width) * frame.offset(page))
            .clipShape(PageSlice(leading: rtl ? 1 - leading - share : leading, share: share))
    }
}

struct TabHeading: ViewModifier {
    let drag: TabDrag
    let page: Destination
    let rtl: Bool

    func body(content: Content) -> some View {
        let frame = drag.frame
        if frame[page] > 0 {
            content.opacity(frame.opacity(page)).offset(x: (rtl ? -12 : 12) * frame.offset(page))
        } else {
            content.hidden()
        }
    }
}
#endif
