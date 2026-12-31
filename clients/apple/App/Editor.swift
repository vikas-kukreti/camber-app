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

    var needsDateReview: Bool { !day.isEmpty && day < Date.now.day }
}

struct Editor: View {
    @ObservedObject var store: Store
    private let original: Item
    private let didSave: (() -> Void)?
    @State private var item: Item
    @State private var duration: String
    #if os(macOS)
    @State private var customEstimate: Bool
    @FocusState private var timeFocused: Bool
    #endif
    @State private var detailsVisible = false
    @State private var contentVisible: Bool
    #if os(iOS)
    @ScaledMetric(relativeTo: .body) private var notesHeight: CGFloat = 76
    #endif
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
        #if os(macOS)
        _customEstimate = State(initialValue: item.minutes > 0 && !Design.presets.contains(item.minutes))
        #endif
        self.sourceDay = sourceDay
        self.upcoming = upcoming
        self.selected = selected
    }

    private var dirty: Bool { item.cleaned != original.cleaned || minutes != original.minutes }
    private var minutes: Int? {
        let value = duration.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return 0 }
        #if os(macOS)
        guard let minutes = Int(value), (1...1440).contains(minutes) else { return nil }
        return minutes
        #else
        return Int(value)
        #endif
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
        macSchedule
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
    private var repeatRule: Binding<String> {
        Binding(get: { item.repeat }, set: { item.setRepeat($0, defaultDay: defaultDay) })
    }
    #if os(iOS)
    private var repeatPicker: some View {
        ChoiceRow(label: "Repeat", options: Item.repeatOptions, selection: repeatRule, title: Item.repeatLabel)
            .listRowInsets(EdgeInsets(top: 2, leading: Design.groupInset, bottom: 2, trailing: Design.groupInset))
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
                deleteTask.sheetFrame("delete")
                Spacer()
            #endif
            Button("Cancel") {
                if dirty { confirmDiscard = true } else { dismiss() }
            }.formAction().keyboardShortcut(.cancelAction)
                #if os(macOS)
                .sheetFrame("cancel").padding(.trailing, Design.controlGap)
                #endif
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
                #if os(macOS)
                .sheetFrame("save")
                #endif
        }
    }
    private var titleInForm: Bool { typeSize >= .xxLarge || (item.id.isEmpty && title != Design.newTask) }
    private var scheduleSummary: some View {
        DetailDisclosure(title: item.dateLabel + (item.details.isEmpty ? "" : " · " + item.details), symbol: "calendar") {
            input = nil
            detailsVisible = true
        }.accessibilityHint(Design.taskOptions).help(Design.taskOptions)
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
        macFields
        #else
        Form {
            Section {
                if titleInForm { Text(title).font(Design.sectionHeading).accessibilityAddTraits(.isHeader) }
                TextField("Task name", text: $item.title, prompt: Text(Design.titleHint))
                    .labelsHidden().focused($input, equals: .title)
                    .font(Design.summaryHeading)
                    .accessibilityLabel("Task name")
                    .accessibilityHint(item.nameTooLong ? Design.shortenTitle : "")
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
        DetailDisclosure(title: "Notes and subtasks", symbol: "checklist", expanded: contentVisible) {
            input = nil
            contentVisible.toggle()
        }.accessibilityValue(contentVisible ? "Expanded" : "Collapsed")
        #if os(macOS)
        .sheetFrame("details")
        #endif

        if contentVisible {
            TextEditor(text: $item.notes)
                .focused($input, equals: .notes)
                .scrollContentBackground(.hidden)
                .contentMargins(.vertical, 0)
                #if os(iOS)
                .font(.body).frame(height: notesHeight)
                #else
                .font(macActionFont).frame(height: typeSize.desktopPointSize(76))
                #endif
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
                #if os(macOS)
                .padding(8).fieldSurface(scheme, focused: input == .notes)
                .sheetFrame("notes")
                #endif
            if item.notesTooLong { Text(Item.shortenNotes).foregroundStyle(Design.danger(scheme)) }
            if !item.id.isEmpty || !item.resumeNote.isEmpty {
                TextField(Design.resumeNote, text: $item.resumeNote, axis: .vertical)
                    .focused($input, equals: .resumeNote).lineLimit(1...4)
                    #if os(macOS)
                    .textFieldStyle(.plain).padding(.horizontal, 12).frame(minHeight: Design.desktopTarget)
                    .fieldSurface(scheme, focused: input == .resumeNote)
                    #endif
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
                Text(Item.subtaskCountHint).font(typeSize.formFont(Design.detailLabel, size: Design.metadata))
                    .foregroundStyle(Design.muted(scheme))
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
                CompletionButton(name: name, done: subtask.done, font: .title3) { row.wrappedValue.done.toggle() }
                    .foregroundStyle(subtask.done ? Design.focusSignal(scheme) : Design.muted(scheme))
                    .accessibilityValue(subtask.done ? "Completed" : "Open")
                TextField("Subtask", text: row.title, prompt: Text("Subtask"))
                    .textFieldStyle(.plain).labelsHidden().accessibilityLabel("Subtask")
                    .accessibilityHint(subtask.nameTooLong ? Item.shortenSubtask : "")
                    .focused($input, equals: .subtask(subtask.id))
                    .foregroundStyle(subtask.done ? Design.muted(scheme) : Design.ink(scheme))
                    .frame(maxWidth: .infinity, minHeight: Design.controlTarget).help(name)
                    #if os(macOS)
                    .padding(.horizontal, 10).fieldSurface(scheme, focused: input == .subtask(subtask.id))
                    #endif
                    .submitLabel(.next)
                    .onSubmit {
                        guard let index = item.subtasks.firstIndex(where: { $0.id == subtask.id }) else { return }
                        if index + 1 < item.subtasks.count { input = .subtask(item.subtasks[index + 1].id) }
                        else if item.subtasks[index].trimmedTitle.isEmpty { input = nil }
                        else { addSubtask() }
                    }
                IconButton(label: "Remove " + name, symbol: "minus.circle", hint: "Remove subtask") {
                    if input == .subtask(subtask.id) { input = nil }
                    item.subtasks.removeAll { $0.id == subtask.id }
                }.foregroundStyle(Design.muted(scheme))
            }
            if subtask.nameTooLong { Text(Item.shortenSubtask).foregroundStyle(Design.danger(scheme)) }
        }
    }

    #if os(iOS)
    @ViewBuilder private var durationFields: some View {
        DurationPresets(label: "Estimate", options: Design.presets, minutes: minutes) { length in
            duration = String(length)
            input = nil
        }
        LabeledContent("Estimate") {
            HStack(spacing: 4) {
                TextField("Optional", text: $duration)
                    .focused($input, equals: .minutes)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing).frame(maxWidth: 90)
                    .accessibilityLabel("Minutes")
                    .accessibilityHint(invalidMinutes ? Design.durationRange : "")
                    .keyboardType(.numberPad)
                Text("min").foregroundStyle(Design.muted(scheme))
                if !duration.isEmpty {
                    IconButton(label: "Clear estimate", symbol: "xmark.circle") { duration = ""; input = nil }
                }
            }.frame(minHeight: Design.controlTarget)
        }
        if invalidMinutes { Text(Design.durationRange).foregroundStyle(Design.danger(scheme)) }
        else if let minutes, minutes > 0, store.plan.rest > 0 && store.preferredMinutes != 0 {
            Text(store.plan.focusPreview(minutes)).font(Design.detailLabel).foregroundStyle(Design.muted(scheme))
        }
    }
    #endif
}

