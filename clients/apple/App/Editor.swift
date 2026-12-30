import SwiftUI

extension Item {
    static let repeatOptions = ["none", "daily", "weekdays", "weekly", "monthly", "yearly"]
    static func repeatLabel(_ option: String) -> String {
        option == "none" ? "Doesn’t repeat" : option.capitalized
    }

    mutating func setRepeat(_ rule: String, defaultDay: String) {
        if rule != "none" && day.isEmpty { day = defaultDay }
        self.repeat = rule
    }

    mutating func moveToInbox() {
        day = ""
        minute = nil
        self.repeat = "none"
    }
}

private struct DurationPreset: View {
    let minutes: Int
    let selected: Bool
    let choose: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        #if os(macOS)
        MacPreset(label: "\(minutes)m", selected: selected, choose: choose)
            .accessibilityLabel("\(minutes) minutes")
        #else
        Button(action: choose) {
            Text("\(minutes)m").font(Design.actionLabel)
                .frame(maxWidth: .infinity, minHeight: 38)
                .foregroundStyle(selected ? Color.white : Design.ink(scheme))
                .controlCapsule(selected ? actionFill : Design.canvas(scheme), scheme: scheme, primary: selected)
                .frame(minHeight: Design.controlTarget)
        }.buttonStyle(Press()).accessibilityLabel("\(minutes) minutes")
            .accessibilityAddTraits(selected ? .isSelected : [])
        #endif
    }
}

