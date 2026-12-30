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
    let detail, finishLabel: String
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
                .accessibilityLabel(session.timeDescription(seconds))
            if !session.countUp && !session.preparing {
                let duration = max(1, Double(session.end - session.start) / 1000)
                Capsule().fill(Design.selection(scheme))
                    .overlay {
                        Capsule().fill(signal)
                            .scaleEffect(x: CGFloat(max(0, 1 - remaining / duration)), y: 1, anchor: .leading)
                    }
                    .frame(maxWidth: 300, minHeight: 3, maxHeight: 3)
                    .padding(.horizontal, 30).accessibilityHidden(true)
            }
        }
    }

    private var info: some View {
        VStack(spacing: wide ? 4 : 12) {
            Text(phase).font(.custom("GoogleSans-Regular", size: Design.metadata, relativeTo: .subheadline))
                .foregroundStyle(signal).padding(.horizontal, 14).padding(.vertical, 6)
                .background(session.style.field(scheme), in: Capsule())
                .animation(reduced ? nil : .timingCurve(0.32, 0.72, 0, 1, duration: 0.26), value: phase)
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
                    }.foregroundStyle(Design.muted(scheme)).help("Edit leave-off note")
                }
                step
            }
            if !store.hideTime {
                SessionTime(session: session, end: store.plan.clockEnd(session)) { clock($0) }
                Text(detail).font(.subheadline).foregroundStyle(Design.muted(scheme))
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
                    Label(running ? "Pause" : "Resume", systemImage: running ? "pause" : "play")
                        .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: Design.mobileTarget)
                        .foregroundStyle(Design.canvas(scheme)).background(Design.ink(scheme), in: Capsule())
                }
                Button(action: finish) {
                    Label(finishLabel, systemImage: session.resting ? "forward.end" : session.task.isEmpty ? "stop" : "checkmark")
                        .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: Design.mobileTarget)
                        .background(Design.selection(scheme), in: Capsule())
                }.help(session.resting || session.task.isEmpty ? finishLabel : "Complete the task and end focus")
            }
            if !session.resting && !session.task.isEmpty {
                layout {
                    if let task {
                        Button { store.timerSheet = .note(task, session) } label: {
                            Text(task.resumeNote.isEmpty ? "Add note" : "Edit note")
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
    }
}
#endif
