import SwiftUI

extension Item {
    var resumeNoteAction: String { resumeNote.isEmpty ? Design.addResumeNote : Design.editResumeNote }
}

extension Session {
    var toggleLabel: String { pause == nil ? Design.pauseTimer : Design.resumeTimer }
    var toggleSymbol: String { pause == nil ? "pause.fill" : "play.fill" }
    var finishLabel: String { resting ? Design.skipBreak : task.isEmpty ? Design.endSession : Design.finishTask }
    var finishSymbol: String { resting ? "forward.end" : task.isEmpty ? "stop" : "checkmark" }

    func actionIcon(primary: Bool) -> some View {
        Group {
            if primary && pause == nil {
                HStack(spacing: 5) {
                    Capsule().frame(width: 2.3, height: 14)
                    Capsule().frame(width: 2.3, height: 14)
                }
            } else {
                Image(systemName: primary ? toggleSymbol : finishSymbol)
                    .font(.system(size: primary ? 16 : 17)).controlSymbol()
            }
        }.frame(width: 20, height: 20).accessibilityHidden(true)
    }
}

#if os(macOS)
extension Session {
    static let breakPaused = "Break paused"
    static let startingSoon = "Starting soon"

    // Only a live clock can complete “Focus in …”. On a row the following
    // duration is the task estimate, even while the clock is visible below.
    var desktopRowPhase: String {
        if resting && pause != nil { return Self.breakPaused }
        if preparing && pause == nil { return Self.startingSoon }
        return phase
    }

    func desktopPhase(hideTime: Bool) -> String {
        preparing && pause == nil && !hideTime ? phase : desktopRowPhase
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
            .opacity(session.preparing ? 0 : 1).accessibilityHidden(true)
    }
}

// Measure each action against every verb it can display. The compact controls
// are trailing-aligned, so changing either width would move Pause.
struct TimerActionLabel: View {
    let session: Session
    let primary: Bool
    var expanded = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: expanded ? 7 : 6) {
            session.actionIcon(primary: primary)
            ZStack {
                if primary {
                    Text(Design.pauseTimer).hidden()
                    Text(Design.resumeTimer).hidden()
                } else {
                    Text(Design.finishTask).hidden()
                    Text(Design.skipBreak).hidden()
                    Text(Design.endSession).hidden()
                }
                Text(primary ? session.toggleLabel : session.finishLabel)
            }
        }
        .transaction { $0.animation = nil }
        .font(Design.actionLabel)
        .padding(.horizontal, expanded ? 12 : 10)
        .frame(maxWidth: expanded ? .infinity : nil, minHeight: expanded ? Design.mobileTarget : Design.controlTarget)
        .foregroundStyle(primary ? Design.canvas(scheme) : Design.ink(scheme))
        .background(primary ? Design.focusSignal(scheme) : Design.selection(scheme), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(primary ? session.toggleLabel : session.finishLabel)
    }
}
#endif

enum TimerSheet: Identifiable {
    case capture
    case note(Item, Session)

    var id: String {
        switch self {
        case .capture: return "capture"
        case .note(_, let session): return session.id
        }
    }
}

struct TimerAdd {
    let label: String
    let show: () -> Void
}

struct TimerTools: View {
    @ObservedObject var store: Store
    let session: Session
    var edit: (() -> Void)?
    #if os(iOS)
        var fullscreen = false
        @Environment(\.liveTimerFace) private var live
        @Environment(PlayerMotion.self) private var motion
    #endif
    var add: TimerAdd?

    private func perform(_ task: Item? = nil, action: () -> Void) {
        #if os(iOS)
            guard live, motion.acceptsControls, store.current(session, task: task) else { return }
        #else
            guard store.current(session, task: task) else { return }
        #endif
        action()
    }

    var body: some View {
        Menu {
            #if os(iOS)
                if let add, !fullscreen {
                    Button(add.label, systemImage: "plus") { perform(action: add.show) }
                        .keyboardShortcut(live ? KeyboardShortcut("n") : nil)
                }
            #else
                if let add {
                    Button(add.label, systemImage: "plus") { perform(action: add.show) }
                }
            #endif
            Button("Capture to Inbox", systemImage: "tray.and.arrow.down") {
                perform { store.timerSheet = .capture }
            }
                #if os(iOS)
                    .keyboardShortcut(fullscreen && live ? KeyboardShortcut("n") : nil)
                #endif
            Button(store.hideTime ? "Show time" : "Hide time", systemImage: store.hideTime ? "eye" : "eye.slash") {
                perform { store.hideTime.toggle() }
            }
            if !session.task.isEmpty, !session.resting,
               let task = store.plan.tasks.first(where: { $0.id == session.task && !$0.done }) {
                Divider()
                if let edit { Button(Design.editTask, systemImage: "pencil") { perform(task, action: edit) } }
                Button(task.resumeNoteAction, systemImage: "note.text") {
                    perform(task) { store.timerSheet = .note(task, session) }
                }
                Button(session.stopLabel, systemImage: "stop") { perform { store.stop(session) } }
            }
        } label: {
            OverflowIcon()
                .frame(width: Design.controlTarget, height: Design.controlTarget).contentShape(Rectangle())
        }
        #if os(macOS)
            .menuStyle(.button).buttonStyle(Press()).menuIndicator(.hidden)
            .frame(width: Design.desktopTarget, height: Design.desktopTarget)
        #else
            .buttonStyle(.plain).menuOrder(.fixed)
        #endif
            .accessibilityLabel("Timer options").help("Timer options")
    }
}

