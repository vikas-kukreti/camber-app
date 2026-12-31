import SwiftUI

extension Item {
    var resumeNoteAction: String { resumeNote.isEmpty ? Design.addResumeNote : Design.editResumeNote }
}

extension Session {
    var toggleLabel: String { pause == nil ? Design.pauseTimer : Design.resumeTimer }
    var toggleSymbol: String { pause == nil ? "pause.fill" : "play.fill" }
    var finishLabel: String { resting ? Design.skipBreak : task.isEmpty ? Design.endSession : Design.finishTask }
    var finishSymbol: String { resting ? "forward.end" : task.isEmpty ? "stop" : "checkmark" }

    var pausedPreparation: String? {
        guard preparing, pause != nil else { return nil }
        return resting ? "Paused before break" : "Paused before focus"
    }
}

#if os(macOS)
extension Session {
    static let breakPaused = "Break paused"
    static let startingFocus = "Starting focus"
    static let startingBreak = "Starting break"

    // Only a live clock can complete “Focus in …”. On a row the following
    // duration is the task estimate, even while the clock is visible below.
    var desktopRowPhase: String {
        if let pausedPreparation { return pausedPreparation }
        if resting && pause != nil { return Self.breakPaused }
        if preparing { return resting ? Self.startingBreak : Self.startingFocus }
        return phase
    }

    func desktopPhase(hideTime: Bool) -> String {
        preparing && pause == nil && !hideTime ? phase : desktopRowPhase
    }

    // Capture the displayed version. An update between rendering the
    // control and activating it must never retarget the action.
    func finishAction(_ store: Store, task item: Item?) -> () -> Void {
        if resting || task.isEmpty { return { store.stop(self) } }
        return {
            if let item { store.act("finish", item, session: self) }
        }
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
    var fullscreen = false
    #if os(iOS)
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
            if !fullscreen {
                Button(Design.immersiveMode, systemImage: "eye") {
                    perform { store.immersive.present(store, session: session) }
                }
            }
            Button(store.hideTime ? "Show time" : "Hide time", systemImage: store.hideTime ? "clock" : "clock.badge.xmark") {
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
            OverflowIcon().controlTarget()
        }.controlMenu()
            #if os(macOS)
            .frame(width: Design.desktopTarget, height: Design.desktopTarget)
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
    #if os(iOS)
    @State private var viewportHeight: CGFloat = 0
    @State private var captionHeight: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    #endif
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
        let heading = Text(task.resumeNoteAction).font(Design.summaryHeading).accessibilityAddTraits(.isHeader)
        let cancel = Button("Cancel") { dismiss() }.formAction().keyboardShortcut(.cancelAction)
        let header = HStack { heading; Spacer(); cancel }
        let saveAndEnd = Button("Save & end session") { save(end: true) }.formAction()
        let saveOnly = Button("Save") { save(end: false) }.formAction(primary: true)
            .keyboardShortcut(.return, modifiers: .command)
        let actions = HStack {
            if active { saveAndEnd }
            Spacer(minLength: Design.controlGap)
            saveOnly.fixedSize()
        }
        let field = TextEditor(text: $note).scrollContentBackground(.hidden).font(.body)
            .padding(8).fieldSurface(scheme)
            .focused($typing).accessibilityLabel(Design.resumeNote)
        let title = Text(task.title).font(Design.actionLabel).lineLimit(2).foregroundStyle(Design.muted(scheme))
        Group {
            #if os(iOS)
                GeometryReader { safe in
                    let inlineHeading = typeSize.isAccessibilitySize && safe.size.height < 6 * Design.mobileTarget
                    let available = viewportHeight - captionHeight - 12
                    let editorHeight = max(min(96, max(80, viewportHeight)), available)
                    ScrollViewReader { reader in
                        ScrollSheet(spacing: 12) {
                            if inlineHeading { HStack { Spacer(); cancel } }
                            else { header }
                        } footer: {
                            ViewThatFits(in: .horizontal) {
                                actions
                                VStack(alignment: .trailing, spacing: 4) {
                                    if active { saveAndEnd }
                                    saveOnly
                                }.frame(maxWidth: .infinity, alignment: .trailing)
                            }
                        } content: {
                            VStack(alignment: .leading, spacing: 12) {
                                VStack(alignment: .leading, spacing: 6) {
                                    if inlineHeading { heading }
                                    title
                                    if !error.isEmpty { Text(error).foregroundStyle(Design.danger(scheme)) }
                                }.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { captionHeight = $0 }
                                // Let the native text view scroll its caret within the
                                // space left by the task caption and measured controls.
                                field.frame(height: editorHeight)
                                    .contentMargins(.vertical, 0)
                                    .scrollDismissesKeyboard(.never)
                                    .id("note.entry")
                            }
                        }
                        .onPreferenceChange(SheetViewportHeight.self) { viewportHeight = $0 }
                        .onChange(of: typing ? available : 0) { _, room in
                            if typing, viewportHeight > 0, room < editorHeight {
                                reader.scrollTo("note.entry", anchor: .bottom)
                            }
                        }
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
                .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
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
                IconButton(label: Design.addToInbox, symbol: "arrow.up.circle.fill", font: .title2, action: save)
                    .foregroundStyle(Design.focusSignal(scheme)).disabled(blank).opacity(blank ? 0.45 : 1)
            }.padding(.leading, 14).fieldSurface(scheme)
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