#if os(macOS)
private extension Editor {
    var macActionFont: Font { typeSize.formFont(Design.actionLabel, size: Design.actionLabelSize) }
    var macDetailFont: Font { typeSize.formFont(Design.detailLabel, size: Design.metadata) }

    func fieldLabel(_ title: String) -> some View {
        Text(title).font(macDetailFont).foregroundStyle(Design.muted(scheme)).accessibilityHidden(true)
    }

    var macFields: some View {
        ScrollSheet(vertical: 12, spacing: 10) {
            Text(title).font(typeSize.formFont(Design.summaryHeading, size: Design.summaryTitle))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 6).frame(maxWidth: .infinity, alignment: .leading)
        } footer: {
            actions
        } content: {
            VStack(alignment: .leading, spacing: Design.groupInset) {
                VStack(alignment: .leading, spacing: 6) {
                    fieldLabel("Task name")
                    TextField("Task name", text: $item.title, prompt: Text(Design.titleHint))
                        .labelsHidden().textFieldStyle(.plain)
                        .font(typeSize.formFont(Design.taskHeading, size: Design.taskTitle))
                        .focused($input, equals: .title).accessibilityLabel("Task name")
                        .accessibilityHint(item.nameTooLong ? Design.shortenTitle : "")
                        .padding(.horizontal, 12).frame(minHeight: Design.desktopTarget)
                        .background {
                            Color.clear.contentShape(Rectangle()).onTapGesture { input = .title }
                                .accessibilityHidden(true)
                        }
                        .fieldSurface(scheme, focused: input == .title).onSubmit(save)
                        .sheetFrame("name")
                    if item.nameTooLong { Text(Design.shortenTitle).foregroundStyle(Design.danger(scheme)) }
                    taskContent
                    if !showDetails { scheduleSummary }
                }
                if showDetails {
                    schedule
                    macEstimate
                }
            }
        }
        .font(macActionFont).foregroundStyle(Design.ink(scheme)).background(Design.canvas(scheme))
        .frame(width: 480, height: expanded ? 500 : 290)
        #if FOCUS_SMOKE_TEST
        .onChange(of: item, initial: true) { _, task in ClockRenderProbe.editorTask = task }
        .onChange(of: duration, initial: true) { _, text in ClockRenderProbe.editorDuration = text }
        .onChange(of: canSave, initial: true) { _, enabled in ClockRenderProbe.editorCanSave = enabled }
        .onChange(of: input, initial: true) { _, field in ClockRenderProbe.editorTypingMinutes = field == .minutes }
        #endif
        .task {
            // AppKit initially selects the first field in a sheet. Leave
            // existing names at rest until the user chooses to edit them.
            if !item.id.isEmpty {
                await Task.yield()
                if input == .title { input = nil }
            }
        }
    }

    func scheduleField<Control: View>(_ title: String, focused: Bool = false,
                                     @ViewBuilder control: () -> Control) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel(title)
            control().font(macDetailFont).padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: Design.desktopTarget)
                .fieldSurface(scheme, focused: focused)
                .sheetFrame(title)
        }
    }

    var macSchedule: some View {
        VStack(alignment: .leading, spacing: Design.controlGap) {
            AdaptiveRow(spacing: Design.controlGap) {
                scheduleField("Date") {
                    MacDayPicker(selection: day, inbox: item.day.isEmpty, clear: { item.moveToInbox() }, field: true)
                }
                scheduleField("Time", focused: timeFocused) {
                    if item.minute == nil {
                        Button {
                            hasTime.wrappedValue = true
                            Task { @MainActor in
                                await Task.yield()
                                if item.minute != nil { timeFocused = true }
                            }
                        } label: {
                            HStack {
                                Text("Anytime")
                                Spacer(minLength: 2)
                                Image(systemName: "clock").controlSymbol()
                            }.frame(minHeight: Design.desktopTarget)
                        }.buttonStyle(Press()).accessibilityLabel("Set time").accessibilityValue("Anytime")
                    } else {
                        HStack(spacing: 0) {
                            DatePicker("Time", selection: start, displayedComponents: .hourAndMinute)
                                .labelsHidden().datePickerStyle(.field).fixedSize().focused($timeFocused)
                                .frame(minHeight: Design.desktopTarget)
                                .background {
                                    Color.clear.contentShape(Rectangle()).onTapGesture { timeFocused = true }
                                        .accessibilityHidden(true)
                                }
                            Spacer(minLength: 0)
                            IconButton(label: "Clear time", symbol: "xmark.circle") { hasTime.wrappedValue = false }
                                .foregroundStyle(Design.muted(scheme)).sheetFrame("clearTime")
                        }
                    }
                }
                scheduleField("Repeat") {
                    Menu {
                        Picker("Repeat", selection: repeatRule) {
                            ForEach(Item.repeatOptions, id: \.self) { rule in Text(Item.repeatLabel(rule)).tag(rule) }
                        }.labelsHidden().pickerStyle(.inline)
                    } label: {
                        HStack {
                            Text(item.repeat == "none" ? "Never" : Item.repeatLabel(item.repeat))
                            Spacer(minLength: 2)
                            Image(systemName: "chevron.down").font(.system(size: 12)).controlSymbol()
                        }.frame(minHeight: Design.desktopTarget)
                    }.controlMenu().accessibilityLabel("Repeat").accessibilityValue(Item.repeatLabel(item.repeat))
                }
            }
            scheduleHint.font(macDetailFont)
        }
    }

    var macEstimate: some View {
        // Give Custom room for the word, then let the other five share the
        // remaining width. At larger sizes keep a stable, two-row grid.
        let columns = typeSize.isAccessibilitySize
            ? Array(repeating: GridItem(.flexible()), count: 3)
            : Array(repeating: GridItem(.flexible()), count: Design.presets.count + 1) + [GridItem(.fixed(84))]
        return VStack(alignment: .leading, spacing: 6) {
            fieldLabel("Estimate")
            LazyVGrid(columns: columns, spacing: Design.controlGap) {
                ForEach([0] + Design.presets, id: \.self) { value in
                    PresetButton(label: value == 0 ? "None" : "\(value)m",
                                 selected: !customEstimate && minutes == value, keyboardSelectable: true) {
                        customEstimate = false
                        duration = value == 0 ? "" : String(value)
                        input = nil
                    }.accessibilityLabel(value == 0 ? "No estimate" : "\(value) minutes")
                        .sheetFrame("estimate-\(value)")
                }
                PresetButton(label: "Custom", selected: customEstimate, keyboardSelectable: true) {
                    customEstimate = true
                    // Install the conditional field before asking AppKit for focus.
                    Task { @MainActor in
                        await Task.yield()
                        if customEstimate { input = .minutes }
                    }
                }.sheetFrame("estimate-custom")
            }.accessibilityElement(children: .contain).accessibilityLabel("Estimate")
            if customEstimate {
                HStack(spacing: Design.controlGap) {
                    TextField("Custom minutes", text: $duration, prompt: Text("1–1,440"))
                        .labelsHidden().textFieldStyle(.plain)
                        .focused($input, equals: .minutes).accessibilityLabel("Custom minutes")
                        .accessibilityHint(invalidMinutes ? Design.durationRange : "Leave blank for no estimate.")
                        .onSubmit(save)
                    Text("min").foregroundStyle(Design.muted(scheme))
                }.padding(.horizontal, 12).frame(minHeight: Design.desktopTarget)
                    .background {
                        Color.clear.contentShape(Rectangle()).onTapGesture { input = .minutes }
                            .accessibilityHidden(true)
                    }
                    .fieldSurface(scheme, focused: input == .minutes).sheetFrame("minutes")
            }
            if invalidMinutes {
                Text(Design.durationRange).font(macDetailFont).foregroundStyle(Design.danger(scheme))
                    .sheetFrame("estimateError")
            } else if let minutes, minutes > 0, store.plan.rest > 0 && store.preferredMinutes != 0 {
                Text("Focus timer: \(store.plan.breakPreview(minutes))")
                    .font(macDetailFont).foregroundStyle(Design.muted(scheme))
            }
        }
    }
}
#endif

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
    private var actionFont: Font { typeSize.formFont(Design.actionLabel, size: Design.actionLabelSize) }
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
                .fieldSurface(scheme)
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
                    .accessibilityHint(minutes == nil ? Design.durationRange : "")
                    #if os(iOS)
                        .keyboardType(.numberPad)
                    #else
                        .sheetFrame("focusMinutes")
                    #endif
                #if os(iOS)
                // The error supplies the unit. Keep the field and range
                // together even above a short phone's number pad.
                if minutes != nil { Text("minutes").font(detailFont).foregroundStyle(Design.muted(scheme)) }
                #else
                Text("minutes").font(detailFont).foregroundStyle(Design.muted(scheme))
                #endif
            }.frame(maxWidth: 166)
            adjust(5)
        }
    }

    var body: some View {
        #if os(iOS)
        ScrollViewReader { reader in
            GeometryReader { sheet in
                durationSheet
                    .onChange(of: typing && minutes == nil) { _, invalid in
                        if invalid {
                            reader.scrollTo("duration.entry")
                        } else if typing, !countUp, !changed, !typeSize.isAccessibilitySize,
                                  sheet.size.height >= 8 * Design.mobileTarget {
                            // Reveal a wrapped preview only when the dial can
                            // stay in view. Leave very short sheets on the input.
                            reader.scrollTo("duration.preview")
                        }
                    }
                    .onChange(of: sheet.size.height) { _, _ in
                        // Validation can precede the keyboard's final size.
                        if typing && minutes == nil { reader.scrollTo("duration.entry") }
                    }
            }
        }
        #else
        durationSheet
        #endif
    }

    private var durationSheet: some View {
        #if os(macOS)
        // Leave the default break preview clear of the pinned Start button.
        // Multiline previews and validation still scroll with the fields.
        let inset: CGFloat = 14
        let gap: CGFloat = 10
        #else
        // Reclaim space between rows on a regular phone with the number
        // pad up. Preserve every 48-point target and the pinned action gap.
        let compact = typing && !typeSize.isAccessibilitySize
        let inset: CGFloat = compact ? 12 : 16
        let gap: CGFloat = compact ? 6 : 10
        #endif
        return ScrollSheet(vertical: inset) {
            HStack {
                if !typeSize.isAccessibilitySize {
                    Text(Design.focusDuration).font(titleFont).accessibilityAddTraits(.isHeader)
                }
                Spacer()
                Button("Cancel") { dismiss() }.formAction().keyboardShortcut(.cancelAction)
                    #if os(iOS)
                    .accessibilityIdentifier("duration.cancel")
                    .accessibilityActivationPoint(.center)
                    #endif
            }
            #if os(iOS)
            // At accessibility sizes Cancel is the only header element.
            // Keep its activation point on the button, outside the spacer.
            .accessibilityElement(children: .contain)
            #endif
        } footer: {
            Button(action: start) {
                Label(Design.startFocus, systemImage: "play.fill")
                    .font(typeSize.formFont(Design.sectionHeading, size: Design.sectionTitle))
                    .frame(maxWidth: .infinity, minHeight: Design.mobileTarget)
                    .primaryCapsule(scheme)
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
                        #if os(iOS)
                        VStack(spacing: 6) {
                            dial
                            if minutes == nil {
                                Text(Design.durationRange).font(detailFont).foregroundStyle(Design.danger(scheme))
                                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                            }
                        }.id("duration.entry")
                        #else
                        dial
                        #endif
                        DurationPresets(label: Design.focusDuration, options: Design.focusPresets, minutes: minutes) { value in
                            typing = false
                            duration = String(value)
                        }
                    }
                    if store.plan.rest > 0 && !countUp {
                        Toggle("Skip breaks for this session", isOn: $skipBreaks)
                            #if os(iOS)
                            .frame(minHeight: Design.mobileTarget)
                            #endif
                    }
                    if changed {
                        Text("This task changed. Choose a task again.").foregroundStyle(Design.danger(scheme))
                    } else if countUp {
                        Text("Track elapsed time until you stop. No automatic breaks.").foregroundStyle(Design.muted(scheme))
                    } else if let minutes {
                        let preview = store.plan.focusPreview(minutes, skipBreaks: skip)
                        #if os(macOS)
                        // If the whole estimate won't fit, wrap at the addition
                        // sign so the number of breaks stays with its duration.
                        ViewThatFits(in: .horizontal) {
                            Text(preview).fixedSize()
                            Text(preview.replacingOccurrences(of: " + ", with: "\n+ "))
                        }
                            .font(detailFont).foregroundStyle(Design.muted(scheme))
                            .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.center)
                            .accessibilityElement(children: .ignore).accessibilityLabel(preview)
                            #if FOCUS_SMOKE_TEST
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                                ClockRenderProbe.durationPreview = $0
                            }
                            #endif
                        #else
                        Text(preview).font(detailFont).foregroundStyle(Design.muted(scheme))
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                            .id("duration.preview")
                        #endif
                    } else {
                        #if os(macOS)
                        Text(Design.durationRange).foregroundStyle(Design.danger(scheme)).sheetFrame("focusError")
                        #endif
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
                .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(520), .large]).presentationDragIndicator(.visible)
            #endif
    }
}

