#if os(iOS)
import SwiftUI

// Let the two halves of a short title move onto separate baselines before
// centering them. Each word is drawn once, at least at its compact size.
private struct PlayerTitleRows: Layout {
    let compactWidth: CGFloat
    let offset: CGFloat
    let centered: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, line) in subviews.enumerated() {
            let side: CGFloat = index == 0 ? -1 : 1
            let inset = (compactWidth - line.sizeThatFits(.unspecified).width) / 2
            let x = bounds.midX + side * inset * (1 - centered)
            line.place(at: CGPoint(x: x, y: bounds.midY + side * offset), anchor: .center, proposal: .unspecified)
        }
    }
}

// Use the same balanced word break for the measured expanded layout and
// the moving lines. Leave unbreakable or longer text to native wrapping.
private struct PlayerTitlePair {
    let first: String
    let second: String

    init?(_ text: String, font: UIFont) {
        let words = text.components(separatedBy: " ")
        guard words.count > 1, !words.contains(""), !text.contains(where: \.isNewline) else { return nil }
        let widths = words.map { ($0 as NSString).size(withAttributes: [.font: font]).width }
        let space = (" " as NSString).size(withAttributes: [.font: font]).width
        let total = widths.reduce(0, +) + CGFloat(words.count - 1) * space
        var left: CGFloat = 0
        var best = CGFloat.infinity
        var split = 1
        for i in 1..<words.count {
            left += widths[i - 1]
            let difference = abs(total - 2 * left - space)
            if difference < best { split = i; best = difference }
            left += space
        }
        first = words[..<split].joined(separator: " ")
        second = words[split...].joined(separator: " ")
    }
}

private extension View {
    // Phase, caption and transport must describe the same session state on
    // every frame. Animate their layout and color outside the glyphs. Also
    // discard a hidden clock immediately, including its accessibility value.
    func playerContent() -> some View {
        contentTransition(.identity).transition(.identity).transaction {
            $0.animation = nil
            $0.disablesAnimations = true
        }
    }
}

private func playerRect(_ start: CGRect, _ end: CGRect, x: CGFloat, y: CGFloat) -> CGRect {
    CGRect(x: start.minX + (end.minX - start.minX) * x,
           y: start.minY + (end.minY - start.minY) * y,
           width: start.width + (end.width - start.width) * x,
           height: start.height + (end.height - start.height) * y)
}

// Measure the word once in the expanded button. Its first visible frame
// must fit beside a still-centered 20 pt symbol, including the rounded end.
private struct PlayerActionContents: Layout {
    let measured: CGSize?
    let reveal: CGFloat
    static let icon: CGFloat = 20
    static let gap: CGFloat = 7
    static let edge: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        if let measured { return measured }
        guard subviews.count > 1 else { return CGSize(width: Self.icon, height: Self.icon) }
        // The expanded button already has 10 pt padding on each side.
        let limit = proposal.width.map { max(1, $0 / 2 - Self.edge) }
        let word = subviews[1].sizeThatFits(.init(width: limit, height: nil))
        return CGSize(width: Self.icon + Self.gap + ceil(word.width), height: max(Self.icon, word.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let x = bounds.midX - (bounds.width - Self.icon) / 2 * reveal
        subviews[0].place(at: CGPoint(x: x, y: bounds.midY), anchor: .center, proposal: .unspecified)
        guard subviews.count > 1 else { return }
        let leading = x + Self.icon / 2 + Self.gap * reveal
        subviews[1].place(at: CGPoint(x: leading, y: bounds.midY), anchor: .leading,
                          proposal: .init(width: bounds.width - Self.icon - Self.gap, height: nil))
    }
}

// The compact buttons sit side by side. Before they grow into the space
// occupied by the readout (or by each other), give them separate rows.
// All coordinates depend only on the measured endpoints and current lift.
private struct PlayerActionPath {
    let pause: CGRect
    let finish: CGRect
    let readout: CGRect
    private let turn: CGFloat
    private let widened: CGFloat
    private let startsAboveActions: Bool
    private static func smooth(_ value: CGFloat) -> CGFloat {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }

