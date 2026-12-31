import QuartzCore
import SwiftUI
#if os(macOS)
import AppKit
#endif

// A settle can be caught mid-flight. Keep the displayed fraction, rather than
// the destination of an implicit animation, as the next gesture's origin.
struct TimerTravel {
    let from: CGFloat
    let distance: CGFloat

    func fraction(up: CGFloat) -> CGFloat {
        min(1, max(0, from + up / max(1, distance)))
    }

    func opens(up: CGFloat, velocity: CGFloat, wasOpen: Bool) -> Bool {
        if abs(velocity) >= 650 { return velocity > 0 }
        let progress = fraction(up: up)
        if from > 0 && from < 1 {
            return progress + velocity * 0.14 / max(1, distance) >= 0.5
        }
        return wasOpen ? progress > 0.77 : progress >= 0.23
    }

    func sample(_ t: CGFloat, to end: CGFloat, slope: CGFloat) -> CGFloat {
        // Cubic Hermite with bounded initial velocity and zero end velocity.
        let delta = end - from
        guard delta != 0 else { return end }
        let tangent = min(3, max(0, slope / delta))
        return from + delta * (t * t * (3 - 2 * t) + tangent * t * (1 - t) * (1 - t))
    }
}

@MainActor @Observable
final class PlayerMotion: NSObject {
    private(set) var fraction: CGFloat = 0
    private(set) var moving = false
    #if os(macOS)
    // Keep displaying the origin through the event that requests travel.
    // `open` is the destination; it may change again before landing.
    private(set) var showingExpanded = false
    #endif
    @ObservationIgnored var compact = CGRect.zero
    @ObservationIgnored var compactID: String?
    @ObservationIgnored var canvas = CGRect.zero
    @ObservationIgnored var viewport = CGSize.zero
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var start: CFTimeInterval = 0
    @ObservationIgnored private var duration: CFTimeInterval = 0
    @ObservationIgnored private var slope: CGFloat = 0
    @ObservationIgnored private var end: CGFloat = 0
    @ObservationIgnored private var travel = TimerTravel(from: 0, distance: 1)
    @ObservationIgnored private(set) var tracking: String?
    @ObservationIgnored private var releasePending = false
    var acceptsControls: Bool { !moving && !releasePending }

    private var path: TimerTravel {
        TimerTravel(from: fraction, distance: max(1, compact.minY - canvas.minY))
    }

    func reset(open: Bool) {
        if moving {
            // Gesture completion and a button's touch-up may share a run-loop
            // turn, even when Reduce Motion skips the entire settle.
            releasePending = true
            DispatchQueue.main.async { [weak self] in self?.releasePending = false }
        }
        link?.invalidate()
        link = nil
        tracking = nil
        fraction = open ? 1 : 0
        #if os(macOS)
        showingExpanded = open
        #endif
        moving = false
    }

    func begin(_ id: String, reduced: Bool = false) {
        link?.invalidate()
        link = nil
        tracking = id
        travel = path
        #if os(macOS)
        moving = !reduced
        #else
        moving = true
        #endif
    }

    func drag(up: CGFloat) { fraction = travel.fraction(up: up) }

    func finish(up: CGFloat, velocity: CGFloat, open: Bool, reduced: Bool) -> Bool {
        let target = travel.opens(up: up, velocity: velocity, wasOpen: open)
        if !reduced { drag(up: up) }
        settle(open: target, velocity: velocity, reduced: reduced)
        return target
    }

