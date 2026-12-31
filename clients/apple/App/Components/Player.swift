import SwiftUI

struct PauseBars: View {
    var body: some View {
        HStack(spacing: 5) {
            Capsule().frame(width: 2.3, height: 14)
            Capsule().frame(width: 2.3, height: 14)
        }
    }
}

// Identical action geometry and ink in the compact, moving and expanded player.
struct TransportIcon: View {
    let symbol: String
    let primary: Bool

    var body: some View {
        Group {
            if symbol == "pause.fill" {
                PauseBars()
            } else {
                Image(systemName: symbol).font(.system(size: primary ? 16 : 17)).controlSymbol()
            }
        }.frame(width: 20, height: 20).accessibilityHidden(true)
    }
}

extension View {
    func transportCapsule(primary: Bool, scheme: ColorScheme, inset: CGFloat = 0) -> some View {
        foregroundStyle(primary ? Design.canvas(scheme) : Design.ink(scheme))
            .background {
                Capsule().fill(primary ? Design.focusSignal(scheme) : Design.selection(scheme))
                    .padding(inset)
            }
    }
}

struct PlayerSurface: View {
    let style: TimerStyle
    var opening: CGFloat = 0
    @Environment(\.colorScheme) private var scheme

    var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Design.cardRadius * (1 - opening)) }

    var body: some View {
        Color.clear.planMaterial(style.field(scheme), in: shape, tint: 0.62)
    }
}

struct TimerProgress: View {
    let session: Session
    let remaining: TimeInterval
    @Environment(\.colorScheme) private var scheme
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        let signal = session.style.signal(scheme)
        let duration = max(1, Double(session.end - session.start) / 1000)
        let elapsed = session.preparing ? 0 : min(1, max(0, 1 - remaining / duration))
        Capsule().fill(signal.opacity(0.2))
            .overlay {
                Capsule().fill(signal)
                    .scaleEffect(x: CGFloat(elapsed), y: 1, anchor: direction == .rightToLeft ? .trailing : .leading)
            }
            .opacity(session.preparing ? 0 : 1).accessibilityHidden(true).allowsHitTesting(false)
    }
}

#if os(macOS)
// Keep the pause explicit without widening either compact column. Only
// use “in” when the frozen countdown immediately follows the phase.
struct DesktopPhaseLabel: View {
    let session: Session
    let showsTime: Bool

    var body: some View {
        let phase = session.desktopPhase(hideTime: !showsTime)
        HStack(alignment: .center, spacing: 4) {
            if session.pausedPreparation != nil {
                PauseBars()
                Text(showsTime ? (session.resting ? Design.breakIn : Design.focusIn)
                               : (session.resting ? "Break start" : "Focus start"))
            } else {
                Text(phase)
            }
        }.contentTransition(.identity)
            .accessibilityElement(children: .ignore).accessibilityLabel(phase)
    }
}

enum PlayerSize {
    case standard, compact, stacked

    var titleSize: CGFloat { self == .compact ? 16 : Design.taskTitle }

    init(width: CGFloat) {
        if width < Design.playerCompactWidth { self = .stacked }
        else if width < Design.playerWrapWidth { self = .compact }
        else { self = .standard }
    }
}

// A long task can truncate, but the readout and verbs must fit. Query their
// intrinsic widths before allocating spare space. One layout keeps keyboard
// focus and the same clock alive even if larger text forces an extra line.
struct PlayerRow: Layout {
    let size: PlayerSize
    private var gap: CGFloat { size == .compact ? 4 : Design.controlGap }

