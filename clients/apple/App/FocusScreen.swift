import SwiftUI

#if os(macOS)
struct FocusScreen: View {
    @ObservedObject var store: Store
    let session: Session
    let viewport: CGSize
    let step: NextStep?
    let detail: String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.liveTimerFace) private var live

    private var wide: Bool { viewport.height < 400 && viewport.width >= 540 && !typeSize.isAccessibilitySize }
    private var signal: Color { session.style.signal(scheme) }
    private var task: Item? { store.plan.tasks.first { session.isActive($0) } }
    private var phase: String { session.desktopPhase(hideTime: store.hideTime) }

    // Leave the ordinary centered player intact. When enlarged notes can
    // fill a page, use the existing stage footer for the same controls.
    static func pinnedTask(_ plan: Plan, session: Session, size: DynamicTypeSize) -> Item? {
        guard size.isAccessibilitySize, !session.resting else { return nil }
        return plan.tasks.first { session.isActive($0) && !$0.resumeNote.isEmpty }
    }

    private func clock(_ remaining: TimeInterval) -> some View {
        let seconds = session.seconds(remaining)
        let label = TimerStyle.clockText(seconds)
        #if FOCUS_SMOKE_TEST
            let _ = live ? ClockRenderProbe.window(label, expanded: true) : ()
        #endif
        return VStack(spacing: wide ? 4 : 12) {
            Text(verbatim: label)
                .font(.custom("GoogleSans-Regular", fixedSize: wide ? 54 : 100))
                .monospacedDigit().tracking(wide ? -1 : -3)
                .lineLimit(1).minimumScaleFactor(0.3)
                .contentTransition(.identity)
                .accessibilityLabel(session.timeDescription(seconds))
                .playerPart(.digits, full: true)
                #if FOCUS_SMOKE_TEST
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                    ClockRenderProbe.fullDigits = $0
                }
                #endif
            if !session.countUp {
                TimerProgress(session: session, remaining: remaining)
                    .frame(maxWidth: 300, minHeight: 3, maxHeight: 3)
                    .playerPart(.progress, full: true)
                    .padding(.horizontal, 30)
            }
        }
    }

    private var info: some View {
        VStack(spacing: wide ? 4 : 12) {
            Text(phase).font(typeSize.formFont(Design.detailLabel, size: Design.metadata))
                .foregroundStyle(signal)
                .contentTransition(.identity)
                .playerPart(.phase, full: true).opacity(live ? 1 : 0)
                #if FOCUS_SMOKE_TEST
                .onChange(of: phase, initial: true) { _, value in ClockRenderProbe.fullPhase = value }
                #endif
            Text(session.displayTitle)
                .font(.custom("GoogleSans-Regular", fixedSize: typeSize.desktopPointSize(wide ? 21 : Design.timerTitle)))
                .lineLimit(typeSize.isAccessibilitySize ? nil : 5).fixedSize(horizontal: false, vertical: true)
                .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.88)
                .playerPart(.title, full: true).opacity(live ? 1 : 0)
                #if FOCUS_SMOKE_TEST
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                    ClockRenderProbe.fullTitle = $0
                }
                #endif
            if session.resting {
                VStack(spacing: 4) {
                    Text(Design.breakHint)
                        .font(typeSize.formFont(Design.sectionHeading, size: Design.sectionTitle))
                        #if FOCUS_SMOKE_TEST
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                            ClockRenderProbe.fullBreakHint = $0
                        }
                        #endif
                    if let next = store.breakPreview {
                        Text("\(Design.nextUp) · \(next)")
                            .font(typeSize.formFont(Design.detailLabel, size: Design.metadata))
                    }
                }
                .foregroundStyle(Design.muted(scheme))
                .fixedSize(horizontal: false, vertical: true)
            } else {
                if let task, !task.resumeNote.isEmpty {
                    Button { store.timerSheet = .note(task, session) } label: {
                        Label(task.resumeNote, systemImage: "note.text")
                            .font(typeSize.formFont(.subheadline, size: Design.metadata))
                            .labelStyle(ControlLabelStyle())
                            .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                            .frame(minHeight: Design.desktopTarget).contentShape(Rectangle())
                    }.foregroundStyle(Design.muted(scheme)).help(Design.editResumeNote)
                        .accessibilityLabel(task.resumeNote).accessibilityHint(Design.editResumeNote)
                        #if FOCUS_SMOKE_TEST
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                            ClockRenderProbe.fullNote = $0
                        }
                        #endif
                }
                if let step {
                    step.fixedSize(horizontal: false, vertical: true)
                        #if FOCUS_SMOKE_TEST
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                            ClockRenderProbe.fullStep = $0
                        }
                        #endif
                }
            }
            if !store.hideTime {
                SessionTime(session: session, end: store.plan.clockEnd(session)) { clock($0) }
                    .transition(.identity).opacity(live ? 1 : 0)
                Text(detail).font(typeSize.formFont(.subheadline, size: Design.metadata))
                    .foregroundStyle(Design.muted(scheme)).transition(.identity)
                    #if FOCUS_SMOKE_TEST
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        ClockRenderProbe.fullDetail = $0
                    }
                    #endif
            }
        }.multilineTextAlignment(.center)
            .padding(.horizontal, Design.mobileGutter).padding(.vertical, wide ? 4 : 20)
            .frame(maxWidth: .infinity)
    }

    var body: some View {
        Group {
            if wide {
                HStack(spacing: 0) {
                    info
                    FocusActions(store: store, session: session, task: task, wide: true).frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    info
                    if Self.pinnedTask(store.plan, session: session, size: typeSize) == nil {
                        FocusActions(store: store, session: session, task: task)
                    }
                    Spacer(minLength: 0)
                }
            }
        }.frame(maxWidth: wide ? 840 : 570, minHeight: viewport.height)
            .buttonStyle(Press()).foregroundStyle(Design.ink(scheme))
            .animation(Design.timerPhaseMotion(reduced: reduced), value: phase)
            .animation(nil, value: store.hideTime)
    }
}

