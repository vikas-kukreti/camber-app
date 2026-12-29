import SwiftUI

struct DaySuggestions: View {
    @ObservedObject var store: Store
    let added: (Item) -> Void
    let focus: (Item) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var saving = false
    @State private var error = ""

    private func add(_ task: Item) {
        guard !saving else { return }
        saving = true
        var scheduled = task
        scheduled.day = Date.now.day
        func failed(_ message: String) {
            saving = false
            error = message
        }
        func saved() {
            dismiss()
            if task.day.isEmpty { store.offerReturnToInbox(scheduled) }
            added(scheduled)
        }
        if task.day.isEmpty {
            store.save(scheduled, failure: failed, done: saved)
        } else {
            store.send("moveToday", ["target": task.id, "version": task.version], success: saved, failure: failed)
        }
    }

    @ViewBuilder private func group(_ title: String, _ tasks: [Item], start: Bool = false) -> some View {
        if !tasks.isEmpty {
            Text(title).font(Design.sectionHeading).accessibilityAddTraits(.isHeader).padding(.top, 12)
            ForEach(tasks) { task in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(task.title).font(Design.taskHeading)
                        Text((!start && !task.day.isEmpty ? task.dateLabel + " · " : "") + task.details)
                            .font(.subheadline).foregroundStyle(Design.detailInk(scheme))
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        if start { dismiss(); focus(task) }
                        else { add(task) }
                    } label: {
                        Image(systemName: start ? "play" : "plus").font(.title3).controlSymbol()
                            .frame(width: 38, height: 38).foregroundStyle(Design.focusSignal(scheme))
                            .background(Design.focusField(scheme), in: Circle())
                            .frame(width: Design.controlTarget, height: Design.controlTarget)
                    }.buttonStyle(Press())
                        .accessibilityLabel(start ? "Start focus: \(task.title)" : "Add to Today: \(task.title)")
                        .help(start ? Design.startFocus : "Add to Today")
                }.padding(.vertical, 4)
                Divider()
            }
        }
    }

    var body: some View {
        let today = Date.now.day
        let open = store.plan.tasks.filter { !$0.done && $0.id != store.plan.session?.task }
        let overdue = open.filter { !$0.day.isEmpty && $0.day < today }
        let inbox = open.filter { $0.day.isEmpty }
        let planned = store.plan.session == nil ? Array(open.filter { $0.day == today }.prefix(3)) : []
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Suggestions", systemImage: "lightbulb").font(Design.summaryHeading)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") { dismiss() }.formAction().keyboardShortcut(.cancelAction)
            }
            if !error.isEmpty { Text(error).foregroundStyle(Design.danger(scheme)) }
            if overdue.isEmpty && inbox.isEmpty && planned.isEmpty {
                Text("No suggestions for Today.").foregroundStyle(Design.muted(scheme))
                Spacer()
            } else {
                if !overdue.isEmpty || !inbox.isEmpty {
                    Text("Use + to add a task to Today.").font(.subheadline).foregroundStyle(Design.muted(scheme))
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        group("Overdue", overdue)
                        group(Design.inbox, inbox)
                        group("Focus today", planned, start: true)
                    }
                }
            }
        }.padding(20).foregroundStyle(Design.ink(scheme)).background(Design.canvas(scheme))
            .disabled(saving).interactiveDismissDisabled(saving)
            #if os(macOS)
                .frame(width: 480, height: 430)
            #else
                .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
            #endif
    }
}

struct TaskSearch: View {
    @ObservedObject var store: Store
    let open: (Item) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var query = ""
    @State private var selection: String?
    @FocusState private var focused: Bool
    #if os(iOS)
        @Environment(\.verticalSizeClass) private var height
        @Environment(\.dynamicTypeSize) private var typeSize
        private var largeText: Bool { typeSize.isAccessibilitySize }
        private var compact: Bool { height == .compact || largeText }
    #else
        private let largeText = false
        private let compact = false
    #endif

