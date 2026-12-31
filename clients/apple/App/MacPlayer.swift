#if os(macOS)
import SwiftUI

extension Session {
    @MainActor func stripTitle(in store: Store) -> String {
        guard resting else { return title }
        if store.hideTime { return breakCaption(hideTime: true, next: store.breakPreview) ?? displayTitle }
        if intermediateBreak { return "Next: \(min(30, remainingFocus)) min focus" }
        return displayTitle
    }
}

// Leave only the sidebar open to the desktop. As the plan fades out,
// fill that same area so the expanding player always has a full canvas.
struct MacPlanCanvas: View {
    let motion: PlayerMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { window in
            HStack(spacing: 0) {
                Design.canvas(scheme).opacity(Double(min(1, motion.fraction * 2)))
                    .frame(width: DesktopLayout(width: window.size.width).sidebar)
                Design.canvas(scheme)
            }
        }.ignoresSafeArea()
    }
}

// Only the lightweight fades and the moving face read frame updates.
// The document stays mounted, preserving its native scroll and any draft.
struct MacPlanLayer: ViewModifier {
    let motion: PlayerMotion

    func body(content: Content) -> some View {
        let active = !motion.moving && !motion.showingExpanded
        content.opacity(Double(max(0, 1 - motion.fraction * 2)))
            .disabled(!active).allowsHitTesting(active).accessibilityHidden(!active)
            #if FOCUS_SMOKE_TEST
            .onChange(of: motion.fraction, initial: true) { _, value in ClockRenderProbe.travel = value }
            .onChange(of: motion.moving, initial: true) { _, value in ClockRenderProbe.moving = value }
            #endif
    }
}

struct MacFocusLayer: ViewModifier {
    let motion: PlayerMotion

    func body(content: Content) -> some View {
        // Reveal the window commands, note, caption and secondary actions
        // once the moving transport and progress bar have cleared them.
        content.opacity(Double(min(1, max(0, (motion.fraction - 0.82) / 0.18))))
    }
}

private extension View {
    func inPlayer(_ frame: CGRect) -> some View {
        self.frame(width: frame.width, height: frame.height).position(x: frame.midX, y: frame.midY)
    }
}

// Interpolate the measured frames, not the layout proposals. The strip can
// wrap at any width with large type, and focus can use a two-column layout.
@MainActor
private struct MacPlayerPath {
    let geometry: GeometryProxy
    let anchors: PlayerBounds.Value
    let p: CGFloat

    func frame(_ part: PlayerPart, full: Bool) -> CGRect? {
        if part == .surface && full { return CGRect(origin: .zero, size: geometry.size) }
        return anchors[PlayerMark(part: part, full: full)].map { geometry[$0] }
    }

    func move(_ part: PlayerPart, horizontal: CGFloat, vertical: CGFloat) -> CGRect? {
        guard let a = frame(part, full: false) else { return nil }
        guard let b = frame(part, full: true) else { return a }
        return CGRect(x: a.minX + (b.minX - a.minX) * horizontal,
                      y: a.minY + (b.minY - a.minY) * vertical,
                      width: a.width + (b.width - a.width) * horizontal,
                      height: a.height + (b.height - a.height) * vertical)
    }

    // The strip's readout is beside Pause; the expanded one is above it.
    // Separate vertically before consuming the adjacent column. Likewise,
    // leave space for the digits to grow below the title before centering.
    var lift: CGFloat { p * (2 - p) }
    var textLift: CGFloat { lift + p * (1 - p) * (1 - p) }
    var spread: CGFloat {
        let t = min(1, max(0, (p - 0.16) / 0.78))
        return t * t * (3 - 2 * t)
    }
    var readout: CGRect? { move(.digits, horizontal: spread, vertical: lift) }
    var rail: CGRect? { move(.progress, horizontal: spread, vertical: lift) }

    // If the expanded buttons stack, separate the circles before widening.
    var stackedActions: Bool {
        guard let pause = frame(.pause, full: true), let finish = frame(.finish, full: true) else { return false }
        return finish.minY >= pause.maxY
    }
    var buttonSpread: CGFloat { VerbReveal.widening(p, stacked: stackedActions) }

    func button(_ part: PlayerPart) -> CGRect? {
        move(part, horizontal: buttonSpread, vertical: stackedActions ? min(1, spread / 0.6) : spread)
    }

    func reveal(_ part: PlayerPart, width: CGFloat) -> VerbReveal {
        let required = frame(part == .pause ? .pauseContents : .finishContents, full: true)?.width
        return VerbReveal(p, width: width, required: required ?? .infinity,
                          expanded: frame(part, full: true)?.width ?? width, stacked: stackedActions)
    }
}