    private func frames(width: CGFloat, subviews: Subviews) -> (CGRect, CGRect) {
        let readout = subviews[0], actions = subviews[1]
        // A flexible button can accept a zero proposal even when its clock
        // overflows. Measure the reserved phase and digits independently.
        let minimum = subviews[2].sizeThatFits(.unspecified)
        let buttons = actions.sizeThatFits(.unspecified)
        let room = width - gap - buttons.width
        if size == .stacked || room < minimum.width {
            let proposal = ProposedViewSize(width: width, height: nil)
            let top = readout.sizeThatFits(proposal)
            let lower = actions.sizeThatFits(proposal)
            return (CGRect(origin: .zero, size: top),
                    CGRect(origin: CGPoint(x: (width - lower.width) / 2, y: top.height + 10), size: lower))
        }
        let leading = readout.sizeThatFits(.init(width: room, height: nil))
        let height = max(leading.height, buttons.height)
        return (CGRect(origin: CGPoint(x: 0, y: (height - leading.height) / 2), size: leading),
                CGRect(origin: CGPoint(x: room + gap, y: (height - buttons.height) / 2), size: buttons))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = min(proposal.width ?? Design.playerWrapWidth, Design.workspaceWidth)
        let (leading, trailing) = frames(width: width, subviews: subviews)
        return CGSize(width: width, height: max(leading.maxY, trailing.maxY))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (leading, trailing) = frames(width: bounds.width, subviews: subviews)
        for (view, frame) in zip(subviews, [leading, trailing]) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(frame.size))
        }
        subviews[2].place(at: bounds.origin, proposal: .unspecified)
    }
}

// Reserve the widest verb for each position. Every phase shares the same
// width, so updating the primary verb cannot move the adjacent button.
struct TimerActionLabel: View {
    let session: Session
    let primary: Bool
    let size: PlayerSize
    var opening: CGFloat? = nil
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let expanded = size == .stacked
        let title = primary ? session.toggleLabel : session.finishLabel
        let amount = opening ?? 0
        let spacing: CGFloat = expanded ? 7 : size == .compact ? 4 : 6
        let inset: CGFloat = expanded ? 12 : size == .compact ? 7 : 10
        let height = expanded ? Design.mobileTarget : Design.controlTarget
        HStack(spacing: spacing + (7 - spacing) * amount) {
            TransportIcon(symbol: primary ? session.toggleSymbol : session.finishSymbol, primary: primary)
            ZStack {
                if primary {
                    Text(Design.pauseTimer).hidden()
                    Text(Design.resumeTimer).hidden()
                } else {
                    Text(Design.finishTask).hidden()
                    Text(Design.skipBreak).hidden()
                    Text(Design.endSession).hidden()
                }
                Text(title)
            }.fixedSize()
        }
        .transaction { $0.animation = nil }
        .font(typeSize.formFont(Design.actionLabel, size: Design.actionLabelSize))
        .padding(.horizontal, inset + (12 - inset) * amount)
        .frame(maxWidth: .infinity, minHeight: height + (Design.mobileTarget - height) * amount)
        .transportCapsule(primary: primary, scheme: scheme)
        .accessibilityElement(children: .ignore).accessibilityLabel(title)
    }
}

struct TimerActions: View {
    let session: Session
    let size: PlayerSize
    var fullscreen = false
    let toggle: () -> Void
    let finish: () -> Void

    var body: some View {
        AdaptiveRow(spacing: fullscreen ? 10 : size == .compact ? 6 : Design.controlGap,
                    alignment: .center, measureFit: true) {
            Button(action: toggle) {
                TimerActionLabel(session: session, primary: true, size: size)
                    .playerPart(.pause, full: fullscreen)
                    #if FOCUS_SMOKE_TEST
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        if !fullscreen { ClockRenderProbe.pauseFrame = $0 }
                    }
                    #endif
            }
            Button(action: finish) {
                TimerActionLabel(session: session, primary: false, size: size)
                    .playerPart(.finish, full: fullscreen)
                    #if FOCUS_SMOKE_TEST
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        if !fullscreen { ClockRenderProbe.finishFrame = $0 }
                    }
                    #endif
            }.help(session.resting || session.task.isEmpty ? session.finishLabel : "Complete the task and end focus")
        }.buttonStyle(Press())
    }
}
#endif
