import SwiftUI

struct DaySuggestions: View {
    @ObservedObject var store: Store
    let added: (Item) -> Void
    let focus: (Item, Int?) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var saving = false
    @State private var error = ""

    // On macOS custom relative fonts can keep their base size even when
    // the layout switches to accessibility sizes. Scale the type as well.
    private func textStyle(_ font: Font, size: CGFloat) -> Font {
        #if os(macOS)
        if typeSize.isAccessibilitySize {
            return .custom("GoogleSans-Regular", fixedSize: (size * 1.4).rounded())
        }
        #endif
        return font
    }

    private var detail: Font { textStyle(Design.detailLabel, size: Design.metadata) }
    private var heading: Font { textStyle(Design.summaryHeading, size: Design.summaryTitle) }

    private func recommendation(_ task: Item, _ suggestion: Store.Suggestion) -> some View {
        let buttons = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                 : AnyLayout(HStackLayout(spacing: 16))
        return VStack(alignment: .leading, spacing: 8) {
            Text(Design.suggested).font(detail).foregroundStyle(Design.focusSignal(scheme))
            Text(task.title).font(heading)
            if !task.resumeNote.isEmpty {
                Label(task.resumeNote, systemImage: "note.text").lineLimit(2).font(Design.actionLabel)
                    .labelStyle(ControlLabelStyle())
            }
            Text(suggestion.reason).foregroundStyle(Design.muted(scheme))
            buttons {
                Button { dismiss(); focus(task, suggestion.minutes) } label: {
                    Label("Start \(suggestion.minutes) min", systemImage: "play.fill")
                        .padding(.horizontal, 16).frame(minHeight: Design.controlTarget)
                        #if os(macOS)
                        .foregroundStyle(Design.canvas(scheme)).background(Design.focusSignal(scheme), in: Capsule())
                        #else
                        .foregroundStyle(.white).background(actionFill, in: Capsule())
                        #endif
                }
                if suggestion.minutes != 5 {
                    Button { dismiss(); focus(task, 5) } label: {
                        Text("Just 5 min").frame(minHeight: Design.controlTarget).foregroundStyle(Design.focusSignal(scheme))
                    }
                }
            }.buttonStyle(Press()).font(Design.actionLabel).padding(.top, 4)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            #if os(macOS)
            .background(Design.featuredField(scheme), in: RoundedRectangle(cornerRadius: Design.bannerRadius))
            #else
            .background(Design.focusField(scheme), in: RoundedRectangle(cornerRadius: Design.cardRadius))
            #endif
    }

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
            added(scheduled)
        }
        if task.day.isEmpty {
            store.scheduleFromInbox(task, on: scheduled.day, failure: failed, done: saved)
        } else {
            store.act("moveToday", task, failure: failed, success: saved)
        }
    }

    @ViewBuilder private func group(_ title: String, _ tasks: [Item], start: Bool = false) -> some View {
        if !tasks.isEmpty {
            Text(title).font(textStyle(Design.sectionHeading, size: Design.sectionTitle)).accessibilityAddTraits(.isHeader)
                #if os(macOS)
                .foregroundStyle(title == Design.overdue ? Design.danger(scheme) : Design.ink(scheme))
                .padding(.top, 16).padding(.bottom, 8)
                #else
                .padding(.top, 12).padding(.bottom, 6)
                #endif
            ForEach(tasks) { task in
                #if os(macOS)
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                                                         : AnyLayout(HStackLayout(spacing: 12))
                #else
                let layout = HStackLayout(spacing: 12)
                #endif
                layout {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(task.title).font(textStyle(Design.taskHeading, size: Design.taskTitle))
                            #if os(macOS) && FOCUS_SMOKE_TEST
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                                if task.title == "Meditate" { ClockRenderProbe.suggestionLine = height }
                            }
                            #endif
                        #if os(macOS)
                        if !start && !task.day.isEmpty {
                            let suffix = task.details.isEmpty ? "" : " · " + task.details
                            let yesterday = Date.localDay.date(from: task.day).map { Calendar.current.isDateInYesterday($0) } ?? false
                            let date = Text(yesterday ? Design.yesterday : task.dateLabel).foregroundStyle(Design.danger(scheme))
                            Text("\(date)\(suffix)").font(detail).foregroundStyle(Design.detailInk(scheme))
                                .accessibilityLabel("\(Design.overdue), \(task.dateLabel)\(suffix)")
                        } else if !task.details.isEmpty {
                            Text(task.details).font(detail).foregroundStyle(Design.detailInk(scheme))
                        }
                        #else
                        let detail = [!start && !task.day.isEmpty ? task.dateLabel : "", task.details].filter { !$0.isEmpty }
                        if !detail.isEmpty {
                            Text(detail.joined(separator: " · ")).font(Design.detailLabel).foregroundStyle(Design.detailInk(scheme))
                        }
                        #endif
                    }.frame(maxWidth: .infinity, alignment: .leading)
                        #if os(macOS)
                        .fixedSize(horizontal: false, vertical: true)
                        #endif
                    #if os(macOS)
                    let move = !start
                    #else
                    let move = !start && !task.day.isEmpty
                    #endif
                    if move {
                        MoveToToday(task: task) { add(task) }
                    } else {
                        Button {
                            if start { dismiss(); focus(task, nil) }
                            else { add(task) }
                        } label: {
                            Image(systemName: start ? "play.fill" : "plus")
                                #if os(macOS)
                                .font(.system(size: 13))
                                #else
                                .font(start ? .system(size: 16) : .title3.weight(.light))
                                #endif
                                .frame(width: 36, height: 36).foregroundStyle(Design.taskPlayInk(scheme))
                                .background(Design.taskPlay(scheme), in: Circle())
                                .frame(width: Design.controlTarget, height: Design.controlTarget)
                        }.buttonStyle(Press())
                            .accessibilityLabel(start ? "Start focus: \(task.title)" : "Add to Today: \(task.title)")
                            .help(start ? Design.startFocus : "Add to Today")
                    }
                }
                    #if os(macOS)
                    .frame(minHeight: Design.desktopTarget)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    #else
                    .padding(.vertical, 4).padding(.leading, 14).padding(.trailing, 8)
                    #endif
                    .modifier(AgendaRowSurface(first: task.id == tasks.first?.id, last: task.id == tasks.last?.id))
            }
        }
    }

    var body: some View {
        let today = Date.now.day
        let open = store.plan.tasks.filter { !$0.done && $0.id != store.plan.session?.task }
        let overdue = open.filter { !$0.day.isEmpty && $0.day < today }
        let inbox = open.filter { $0.day.isEmpty }
        let planned = store.plan.session == nil ? open.filter { $0.day == today } : []
        let suggestion = planned.isEmpty ? nil : store.suggestFocus()
        ScrollSheet {
            HStack {
                if !typeSize.isAccessibilitySize {
                    Label("Suggestions", systemImage: "lightbulb").font(heading)
                        .labelStyle(ControlLabelStyle())
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer()
                Button("Done") { dismiss() }.formAction().keyboardShortcut(.cancelAction)
            }
        } footer: { EmptyView() } content: {
            LazyVStack(alignment: .leading, spacing: Design.rowGap) {
                if typeSize.isAccessibilitySize {
                    Text("Suggestions").font(heading).accessibilityAddTraits(.isHeader)
                }
                if !error.isEmpty { Text(error).foregroundStyle(Design.danger(scheme)) }
                if overdue.isEmpty && inbox.isEmpty && planned.isEmpty {
                    Text("No suggestions for Today.").foregroundStyle(Design.muted(scheme))
                } else {
                    if let suggestion, let task = planned.first(where: { $0.id == suggestion.task }) {
                        recommendation(task, suggestion)
                    }
                    group("Today", planned.filter { $0.id != suggestion?.task }, start: true)
                    group(Design.overdue, overdue)
                    #if os(iOS)
                    if !inbox.isEmpty {
                        Text("Use + to add an Inbox task to Today.").font(Design.detailLabel).foregroundStyle(Design.muted(scheme))
                            .padding(.top, 8)
                    }
                    #endif
                    group(Design.inbox, inbox)
                }
            }
        }.foregroundStyle(Design.ink(scheme)).background(Design.canvas(scheme))
            .disabled(saving).interactiveDismissDisabled(saving)
            #if os(macOS)
                .frame(width: 500, height: 440)
            #else
                .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large]).presentationDragIndicator(.visible)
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
            .font(Design.detailLabel).foregroundStyle(Design.muted(scheme))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        ScrollViewReader { proxy in
            ScrollSheet(horizontal: Design.mobileGutter, vertical: compact ? 8 : Design.mobileGutter,
                        spacing: compact ? 6 : 12) {
                searchHeader(results: results, summary: summary)
            } footer: { EmptyView() } content: {
                LazyVStack(spacing: Design.rowGap) {
                    // Leave space for the first match above a landscape keyboard
                    // or at accessibility sizes. Keep the count in scroll reach.
                    if compact && results.isEmpty { summary }
                    ForEach(results) { task in
                        Button { open(task) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(task.title).font(Design.taskHeading)
                                    Text(task.dateLabel + (task.details.isEmpty ? "" : "  ·  " + task.details))
                                        .font(Design.detailLabel).foregroundStyle(Design.muted(scheme))
                                }
                                Spacer()
                                Image(systemName: "chevron.forward").controlSymbol().accessibilityHidden(true)
                            }.multilineTextAlignment(.leading).padding(12)
                                #if os(macOS)
                                .padding(.horizontal, 4).frame(minHeight: 68)
                                #endif
                                .frame(minHeight: Design.controlTarget).contentShape(Rectangle())
                        }.buttonStyle(Press()).accessibilityHint("Show in plan")
                            .modifier(AgendaRowSurface(first: task.id == results.first?.id, last: task.id == results.last?.id,
                                                       selected: selection == task.id))
                            .id(task.id)
                    }
                    if compact && !results.isEmpty { summary.padding(.top, 6) }
                }
            }.onChange(of: selection) { _, id in
                if let id { proxy.scrollTo(id, anchor: .center) }
            }
        }
        .foregroundStyle(Design.ink(scheme))
        .background(Design.canvas(scheme)).onAppear { focused = true }
        #if os(macOS)
            .frame(width: 490, height: 440)
        #endif
    }

    private func searchHeader(results: [Item], summary: some View) -> some View {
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
        }
    }
}