// Keep the selection's foreground and fill together even when the parent
// tints menus and toggles with the lighter dark-mode accent.
private struct ChoiceSegments<Value: Hashable>: View {
    let label: String
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        #if os(macOS)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            ForEach(options, id: \.self) { option in
                MacPreset(label: title(option), selected: option == selection) {
                    if selection != option { selection = option }
                }
            }
        }.accessibilityElement(children: .contain).accessibilityLabel(label)
        #else
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        layout {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button { if !selected { selection = option } } label: {
                    Text(title(option)).font(Design.actionLabel)
                        .foregroundStyle(selected ? Color.white : Design.ink(scheme))
                        .frame(maxWidth: .infinity, minHeight: Design.controlTarget)
                        .background(selected ? Design.actionFill(scheme) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(Press()).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.padding(3).background(Design.selection(scheme), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .contain).accessibilityLabel(label)
        #endif
    }
}

extension Item {
    var needsDateReview: Bool { !day.isEmpty && day < Date.now.day }
}

struct Editor: View {
    @ObservedObject var store: Store
    private let original: Item
    private let didSave: (() -> Void)?
    @State private var item: Item
    @State private var duration: String
    @State private var detailsVisible = false
    @State private var contentVisible: Bool
    @ScaledMetric(relativeTo: .body) private var notesHeight: CGFloat = 76
    private var showDetails: Bool { detailsVisible || !original.id.isEmpty }
    private var expanded: Bool { showDetails || contentVisible }
    let sourceDay: String
    let upcoming: Bool
    let selected: Bool
    private enum Input: Hashable { case title, minutes, notes, resumeNote, subtask(UUID) }
    @FocusState private var input: Input?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var confirmDelete = false
    @State private var confirmDiscard = false
    @State private var confirmCopy = false
    @State private var saveError = ""
    @State private var saving = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dismiss) private var dismiss

    init(store: Store, item: Item, sourceDay: String, details: Bool = false, upcoming: Bool = false, selected: Bool = false,
         didSave: (() -> Void)? = nil) {
        self.store = store
        self.didSave = didSave
        original = item
        _item = State(initialValue: item)
        _detailsVisible = State(initialValue: details)
        _contentVisible = State(initialValue: !item.notes.isEmpty || !item.resumeNote.isEmpty || !item.subtasks.isEmpty)
        _duration = State(initialValue: item.minutes == 0 ? "" : String(item.minutes))
        self.sourceDay = sourceDay
        self.upcoming = upcoming
        self.selected = selected
    }

    private var dirty: Bool { item.cleaned != original.cleaned || minutes != original.minutes }
    private var minutes: Int? {
        let value = duration.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? 0 : Int(value)
    }
    private var invalidMinutes: Bool { !(0...1440).contains(minutes ?? -1) }
    private var recurring: Bool { original.repeat != "none" }
    private var deletionDetails: String {
        var notes = [String]()
        if recurring { notes.append(Design.seriesHint) }
        if let s = store.plan.session, s.task == item.id && (!s.resting || s.intermediateBreak) {
            notes.append(Design.deleteTimer)
        }
        return notes.joined(separator: "\n\n")
    }
    private var defaultDay: String { sourceDay.isEmpty ? Date.now.day : sourceDay }
    private var day: Binding<Date> {
        Binding(
            get: { Date.localDay.date(from: item.day.isEmpty ? defaultDay : item.day) ?? .now },
            set: { item.day = $0.day })
    }
    private var start: Binding<Date> {
        Binding(
            get: {
                let minutes = item.minute ?? 540
                return Calendar.current.date(
                    bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
            },
            set: {
                item.minute =
                    Calendar.current.component(.hour, from: $0) * 60
                    + Calendar.current.component(.minute, from: $0)
            })
    }
    private var title: String {
        guard item.id.isEmpty else { return Design.editTask }
        let label = Design.captureLabel(day: item.day, upcoming: upcoming && item.day == sourceDay,
                                        selected: selected && item.day == sourceDay)
        return label == Design.addTask ? Design.newTask : label
    }
    private var canSave: Bool {
        !saving && !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !invalidMinutes && !item.nameTooLong && item.contentError == nil
    }
    private var saveShortcut: KeyboardShortcut {
        // Return inserts a newline in notes and advances through the checklist.
        switch input {
        case .notes, .resumeNote, .subtask: return KeyboardShortcut(.return, modifiers: .command)
        default: return .defaultAction
        }
    }
    private var hasTime: Binding<Bool> {
        Binding(
            get: { item.minute != nil },
            set: { enabled in
                if enabled && item.day.isEmpty { item.day = defaultDay }
                item.minute = enabled ? 540 : nil
            })
    }

    private var schedule: some View {
        #if os(macOS)
        MacFormGroup {
            LabeledContent("Day") {
                MacDayPicker(selection: day, inbox: item.day.isEmpty, clear: { item.moveToInbox() })
            }
            MacFormDivider()
            Toggle("Time slot", isOn: hasTime)
            if item.minute != nil {
                DatePicker("Start", selection: start, displayedComponents: .hourAndMinute)
                    .frame(minHeight: Design.desktopTarget)
            }
            MacFormDivider()
            MacChoiceRow(label: "Repeat", options: Item.repeatOptions, selection: Binding(
                get: { item.repeat }, set: { item.setRepeat($0, defaultDay: defaultDay) }
            ), title: Item.repeatLabel)
            scheduleHint.font(Design.detailLabel)
        }
        #else
        Section {
            repeatPicker
            Toggle("Schedule for a day", isOn: Binding(
                get: { !item.day.isEmpty },
                set: { enabled in
                    if enabled { item.day = defaultDay } else { item.moveToInbox() }
                }))
            if !item.day.isEmpty { DatePicker("Day", selection: day, displayedComponents: .date) }
            Toggle("Time slot", isOn: hasTime)
            if item.minute != nil {
                DatePicker("Start", selection: start, displayedComponents: .hourAndMinute)
            }
        } footer: { scheduleHint }.listRowBackground(Design.surface(scheme))
        #endif
    }

    @ViewBuilder private var scheduleHint: some View {
        if item.day.isEmpty {
            Text("Choose a time or repeat to set a start day. Otherwise, this task stays in Inbox.")
                .foregroundStyle(Design.muted(scheme))
        } else if item.id.isEmpty && item.needsDateReview {
            Text("This date is in the past. Saving will also show this task as overdue on Today.")
                .foregroundStyle(Design.muted(scheme))
        }
    }
    #if os(iOS)
    @ViewBuilder private var repeatPicker: some View {
        let choices = Picker("Repeat", selection: Binding(
            get: { item.repeat },
            set: { item.setRepeat($0, defaultDay: defaultDay) })
        ) {
            ForEach(Item.repeatOptions, id: \.self) { option in
                Text(Item.repeatLabel(option)).tag(option)
            }
        }
        // A menu-style Picker only accepts taps on its short inner button.
        let value = Item.repeatLabel(item.repeat)
        Menu {
            choices.pickerStyle(.inline).labelsHidden()
        } label: {
            LabeledContent("Repeat") {
                HStack(spacing: 5) {
                    Text(value)
                    Image(systemName: "chevron.up.chevron.down").font(.caption).controlSymbol()
                }.foregroundStyle(Design.muted(scheme))
            }.frame(maxWidth: .infinity, minHeight: Design.controlTarget)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).menuOrder(.fixed)
            .accessibilityLabel("Repeat").accessibilityValue(value)
            .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16))
    }
    #endif
    private func save() {
        guard canSave else { return }
        if !item.id.isEmpty && store.plan.tasks.first(where: { $0.id == item.id })?.version != item.version {
            confirmCopy = true
        } else { submit(copy: false) }
    }
    private func failed(_ message: String) {
        saving = false
        saveError = message
    }
    private func submit(copy: Bool) {
        guard canSave, let minutes else { return }
        saving = true
        var task = item
        task.minutes = minutes
        if copy { task.id = ""; task.version = ""; task.anchor = nil; task.done = false }
        store.save(task, failure: failed) {
            didSave?()
            if copy || (task.day != sourceDay && (task.id.isEmpty || task.day != original.day)) {
                store.destination(task.day)
            }
            dismiss()
        }
    }
    @ViewBuilder private var deleteTask: some View {
        if !item.id.isEmpty {
            Button(role: .destructive) { confirmDelete = true } label: {
                Text("Delete task").frame(minHeight: Design.controlTarget)
            }.buttonStyle(Press())
                .tint(Design.danger(scheme))
                .foregroundStyle(Design.danger(scheme))
                .confirmationDialog(recurring ? Design.deleteSeries : "Delete this task?",
                                    isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete task", role: .destructive) {
                        saving = true
                        store.send("delete", ["target": item.id, "version": item.version],
                                   success: { dismiss() }, failure: failed)
                    }
                } message: {
                    if !deletionDetails.isEmpty { Text(deletionDetails) }
                }
        }
    }
    private var actions: some View {
        HStack {
            #if os(macOS)
                deleteTask
                Spacer()
            #endif
            Button("Cancel") {
                if dirty { confirmDiscard = true } else { dismiss() }
            }.formAction().keyboardShortcut(.cancelAction)
                // A popover-style confirmationDialog can omit its cancel
                // button. Keep both choices visible and accessible.
                .alert(Design.discardChanges, isPresented: $confirmDiscard) {
                    Button("Discard", role: .destructive) { dismiss() }
                    Button(Design.keepEditing, role: .cancel) {}
                }
            #if os(iOS)
                Spacer()
                if !titleInForm { Text(title).font(Design.sectionHeading) }
                Spacer()
            #endif
            Button("Save", action: save).formAction(primary: true)
                .keyboardShortcut(saveShortcut).disabled(!canSave)
        }
    }
    private var titleInForm: Bool { typeSize >= .xxLarge || (item.id.isEmpty && title != Design.newTask) }
    private var scheduleSummary: some View {
        Button {
            input = nil
            detailsVisible = true
        } label: {
            HStack(spacing: Design.controlGap) {
                Image(systemName: "calendar").controlSymbol()
                Text(item.dateLabel + (item.details.isEmpty ? "" : " · " + item.details))
                    .multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "chevron.down").controlSymbol()
            }.frame(minHeight: Design.controlTarget).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(Design.focusSignal(scheme))
            .accessibilityHint(Design.taskOptions).help(Design.taskOptions)
    }
    var body: some View {
        #if os(iOS)
            ScrollStage {
                actions.disabled(saving).padding(.horizontal, Design.mobileGutter).padding(.vertical, 5)
            } footer: { EmptyView() } pages: { _ in
                taskForm
            }
            .presentationDetents(expanded || typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
            .interactiveDismissDisabled(dirty || saving)
        #else
            taskForm
        #endif
    }

    private var taskFields: some View {
        #if os(macOS)
        ScrollSheet(vertical: 12, spacing: 10) {
            Text(title).font(Design.summaryHeading).accessibilityAddTraits(.isHeader)
                .padding(.top, 6).frame(maxWidth: .infinity, alignment: .leading)
        } footer: {
            actions.font(Design.actionLabel)
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                MacFormGroup {
                    TextField("Task name", text: $item.title, prompt: Text(Design.titleHint))
                        .labelsHidden().textFieldStyle(.plain).font(Design.taskHeading)
                        .focused($input, equals: .title).accessibilityLabel("Task name")
                        .frame(minHeight: Design.controlTarget).onSubmit(save)
                    if item.nameTooLong { Text(Design.shortenTitle).foregroundStyle(Design.danger(scheme)) }
                    MacFormDivider()
                    taskContent
                    if !showDetails {
                        MacFormDivider()
                        scheduleSummary
                    }
                }
                if showDetails {
                    MacFormGroup { durationFields }
                    schedule
                }
            }
        }.foregroundStyle(Design.ink(scheme)).background(Design.canvas(scheme))
            .frame(width: 480, height: expanded ? 500 : 290)
        #else
        Form {
            Section {
                if titleInForm { Text(title).font(Design.sectionHeading).accessibilityAddTraits(.isHeader) }
                TextField("Task name", text: $item.title, prompt: Text(Design.titleHint))
                    .labelsHidden().focused($input, equals: .title)
                    .font(Design.summaryHeading)
                    .accessibilityLabel("Task name")
                    .textInputAutocapitalization(.sentences)
                    .frame(minHeight: Design.controlTarget).submitLabel(.done).onSubmit(save)
                if item.nameTooLong { Text(Design.shortenTitle).foregroundStyle(Design.danger(scheme)) }
                if !showDetails { scheduleSummary }
                taskContent
                if showDetails { durationFields }
            } header: { EmptyView() }.listRowBackground(Design.surface(scheme))
            if showDetails { schedule }
            deleteTask.listRowBackground(Design.surface(scheme))
        }.formStyle(.grouped).fontWeight(.regular).textCase(nil)
            .scrollContentBackground(.hidden).background(Design.canvas(scheme))
        #endif
    }

    private var taskForm: some View {
        taskFields
            .onAppear { if item.id.isEmpty { input = .title } }
            .disabled(saving)
            .alert(Design.taskChanged, isPresented: $confirmCopy) {
                Button(Design.saveCopy) { submit(copy: true) }
                Button(Design.keepEditing, role: .cancel) {}
            }
            .alert("Couldn’t update task", isPresented: Binding(
                get: { !saveError.isEmpty }, set: { if !$0 { saveError = "" } }
            )) { Button("OK") { saveError = "" } } message: { Text(saveError) }
            .animation(reduced ? nil : Design.arrivalMotion, value: item.minute == nil)
            .animation(reduced ? nil : Design.arrivalMotion, value: item.day.isEmpty)
            #if os(macOS)
                .interactiveDismissDisabled(dirty || saving)
            #else
                .scrollDismissesKeyboard(.interactively)
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        if input != nil && input != .title {
                            Spacer()
                            Button("Done") { input = nil }
                        }
                    }
                }
            #endif
    }

    @ViewBuilder private var taskContent: some View {
        Button {
            input = nil
            contentVisible.toggle()
        } label: {
            HStack {
                Image(systemName: "checklist").controlSymbol()
                Text("Notes and subtasks").multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: contentVisible ? "chevron.up" : "chevron.down").controlSymbol()
            }.frame(minHeight: Design.controlTarget).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(Design.focusSignal(scheme))
            .accessibilityValue(contentVisible ? "Expanded" : "Collapsed")

        if contentVisible {
            TextEditor(text: $item.notes)
                .focused($input, equals: .notes)
                .font(.body).scrollContentBackground(.hidden)
                #if os(iOS)
                    .contentMargins(.vertical, 0)
                #endif
                .frame(height: notesHeight)
                .accessibilityLabel("Notes")
                .overlay(alignment: .topLeading) {
                    if item.notes.isEmpty {
                        Text("Notes").foregroundStyle(Design.muted(scheme)).padding(.leading, 5)
                            #if os(iOS)
                                .padding(.top, 8)
                            #endif
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
            if item.notesTooLong { Text(Item.shortenNotes).foregroundStyle(Design.danger(scheme)) }
            if !item.id.isEmpty || !item.resumeNote.isEmpty {
                TextField(Design.resumeNote, text: $item.resumeNote, axis: .vertical)
                    .focused($input, equals: .resumeNote).lineLimit(1...4)
                if item.resumeNote.utf8.count > Item.notesLimit {
                    Text("Shorten the resume note to 16 KB or less.").foregroundStyle(Design.danger(scheme))
                }
            }
            ForEach($item.subtasks) { row in
                subtaskRow(row)
            }
            if item.subtasks.count < Item.subtaskLimit {
                Button(action: addSubtask) {
                    Label("Add subtask", systemImage: "plus")
                        .labelStyle(ControlLabelStyle())
                        .frame(maxWidth: .infinity, minHeight: Design.controlTarget, alignment: .leading)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Design.focusSignal(scheme))
            } else {
                Text(Item.subtaskCountHint).font(Design.detailLabel).foregroundStyle(Design.muted(scheme))
            }
        } else if let error = item.contentError {
            Text(error).foregroundStyle(Design.danger(scheme))
        }
    }

    private func addSubtask() {
        if let empty = item.subtasks.last, empty.trimmedTitle.isEmpty {
            input = .subtask(empty.id)
            return
        }
        guard item.subtasks.count < Item.subtaskLimit else { input = nil; return }
        let row = Subtask()
        item.subtasks.append(row)
        input = .subtask(row.id)
    }

    private func subtaskRow(_ row: Binding<Subtask>) -> some View {
        let subtask = row.wrappedValue
        let name = subtask.trimmedTitle.isEmpty ? "subtask" : subtask.title
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Button { row.wrappedValue.done.toggle() } label: {
                    Image(systemName: subtask.done ? "checkmark.circle" : "circle")
                        .font(.title3).controlSymbol()
                        .foregroundStyle(subtask.done ? Design.focusSignal(scheme) : Design.muted(scheme))
                        .frame(width: Design.controlTarget, height: Design.controlTarget)
                }.buttonStyle(Press()).accessibilityLabel((subtask.done ? "Reopen " : "Complete ") + name)
                    .accessibilityValue(subtask.done ? "Completed" : "Open")
                TextField("Subtask", text: row.title, prompt: Text("Subtask"))
                    .textFieldStyle(.plain).labelsHidden().accessibilityLabel("Subtask")
                    .focused($input, equals: .subtask(subtask.id))
                    .foregroundStyle(subtask.done ? Design.muted(scheme) : Design.ink(scheme))
                    .frame(maxWidth: .infinity, minHeight: Design.controlTarget).help(name)
                    .submitLabel(.next)
                    .onSubmit {
                        guard let index = item.subtasks.firstIndex(where: { $0.id == subtask.id }) else { return }
                        if index + 1 < item.subtasks.count { input = .subtask(item.subtasks[index + 1].id) }
                        else if item.subtasks[index].trimmedTitle.isEmpty { input = nil }
                        else { addSubtask() }
                    }
                Button {
                    if input == .subtask(subtask.id) { input = nil }
                    item.subtasks.removeAll { $0.id == subtask.id }
                } label: {
                    Image(systemName: "minus.circle").controlSymbol().foregroundStyle(Design.muted(scheme))
                        .frame(width: Design.controlTarget, height: Design.controlTarget)
                }.buttonStyle(Press()).accessibilityLabel("Remove " + name).help("Remove subtask")
            }
            if subtask.nameTooLong { Text(Item.shortenSubtask).foregroundStyle(Design.danger(scheme)) }
        }
    }

    @ViewBuilder private var durationFields: some View {
        let columns = typeSize.isAccessibilitySize ? 2 : 4
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: columns)) {
            ForEach(Design.presets, id: \.self) { length in
                DurationPreset(minutes: length, selected: minutes == length) {
                    duration = String(length)
                    input = nil
                }
            }
        }
        LabeledContent("Estimate") {
            HStack(spacing: 4) {
                TextField("Optional", text: $duration)
                    .focused($input, equals: .minutes)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing).frame(maxWidth: 90)
                    #if os(iOS)
                        .accessibilityLabel("Minutes")
                        .keyboardType(.numberPad)
                    #endif
                Text("min").foregroundStyle(Design.muted(scheme))
                if !duration.isEmpty {
                    Button { duration = ""; input = nil } label: {
                        Image(systemName: "xmark.circle").controlSymbol()
                            .frame(width: Design.controlTarget, height: Design.controlTarget)
                    }.buttonStyle(Press()).accessibilityLabel("Clear estimate").help("Clear estimate")
                }
            }.frame(minHeight: Design.controlTarget)
        }
        if invalidMinutes { Text(Design.durationRange).foregroundStyle(Design.danger(scheme)) }
        else if let minutes, minutes > 0, store.plan.rest > 0 && store.preferredMinutes != 0 {
            Text(store.plan.focusPreview(minutes)).font(Design.detailLabel).foregroundStyle(Design.muted(scheme))
        }
    }
}

