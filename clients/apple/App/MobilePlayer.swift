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
        return CGRect(x: start.minX + (end.minX - start.minX) * fraction,
                      y: start.minY + (end.minY - start.minY) * fraction,
                      width: start.width + (end.width - start.width) * fraction,
                      height: start.height + (end.height - start.height) * fraction)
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
    private var timed: Bool { !store.hideTime && !session.countUp && !session.preparing }
    private var animate: Bool { live && !reduced && flight == nil }
    private var interactive: Bool { live && flight == nil && motion.acceptsControls && store.current(session) }
    private var phase: String {
        if session.resting && !running { return "Break paused" }
        if session.preparing && running && store.hideTime { return "Starting soon" }
        if session.resting && !session.preparing { return "Resting" }
        return session.phase
    }
    private var finishLabel: String {
        session.resting ? Design.skipBreak : session.task.isEmpty ? Design.endSession : Design.finishTask
    }
    private var wide: Bool {
        guard let viewport else { return false }
        return viewport.height < 400 && viewport.width >= 540 && !typeSize.isAccessibilitySize
    }

    private var phaseLabel: some View {
        Text(phase).font(Design.actionLabel.weight(.medium)).foregroundStyle(signal)
            .contentTransition(animate ? .interpolate : .identity)
    }

    private func blend(_ color: Color, fraction: CGFloat) -> Color {
        if fraction == 0 { return signal }
        if fraction == 1 { return color }
        let a = signal.resolve(in: EnvironmentValues())
        let b = color.resolve(in: EnvironmentValues())
        func channel(_ from: Float, _ to: Float) -> Double { Double(from + (to - from) * Float(fraction)) }
        return Color(red: channel(a.red, b.red), green: channel(a.green, b.green), blue: channel(a.blue, b.blue))
    }

    private func title(_ progress: CGFloat) -> some View {
        let size = smallTitle + ((wide ? largeTitle * 0.8 : largeTitle) - smallTitle) * progress
        return Text(session.displayTitle)
            .font(.custom("GoogleSans-Regular", fixedSize: size)).foregroundStyle(ink)
            .multilineTextAlignment(progress < 0.5 ? .leading : .center)
    }

    private func digits(_ remaining: TimeInterval, progress: CGFloat) -> some View {
        let seconds = session.seconds(remaining)
        let size = Design.mobileClock + ((wide ? 64 : 104) - Design.mobileClock) * progress
        return Text(verbatim: TimerStyle.clockText(seconds))
            .font(.custom("GoogleSans-Regular", fixedSize: size)).monospacedDigit()
            .tracking(-2.6 * progress).lineLimit(1).minimumScaleFactor(0.28)
            .foregroundStyle(blend(ink, fraction: progress))
            .accessibilityLabel(session.timeDescription(seconds))
    }

    private func progressBar(_ remaining: TimeInterval) -> some View {
        let duration = max(1, Double(session.end - session.start) / 1000)
        return Capsule().fill(signal.opacity(0.16))
            .overlay {
                Capsule().fill(signal)
                    .scaleEffect(x: CGFloat(min(1, max(0, 1 - remaining / duration))), y: 1, anchor: .leading)
            }.accessibilityHidden(true)
    }

    private var caption: some View {
        Text(store.plan.phaseDetail(session)).font(.subheadline).foregroundStyle(muted)
            .multilineTextAlignment(.center)
    }

    private func note(_ task: Item) -> some View {
        Label(task.resumeNote, systemImage: "arrow.turn.down.right")
            .font(.subheadline).lineLimit(1).foregroundStyle(muted)
            .accessibilityLabel("Leave-off note: \(task.resumeNote)")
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
                            .font(.subheadline).foregroundStyle(muted).frame(minHeight: Design.controlTarget)
                    }.accessibilityHint("Edit leave-off note")
                }
            }
        }.multilineTextAlignment(.center).buttonStyle(Press())
    }

    private func actionFace(primary: Bool, progress: CGFloat) -> some View {
        let symbol = primary ? (running ? "pause.fill" : "play.fill")
            : session.resting ? "forward.end" : session.task.isEmpty ? "stop" : "checkmark.circle"
        let label = primary ? (running ? "Pause" : "Resume") : finishLabel
        let reveal = min(1, max(0, (progress - 0.4) / 0.4))
        let icon = Image(systemName: symbol).font(.system(size: primary ? 16 : 17, weight: .medium))
            .contentTransition(animate ? .symbolEffect(.replace) : .identity)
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
            RoundedRectangle(cornerRadius: Design.fieldRadius + 12 * progress)
                .fill(primary ? ink : Design.selection(scheme))
                .padding(.vertical, 4 * (1 - progress))
                .padding(.horizontal, (primary ? 1 : 4) * (1 - progress))
        }
        .contentShape(Rectangle())
    }

    private func action(primary: Bool, full: Bool) -> some View {
        // Capture the rendered version: never retarget a press after a sync.
        let displayed = task
        let label = primary ? (running ? "Pause" : "Resume") : finishLabel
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
        let information = stacked ? AnyLayout(HStackLayout(spacing: 8))
                                  : AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
        return layout {
            Button { if interactive { expand?() } } label: {
                HStack(spacing: 2) {
                    Image(systemName: "chevron.up").controlSymbol().foregroundStyle(signal)
                        .frame(width: 24, height: Design.mobileTarget).accessibilityHidden(true)
                        .playerPart(.chevron, full: false)
                    information {
                        if store.hideTime {
                            phaseLabel.lineLimit(1).playerPart(.phase, full: false)
                        }
                        title(0).lineLimit(!stacked && typeSize >= .xxxLarge ? 2 : 1).playerPart(.title, full: false)
                        if !store.hideTime {
                            SessionTime(session: session, end: store.plan.clockEnd(session)) { remaining in
                                digits(remaining, progress: 0).playerPart(.digits, full: false)
                            }.layoutPriority(stacked ? 1 : 0).privateReading()
                        }
                        if !stacked, !running, let task, !task.resumeNote.isEmpty {
                            note(task).playerPart(.note, full: false)
                        }
                    }
                }.frame(maxWidth: .infinity, minHeight: Design.mobileTarget, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(Press(scale: 1)).accessibilityHint(Design.expandTimer)
                .accessibilityValue(store.hideTime ? "" : phase)
            HStack(spacing: stacked ? 24 : 4) {
                action(primary: true, full: false)
                action(primary: false, full: false)
                TimerTools(store: store, session: session, edit: edit, add: add)
                    .foregroundStyle(signal).playerPart(.more, full: false)
            }
        }.padding(.horizontal, 4).padding(.vertical, 7)
            .overlay(alignment: .bottom) {
                if timed {
                    SessionTime(session: session, end: store.plan.clockEnd(session)) { remaining in
                        progressBar(remaining).frame(height: 2).playerPart(.progress, full: false)
                    }.privateReading().padding(.horizontal, 18).padding(.bottom, 3).allowsHitTesting(false)
                }
            }
    }

    private var information: some View {
        VStack(spacing: wide ? 6 : 14) {
            phaseLabel.playerPart(.phase, full: true)
            title(1).timerTitleLines(wide ? 2 : 3, for: session).playerPart(.title, full: true)
            if !store.hideTime {
                SessionTime(session: session, end: store.plan.clockEnd(session)) { remaining in
                    VStack(spacing: wide ? 6 : 16) {
                        digits(remaining, progress: 1).playerPart(.digits, full: true)
                        if timed {
                            progressBar(remaining).frame(maxWidth: 300, minHeight: 3, maxHeight: 3)
                                .playerPart(.progress, full: true).padding(.horizontal, 18)
                        }
                    }
                }.privateReading()
                caption.playerPart(.caption, full: true).privateReading()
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
            SessionTime(session: session, end: store.plan.clockEnd(session)) { remaining in
                ZStack {
                    if let rect = flight.rect(.digits) {
                        place(digits(remaining, progress: flight.fraction), in: rect, flight)
                    }
                    if timed, let rect = flight.rect(.progress) {
                        place(progressBar(remaining), in: rect, flight)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder private func moving(_ flight: PlayerFlight) -> some View {
        let p = flight.fraction
        let reveal = Double(min(1, max(0, (p - 0.55) / 0.45)))
        if let surface = flight.rect(.surface) {
            let shape = RoundedRectangle(cornerRadius: Design.cardRadius * (1 - p))
            ZStack {
                Design.canvas(scheme)
                session.style.field(scheme).opacity(Double(1 - p))
                if let rect = flight.rect(.title) {
                    place(title(p).lineLimit(3), in: rect, flight)
                }
                if let rect = flight.rect(.phase) {
                    place(phaseLabel, in: rect, flight)
                } else if let rect = flight.frame(.phase, full: true) {
                    place(phaseLabel, in: rect, flight).opacity(reveal)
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
                    place(Image(systemName: "ellipsis").font(.title3), in: rect, flight)
                }
                if let rect = flight.frame(.eye, full: true) {
                    place(Image(systemName: store.hideTime ? "eye" : "eye.slash").controlSymbol(),
                          in: rect, flight).opacity(reveal)
                }
                if !store.hideTime, let rect = flight.frame(.caption, full: true) {
                    place(caption, in: rect, flight).opacity(reveal)
                }
                if let rect = flight.frame(.context, full: true) {
                    place(context, in: rect.offsetBy(dx: 0, dy: 12 * CGFloat(1 - reveal)), flight)
                        .opacity(reveal).disabled(true)
                }
                if let rect = flight.frame(.note, full: false), let task {
                    place(note(task), in: rect, flight).opacity(Double(max(0, 1 - p * 4)))
                }
            }
            .foregroundStyle(blend(muted, fraction: p))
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