    private var cancel: some View {
        Button("Cancel") { dismiss() }.formAction().keyboardShortcut(.cancelAction)
    }

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let tasks = store.plan.tasks.filter { !$0.done }
        let results = term.isEmpty ? tasks : tasks.filter { $0.matches(term) }
        let summary = Text(tasks.isEmpty ? Design.noOpenTasks : results.isEmpty ? Design.noMatches :
            "\(Design.searchScope) · \(results.count)")
            .font(.subheadline).foregroundStyle(Design.muted(scheme))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        VStack(alignment: .leading, spacing: compact ? 6 : 12) {
            if !compact {
                HStack {
                    Text(Design.searchTasks).font(Design.summaryHeading)
                        .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Spacer()
                    cancel
                }
            }
            // Keep the same text field across rotation. The landscape keyboard
            // leaves room for one toolbar row above the results.
            HStack(spacing: 12) {
                if largeText {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.backward").controlSymbol()
                            .frame(width: Design.controlTarget, height: Design.controlTarget)
                    }.buttonStyle(Press()).accessibilityLabel("Cancel").keyboardShortcut(.cancelAction)
                }
                HStack {
                    Image(systemName: "magnifyingglass").controlSymbol().accessibilityHidden(true)
                    TextField(largeText ? "Search" : Design.searchHint, text: $query)
                        .textFieldStyle(.plain).focused($focused)
                        .accessibilityLabel(Design.searchTasks).accessibilityHint("Search titles, notes and subtasks")
                        .autocorrectionDisabled().submitLabel(.search)
                        .onChange(of: query) { selection = nil }
                        .onKeyPress(keys: [.upArrow, .downArrow]) { key in
                            guard !results.isEmpty else { return .ignored }
                            let down = key.key == .downArrow
                            let index = results.firstIndex { $0.id == selection } ?? (down ? -1 : results.count)
                            selection = results[min(results.count - 1, max(0, index + (down ? 1 : -1)))].id
                            return .handled
                        }
                        .onSubmit {
                            if let task = results.first(where: { $0.id == selection }) ?? results.first { open(task) }
                        }
                    if !query.isEmpty {
                        Button { query = ""; focused = true } label: {
                            Image(systemName: "xmark.circle").controlSymbol()
                                .frame(width: Design.controlTarget, height: Design.controlTarget)
                        }.buttonStyle(Press()).accessibilityLabel(Design.clearSearch).help(Design.clearSearch)
                    }
                }.padding(.leading, 12).frame(minHeight: Design.mobileTarget)
                    .background(Design.surface(scheme), in: RoundedRectangle(cornerRadius: Design.fieldRadius))
                    .overlay {
                        RoundedRectangle(cornerRadius: Design.fieldRadius)
                            .strokeBorder(focused ? Design.focusSignal(scheme) : Design.edge(scheme))
                            .allowsHitTesting(false)
                    }
                if compact && !largeText { cancel.fixedSize() }
            }
            if !compact { summary }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        // Leave space for the first match above a landscape keyboard
                        // or at accessibility sizes. Keep the count in scroll reach.
                        if compact && results.isEmpty { summary }
                        ForEach(results) { task in
                            Button { open(task) } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(task.title).font(Design.taskHeading)
                                        Text(task.dateLabel + "  ·  " + task.details)
                                            .font(.subheadline).foregroundStyle(Design.muted(scheme))
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.forward").controlSymbol().accessibilityHidden(true)
                                }.multilineTextAlignment(.leading).padding(12).contentShape(Rectangle())
                            }.buttonStyle(Press()).accessibilityHint("Show in plan")
                                .background(selection == task.id ? Design.selection(scheme) : .clear,
                                            in: RoundedRectangle(cornerRadius: Design.fieldRadius))
                                .id(task.id)
                            Divider()
                        }
                        if compact && !results.isEmpty { summary.padding(.top, 6) }
                    }
                }.onChange(of: selection) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .center) }
                }
                #if os(iOS)
                    .scrollDismissesKeyboard(.interactively)
                #endif
            }
        }.padding(.horizontal, Design.mobileGutter).padding(.vertical, compact ? 8 : Design.mobileGutter)
            .foregroundStyle(Design.ink(scheme))
            .background(Design.canvas(scheme)).onAppear { focused = true }
            #if os(macOS)
                .frame(width: 490, height: 440)
            #endif
    }
}