    init(pause: CGRect, finish: CGRect, fullPause: CGRect, fullFinish: CGRect,
         readout: CGRect, fullReadout: CGRect, fraction p: CGFloat) {
        let stacked = fullFinish.minY >= fullPause.maxY
        let step = stacked ? pause.height + (fullFinish.minY - fullPause.maxY) : 0
        // At the turn the compact-sized buttons must fit below the readout.
        // In landscape the two columns already stay apart horizontally.
        let needed = max(0, readout.maxY + 6 + step - pause.minY)
        let room = fullPause.minY - fullReadout.maxY - 6
        let clear = room > 0 ? needed / (needed + room) : 0
        turn = max(stacked ? 0.4 : 0, clear)
        widened = turn + 0.75 * (1 - turn)
        let spread = Self.smooth((p - turn) / (widened - turn))

        // Once the widths start changing, the gap from Pause to Finish
        // equals the final stack spacing, even with wrapped button labels.
        let lift = stacked ? (min(1, p / turn) - p) * step : 0
        self.pause = playerRect(pause, fullPause, x: spread, y: p).offsetBy(dx: 0, dy: -lift)
        self.finish = playerRect(finish, fullFinish, x: spread, y: p)
        startsAboveActions = readout.maxY <= pause.minY
        let center = room <= 0 ? spread : startsAboveActions ? p : Self.smooth((p - turn) / (0.55 * (1 - turn)))
        self.readout = playerRect(readout, fullReadout, x: center, y: p)
    }

    func reveal(_ p: CGFloat, required: CGSize, expanded: CGSize) -> CGFloat {
        let start = Design.mobileTarget
        // Invert the width's smoothstep. The entire word starts on the
        // trailing side of the symbol and moves with it as opacity rises.
        let half = required.width - PlayerActionContents.icon / 2 - PlayerActionContents.gap + PlayerActionContents.edge
        let share = min(1, max(0, (2 * half - start) / max(1, expanded.width - start)))
        let fit = 0.5 - sin(asin(1 - 2 * share) / 3)
        let height = (required.height - (start - 8)) / max(1, expanded.height - (start - 8))
        let ready = max(height, turn + (widened - turn) * fit)
        return Self.smooth((p - ready) / max(0.001, min(0.12, 1 - ready)))
    }

    func clearance(_ rect: CGRect) -> CGFloat {
        min(1, max(0, (pause.minY - rect.maxY - 4) / 24))
    }

    // Long titles and clocks showing hours can fill the compact column. Let
    // them use the adjacent space as soon as they rise past the controls.
    func textFrame(_ rect: CGRect, rtl: Bool) -> CGRect {
        let center = readout.midX
        let room = rtl ? center - pause.maxX : pause.minX - center
        let available = max(0, 2 * (room - 4))
        let overflow = startsAboveActions ? 0 : max(0, rect.width - available) * (1 - clearance(rect))
        let width = rect.width - overflow
        return CGRect(x: center - width / 2, y: rect.minY, width: width, height: rect.height)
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

    fileprivate func actions(below last: PlayerPart) -> PlayerActionPath? {
        guard let pause = frame(.pause, full: false), let finish = frame(.finish, full: false),
              let fullPause = frame(.pause, full: true), let fullFinish = frame(.finish, full: true),
              let readout = frame(last, full: false), let fullReadout = frame(last, full: true) else { return nil }
        return PlayerActionPath(pause: pause, finish: finish, fullPause: fullPause, fullFinish: fullFinish,
                                readout: readout, fullReadout: fullReadout, fraction: fraction)
    }

    func interpolate(_ start: CGRect, _ end: CGRect) -> CGRect {
        playerRect(start, end, x: fraction, y: fraction)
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
        if let paused = session.pausedPreparation { return paused }
        if session.resting && !running { return "Break paused" }
        if session.preparing && running && store.hideTime { return "Starting soon" }
        if session.resting && !session.preparing { return "Resting" }
        return session.phase
    }
    private var wide: Bool {
        guard let viewport else { return false }
        return viewport.height < 400 && viewport.width >= 540 && !typeSize.isAccessibilitySize
    }
    private var short: Bool {
        guard let viewport else { return false }
        return typeSize.isAccessibilitySize && viewport.height <= 540
    }

    private var phaseLabel: some View {
        Text(phase).font(Design.actionLabel.weight(.medium))
            .lineLimit(session.pausedPreparation == nil ? 1 : 2).minimumScaleFactor(0.6)
            .multilineTextAlignment(.center)
            .contentTransition(.identity).foregroundStyle(signal)
            .animation(animate ? Design.phaseMotion : nil, value: phase)
    }

    private var fullTitleSize: CGFloat { wide ? largeTitle * 0.8 : largeTitle }
    private var fullTitleFont: UIFont {
        UIFont(name: "GoogleSans-Regular", size: fullTitleSize) ?? .systemFont(ofSize: fullTitleSize)
    }

    private func title(_ progress: CGFloat, text: String? = nil) -> some View {
        let size = smallTitle + (fullTitleSize - smallTitle) * progress
        return Text(verbatim: text ?? session.displayTitle)
            .font(.custom("GoogleSans-Regular", fixedSize: size)).foregroundStyle(ink)
            .multilineTextAlignment(.center)
    }

    private var expandedTitle: some View {
        ViewThatFits(in: .horizontal) {
            title(1).fixedSize()
            if let pair = PlayerTitlePair(session.displayTitle, font: fullTitleFont) {
                VStack(spacing: 0) {
                    title(1, text: pair.first)
                    title(1, text: pair.second)
                }.fixedSize().accessibilityElement(children: .ignore).accessibilityLabel(session.displayTitle)
            }
            title(1).timerTitleLines(wide ? 2 : 3, for: session)
        }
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
        }.playerContent()
            .foregroundStyle(signal.toward(ink, by: progress))
            .animation(animate ? Design.phaseMotion : nil, value: phase)
    }

