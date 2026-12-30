#if os(iOS)
import SwiftUI

// Reserve the scaled width of the final label alongside a single symbol.
private struct ActionLabelReveal: Layout {
    let fraction: CGFloat
    let finalWidth: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = finalWidth ?? proposal.width
        let size = subviews[0].sizeThatFits(.init(width: width, height: nil))
        return CGSize(width: min(proposal.width ?? .infinity, size.width * fraction), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center,
                          proposal: .init(width: finalWidth ?? bounds.width, height: nil))
    }
}

private extension View {
    // Only the surrounding stacks interpolate. A removed time readout must
    // leave the render and accessibility trees on the same update.
    func privateReading() -> some View {
        transition(.identity).transaction {
            $0.animation = nil
            $0.disablesAnimations = true
        }
    }
}

@MainActor
struct PlayerFlight {
    let geometry: GeometryProxy
    let anchors: PlayerBounds.Value
    let fraction: CGFloat
    let reading: LayoutDirection

    func frame(_ part: PlayerPart, full: Bool) -> CGRect? {
        if full && part == .surface { return CGRect(origin: .zero, size: geometry.size) }
        return anchors[PlayerMark(part: part, full: full)].map { geometry[$0] }
    }

    func rect(_ part: PlayerPart) -> CGRect? {
        guard let start = frame(part, full: false), let end = frame(part, full: true) else { return nil }
        return interpolate(start, end)
    }

    func interpolate(_ start: CGRect, _ end: CGRect) -> CGRect {
        return CGRect(x: start.minX + (end.minX - start.minX) * fraction,
                      y: start.minY + (end.minY - start.minY) * fraction,
                      width: start.width + (end.width - start.width) * fraction,
                      height: start.height + (end.height - start.height) * fraction)
    }

    // Keep the full layout's spacing between the rail, caption and context
    // while the latter two become visible, including a wrapped caption.
    func below(_ part: PlayerPart, following anchor: PlayerPart) -> CGRect? {
        guard let end = frame(part, full: true), let base = frame(anchor, full: true),
              let current = rect(anchor) else { return nil }
        return end.offsetBy(dx: 0, dy: current.maxY - base.maxY)
    }
}

