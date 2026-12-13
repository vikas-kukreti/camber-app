import SwiftUI

struct Editor: View {
    @ObservedObject var store: Store
    @State var item: Item
    @Environment(\.dismiss) private var dismiss
    private var day: Binding<Date> {
        Binding(get: { Date.localDay.date(from: item.day) ?? .now }, set: { item.day = $0.day })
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
    var body: some View {
        Form {
            TextField("Task", text: $item.title)
            Toggle(
                "Schedule",
                isOn: Binding(
                    get: { !item.day.isEmpty },
                    set: {
                        item.day = $0 ? Date.now.day : ""
                        if !$0 {
                            item.minute = nil
                            item.repeat = "none"
                        }
                    }))
            if !item.day.isEmpty {
                DatePicker("Day", selection: day, displayedComponents: .date)
                Toggle(
                    "Time slot",
                    isOn: Binding(get: { item.minute != nil }, set: { item.minute = $0 ? 540 : nil }))
                if item.minute != nil {
                    DatePicker("Start", selection: start, displayedComponents: .hourAndMinute)
                }
                Picker("Repeat", selection: $item.repeat) {
                    ForEach(["none", "daily", "weekdays", "weekly", "monthly", "yearly"], id: \.self) {
                        Text($0.capitalized)
                    }
                }
            }
            TextField("Focus minutes", value: $item.minutes, format: .number)
            if !store.error.isEmpty { Text(store.error).foregroundStyle(.red) }
            HStack {
                if !item.id.isEmpty {
                    Button("Delete", role: .destructive) {
                        store.act("delete", item)
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { store.save(item) { dismiss() } }.keyboardShortcut(.defaultAction)
                    .disabled(
                        item.title.trimmingCharacters(in: .whitespaces).isEmpty
                            || !(1...1440).contains(item.minutes))
            }.buttonStyle(.bordered)
        }.formStyle(.grouped)
            #if os(macOS)
                .frame(width: 440, height: 460)
            #endif
    }
}

struct Preferences: View {
    @ObservedObject var store: Store
    @State var url: String
    @State var rest: Int
    @State private var token = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Form {
            Picker("Break after focus", selection: $rest) {
                Text("None").tag(0)
                Text("5 minutes").tag(5)
                Text("10 minutes").tag(10)
            }
            Section("Sync devices") {
                TextField("Server URL", text: $url).autocorrectionDisabled()
                SecureField("Pairing token", text: $token)
                Text("Clear the URL to disconnect.").foregroundStyle(.secondary)
            }
            if !store.error.isEmpty { Text(store.error).foregroundStyle(.red) }
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Save") {
                    let save = { store.send("rest", ["minutes": rest]) { dismiss() } }
                    if url != store.plan.url || !token.isEmpty {
                        store.send("connect", ["url": url, "token": token], success: save)
                    } else {
                        save()
                    }
                }.keyboardShortcut(.defaultAction)
            }.buttonStyle(.bordered)
        }.formStyle(.grouped)
            #if os(macOS)
                .frame(width: 440, height: 360)
            #endif
    }
}