    private var progressBar: some View {
        SessionTime(session: session, end: store.plan.clockEnd(session)) { remaining in
            TimerProgress(session: session, remaining: remaining)
        }
            .animation(animate ? Design.phaseMotion : nil, value: phase)
            .transition(.identity).accessibilityHidden(true).allowsHitTesting(false)
    }

    private func wrappedCaption(_ text: String) -> some View {
        Text(text.replacingOccurrences(of: " · ", with: "\n"))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var caption: some View {
        let detail = store.plan.phaseDetail(session)
        return ViewThatFits(in: .horizontal) {
            if !typeSize.isAccessibilitySize && !(session.keepOpen && !session.resting) {
                Text(detail).fixedSize()
            }
            if typeSize.isAccessibilitySize && !session.countUp {
                // The caption changes immediately, while the rail animates.
                // Measure both forms at the actual width so wrapping cannot
                // recenter the stack under a moving rail on start or resume.
                ZStack(alignment: .top) {
                    wrappedCaption(store.plan.phaseDetail(session, projecting: !running || session.preparing))
                        .hidden().accessibilityHidden(true).allowsHitTesting(false)
                    wrappedCaption(detail)
                }
            } else {
                wrappedCaption(detail)
            }
        }.font(.subheadline)
            // Reuse the whole column and the caption's natural height in
            // flight. Rounding an intrinsic width can cause an extra wrap.
            .frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore).accessibilityLabel(detail)
            .multilineTextAlignment(.center)
            .playerContent().foregroundStyle(muted)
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

    private func actionFace(primary: Bool, progress: CGFloat, path: PlayerActionPath? = nil) -> some View {
        let label = primary ? session.toggleLabel : session.finishLabel
        let contents: PlayerPart = primary ? .pauseContents : .finishContents
        let icon = TransportIcon(symbol: primary ? session.toggleSymbol : session.finishSymbol, primary: primary)
        let expanded = flight?.frame(primary ? .pause : .finish, full: true)
        let required = path == nil ? nil : flight?.frame(contents, full: true)
        let reveal: CGFloat
        if let path, let expanded, let required {
            reveal = path.reveal(progress, required: required.size, expanded: expanded.size)
        } else {
            reveal = progress == 1 ? 1 : 0
        }
        return PlayerActionContents(measured: required?.size, reveal: reveal) {
            icon.fixedSize()
            if required != nil || progress == 1 {
                Text(label).font(Design.actionLabel).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).opacity(Double(reveal))
            }
        }
        .playerPart(contents, full: progress == 1)
        // Keep the hidden word from widening the button before its time.
        .frame(width: required == nil ? nil : PlayerActionContents.icon,
               height: required == nil ? nil : PlayerActionContents.icon)
        .playerContent()
        .padding(.horizontal, 10 * progress).padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: Design.mobileTarget, maxHeight: .infinity)
        .transportCapsule(primary: primary, scheme: scheme, inset: 4 * (1 - progress))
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

    private var compactMenu: some View {
        TimerTools(store: store, session: session, edit: edit, add: add)
            .foregroundStyle(signal).playerPart(.more, full: false)
    }