// The same typography, progress and action faces are used at rest and in
// flight. Only the resting views contain accessible, actionable controls.
struct MobilePlayer: View {
    @ObservedObject var store: Store
    let session: Session
    let task: Item?
    var viewport: CGSize?
    var flight: PlayerFlight?
    var expand: (() -> Void)?
    var edit: (() -> Void)?
    var add: TimerAdd?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.liveTimerFace) private var live
    @Environment(PlayerMotion.self) private var motion
    @ScaledMetric(relativeTo: .subheadline) private var smallTitle = Design.metadata
    @ScaledMetric(relativeTo: .title) private var largeTitle = Design.timerTitle
    private var signal: Color { session.style.signal(scheme) }
    private var ink: Color { Design.ink(scheme) }
    private var muted: Color { Design.muted(scheme) }
    private var running: Bool { session.pause == nil }
    private var animate: Bool { !reduced && (live || motion.moving) }
    private var interactive: Bool { live && flight == nil && motion.acceptsControls && store.current(session) }
    private var phase: String {
        if session.resting && !running { return "Break paused" }
        if session.preparing && running && store.hideTime { return "Starting soon" }
        if session.resting && !session.preparing { return "Resting" }
        return session.phase
    }
    private var wide: Bool {
        guard let viewport else { return false }
        return viewport.height < 400 && viewport.width >= 540 && !typeSize.isAccessibilitySize
    }

    private var phaseLabel: some View {
        Text(phase).font(Design.actionLabel.weight(.medium)).foregroundStyle(signal)
            .lineLimit(1).minimumScaleFactor(0.6)
            .contentTransition(animate && !store.hideTime ? .interpolate : .identity)
            .animation(animate ? Design.phaseMotion : nil, value: phase)
    }

    private func title(_ progress: CGFloat) -> some View {
        let size = smallTitle + ((wide ? largeTitle * 0.8 : largeTitle) - smallTitle) * progress
        return Text(session.displayTitle)
            .font(.custom("GoogleSans-Regular", fixedSize: size)).foregroundStyle(ink)
            .multilineTextAlignment(.center)
    }

    private func digits(_ remaining: TimeInterval, progress: CGFloat) -> some View {
        let seconds = session.seconds(remaining)
        let size = Design.mobileClock + ((wide ? 64 : 104) - Design.mobileClock) * progress
        return Text(verbatim: TimerStyle.clockText(seconds))
            .font(.custom("GoogleSans-Regular", fixedSize: size)).monospacedDigit()
            .tracking(-2.6 * progress).lineLimit(1).minimumScaleFactor(0.28)
            .accessibilityLabel(session.timeDescription(seconds))
    }

    // Anchor the whole readout outside the clock. Pausing and switching the
    // live timeline between layouts must never remove a measurement.
    private func clock(_ progress: CGFloat) -> some View {
        SessionTime(session: session, end: store.plan.clockEnd(session)) { remaining in
            digits(remaining, progress: progress)
        }.privateReading()
            .foregroundStyle(signal.toward(ink, by: progress))
            .animation(animate ? Design.phaseMotion : nil, value: phase)
    }

    private var progressBar: some View {
        let duration = max(1, Double(session.end - session.start) / 1000)
        return Capsule().fill(signal.opacity(0.2))
            .overlay {
                SessionTime(session: session, end: store.plan.clockEnd(session)) { remaining in
                    let elapsed = session.preparing ? 0 : min(1, max(0, 1 - remaining / duration))
                    Capsule().fill(signal)
                        .scaleEffect(x: CGFloat(elapsed), y: 1, anchor: .leading)
                }
            }
            .opacity(session.preparing ? 0 : 1)
            .animation(animate ? Design.phaseMotion : nil, value: phase)
            .transition(.identity).accessibilityHidden(true).allowsHitTesting(false)
    }

    private var caption: some View {
        Text(store.plan.phaseDetail(session)).font(.subheadline).foregroundStyle(muted)
            .multilineTextAlignment(.center)
            .contentTransition(animate ? .interpolate : .identity)
            .animation(animate ? Design.phaseMotion : nil, value: phase)
    }

    private func note(_ task: Item) -> some View {
        Label(task.resumeNote, systemImage: "note.text")
            .labelStyle(ControlLabelStyle())
            .font(.subheadline).lineLimit(1).foregroundStyle(muted)
            .accessibilityLabel("\(Design.resumeNote): \(task.resumeNote)")
    }

    @ViewBuilder private var context: some View {
        VStack(spacing: 4) {
            if session.resting {
                if let next = session.breakCaption(hideTime: true, next: store.breakPreview) {
                    Text(next).font(Design.sectionHeading).foregroundStyle(muted)
                }
            } else if let task {
                if let step = task.subtasks.first(where: { !$0.done }) {
                    NextStep(title: step.title) {
                        guard interactive else { return }
                        store.act("step", task, session: session)
                    }
                }
                if !task.resumeNote.isEmpty {
                    Button {
                        guard interactive, store.current(session, task: task) else { return }
                        store.timerSheet = .note(task, session)
                    } label: {
                        Label(task.resumeNote, systemImage: "note.text").lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                            .labelStyle(ControlLabelStyle())
                            .font(.subheadline).foregroundStyle(muted).frame(minHeight: Design.controlTarget)
                    }.accessibilityHint(Design.editResumeNote)
                }
            }
        }.multilineTextAlignment(.center).buttonStyle(Press())
    }

    private func actionFace(primary: Bool, progress: CGFloat) -> some View {
        let label = primary ? session.toggleLabel : session.finishLabel
        let reveal = min(1, max(0, (progress - 0.4) / 0.4))
        let icon = session.actionIcon(primary: primary)
        let width = flight?.frame(primary ? .pause : .finish, full: true).map { max(1, $0.width - 47) }
        return HStack(spacing: 7 * reveal) {
            icon.fixedSize()
            if reveal > 0 {
                ActionLabelReveal(fraction: reveal, finalWidth: width) {
                    Text(label).font(Design.actionLabel).multilineTextAlignment(.center)
                        .scaleEffect(reveal)
                        .contentTransition(animate ? .interpolate : .identity)
                }.opacity(Double(max(0, (reveal - 0.3) / 0.7)))
            }
        }
        .foregroundStyle(primary ? Design.canvas(scheme) : ink)
        .padding(.horizontal, 10 * progress)
        .frame(maxWidth: .infinity, minHeight: Design.mobileTarget, maxHeight: .infinity)
        .background {
            Capsule()
                .fill(primary ? Design.focusSignal(scheme) : Design.selection(scheme))
                .padding(.vertical, 4 * (1 - progress))
                .padding(.horizontal, 4 * (1 - progress))
        }
        .contentShape(Rectangle())
        .animation(animate ? Design.phaseMotion : nil, value: label)
    }

    private func action(primary: Bool, full: Bool) -> some View {
        // Capture the rendered version: never retarget a press after a sync.
        let displayed = task
        let label = primary ? session.toggleLabel : session.finishLabel
        return Button {
            guard interactive else { return }
            if primary { store.togglePause(session) }
            else if session.resting || session.task.isEmpty { store.stop(session) }
            else if let displayed { store.act("finish", displayed, session: session) }
        } label: {
            actionFace(primary: primary, progress: full ? 1 : 0)
                .frame(width: full ? nil : Design.mobileTarget, height: full ? nil : Design.mobileTarget)
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(Press()).accessibilityLabel(label)
        .playerPart(primary ? .pause : .finish, full: full)
    }

    private var compact: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            Button { if interactive { expand?() } } label: {
                HStack(spacing: 2) {
                    Image(systemName: "chevron.up").controlSymbol().foregroundStyle(signal)
                        .frame(width: 24, height: Design.mobileTarget).accessibilityHidden(true)
                        .playerPart(.chevron, full: false)
                    VStack(alignment: .leading, spacing: 2) {
                        phaseLabel.playerPart(.phase, full: false)
                        title(0).lineLimit(!stacked && typeSize >= .xxxLarge ? 2 : 1).playerPart(.title, full: false)
                        if !store.hideTime {
                            clock(0).playerPart(.digits, full: false)
                        }
                        if !stacked, !running, let task, !task.resumeNote.isEmpty {
                            note(task).playerPart(.note, full: false)
                        }
                    }
                }.frame(maxWidth: .infinity, minHeight: Design.mobileTarget, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(Press(scale: 1)).accessibilityHint(Design.expandTimer)
            HStack(spacing: stacked ? 24 : 4) {
                action(primary: true, full: false)
                action(primary: false, full: false)
                TimerTools(store: store, session: session, edit: edit, add: add)
                    .foregroundStyle(signal).playerPart(.more, full: false)
            }
        }.padding(.horizontal, 4).padding(.vertical, 7)
            .overlay(alignment: .bottom) {
                if !store.hideTime && !session.countUp {
                    progressBar.frame(height: 2).playerPart(.progress, full: false)
                        .padding(.horizontal, 18).padding(.bottom, 3)
                }
            }
    }

    private var information: some View {
        VStack(spacing: wide ? 6 : 14) {
            phaseLabel.playerPart(.phase, full: true)
            title(1).timerTitleLines(wide ? 2 : 3, for: session).playerPart(.title, full: true)
            if !store.hideTime {
                VStack(spacing: wide ? 6 : 16) {
                    clock(1).playerPart(.digits, full: true)
                    if !session.countUp {
                        progressBar.frame(maxWidth: 300, minHeight: 3, maxHeight: 3)
                            .playerPart(.progress, full: true).padding(.horizontal, 18)
                    }
                }.transition(.identity)
                caption.playerPart(.caption, full: true).transition(.identity)
            }
            context.playerPart(.context, full: true)
        }.padding(.horizontal, Design.mobileGutter).padding(.vertical, wide ? 8 : 18)
            .frame(maxWidth: .infinity)
    }

    private var actions: some View {
        let stacked = wide || typeSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            action(primary: true, full: true)
            action(primary: false, full: true)
        }.frame(maxWidth: 410).padding(.horizontal, Design.mobileGutter).padding(.vertical, 16)
    }

    // Anchor positions are physical screen coordinates. Restore reading
    // direction inside each frame, including the leading edge of the bar.
    private func place(_ view: some View, in frame: CGRect, _ flight: PlayerFlight) -> some View {
        view.environment(\.layoutDirection, flight.reading)
            .frame(width: frame.width, height: frame.height)
            .clipped().position(x: frame.midX, y: frame.midY)
    }

    @ViewBuilder private func movingTime(_ flight: PlayerFlight) -> some View {
        if !store.hideTime {
            if let rect = flight.rect(.digits) {
                place(clock(flight.fraction), in: rect, flight)
            }
            if !session.countUp, let rect = flight.rect(.progress) {
                place(progressBar, in: rect, flight)
            }
        }
    }

    @ViewBuilder private func moving(_ flight: PlayerFlight) -> some View {
        let p = flight.fraction
        let reveal = Double(min(1, max(0, (p - 0.55) / 0.45)))
        let last: PlayerPart = store.hideTime ? .title : session.countUp ? .digits : .progress
        if let surface = flight.rect(.surface) {
            let shape = RoundedRectangle(cornerRadius: Design.cardRadius * (1 - p))
            ZStack {
                Color.clear.planMaterial(session.style.field(scheme), in: shape, tint: 0.62)
                    .frame(width: surface.width, height: surface.height)
                    .position(x: surface.midX, y: surface.midY)
                Design.canvas(scheme).opacity(Double(p))
                if let rect = flight.rect(.title) {
                    place(title(p).lineLimit(wide ? 2 : 3), in: rect, flight)
                }
                if let rect = flight.rect(.phase) {
                    place(phaseLabel, in: rect, flight)
                }
                movingTime(flight)
                if let rect = flight.rect(.pause) {
                    place(actionFace(primary: true, progress: p), in: rect, flight)
                }
                if let rect = flight.rect(.finish) {
                    place(actionFace(primary: false, progress: p), in: rect, flight)
                }
                if let rect = flight.rect(.chevron) {
                    place(Image(systemName: "chevron.up").controlSymbol()
                        .rotationEffect(.degrees(180 * Double(p))), in: rect, flight)
                }
                if let rect = flight.rect(.more) {
                    place(OverflowIcon(), in: rect, flight)
                }
                if let rect = flight.frame(.eye, full: true), let more = flight.frame(.more, full: false) {
                    place(Image(systemName: store.hideTime ? "eye" : "eye.slash").controlSymbol(),
                          in: flight.interpolate(more, rect), flight).opacity(reveal)
                }
                if let rect = flight.frame(.sync, full: true), let more = flight.frame(.more, full: false) {
                    place(Image(systemName: store.plan.syncSymbol).controlSymbol()
                        .foregroundStyle(Design.pauseSignal(scheme)), in: flight.interpolate(more, rect), flight)
                        .opacity(reveal)
                }
                if !store.hideTime, let rect = flight.below(.caption, following: last) {
                    place(caption, in: rect, flight).opacity(reveal)
                }
                if let rect = flight.below(.context, following: last) {
                    place(context.foregroundStyle(ink), in: rect, flight).opacity(reveal)
                }
                if let rect = flight.frame(.note, full: false), let task {
                    let end = flight.frame(.context, full: true) ?? rect
                    place(note(task), in: flight.interpolate(rect, end), flight).opacity(Double(max(0, 1 - p * 4)))
                }
            }
            .foregroundStyle(signal.toward(muted, by: p))
            .mask { shape.frame(width: surface.width, height: surface.height)
                    .position(x: surface.midX, y: surface.midY) }
            .allowsHitTesting(false).accessibilityHidden(true)
            .transaction { $0.animation = nil }
        }
    }

    @ViewBuilder private var restingLayout: some View {
        if let viewport {
            Group {
                if wide {
                    HStack(spacing: 0) { information; actions.frame(maxWidth: 280) }
                } else {
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        information
                        Spacer(minLength: 0)
                        actions
                    }
                }
            }.frame(maxWidth: wide ? 840 : 570, minHeight: viewport.height)
                .foregroundStyle(ink)
        } else {
            compact
        }
    }

    var body: some View {
        if let flight {
            moving(flight)
        } else {
            restingLayout
                .animation(animate ? .smooth(duration: 0.24) : nil, value: store.hideTime)
                .animation(animate ? Design.phaseMotion : nil, value: phase)
                .animation(animate ? Design.arrivalMotion : nil, value: task?.version)
        }
    }
}
#endif