struct FocusDuration: View {
    @ObservedObject var store: Store
    let started: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var duration = String(Design.defaultMinutes)
    @State private var countUp = false
    @State private var selected: Item?
    @State private var skipBreaks = false
    @State private var starting = false
    @State private var error = ""
    @FocusState private var typing: Bool
    private var tasks: [Item] { store.plan.upcomingOpenTasks() + store.plan.tasks.filter { !$0.done && $0.day.isEmpty } }
    private var changed: Bool {
        guard let selected else { return false }
        return !tasks.contains { $0.id == selected.id && $0.version == selected.version }
    }
    private var skip: Bool { store.plan.rest > 0 && skipBreaks }
    private var accent: Color { Design.focusSignal(scheme) }
    private var detailFont: Font { typeSize.formFont(Design.detailLabel, size: Design.metadata) }
    private var actionFont: Font { typeSize.formFont(Design.actionLabel, size: 15) }
    private var titleFont: Font { typeSize.formFont(Design.summaryHeading, size: Design.summaryTitle) }
    private var minutes: Int? {
        if countUp { return 0 }
        guard let value = Int(duration.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1...1440).contains(value) else { return nil }
        return value
    }

    private func select(_ task: Item?) {
        typing = false
        error = ""
        selected = task
        if let task, task.minutes > 0 { duration = String(task.minutes) }
        else { duration = String(store.preferredMinutes > 0 ? store.preferredMinutes : Design.defaultMinutes) }
    }