struct LeaveOffNote: View {
    @ObservedObject var store: Store
    let task: Item
    let session: Session
    @State var note: String
    @State private var saving = false
    @State private var error = ""
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    private var active: Bool { store.plan.session?.id == session.id }

    private func save(end: Bool) {
        guard !saving else { return }
        saving = true
        store.send("resumeNote", ["target": task.id, "version": task.version, "value": note], success: {
            if end && active { store.stop(session) }
            dismiss()
        }, failure: { message in
            saving = false
            error = message
        })
    }

    var body: some View {
        let header = HStack {
            Text(task.resumeNoteAction).font(Design.summaryHeading)
            Spacer()
            Button("Cancel") { dismiss() }.formAction().keyboardShortcut(.cancelAction)
        }
        let actions = HStack {
            if active { Button("Save & end session") { save(end: true) }.formAction() }
            Spacer()
            Button("Save") { save(end: false) }.formAction(primary: true)
                .keyboardShortcut(.return, modifiers: .command)
        }
        let field = TextEditor(text: $note).scrollContentBackground(.hidden).font(.body)
            .padding(8).background(Design.surface(scheme), in: RoundedRectangle(cornerRadius: Design.fieldRadius))
            .focused($typing).accessibilityLabel(Design.resumeNote)
        let title = Text(task.title).font(Design.actionLabel).lineLimit(2).foregroundStyle(Design.muted(scheme))
        Group {
            #if os(iOS)
                ScrollSheet(spacing: 12) {
                    header
                } footer: {
                    actions
                } content: {
                    VStack(alignment: .leading, spacing: 12) {
                        title
                        field.frame(minHeight: 136).contentMargins(.vertical, 0)
                        if !error.isEmpty { Text(error).foregroundStyle(Design.danger(scheme)) }
                    }
                }
            #else
                VStack(alignment: .leading, spacing: 12) {
                    header
                    title
                    field
                    if !error.isEmpty { Text(error).foregroundStyle(Design.danger(scheme)) }
                    actions
                }.padding(20)
            #endif
        }.background(Design.canvas(scheme)).onAppear { typing = true }
            .interactiveDismissDisabled(saving || note != task.resumeNote).disabled(saving)
            #if os(macOS)
                .frame(width: 440, height: 300)
            #else
                .presentationDetents([.medium, .large])
            #endif
    }
}

// Distraction capture always files the literal text in Inbox. It never
// interprets a phrase as a date or touches the current timer or plan draft.
struct InboxCapture: View {
    let store: Store
    let close: () -> Void
    @State private var text = ""
    @State private var saving = false
    @State private var error = ""
    @FocusState private var typing: Bool
    @Environment(\.colorScheme) private var scheme

    private var blank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private func save() {
        guard !blank && !saving else { return }
        saving = true
        store.save(Item(title: text), failure: { message in
            error = message
            saving = false
        }) {
            text = ""
            saving = false
            close()
            store.show(Store.Notice(message: "Saved to Inbox"))
        }
    }

    var body: some View {
        let header = HStack {
            Label("Capture to Inbox", systemImage: "tray.and.arrow.down").font(Design.sectionHeading)
                .labelStyle(ControlLabelStyle())
            Spacer()
            Button("Cancel", action: close).formAction().keyboardShortcut(.cancelAction)
        }
        let fields = VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("What’s on your mind?", text: $text).font(Design.taskHeading)
                    .textFieldStyle(.plain).focused($typing).submitLabel(.done).onSubmit(save)
                Button(action: save) {
                    Image(systemName: "arrow.up.circle.fill").font(.title2).controlSymbol().foregroundStyle(Design.focusSignal(scheme))
                        .frame(width: Design.controlTarget, height: Design.controlTarget)
                }.buttonStyle(Press()).disabled(blank).opacity(blank ? 0.45 : 1).accessibilityLabel(Design.addToInbox)
            }.padding(.leading, 14).background(Design.surface(scheme), in: RoundedRectangle(cornerRadius: Design.fieldRadius))
            if !error.isEmpty { Text(error).font(.callout).foregroundStyle(Design.danger(scheme)) }
        }
        Group {
            #if os(iOS)
                ScrollSheet(horizontal: 18, vertical: 18, spacing: 10) {
                    header
                } footer: { EmptyView() } content: {
                    fields
                }
            #else
                VStack(alignment: .leading, spacing: 10) {
                    header
                    fields
                }.padding(18)
            #endif
        }.tint(Design.focusSignal(scheme)).onAppear { typing = true }.disabled(saving)
            .interactiveDismissDisabled(saving || !blank)
            #if os(macOS)
                .frame(width: 440)
            #else
                .presentationDetents([.height(200), .medium])
            #endif
    }
}
