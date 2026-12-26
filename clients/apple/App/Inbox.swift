import SwiftUI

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
        let results = term.isEmpty ? tasks : tasks.filter { $0.title.localizedCaseInsensitiveContains(term) }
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
                    TextField(Design.searchHint, text: $query).textFieldStyle(.plain).focused($focused)
                        .accessibilityLabel(Design.searchTasks)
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
                            .strokeBorder(focused ? Design.focusSignal(scheme) : Design.divider(scheme))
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
    let sidebar: Bool
    let edit: (Item) -> Void
    let schedule: (Item) -> Void
    let toggle: (Item) -> Void
    let foundID: String?
    @State private var completed = false
    @Environment(\.colorScheme) private var scheme
    private var target: String {
        Calendar.current.isDateInToday(date) ? "Today" : date.formatted(.dateTime.month().day())
    }
    private var background: Color { Design.canvas(scheme) }

    var body: some View {
        let open = items.filter { !$0.done }
        let done = items.filter(\.done)
        LazyVStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if sidebar {
                    Label(Design.inbox, systemImage: "tray").font(Design.sectionHeading)
                    Text("\(open.count)").font(Design.actionLabel).foregroundStyle(Design.muted(scheme))
                    Spacer()
                    Button { edit(Item()) } label: {
                        Image(systemName: "plus").font(.body).controlSymbol().frame(width: 34, height: 34)
                            .background(Design.selection(scheme), in: Circle())
                            .frame(width: Design.controlTarget, height: Design.controlTarget)
                    }.buttonStyle(Press()).accessibilityLabel(Design.addToInbox)
                        .help(Design.addToInbox)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Design.inbox).font(Design.pageHeading)
                        Text("Unscheduled · \(open.count) open").foregroundStyle(Design.muted(scheme))
                    }
                }
            }.padding(.leading, 6)
            if items.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(Design.emptyInbox).font(Design.sectionHeading)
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
                }.buttonStyle(Press()).accessibilityValue(completed ? "Expanded" : "Collapsed")
                if completed { ForEach(done) { row($0) } }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ task: Item) -> some View {
        let active = store.plan.session?.task == task.id && store.plan.session?.resting == false
        return VStack(spacing: 4) {
            HStack(spacing: 4) {
                Button { toggle(task) } label: {
                    Image(systemName: task.done ? "checkmark.circle" : "circle")
                        .font(.title3).controlSymbol().foregroundStyle(task.done ? Design.focusSignal(scheme) : Design.muted(scheme))
                        .frame(width: Design.controlTarget, height: Design.controlTarget)
                }.accessibilityLabel((task.done ? "Reopen " : "Complete ") + task.title)
                Button { edit(task) } label: {
                    Text(task.title).font(sidebar ? Design.sectionHeading : Design.taskHeading).strikethrough(task.done)
                        .lineLimit(4).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: Design.controlTarget, alignment: .leading)
                }.help(task.title)
            }
            if !task.done {
                HStack {
                    Text("\(task.minutes) min").font(.subheadline).foregroundStyle(Design.muted(scheme))
                    Spacer(minLength: 2)
                    Button { schedule(task) } label: {
                        Label(target, systemImage: "calendar.badge.plus")
                            .font(Design.actionLabel).padding(.horizontal, 10)
                            .frame(minHeight: sidebar ? 30 : Design.mobileTarget)
                            .background(Design.selection(scheme), in: Capsule())
                            .frame(minHeight: Design.controlTarget)
                    }.accessibilityLabel("Schedule \(task.title) for \(target)").help("Add to \(target)")
                }.padding(.horizontal, 6)
            }
        }.buttonStyle(Press()).padding(7)
            .background(active ? store.plan.session?.style.field(scheme) ?? Design.selection(scheme) : background,
                        in: RoundedRectangle(cornerRadius: Design.dayRadius))
    }
}
