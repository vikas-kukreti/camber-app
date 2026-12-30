import SwiftUI

#if os(macOS)
struct FocusScreen: View {
    @ObservedObject var store: Store
    let session: Session
    let viewport: CGSize
    let step: NextStep?
    let detail: String
    let finish: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var wide: Bool { viewport.height < 400 && viewport.width >= 540 && !typeSize.isAccessibilitySize }
    private var signal: Color { session.style.signal(scheme) }
    private var task: Item? { store.plan.tasks.first { session.isActive($0) } }
    private var phase: String { session.desktopPhase(hideTime: store.hideTime) }

    private func clock(_ remaining: TimeInterval) -> some View {
        let seconds = session.seconds(remaining)
        let label = TimerStyle.clockText(seconds)
        #if FOCUS_SMOKE_TEST
            let _ = ClockRenderProbe.window(label, expanded: true)
        #endif
        return VStack(spacing: wide ? 4 : 12) {
            Text(verbatim: label)
                .font(.custom("GoogleSans-Regular", fixedSize: wide ? 54 : 100))
                .monospacedDigit().tracking(wide ? -1 : -3)
                .lineLimit(1).minimumScaleFactor(0.3)
                .contentTransition(.identity)
                .accessibilityLabel(session.timeDescription(seconds))
            if !session.countUp {
                TimerProgress(session: session, remaining: remaining)
                    .frame(maxWidth: 300, minHeight: 3, maxHeight: 3)
                    .padding(.horizontal, 30)
            }
        }
    }

    private var info: some View {
        VStack(spacing: wide ? 4 : 12) {
            Text(phase).font(typeSize.formFont(Design.detailLabel, size: Design.metadata))
                .foregroundStyle(signal)
                .contentTransition(.identity)
            Text(session.displayTitle)
                .font(.custom("GoogleSans-Regular", fixedSize: typeSize.desktopPointSize(wide ? 21 : Design.timerTitle)))
                .lineLimit(typeSize.isAccessibilitySize ? nil : 5).fixedSize(horizontal: false, vertical: true)
                .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.88)
                #if FOCUS_SMOKE_TEST
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                    ClockRenderProbe.fullTitle = $0
                }
                #endif
            if session.resting {
                if let next = store.breakPreview {
                    Text("\(Design.nextUp) · \(next)").font(.subheadline).foregroundStyle(Design.muted(scheme))
                }
            } else {
                if let task, !task.resumeNote.isEmpty {
                    Button { store.timerSheet = .note(task, session) } label: {
                        Label(task.resumeNote, systemImage: "note.text").lineLimit(2).font(.subheadline)
                            .labelStyle(ControlLabelStyle())
                    }.foregroundStyle(Design.muted(scheme)).help(Design.editResumeNote)
                }
                step
            }
            if !store.hideTime {
                SessionTime(session: session, end: store.plan.clockEnd(session)) { clock($0) }
                    .transition(.identity)
                Text(detail).font(typeSize.formFont(.subheadline, size: Design.metadata))
                    .foregroundStyle(Design.muted(scheme)).transition(.identity)
            }
        }.multilineTextAlignment(.center)
            .padding(.horizontal, Design.mobileGutter).padding(.vertical, wide ? 4 : 20)
            .frame(maxWidth: .infinity)
    }

    private var actions: some View {
        return VStack(spacing: 4) {
            TimerActions(session: session, size: .stacked, fullscreen: true,
                         toggle: { store.togglePause(session) }, finish: finish)
            if !session.resting && !session.task.isEmpty {
                AdaptiveRow(spacing: 10, alignment: .center, measureFit: true) {
                    if let task {
                        Button { store.timerSheet = .note(task, session) } label: {
                            Label(task.resumeNoteAction, systemImage: "note.text")
                                .labelStyle(ControlLabelStyle())
                                .frame(maxWidth: .infinity, minHeight: Design.controlTarget)
                        }
                    }
                    Button { store.stop(session) } label: {
                        VStack(spacing: 2) {
                            Text(Design.endSession)
                            Text("Keep task open").font(typeSize.formFont(.caption, size: 12))
                        }.frame(maxWidth: .infinity, minHeight: Design.controlTarget)
                    }.accessibilityLabel(session.stopLabel).help(session.stopLabel)
                }.foregroundStyle(Design.muted(scheme))
            }
        }.font(typeSize.formFont(Design.actionLabel, size: Design.actionLabelSize))
            .buttonStyle(Press()).frame(maxWidth: 400)
            #if FOCUS_SMOKE_TEST
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                ClockRenderProbe.fullActions = $0
            }
            #endif
            .padding(.horizontal, Design.mobileGutter).padding(.vertical, wide ? 4 : 16)
    }

    var body: some View {
        Group {
            if wide {
                HStack(spacing: 0) { info; actions.frame(maxWidth: .infinity) }
            } else {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    info
                    actions
                    Spacer(minLength: 0)
                }
            }
        }.frame(maxWidth: wide ? 840 : 570, minHeight: viewport.height)
            .buttonStyle(Press()).foregroundStyle(Design.ink(scheme))
            .animation(Design.timerPhaseMotion(reduced: reduced), value: phase)
            .animation(reduced ? nil : Design.phaseMotion, value: store.hideTime)
    }
}
#endif