    private func start() {
        guard let minutes, !starting, !changed, store.plan.session == nil else { return }
        starting = true
        let target = selected?.id ?? ""
        store.startConfigured(selected, minutes: minutes, skipBreaks: skip, success: {
            starting = false
            if store.plan.session?.task == target { started() }
        }, failure: { message in
            starting = false
            error = message
        })
    }

    private var taskMenu: some View {
        Menu {
            Button("Without a task") { select(nil) }
            ForEach(tasks) { task in
                Button("\(task.title) · \(task.dateLabel)" + (task.minutes > 0 ? " · \(task.minutes) min" : "")) { select(task) }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "checklist").controlSymbol().foregroundStyle(accent)
                Text(selected?.title ?? "Without a task").lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").controlSymbol().foregroundStyle(Design.muted(scheme))
            }.font(actionFont).padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: Design.mobileTarget)
                .background(Design.surface(scheme), in: RoundedRectangle(cornerRadius: Design.fieldRadius))
                .contentShape(Rectangle())
        }
            #if os(macOS)
                .menuStyle(.button).buttonStyle(Press()).menuIndicator(.hidden)
            #else
                .buttonStyle(.plain)
            #endif
            .accessibilityLabel("Focus task").accessibilityValue(selected?.title ?? "Without a task")
    }

    private func adjust(_ delta: Int) -> some View {
        Button {
            typing = false
            duration = String(min(1440, max(1, (minutes ?? Design.defaultMinutes) + delta)))
        } label: {
            Image(systemName: delta > 0 ? "plus" : "minus").font(.title2).controlSymbol()
                .frame(width: Design.mobileTarget, height: Design.mobileTarget)
                .foregroundStyle(accent).background(Design.focusField(scheme), in: Circle())
        }.buttonStyle(Press()).accessibilityLabel(delta > 0 ? "Add 5 minutes" : "Subtract 5 minutes")
            .accessibilityValue(minutes.map { "\($0) minutes" } ?? Design.durationRange)
            .disabled(minutes == (delta > 0 ? 1440 : 1))
    }

    private var dial: some View {
        HStack(spacing: 12) {
            adjust(-5)
            VStack(spacing: 0) {
                TextField("–", text: $duration)
                    .font(.custom("GoogleSans-Regular", fixedSize: 54)).monospacedDigit()
                    .textFieldStyle(.plain).multilineTextAlignment(.center).focused($typing)
                    .accessibilityLabel("Focus minutes").onSubmit(start)
                    #if os(iOS)
                        .keyboardType(.numberPad)
                    #endif
                Text("minutes").font(detailFont).foregroundStyle(Design.muted(scheme))
            }.frame(maxWidth: 166)
            adjust(5)
        }
    }

    var body: some View {
        #if os(macOS)
        // Leave the default break preview clear of the pinned Start button.
        // Multiline previews and validation still scroll with the fields.
        let inset: CGFloat = 14
        let gap: CGFloat = 10
        #else
        let inset: CGFloat = 20
        let gap: CGFloat = 14
        #endif
        ScrollSheet(vertical: inset) {
            HStack {
                if !typeSize.isAccessibilitySize {
                    Text(Design.focusDuration).font(titleFont).accessibilityAddTraits(.isHeader)
                }
                Spacer()
                Button("Cancel") { dismiss() }.formAction().keyboardShortcut(.cancelAction)
            }
        } footer: {
            Button(action: start) {
                Label(Design.startFocus, systemImage: "play.fill")
                    .font(typeSize.formFont(Design.sectionHeading, size: Design.sectionTitle))
                    #if os(macOS)
                    .frame(maxWidth: .infinity, minHeight: Design.mobileTarget).foregroundStyle(Design.canvas(scheme))
                    .background(Design.focusSignal(scheme), in: Capsule())
                    #else
                    .frame(maxWidth: .infinity, minHeight: Design.mobileTarget).foregroundStyle(.white)
                    .background(actionFill, in: Capsule())
                    #endif
            }.buttonStyle(Press()).keyboardShortcut(.defaultAction)
                .disabled(minutes == nil || changed).opacity(minutes == nil || changed ? 0.5 : 1)
                #if os(macOS) && FOCUS_SMOKE_TEST
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                    ClockRenderProbe.durationStart = $0
                }
                #endif
        } content: {
                VStack(spacing: gap) {
                    if typeSize.isAccessibilitySize {
                        Text(Design.focusDuration).font(titleFont).accessibilityAddTraits(.isHeader)
                    }
                    taskMenu
                    ChoiceSegments(label: "Timer", options: [false, true], selection: $countUp) {
                        $0 ? "Count up" : "Countdown"
                    }
                    if !countUp {
                        dial
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: typeSize.isAccessibilitySize ? 2 : 4)) {
                            ForEach([5, 15, 25, 45], id: \.self) { value in
                                DurationPreset(minutes: value, selected: minutes == value) {
                                    typing = false
                                    duration = String(value)
                                }
                            }
                        }
                    }
                    if store.plan.rest > 0 && !countUp {
                        Toggle("Skip breaks for this session", isOn: $skipBreaks)
                    }
                    if changed {
                        Text("This task changed. Choose a task again.").foregroundStyle(Design.danger(scheme))
                    } else if countUp {
                        Text("Track elapsed time until you stop. No automatic breaks.").foregroundStyle(Design.muted(scheme))
                    } else if let minutes {
                        Text(store.plan.focusPreview(minutes, skipBreaks: skip))
                            .font(detailFont).foregroundStyle(Design.muted(scheme))
                            #if os(macOS)
                            .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.center)
                            #if FOCUS_SMOKE_TEST
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                                ClockRenderProbe.durationPreview = $0
                            }
                            #endif
                            #endif
                    } else {
                        Text(Design.durationRange).foregroundStyle(Design.danger(scheme))
                    }
                    if !error.isEmpty { Text(error).foregroundStyle(Design.danger(scheme)) }
                }.padding(.vertical, 6).padding(.horizontal, 4)
        }.foregroundStyle(Design.ink(scheme)).background(Design.canvas(scheme))
            .disabled(starting).interactiveDismissDisabled(starting)
            .onAppear { countUp = store.preferredMinutes == 0; select(nil) }
            #if os(macOS)
                .toggleStyle(MacFormSwitch()).font(actionFont)
                .frame(width: 440, height: 500)
                #if FOCUS_SMOKE_TEST
                .onChange(of: typeSize) { _, size in
                    if size.isAccessibilitySize {
                        typing = false
                        duration = "1440"
                    }
                }
                #endif
            #else
                .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(480), .large]).presentationDragIndicator(.visible)
            #endif
    }
}