// Read the content's size category inside the stage, just as FocusScreen
// does, including when the window overrides the system text size.
struct PinnedFocusActions: View {
    @ObservedObject var store: Store
    let session: Session
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let task = FocusScreen.pinnedTask(store.plan, session: session, size: typeSize) {
            FocusActions(store: store, session: session, task: task, pinned: true)
        }
    }
}

private struct FocusActions: View {
    @ObservedObject var store: Store
    let session: Session
    let task: Item?
    var wide = false
    var pinned = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.liveTimerFace) private var live

    // Include both insets in AdaptiveRow's fit measurement. The whole
    // label moves to a separate row if the two padded controls cannot fit.
    private func secondary<Content: View>(_ name: String, @ViewBuilder label: () -> Content) -> some View {
        label().fixedSize()
            #if FOCUS_SMOKE_TEST
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                ClockRenderProbe.secondaryLabels[name] = $0
            }
            #endif
            .padding(.horizontal, Design.groupInset)
            .frame(maxWidth: .infinity, minHeight: Design.controlTarget, maxHeight: .infinity)
            .background { if pinned { MacBarMaterial().clipShape(Capsule()) } }
            #if FOCUS_SMOKE_TEST
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                ClockRenderProbe.secondaryTargets[name] = $0
            }
            #endif
    }

    var body: some View {
        VStack(spacing: 4) {
            TimerActions(session: session, size: .stacked, fullscreen: true,
                         toggle: { store.togglePause(session) }, finish: session.finishAction(store, task: task))
                .opacity(live ? 1 : 0)
            if !session.resting && !session.task.isEmpty {
                AdaptiveRow(spacing: 10, alignment: .center, measureFit: true) {
                    if let task {
                        Button { store.timerSheet = .note(task, session) } label: {
                            secondary(task.resumeNoteAction) {
                                Label(task.resumeNoteAction, systemImage: "note.text").labelStyle(ControlLabelStyle())
                            }
                        }
                    }
                    Button { store.stop(session) } label: {
                        secondary(Design.endSession) {
                            VStack(spacing: 2) {
                                HStack(spacing: 7) {
                                    TransportIcon(symbol: "stop", primary: false)
                                    Text(Design.endSession)
                                }
                                Text("Keep task open").font(typeSize.formFont(.caption, size: 12))
                            }
                        }
                    }.accessibilityLabel(session.stopLabel).help(session.stopLabel)
                }.foregroundStyle(Design.muted(scheme))
            }
        }.font(typeSize.formFont(Design.actionLabel, size: Design.actionLabelSize))
            .buttonStyle(Press()).frame(maxWidth: typeSize.isAccessibilitySize ? 472 : 400)
            #if FOCUS_SMOKE_TEST
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                ClockRenderProbe.fullActions = $0
            }
            #endif
            .padding(.horizontal, Design.mobileGutter).padding(.vertical, wide ? 4 : 16)
    }
}
#endif