struct InboxList: View {
    @ObservedObject var store: Store
    let items: [Item]
    let date: Date
    let edit: (Item) -> Void
    let schedule: (Item) -> Void
    let toggle: (Item) -> Void
    let expand: () -> Void
    let foundID: String?
    @State private var completed = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    private var target: String {
        Calendar.current.isDateInToday(date) ? "Today" : date.formatted(.dateTime.month().day())
    }
    private var background: Color { Design.canvas(scheme) }

    var body: some View {
        let open = items.filter { !$0.done }
        let done = items.filter(\.done)
        LazyVStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Design.inbox).font(Design.pageHeading).accessibilityAddTraits(.isHeader)
                if !items.isEmpty {
                    Text("Unscheduled · \(open.count) open").foregroundStyle(Design.muted(scheme))
                }
            }.padding(.leading, 6)
            if items.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Label(Design.emptyInbox, systemImage: "tray").font(Design.sectionHeading)
                    Text(Design.inboxHint).foregroundStyle(Design.muted(scheme))
                }.fixedSize(horizontal: false, vertical: true).padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(background, in: RoundedRectangle(cornerRadius: Design.dayRadius))
            }
            ForEach(open) { task in
                row(task).id(task.id)
                    .overlay {
                        if task.id == foundID {
                            RoundedRectangle(cornerRadius: Design.dayRadius).strokeBorder(.tint, lineWidth: 2)
                                .allowsHitTesting(false)
                        }
                    }
            }
            if !done.isEmpty {
                Button { completed.toggle() } label: {
                    HStack {
                        Text("Completed · \(done.count)").font(Design.sectionHeading)
                        Spacer()
                        Image(systemName: completed ? "chevron.down" : "chevron.forward").controlSymbol()
                    }.frame(minHeight: Design.controlTarget)
                }.buttonStyle(Press()).foregroundStyle(Design.muted(scheme))
                    .accessibilityValue(completed ? "Expanded" : "Collapsed")
                if completed { ForEach(done) { row($0) } }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ task: Item) -> some View {
        let stacked = typeSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        let metadata = task.done ? task.contentSummary : task.details
        return HStack(alignment: stacked ? .top : .center, spacing: 4) {
            if let session = store.plan.session, session.isActive(task) {
                Button(action: expand) {
                    Image(systemName: "chevron.up").controlSymbol().foregroundStyle(session.style.signal(scheme))
                        .frame(width: Design.controlTarget, height: Design.controlTarget)
                }.accessibilityLabel("\(session.phase) · \(task.title). \(Design.expandTimer)").help(Design.expandTimer)
            } else {
                Button { toggle(task) } label: {
                    Image(systemName: task.done ? "checkmark.circle" : "circle")
                        .font(.title2).controlSymbol().foregroundStyle(Design.muted(scheme))
                        .frame(width: Design.controlTarget, height: Design.controlTarget)
                }.accessibilityLabel((task.done ? "Reopen " : "Complete ") + task.title)
            }
            layout {
                Button { edit(task) } label: {
                    VStack(alignment: .leading, spacing: Design.taskGap) {
                        Text(task.title).font(Design.taskHeading).strikethrough(task.done).lineLimit(4)
                            .foregroundStyle(task.done ? Design.muted(scheme) : Design.ink(scheme))
                        if !metadata.isEmpty {
                            Text(metadata).font(.subheadline).monospacedDigit().foregroundStyle(Design.detailInk(scheme))
                        }
                    }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: Design.controlTarget, alignment: .leading)
                }.help(task.title).accessibilityHint("Edit task")
                if !task.done {
                    Button { schedule(task) } label: {
                        Label(target, systemImage: "calendar.badge.plus")
                            .font(Design.actionLabel).padding(.horizontal, 10)
                            .frame(minHeight: Design.controlTarget)
                            .controlCapsule(Design.selection(scheme), scheme: scheme)
                    }.accessibilityLabel("Schedule \(task.title) for \(target)").help("Add to \(target)")
                }
            }
        }.buttonStyle(Press())
            #if os(iOS)
                .padding(.horizontal, Design.taskGap).padding(.vertical, Design.controlGap)
            #else
                .padding(7)
            #endif
            .background(task.done ? background : Design.surface(scheme),
                        in: RoundedRectangle(cornerRadius: Design.fieldRadius))
    }
}