#if os(macOS)
// Navigation away from Settings is committed only after the form has
// checked for unsaved credentials, including keyboard and sidebar requests.
enum SettingsExit: Equatable {
    case previous, page(Destination), suggestions, month, search
}
#endif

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
    #if os(macOS)
        @Binding var exitRequest: SettingsExit?
        let layout: DesktopLayout
        @Environment(\.isEnabled) private var enabled
    #endif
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
                ScrollView {
                    settingsForm
                        .disabled(!enabled || saving)
                        .frame(width: layout.content)
                        #if FOCUS_SMOKE_TEST
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                            ClockRenderProbe.settingsForm = $0
                        }
                        #endif
                        // Share the header's physical inset. Centering in the
                        // clip view moves the form by half a legacy scroller.
                        .padding(.leading, layout.contentLeading - layout.sidebar)
                        .padding(.top, 4).padding(.bottom, 20)
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        .background { MacScrollDocument().frame(width: 1, height: 1) }
                }
                // Keep AppKit's scroll bar mounted while the timer lifts.
                // The form inherits the actual command gate above, and the
                // inactive plan already blocks hit testing and accessibility.
                .environment(\.isEnabled, true)
                .onChange(of: exitRequest) { _, request in
                    guard request != nil else { return }
                    if saving { exitRequest = nil } else { back() }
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
        #if os(iOS)
            .modifier(PagePull(expanded: Binding(get: { presented }, set: { if !$0 { back() } }),
                               preview: .constant(true), atTop: atTop && input == nil && !saving))
        #endif
        .accessibilityAction(.escape, back)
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
            Button(Design.keepEditing, role: .cancel) {
                #if os(macOS)
                exitRequest = nil
                #endif
            }
        }
    }

    private var breakOptions: some View {
        ChoiceSegments(label: Design.breakAfter, options: Design.breakPresets, selection: Binding(
            get: { store.plan.rest },
            set: { store.send("rest", ["minutes": $0]) })
        ) { $0 == 0 ? "Off" : "\($0) min" }
    }

    #if os(macOS)
    private var focusSettings: some View {
        MacFormGroup {
            ChoiceRow(label: "Default timer", options: [5, 10, 15, 20, 25, 30, 45, 60, 90, 0],
                         selection: $store.preferredMinutes) {
                $0 == 0 ? "Count up" : Design.durationText($0)
            }
            Text(store.preferredMinutes == 0 ? "Count up until you stop. Automatic breaks are off for this timer."
                 : "Tasks with an estimate use it for their countdown.")
                .font(Design.detailLabel).foregroundStyle(Design.muted(scheme)).padding(.bottom, 8)
            MacFormDivider()
            Text(Design.breakAfter).padding(.top, 8)
            breakOptions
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
                ChoiceRow(label: "Daily focus goal", options: goals.sorted(), selection: Binding(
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
                breakOptions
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