struct MacPlayerOverlay: View {
    @ObservedObject var store: Store
    let session: Session
    let motion: PlayerMotion
    let anchors: PlayerBounds.Value
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.layoutDirection) private var direction
    private var signal: Color { session.style.signal(scheme) }
    private var wide: Bool {
        motion.viewport.height < 400 && motion.viewport.width >= 540 && !typeSize.isAccessibilitySize
    }

    @ViewBuilder private func labels(_ path: MacPlayerPath) -> some View {
        let p = path.p
        if let phase = path.move(.phase, horizontal: path.spread, vertical: path.textLift) {
            ZStack {
                if session.pausedPreparation != nil {
                    let reveal = Double(min(1, max(0, (p - 0.38) / 0.24)))
                    DesktopPhaseLabel(session: session, showsTime: !store.hideTime)
                        .opacity(max(0, 1 - 2 * reveal))
                    Text(session.desktopPhase(hideTime: store.hideTime))
                        .opacity(max(0, 2 * reveal - 1))
                } else {
                    Text(session.desktopPhase(hideTime: store.hideTime))
                }
            }.fixedSize().font(typeSize.formFont(Design.detailLabel, size: Design.metadata))
                .foregroundStyle(signal).inPlayer(phase)
        }
        if let title = path.move(.title, horizontal: path.spread, vertical: path.textLift),
           let end = path.frame(.title, full: true) {
            let compact = session.stripTitle(in: store)
            let pointSize = typeSize.desktopPointSize(Design.taskTitle)
            let fullSize = typeSize.desktopPointSize(wide ? 21 : Design.timerTitle)
            let wrapped = end.height > fullSize * 1.6
            let change = wrapped || compact != session.displayTitle
            if change && p >= 0.45 {
                // Fix the final line breaks before scaling the whole title.
                Text(session.displayTitle).font(.custom("GoogleSans-Regular", fixedSize: fullSize))
                    .multilineTextAlignment(.center)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 5)
                    .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.88)
                    .frame(width: end.width, height: end.height)
                    .scaleEffect(min(1, title.width / max(1, end.width), title.height / max(1, end.height)))
                    .opacity(Double(min(1, (p - 0.45) * 6)))
                    .position(x: title.midX, y: title.midY)
            } else {
                let scale = path.spread
                Text(compact).font(.custom("GoogleSans-Regular", fixedSize: pointSize + (fullSize - pointSize) * scale))
                    .lineLimit(1).truncationMode(.tail)
                    .frame(width: title.width + 0.5)
                    .opacity(change ? Double(min(1, (0.45 - p) * 6)) : 1)
                    .position(x: title.midX, y: title.midY)
            }
        }
    }

    private func reading(_ path: MacPlayerPath, remaining: TimeInterval) -> some View {
        let s = path.spread
        let base = typeSize.desktopPointSize(PlayerSize.clockSize)
        return ZStack {
            if let digits = path.readout {
                Text(verbatim: TimerStyle.clockText(session.seconds(remaining)))
                    .font(.custom("GoogleSans-Regular", fixedSize: base + ((wide ? 54 : 100) - base) * s))
                    .tracking((wide ? -1 : -3) * s).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.3)
                    .foregroundStyle(signal.toward(Design.ink(scheme), by: path.p))
                    .inPlayer(digits)
            }
            if !session.countUp, let rail = path.rail {
                TimerProgress(session: session, remaining: remaining)
                    .environment(\.layoutDirection, direction).inPlayer(rail)
            }
        }
    }

    @ViewBuilder private func face(_ path: MacPlayerPath) -> some View {
        if let surface = path.move(.surface, horizontal: path.p, vertical: path.textLift) {
            let card = PlayerSurface(style: session.style, opening: path.p)
            // Shield the digits as the moving card's material fades.
            card.opacity(Double(max(0, 1 - 1.6 * path.p)))
                .background {
                    let shield = min(1, path.p * 22, max(0, (0.7 - path.p) * 5))
                    card.shape.fill(Design.canvas(scheme)).opacity(Double(shield))
                }
                .inPlayer(surface)
        }
        labels(path)
        if !store.hideTime {
            SessionTime(session: session, end: store.plan.clockEnd(session)) { reading(path, remaining: $0) }
        }
        ForEach([PlayerPart.pause, .finish], id: \.self) { part in
            if let frame = path.button(part) {
                let reveal = path.reveal(part, width: frame.width)
                TimerActionLabel(session: session, primary: part == .pause, opening: path.buttonSpread, reveal: reveal)
                    .environment(\.layoutDirection, direction).inPlayer(frame)
                    #if FOCUS_SMOKE_TEST
                    .onChange(of: reveal, initial: true) { _, value in ClockRenderProbe.verbs[part] = value }
                    #endif
            }
        }
        if let menu = path.frame(.more, full: false) {
            OverflowIcon().foregroundStyle(signal).opacity(Double(max(0, 1 - 5 * path.p)))
                .inPlayer(menu.offsetBy(dx: 0, dy: -80 * path.p))
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let path = MacPlayerPath(geometry: geometry, anchors: anchors, p: motion.fraction)
            if path.frame(.surface, full: false) != nil {
                ZStack {
                    face(path)
                }.frame(width: geometry.size.width, height: geometry.size.height)
                    .foregroundStyle(Design.ink(scheme))
                    .environment(\.layoutDirection, .leftToRight)
                    #if FOCUS_SMOKE_TEST
                    .onChange(of: [path.move(.phase, horizontal: path.spread, vertical: path.textLift),
                                   path.move(.title, horizontal: path.spread, vertical: path.textLift),
                                   path.readout, path.rail, path.button(.pause), path.button(.finish)],
                              initial: true) { _, frames in
                        ClockRenderProbe.flight = frames.compactMap { $0 }
                    }
                    #endif
            }
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
        .transaction { $0.animation = nil; $0.disablesAnimations = true }
    }
}
#endif
