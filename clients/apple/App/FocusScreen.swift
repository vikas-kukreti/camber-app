import SwiftUI

#if os(macOS)
private struct FocusPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !reduced ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.84 : 1)
            .animation(reduced ? nil : .timingCurve(0.32, 0.72, 0, 1, duration: 0.13), value: configuration.isPressed)
            #if os(macOS)
                .modifier(MacHover())
            #endif
    }
}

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
    private var phase: String {
        if store.hideTime && session.preparing && session.pause == nil { return "Starting soon" }
        return session.phase
    }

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
                let duration = max(1, Double(session.end - session.start) / 1000)
                let elapsed = session.preparing ? 0 : min(1, max(0, 1 - remaining / duration))
                Capsule().fill(Design.selection(scheme))
                    .overlay {
                        Capsule().fill(signal)
                            .scaleEffect(x: CGFloat(elapsed), y: 1, anchor: .leading)
                    }
                    .frame(maxWidth: 300, minHeight: 3, maxHeight: 3)
                    .opacity(session.preparing ? 0 : 1)
                    .padding(.horizontal, 30).accessibilityHidden(true)
            }
        }
    }

    private var info: some View {
        VStack(spacing: wide ? 4 : 12) {
            Text(phase).font(.custom("GoogleSans-Regular", size: Design.metadata, relativeTo: .subheadline))
                .foregroundStyle(signal).padding(.horizontal, 14).padding(.vertical, 6)
                .background(session.style.field(scheme), in: Capsule())
                .contentTransition(.identity)
            Text(session.displayTitle)
                .font(.custom("GoogleSans-Regular", size: wide ? 21 : Design.timerTitle, relativeTo: .title))
                #if os(iOS)
                    .timerTitleLines(wide ? 1 : 3, for: session)
                #else
                    .lineLimit(5).minimumScaleFactor(0.88)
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
                Text(detail).font(.subheadline).foregroundStyle(Design.muted(scheme)).transition(.identity)
            }
        }.multilineTextAlignment(.center)
            .padding(.horizontal, Design.mobileGutter).padding(.vertical, wide ? 4 : 20)
            .frame(maxWidth: .infinity)
    }

    private var actions: some View {
        let running = session.pause == nil
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return VStack(spacing: 4) {
            layout {
                Button {
                    store.send(running ? "pause" : "resume", ["target": session.id])
                } label: {
                    TimerActionLabel(session: session, primary: true, expanded: true)
                }
                Button(action: finish) {
                    TimerActionLabel(session: session, primary: false, expanded: true)
                }.help(session.resting || session.task.isEmpty ? session.finishLabel : "Complete the task and end focus")
            }
            if !session.resting && !session.task.isEmpty {
                layout {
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
                            Text("Keep task open").font(.caption)
                        }.frame(maxWidth: .infinity, minHeight: Design.controlTarget)
                    }.accessibilityLabel(session.stopLabel).help(session.stopLabel)
                }.foregroundStyle(Design.muted(scheme))
            }
        }.font(Design.actionLabel).buttonStyle(FocusPress()).frame(maxWidth: 400)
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
                    #if os(iOS)
                        Spacer(minLength: 0)
                    #endif
                    actions
                    #if os(macOS)
                        Spacer(minLength: 0)
                    #endif
                }
            }
        }.frame(maxWidth: wide ? 840 : 570, minHeight: viewport.height)
            .buttonStyle(Press()).foregroundStyle(Design.ink(scheme))
            .animation(reduced ? nil : Design.phaseMotion, value: phase)
            .animation(reduced ? nil : Design.phaseMotion, value: store.hideTime)
    }
}
#endif
