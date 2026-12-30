import SwiftUI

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

struct TimerTools: View {
    @ObservedObject var store: Store
    let session: Session
    var edit: (() -> Void)?
    #if os(iOS)
        var fullscreen = false
    #endif
    var body: some View {
        Menu {
            Button("Capture to Inbox", systemImage: "tray.and.arrow.down") { store.timerSheet = .capture }
                #if os(iOS)
                    .keyboardShortcut(fullscreen ? KeyboardShortcut("n") : nil)
                #endif
            Button(store.hideTime ? "Show time" : "Hide time", systemImage: store.hideTime ? "eye" : "eye.slash") {
                store.hideTime.toggle()
            }
            if !session.task.isEmpty, !session.resting,
               let task = store.plan.tasks.first(where: { $0.id == session.task && !$0.done }) {
                Divider()
                if let edit { Button(Design.editTask, systemImage: "pencil", action: edit) }
                Button("Leave-off note…", systemImage: "note.text") { store.timerSheet = .note(task, session) }
                Button(session.stopLabel, systemImage: "stop") { store.stop(session) }
            }
        } label: {
            Image(systemName: "ellipsis").font(.title3)
                .frame(width: Design.controlTarget, height: Design.controlTarget).contentShape(Rectangle())
        }
        #if os(macOS)
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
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
            Text("Where did you leave off?").font(Design.summaryHeading)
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
            .focused($typing).accessibilityLabel("Leave-off note")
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
            Spacer()
            Button("Cancel", action: close).formAction().keyboardShortcut(.cancelAction)
        }
        let fields = VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("What’s on your mind?", text: $text).font(Design.taskHeading)
                    .textFieldStyle(.plain).focused($typing).submitLabel(.done).onSubmit(save)
                Button(action: save) {
                    Image(systemName: "arrow.up.circle.fill").font(.title2).foregroundStyle(Design.focusSignal(scheme))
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
        }.onAppear { typing = true }.disabled(saving)
            .interactiveDismissDisabled(saving || !blank)
            #if os(macOS)
                .frame(width: 440)
            #else
                .presentationDetents([.height(200), .medium])
            #endif
    }
}