    private var compact: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            HStack(spacing: 4) {
                Button { if interactive { expand?() } } label: {
                    HStack(spacing: 2) {
                        Image(systemName: "chevron.up").controlSymbol().foregroundStyle(signal)
                            .frame(width: 24, height: Design.mobileTarget).accessibilityHidden(true)
                            .playerPart(.chevron, full: false)
                        VStack(spacing: 2) {
                            phaseLabel.playerPart(.phase, full: false)
                            title(0).lineLimit(!stacked && typeSize >= .xxxLarge ? 2 : 1).playerPart(.title, full: false)
                            if !store.hideTime {
                                clock(0).playerPart(.digits, full: false)
                            }
                            if !stacked, !running, let task, !task.resumeNote.isEmpty {
                                note(task).playerPart(.note, full: false)
                            }
                            // Keep the entire strip with the readout, on the
                            // same side of the controls at both endpoints.
                            if !store.hideTime && !session.countUp {
                                progressBar.frame(height: 2).playerPart(.progress, full: false)
                            }
                        }.frame(maxWidth: .infinity)
                    }.frame(maxWidth: .infinity, minHeight: Design.mobileTarget, alignment: .leading)
                        .contentShape(Rectangle())
                }.buttonStyle(Press(scale: 1)).accessibilityHint(Design.expandTimer)
                if stacked { compactMenu }
            }
            HStack(spacing: stacked ? 24 : 4) {
                action(primary: true, full: false)
                action(primary: false, full: false)
                if !stacked { compactMenu }
            }
        }.padding(.horizontal, 4).padding(.vertical, 7)
    }

    private var information: some View {
        VStack(spacing: wide || short ? 6 : 14) {
            phaseLabel.playerPart(.phase, full: true)
            expandedTitle.playerPart(.title, full: true)
            if !store.hideTime {
                VStack(spacing: wide || short ? 6 : 16) {
                    clock(1).playerPart(.digits, full: true)
                    if !session.countUp {
                        progressBar.frame(maxWidth: 300, minHeight: 3, maxHeight: 3)
                            .playerPart(.progress, full: true).padding(.horizontal, 18)
                    }
                }.transition(.identity)
                caption.playerPart(.caption, full: true).transition(.identity)
            }
            context.playerPart(.context, full: true)
        }.padding(.horizontal, Design.mobileGutter).padding(.vertical, wide || short ? 8 : 18)
            .frame(maxWidth: .infinity)
    }

    private var actions: some View {
        let stacked = wide || typeSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            action(primary: true, full: true)
            action(primary: false, full: true)
        }.frame(maxWidth: 410).padding(.horizontal, Design.mobileGutter).padding(.vertical, short ? 10 : 16)
    }

    // Anchor positions are physical screen coordinates. Restore reading
    // direction inside each frame, including the leading edge of the bar.
    private func place(_ view: some View, in frame: CGRect, _ flight: PlayerFlight) -> some View {
        view.environment(\.layoutDirection, flight.reading)
            .frame(width: frame.width, height: frame.height)
            .clipped().position(x: frame.midX, y: frame.midY)
    }

    @ViewBuilder private func movingTitle(_ flight: PlayerFlight, path: PlayerActionPath?) -> some View {
        if let start = flight.frame(.title, full: false), let end = flight.frame(.title, full: true) {
            let rect = flight.interpolate(start, end)
            let frame = path?.textFrame(rect, rtl: flight.reading == .rightToLeft) ?? rect
            let compactFont = UIFont(name: "GoogleSans-Regular", size: smallTitle) ?? .systemFont(ofSize: smallTitle)
            let width = (session.displayTitle as NSString).size(withAttributes: [.font: compactFont]).width
            let fits = start.height < 1.5 * compactFont.lineHeight && width <= start.width + smallTitle * 0.12
            let lines = Int((end.height / fullTitleFont.lineHeight).rounded())
            if fits, lines == 2, let pair = PlayerTitlePair(session.displayTitle, font: fullTitleFont) {
                // Use the opening space above and below the title, but keep
                // both the phase and the clock at their measured positions.
                let above = frame.minY - (flight.rect(.phase)?.maxY ?? frame.minY)
                let below = (flight.rect(.digits)?.minY ?? frame.maxY) - frame.maxY
                let extra = max(0, min(above - 2, below - 2, (end.height - frame.height) / 4))
                let height = frame.height + 2 * extra
                let offset = max(0, min(height / 4, (height - start.height) / 2))
                let grow = min(1, max(0, (height - 2 * start.height) / max(1, end.height - 2 * start.height)))
                let t = min(1, grow * 4)
                PlayerTitleRows(compactWidth: max(width, start.width), offset: offset, centered: t * t * (3 - 2 * t)) {
                    title(grow, text: pair.first)
                    title(grow, text: pair.second)
                }
                .environment(\.layoutDirection, flight.reading)
                .frame(width: frame.width, height: height)
                .position(x: frame.midX, y: frame.midY)
            } else if fits, lines == 1 {
                let room = (frame.width / max(1, start.width) - 1) * smallTitle
                let growth = min(flight.fraction, max(0, room / max(1, fullTitleSize - smallTitle)))
                title(growth).fixedSize().position(x: frame.midX, y: frame.midY)
            } else {
                let scale = min(1, frame.width / max(1, end.width), frame.height / max(1, end.height))
                if scale * fullTitleSize >= smallTitle {
                    // Lay out whole lines at the measured width. Proposing a
                    // fractional line height makes Text ellipsize until arrival.
                    expandedTitle.environment(\.layoutDirection, flight.reading)
                        .frame(width: end.width, height: end.height)
                        .scaleEffect(scale).position(x: frame.midX, y: frame.midY)
                } else {
                    place(title(0).lineLimit(wide ? 2 : 3), in: frame, flight)
                }
            }
        }
    }

    @ViewBuilder private func movingTime(_ flight: PlayerFlight, path: PlayerActionPath?) -> some View {
        if !store.hideTime {
            if let rect = flight.rect(.digits) {
                let frame = path?.textFrame(rect, rtl: flight.reading == .rightToLeft) ?? rect
                place(clock(flight.fraction), in: frame, flight)
            }
            if !session.countUp, let rect = path?.readout ?? flight.rect(.progress) {
                place(progressBar, in: rect, flight)
            }
        }
    }

    @ViewBuilder private func moving(_ flight: PlayerFlight) -> some View {
        let p = flight.fraction
        let reveal = Double(min(1, max(0, (p - 0.55) / 0.45)))
        let last: PlayerPart = store.hideTime ? .title : session.countUp ? .digits : .progress
        let path = flight.actions(below: last)
        if let surface = flight.rect(.surface) {
            let backdrop = PlayerSurface(style: session.style, opening: p)
            ZStack {
                // The live compact material yields to an opaque moving surface.
                // The planner's scrim must never tint the readout.
                if p == 0 {
                    backdrop.frame(width: surface.width, height: surface.height)
                        .position(x: surface.midX, y: surface.midY)
                } else {
                    // Preserve a subtle boundary against the black planner.
                    let blend = scheme == .dark ? 1 - max(0, 1 - p * p).squareRoot() : p
                    session.style.field(scheme).toward(Design.canvas(scheme), by: blend)
                }
                movingTitle(flight, path: path)
                if let rect = flight.rect(.phase) {
                    place(phaseLabel, in: path?.textFrame(rect, rtl: flight.reading == .rightToLeft) ?? rect, flight)
                }
                movingTime(flight, path: path)
                if let rect = path?.pause ?? flight.rect(.pause) {
                    place(actionFace(primary: true, progress: p, path: path), in: rect, flight)
                }
                if let rect = path?.finish ?? flight.rect(.finish) {
                    place(actionFace(primary: false, progress: p, path: path), in: rect, flight)
                }
                if let rect = flight.rect(.chevron) {
                    place(Image(systemName: "chevron.up").controlSymbol()
                        .rotationEffect(.degrees(180 * Double(p))), in: rect, flight)
                }
                if let rect = flight.rect(.more) {
                    place(OverflowIcon(), in: rect, flight)
                }
                if let rect = flight.frame(.eye, full: true), let more = flight.frame(.more, full: false) {
                    place(Image(systemName: "eye").controlSymbol(),
                          in: flight.interpolate(more, rect), flight).opacity(reveal)
                }
                if let rect = flight.frame(.sync, full: true), let more = flight.frame(.more, full: false) {
                    place(Image(systemName: store.plan.syncSymbol).controlSymbol()
                        .foregroundStyle(Design.pauseSignal(scheme)), in: flight.interpolate(more, rect), flight)
                        .opacity(reveal)
                }
                if !store.hideTime, let rect = flight.below(.caption, following: last) {
                    place(caption, in: rect, flight)
                        .opacity(reveal * Double(wide ? 1 : path?.clearance(rect) ?? 1))
                }
                if let rect = flight.below(.context, following: last) {
                    place(context.foregroundStyle(ink), in: rect, flight)
                        .opacity(reveal * Double(wide ? 1 : path?.clearance(rect) ?? 1))
                }
                if let rect = flight.frame(.note, full: false), let task {
                    let end = flight.frame(.context, full: true) ?? rect
                    place(note(task), in: flight.interpolate(rect, end), flight).opacity(Double(max(0, 1 - p * 4)))
                }
            }
            .foregroundStyle(signal.toward(muted, by: p))
            .mask { backdrop.shape.frame(width: surface.width, height: surface.height)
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
