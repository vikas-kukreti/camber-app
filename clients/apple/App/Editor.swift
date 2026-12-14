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

struct Editor: View {
    @ObservedObject var store: Store
    @State var item: Item
    let sourceDay: String
    var onSaved: (() -> Void)? = nil
    @FocusState private var enteringTitle: Bool
    @State private var confirmDelete = false
    @State private var saving = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dismiss) private var dismiss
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
    private var title: String { item.id.isEmpty ? "New task" : "Edit task" }
    private var canSave: Bool {
        !saving && !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (1...1440).contains(item.minutes)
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
        Section {
            #if os(macOS)
                LabeledContent("Day") {
                    MacDayPicker(selection: day, inbox: item.day.isEmpty, clear: { item.moveToInbox() })
                }
            #else
                repeatPicker
                Toggle("Schedule for a day", isOn: Binding(
                    get: { !item.day.isEmpty },
                    set: { enabled in
                        if enabled { item.day = defaultDay } else { item.moveToInbox() }
                    }))
                if !item.day.isEmpty { DatePicker("Day", selection: day, displayedComponents: .date) }
            #endif
            Toggle("Time slot", isOn: hasTime)
            if item.minute != nil {
                DatePicker("Start", selection: start, displayedComponents: .hourAndMinute)
            }
            #if os(macOS)
                repeatPicker
            #endif
        } footer: {
            if item.day.isEmpty {
                Text("Choose a time or repeat to set a start day. Otherwise, this task stays in Inbox.")
            }
        }
    }
    private var repeatPicker: some View {
        Picker("Repeat", selection: Binding(
            get: { item.repeat },
            set: { item.setRepeat($0, defaultDay: defaultDay) })
        ) {
            ForEach(Item.repeatOptions, id: \.self) { option in
                Text(Item.repeatLabel(option)).tag(option)
            }
        }.pickerStyle(.menu)
    }
    private func save() {
        guard canSave else { return }
        saving = true
        let previous = store.plan.tasks.first { $0.id == item.id }?.day
        store.save(item) {
            if item.day != sourceDay && item.day != previous { store.destination(item.day) }
            onSaved?()
            dismiss()
        }
    }
    @ViewBuilder private var deleteTask: some View {
        if !item.id.isEmpty {
            Button("Delete task", role: .destructive) { confirmDelete = true }
                .confirmationDialog("Delete this task?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete task", role: .destructive) {
                        store.act("delete", item)
                        dismiss()
                    }
                }
        }
    }
    private var actions: some View {
        HStack {
            #if os(macOS)
                deleteTask
                Spacer()
            #endif
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            #if os(iOS)
                Spacer()
                Text(title).font(.headline)
                Spacer()
            #endif
            Button("Save", action: save).buttonStyle(.borderedProminent).tint(forest)
                .keyboardShortcut(.defaultAction).disabled(!canSave)
        }
    }
    var body: some View {
        Form {
            Section {
                TextField("What needs doing?", text: $item.title).focused($enteringTitle).font(.headline)
                    .submitLabel(.done).onSubmit(save)
                HStack {
                    ForEach(Design.presets, id: \.self) { length in
                        Button {
                            item.minutes = length
                        } label: {
                            Text("\(length)m").font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: Design.desktopTarget)
                                .foregroundStyle(item.minutes == length ? Color.white : Color.primary)
                                .background(
                                    item.minutes == length ? forest : Color.secondary.opacity(0.1),
                                    in: Capsule())
                        }.buttonStyle(Press(radius: 22))
                            .accessibilityLabel("\(length) minutes")
                            .accessibilityAddTraits(item.minutes == length ? .isSelected : [])
                    }
                }
                LabeledContent(Design.focusDuration) {
                    HStack(spacing: 4) {
                        TextField("Minutes", value: $item.minutes, format: .number)
                            .labelsHidden().accessibilityLabel("Minutes")
                            .multilineTextAlignment(.trailing).frame(maxWidth: 90)
                            #if os(iOS)
                                .keyboardType(.numberPad)
                            #endif
                        Text("min").foregroundStyle(.secondary)
                    }
                }
            } header: {
                #if os(macOS)
                    Text(title)
                #endif
            }
            schedule
            if !store.error.isEmpty { Text(store.error).foregroundStyle(.red) }
            #if os(macOS)
                actions.buttonStyle(.bordered)
            #else
                deleteTask
            #endif
        }.formStyle(.grouped)
            .onAppear { enteringTitle = item.id.isEmpty }
            .onChange(of: store.error) { _, error in if !error.isEmpty { saving = false } }
            .animation(reduced ? nil : .snappy(duration: 0.2), value: item.minute == nil)
            .animation(reduced ? nil : .snappy(duration: 0.2), value: item.day.isEmpty)
            #if os(macOS)
                .frame(width: 460, height: 460)
            #else
                .safeAreaInset(edge: .top, spacing: 0) {
                    actions.padding(.horizontal, Design.mobileGutter).padding(.vertical, 12)
                        .background(.bar)
                }
            #endif
    }
}

struct Preferences: View {
    #if os(iOS)
        @AppStorage("previewBuild") private var previewBuild = 0
    #endif
    @ObservedObject var store: Store
    @State var url: String
    @State private var showSync = false
    @State private var token = ""
    @Environment(\.dismiss) private var dismiss
    private var editingSync: Bool { url != store.plan.url || !token.isEmpty }
    var body: some View {
        Form {
            Section("Break after focus") {
                Picker("Break after focus", selection: Binding(
                    get: { store.plan.rest },
                    set: { store.send("rest", ["minutes": $0]) })
                ) {
                    Text("Off").tag(0)
                    Text("5 min").tag(5)
                    Text("10 min").tag(10)
                }.pickerStyle(.segmented).labelsHidden()
            }
            Section {
                DisclosureGroup(isExpanded: $showSync) {
                    Text(store.plan.syncDetail).font(.callout).foregroundStyle(.secondary)
                    TextField("Server URL", text: $url).autocorrectionDisabled()
                        #if os(iOS)
                            .textInputAutocapitalization(.never).keyboardType(.URL)
                        #endif
                    SecureField("Pairing token", text: $token)
                    if !store.plan.url.isEmpty {
                        Text("Clear the URL to disconnect.").foregroundStyle(.secondary)
                    }
                } label: {
                    LabeledContent("Sync devices", value: store.plan.status)
                }
            }
            #if os(iOS)
                if previewBuild > PreviewUpdates.installed {
                    Section("Update available") {
                        Link("View the new iOS preview", destination: PreviewUpdates.release)
                        Text("Device previews require Apple signing.").foregroundStyle(.secondary)
                    }
                }
            #endif
            if !store.error.isEmpty { Text(store.error).foregroundStyle(.red) }
            HStack {
                if editingSync { Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction) }
                Spacer()
                Button(editingSync ? "Save sync" : "Done") {
                    if editingSync {
                        store.send("connect", ["url": url, "token": token]) { dismiss() }
                    } else { dismiss() }
                }.buttonStyle(.borderedProminent).tint(forest).keyboardShortcut(.defaultAction)
            }.buttonStyle(.bordered)
        }.formStyle(.grouped)
            #if os(macOS)
                .frame(width: 420, height: showSync ? 410 : 245)
                .onExitCommand { dismiss() }
            #endif
    }
}