    func settle(open: Bool, velocity: CGFloat = 0, reduced: Bool) {
        let target: CGFloat = open ? 1 : 0
        if reduced || compact.isEmpty || canvas.isEmpty || target == fraction {
            reset(open: open)
            return
        }
        if link != nil && end == target { return }
        link?.invalidate()
        tracking = nil
        moving = true
        travel = path
        end = target
        let speed = abs(velocity) / travel.distance
        #if os(macOS)
        duration = Double(max(0.12, (0.14 + 0.20 * abs(end - fraction)) / (1 + 0.15 * speed)))
        #if FOCUS_SMOKE_TEST
        if ClockRenderProbe.slowTravel { duration *= 5 }
        #endif
        #else
        duration = Double(max(0.12, (0.16 + 0.20 * abs(end - fraction)) / (1 + 0.15 * speed)))
        #endif
        slope = velocity * CGFloat(duration) / travel.distance
        start = CACurrentMediaTime()
        #if os(macOS)
        guard let screen = NSApp.mainWindow?.screen ?? NSScreen.main else { reset(open: open); return }
        let display = screen.displayLink(target: self, selector: #selector(tick(_:)))
        #else
        let display = CADisplayLink(target: self, selector: #selector(tick(_:)))
        #endif
        link = display
        display.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ display: CADisplayLink) {
        guard display === link else { return }
        let t = max(0, (display.targetTimestamp - start) / duration)
        if t >= 1 { reset(open: end == 1) }
        else { fraction = travel.sample(CGFloat(t), to: end, slope: slope) }
    }
}

// Attach to the common ancestor so a slider, button or scroll view never
// receives a second gesture when the moving surface replaces its endpoint.
struct PlayerGesture: ViewModifier {
    let motion: PlayerMotion
    let session: String?
    @Binding var open: Bool
    let atTop: Bool
    let enabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @GestureState private var touching = false
    @State private var decided = false

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { proxy in
                var rect = proxy.frame(in: .global)
                rect.origin.y -= proxy.safeAreaInsets.top
                rect.size.height += proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
                return rect
            } action: { rect in
                if motion.canvas.size != rect.size { motion.reset(open: open) }
                motion.canvas = rect
            }
            .simultaneousGesture(DragGesture(minimumDistance: 10, coordinateSpace: .global)
                .updating($touching) { _, value, _ in value = true }
                .onChanged { drag in
                    guard let session, enabled, phase == .active else { return }
                    let delta = drag.translation
                    if !decided {
                        decided = true
                        guard abs(delta.height) > abs(delta.width) else { return }
                        if !motion.moving {
                            guard open ? (atTop && delta.height > 0)
                                : (motion.compact.contains(drag.startLocation) && delta.height < 0) else { return }
                        }
                        motion.begin(session, reduced: reduced)
                    }
                    guard motion.tracking == session, !reduced else { return }
                    motion.drag(up: -delta.height)
                }
                .onEnded { drag in
                    decided = false
                    guard let session, motion.tracking == session, enabled, phase == .active else { return }
                    open = motion.finish(up: -drag.translation.height, velocity: -drag.velocity.height,
                                         open: open, reduced: reduced)
                }, including: session != nil && enabled ? .all : .subviews)
            .onChange(of: touching) { _, active in
                if !active {
                    decided = false
                    if motion.tracking != nil { motion.settle(open: open, reduced: reduced) }
                }
            }
            .onChange(of: open) { _, target in
                #if os(macOS) && FOCUS_SMOKE_TEST
                motion.settle(open: target, reduced: !enabled || (reduced && !ClockRenderProbe.slowTravel))
                #else
                motion.settle(open: target, reduced: reduced || !enabled)
                #endif
            }
            .onChange(of: session) { _, id in
                motion.reset(open: id != nil && open)
                if id == nil { motion.compactID = nil; motion.compact = .zero; motion.viewport = .zero }
            }
            .onChange(of: enabled) { _, active in if !active { motion.reset(open: open) } }
            .onChange(of: phase) { _, state in if state != .active { motion.reset(open: open) } }
            .onChange(of: reduced) { _, value in if value { motion.reset(open: open) } }
            .onDisappear { motion.reset(open: open) }
    }
}

enum PlayerPart: Hashable {
    case surface, title, phase, digits, progress, pause, finish, chevron, more, eye, sync, context, caption, note
    #if os(macOS)
    case pauseContents, finishContents
    #endif
}

struct PlayerMark: Hashable {
    let part: PlayerPart
    let full: Bool
}

struct PlayerBounds: PreferenceKey {
    static let defaultValue: [PlayerMark: Anchor<CGRect>] = [:]
    static func reduce(value: inout [PlayerMark: Anchor<CGRect>], nextValue: () -> [PlayerMark: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, next in next }
    }
}

extension View {
    func playerPart(_ part: PlayerPart, full: Bool) -> some View {
        // The compact surface wraps the measured controls. Writing a new
        // preference here would replace all of its children's anchors.
        transformAnchorPreference(key: PlayerBounds.self, value: .bounds) { bounds, anchor in
            bounds[PlayerMark(part: part, full: full)] = anchor
        }
    }
}

private struct LiveTimerKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var liveTimerFace: Bool {
        get { self[LiveTimerKey.self] }
        set { self[LiveTimerKey.self] = newValue }
    }
}

#if os(iOS)
// Keep the dock and heading in place as they fade. Observing the fraction
// here keeps the compact endpoint and scroll position stable.
struct PlayerDockFade: ViewModifier {
    let motion: PlayerMotion

    func body(content: Content) -> some View {
        content.opacity(motion.moving ? Double(max(0, 1 - motion.fraction * 3)) : 1)
            .allowsHitTesting(!motion.moving)
    }
}

struct PlayerOverlay: View {
    let store: Store
    let session: Session
    let task: Item?
    let motion: PlayerMotion
    let anchors: PlayerBounds.Value
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        GeometryReader { geometry in
            let flight = PlayerFlight(geometry: geometry, anchors: anchors, fraction: motion.fraction, reading: direction)
            MobilePlayer(store: store, session: session, task: task, viewport: motion.viewport, flight: flight)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .environment(\.layoutDirection, .leftToRight)
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}
#endif