struct Preferences: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    private enum Input { case url, token }
    @FocusState private var input: Input?
    #if os(iOS)
        @AppStorage("previewBuild") private var previewBuild = 0
    #endif
    @ObservedObject var store: Store
    @State var url: String
    @Binding var presented: Bool
    let syncFirst: Bool
    @State private var atTop = true
    private enum Discard { case reset, back }
    @State private var discard: Discard?
    @State private var saving = false
    @State private var token = ""
    @State private var syncError = ""
    private func dismiss() { presented = false }
    private var editingSync: Bool { url != store.plan.url || !token.isEmpty }
    private func back() {
        guard !saving else { return }
        if editingSync {
            discard = .back
        } else { dismiss() }
    }
    private func saveSync() {
        guard !saving && editingSync else { return }
        saving = true
        syncError = ""
        store.send("connect", ["url": url.trimmingCharacters(in: .whitespacesAndNewlines), "token": token],
                   success: {
                       // A saved configuration still needs a server response.
                       // Keep this section visible as the engine verifies it.
                       input = nil
                       url = store.plan.url
                       token = ""
                       saving = false
                   }, failure: { message in
                       saving = false
                       syncError = message
                   })
    }

    var body: some View {
        #if os(iOS)
        let title = Text("Settings").font(Design.pageHeading).accessibilityAddTraits(.isHeader)
            .padding(.horizontal, 20).padding(.top, 12)
        let close = BackToPlan(action: back).padding(.horizontal)
        #endif
        Group {
            #if os(iOS)
                ScrollStage {
                    VStack(alignment: .leading, spacing: 0) {
                        close.keyboardShortcut(.cancelAction)
                        if input == nil { title }
                    }.frame(maxWidth: Design.desktopWidth, alignment: .leading)
                } footer: { EmptyView() } pages: { _ in
                    settingsForm.frame(maxWidth: Design.desktopWidth)
                }
            #else
                MacScrollStage {
                    HStack(spacing: 12) {
                        Text("Settings").font(Design.pageHeading).accessibilityAddTraits(.isHeader)
                        Spacer()
                        // Keep the label legible as enabled switches scroll behind the blur.
                        BackToPlan(foreground: scheme == .dark ? Color.white : Design.ink(scheme), action: back)
                            .keyboardShortcut(.cancelAction)
                    }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 10)
                        .frame(maxWidth: Design.desktopWidth)
                } footer: { EmptyView() } pages: { _ in
                    ScrollView {
                        settingsForm
                            .onGeometryChange(for: Bool.self) { proxy in
                                proxy.frame(in: .scrollView).minY >= -1
                            } action: { atTop = $0 }
                            .padding(.horizontal, 20).padding(.bottom, 20)
                            .frame(maxWidth: Design.desktopWidth)
                            .background { MacScrollDocument(revision: store.plan.serial).frame(width: 1, height: 1) }
                    }
                }
            #endif
        }
        .onChange(of: store.anytimeOpened) { _, request in
            if request != nil && !editingSync && !saving { dismiss() }
        }
        .onChange(of: url) { _, _ in syncError = "" }
        .onChange(of: token) { _, _ in syncError = "" }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { Design.canvas(scheme).ignoresSafeArea() }
        .foregroundStyle(Design.ink(scheme))
        .modifier(PagePull(expanded: Binding(get: { presented }, set: { if !$0 { back() } }),
                           preview: .constant(true), atTop: atTop && input == nil && !saving))
        .accessibilityAction(.escape, back)
        #if os(macOS)
            .onExitCommand { back() }
        #endif
        .disabled(saving)
        .alert(Design.discardChanges, isPresented: Binding(
            get: { discard != nil }, set: { if !$0 { discard = nil } }
        ), presenting: discard) { intent in
            Button("Discard", role: .destructive) {
                if intent == .reset {
                    input = nil
                    url = store.plan.url
                    token = ""
                } else { dismiss() }
            }
            Button(Design.keepEditing, role: .cancel) {}
        }
    }

    #if os(macOS)
    private var focusSettings: some View {
        MacFormGroup {
            MacChoiceRow(label: "Default timer", options: [5, 10, 15, 20, 25, 30, 45, 60, 90, 0],
                         selection: $store.preferredMinutes) {
                $0 == 0 ? "Count up" : Design.durationText($0)
            }
            Text(store.preferredMinutes == 0 ? "Count up until you stop. Automatic breaks are off for this timer."
                 : "Tasks with an estimate use it for their countdown.")
                .font(Design.detailLabel).foregroundStyle(Design.muted(scheme)).padding(.bottom, 8)
            MacFormDivider()
            Text(Design.breakAfter).padding(.top, 8)
            ChoiceSegments(label: Design.breakAfter, options: [0, 5, 10], selection: Binding(
                get: { store.plan.rest },
                set: { store.send("rest", ["minutes": $0]) })
            ) { $0 == 0 ? "Off" : "\($0) min" }
            Toggle("Break every 30 min", isOn: Binding(
                get: { store.plan.rest > 0 && store.plan.intervals },
                set: { store.send("intervals", ["value": $0]) }))
                .disabled(store.plan.rest == 0)
            if store.plan.intervals && store.plan.rest > 0 {
                Text("Longer sessions resume automatically after each break until focus time runs out.")
                    .font(Design.detailLabel).foregroundStyle(Design.muted(scheme)).padding(.bottom, 8)
            }
            MacFormDivider()
            Toggle("Keep tasks open", isOn: Binding(
                get: { store.plan.keepOpen }, set: { store.send("keepOpen", ["value": $0]) }))
            Text("When time runs out, leave the task open until you finish it.")
                .font(Design.detailLabel).foregroundStyle(Design.muted(scheme)).padding(.bottom, 4)
        }
    }

    private var settingsForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            if syncFirst { syncSection }
            focusSettings
            MacFormGroup {
                Toggle("Hide timer digits", isOn: $store.hideTime)
                MacFormDivider()
                Toggle(Design.timerSounds, isOn: Binding(
                    get: { store.plan.sounds }, set: { store.send("sounds", ["value": $0]) }))
                MacFormDivider()
                DisclosureGroup("Silence distractions") { quietInstructions }
                    .frame(minHeight: Design.desktopTarget)
            }
            MacFormGroup {
                let goals = Set([0, 25, 30, 60, 90, 120, 180, 240, store.plan.goal])
                MacChoiceRow(label: "Daily focus goal", options: goals.sorted(), selection: Binding(
                    get: { store.plan.goal }, set: { store.send("goal", ["minutes": $0]) })
                ) { $0 == 0 ? "Off" : Design.durationText($0) }
                MacFormDivider()
                Toggle(Design.anytimeReminder, isOn: Binding(
                    get: { store.plan.reminder >= 0 },
                    set: { store.send("reminder", ["minute": $0 ? 540 : -1]) }))
                if store.plan.reminder >= 0 {
                    DatePicker("Reminder time", selection: reminderTime, displayedComponents: .hourAndMinute)
                        .frame(minHeight: Design.desktopTarget)
                }
            }
            MacFormGroup {
                QuickShortcutSetting(panel: store.quickPanel)
            }
            if !syncFirst { syncSection }
            if !store.error.isEmpty && store.error != store.plan.syncDetail {
                Text(store.error).foregroundStyle(Design.danger(scheme))
            }
        }
    }
    #else
    private var settingsForm: some View {
        Form {
            if syncFirst { syncSection }
            Section(Design.breakAfter) {
                ChoiceSegments(label: Design.breakAfter, options: [0, 5, 10], selection: Binding(
                    get: { store.plan.rest },
                    set: { store.send("rest", ["minutes": $0]) })
                ) { $0 == 0 ? "Off" : "\($0) min" }
                    .background { if !syncFirst { ScrollTop(atTop: $atTop) } }
                Toggle("Break every 30 min", isOn: Binding(
                    get: { store.plan.rest > 0 && store.plan.intervals },
                    set: { store.send("intervals", ["value": $0]) }))
                    .disabled(store.plan.rest == 0)
                if store.plan.intervals && store.plan.rest > 0 {
                    Text("Longer sessions resume automatically after each break until focus time runs out.")
                        .font(Design.detailLabel).foregroundStyle(Design.muted(scheme))
                }
            }.listRowBackground(Design.surface(scheme))
            Section("Focus") {
                Picker("Default timer", selection: $store.preferredMinutes) {
                    ForEach([5, 10, 15, 20, 25, 30, 45, 60, 90], id: \.self) { minutes in
                        Text(Design.durationText(minutes)).tag(minutes)
                    }
                    Text("Count up").tag(0)
                }.pickerStyle(.menu)
                Text(store.preferredMinutes == 0 ? "Count up until you stop. Automatic breaks are off for this timer."
                     : "Tasks with an estimate use it for their countdown.")
                    .font(Design.detailLabel).foregroundStyle(Design.muted(scheme))
                Toggle("Hide timer digits", isOn: $store.hideTime)
                Toggle(isOn: Binding(get: { store.plan.keepOpen },
                                     set: { store.send("keepOpen", ["value": $0]) })) {
                    Text("Keep tasks open")
                    Text("When time runs out, leave the task open until you finish it.")
                }
                Picker("Daily focus goal", selection: Binding(
                    get: { store.plan.goal },
                    set: { store.send("goal", ["minutes": $0]) })
                ) {
                    let choices = Set([0, 25, 30, 60, 90, 120, 180, 240, store.plan.goal])
                    ForEach(choices.sorted(), id: \.self) { minutes in
                        Text(minutes == 0 ? "Off" : Design.durationText(minutes)).tag(minutes)
                    }
                }.pickerStyle(.menu)
                Toggle(Design.timerSounds, isOn: Binding(
                    get: { store.plan.sounds },
                    set: { store.send("sounds", ["value": $0]) }))
                DisclosureGroup("Silence distractions") { quietInstructions }
            }.listRowBackground(Design.surface(scheme))
            Section("Reminders") {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                layout {
                    Toggle(Design.anytimeReminder, isOn: Binding(
                        get: { store.plan.reminder >= 0 },
                        set: { store.send("reminder", ["minute": $0 ? 540 : -1]) }))
                    if store.plan.reminder >= 0 {
                        DatePicker(Design.anytimeReminder, selection: reminderTime,
                                   displayedComponents: .hourAndMinute).labelsHidden()
                    }
                }
            }.listRowBackground(Design.surface(scheme))
            if !syncFirst { syncSection }
            #if os(iOS)
                if previewBuild > PreviewUpdates.installed {
                    Section("Update available") {
                        Link("View the new iOS preview", destination: PreviewUpdates.release)
                        Text("Device previews require Apple signing.").foregroundStyle(Design.muted(scheme))
                    }.listRowBackground(Design.surface(scheme))
                }
            #endif
            if !store.error.isEmpty && store.error != store.plan.syncDetail {
                Text(store.error).foregroundStyle(Design.danger(scheme))
            }
        }.formStyle(.grouped).fontWeight(.regular).textCase(nil)
            .scrollContentBackground(.hidden).background(Design.canvas(scheme))
            .scrollDismissesKeyboard(.interactively)
    }
    #endif

    private var quietInstructions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(appName) can’t turn on Do Not Disturb. Open Control Center → Focus and choose a duration next to Do Not Disturb.")
            #if os(iOS)
                Text("For automatic quiet while using \(appName), go to Settings → Focus, choose a Focus, then Add Schedule → App → \(appName).")
            #else
                Text("For automatic quiet while using \(appName), go to System Settings → Focus, choose a Focus, then Add Schedule → App → \(appName).")
            #endif
            Text("This follows the app, including planning and breaks. Allow notifications from \(appName) in that Focus for timer alerts.")
        }.font(Design.detailLabel).foregroundStyle(Design.muted(scheme))
    }

    private var syncStatus: String {
        let plan = store.plan
        if !plan.issue.isEmpty && plan.status == "Live" { return plan.syncLabel }
        if plan.url.isEmpty { return plan.status }
        if plan.syncVerified || plan.status == "Live" { return "\(plan.status) · Server verified" }
        return "Saved · " + (plan.status == "Sending" ? "Checking…" : plan.status)
    }

    private var syncSection: some View {
        #if os(macOS)
        MacFormGroup { syncFields }
        #else
        Section { syncFields }.listRowBackground(Design.surface(scheme))
        #endif
    }

    @ViewBuilder private var syncFields: some View {
            LabeledContent(Design.syncDevices, value: syncStatus)
                #if os(iOS)
                    .background { if syncFirst { ScrollTop(atTop: $atTop) } }
                #else
                    .frame(minHeight: Design.desktopTarget)
                #endif
            Text(store.plan.issue.isEmpty ? store.plan.syncDetail : store.plan.issue).font(Design.detailLabel)
                .foregroundStyle(store.plan.syncNeedsAttention ? Design.pauseSignal(scheme) : Design.muted(scheme))
            #if os(iOS)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Server URL").font(Design.actionLabel).accessibilityHidden(true)
                    serverField.textInputAutocapitalization(.never).keyboardType(.URL)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Pairing token").font(Design.actionLabel).accessibilityHidden(true)
                    tokenField.textInputAutocapitalization(.never)
                }
            #else
                MacFormDivider()
                LabeledContent("Server URL") {
                    serverField.labelsHidden().frame(maxWidth: 320)
                }.frame(minHeight: Design.desktopTarget)
                LabeledContent("Pairing token") {
                    tokenField.labelsHidden().frame(maxWidth: 320)
                }.frame(minHeight: Design.desktopTarget)
            #endif
            if !store.plan.url.isEmpty {
                Text(Design.disconnectHint).font(Design.detailLabel).foregroundStyle(Design.muted(scheme))
            }
            if !syncError.isEmpty {
                Text(syncError).foregroundStyle(Design.danger(scheme))
            }
            if editingSync {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
                layout {
                    Button("Cancel") { discard = .reset }.formAction()
                    Spacer()
                    Button(url.isEmpty && token.isEmpty ? "Disconnect" : "Save sync", action: saveSync)
                        .formAction(primary: true).keyboardShortcut(.defaultAction)
                }.buttonStyle(.bordered)
            }
    }

    private var reminderTime: Binding<Date> {
        Binding(get: {
            let time = max(0, store.plan.reminder)
            return Calendar.current.date(bySettingHour: time / 60, minute: time % 60, second: 0, of: .now) ?? .now
        }, set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            store.send("reminder", ["minute": (parts.hour ?? 0) * 60 + (parts.minute ?? 0)])
        })
    }

    private var serverField: some View {
        TextField("Server URL", text: $url, prompt: Text("https://sync.example.com"))
            .autocorrectionDisabled().focused($input, equals: .url).submitLabel(.next)
            .onSubmit { input = .token }
    }

    private var tokenField: some View {
        let prompt = store.plan.status == "Check token" ? "Enter the correct token"
            : store.plan.url.isEmpty ? "Enter token" : "Replace saved token"
        return SecureField("Pairing token", text: $token, prompt: Text(prompt))
            .focused($input, equals: .token).submitLabel(.done)
            .onSubmit { input = nil }
    }
}
