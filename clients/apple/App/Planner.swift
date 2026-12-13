import SwiftUI
#if os(macOS)
    import AppKit
#endif

private let forest = Color("BrandPrimary")
private let lime = Color("BrandHighlight")
private let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
    ?? ProcessInfo.processInfo.processName

@main
struct PlannerApp: App {
    @StateObject private var store = Store()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        #if os(macOS)
            Window(appName, id: "plan") {
                Agenda(store: store).frame(minWidth: 600, minHeight: 490)
            }.defaultSize(width: 820, height: 720)
            MenuBarExtra {
                QuickPlan(store: store).frame(width: 330).padding(16)
            } label: {
                if let session = store.plan.session {
                    Clock(session: session, end: store.plan.end(session))
                } else {
                    Image("BrandMark").accessibilityLabel(Text(appName))
                }
            }.menuBarExtraStyle(.window)
        #else
            WindowGroup { Agenda(store: store) }
                .onChange(of: phase) { _, newPhase in
                    store.send("visible", ["value": newPhase != .background])
                    if newPhase == .active { store.send("read") }
                }
        #endif
    }
}

#if os(macOS)
    struct QuickPlan: View {
        @ObservedObject var store: Store
        @Environment(\.openWindow) private var openWindow
        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                if let s = store.plan.session {
                    TimerCard(store: store, session: s, expanded: false)
                } else {
                    Text("Today").font(.headline)
                    ForEach(
                        store.plan.tasks.filter { !$0.done && !$0.day.isEmpty && $0.day <= Date.now.day }
                            .prefix(4)
                    ) { t in
                        Button {
                            store.act("start", t)
                        } label: {
                            HStack {
                                Image(systemName: "play.circle.fill").foregroundStyle(.tint)
                                Text(t.title).lineLimit(1)
                                Spacer()
                                Text("\(t.minutes)m").foregroundStyle(.secondary)
                            }
                        }.buttonStyle(.plain)
                    }
                }
                Divider()
                HStack {
                    Button("Open plan") {
                        openWindow(id: "plan")
                        NSApp.activate(ignoringOtherApps: true)
                    }
                    Spacer()
                    Button("Quit") { NSApp.terminate(nil) }
                }
            }
        }
    }
#endif

struct Clock: View {
    let session: Session
    let end: Date
    var body: some View {
        Group {
            if let n = session.frozen {
                Text(String(format: "%02d:%02d", n / 60, n % 60))
            } else {
                Text(timerInterval: Date.distantPast...end, countsDown: true, showsHours: false)
            }
        }.monospacedDigit().fixedSize()
    }
}

struct TimerCard: View {
    @ObservedObject var store: Store
    let session: Session
    let expanded: Bool
    var expand: (() -> Void)?
    var body: some View {
        VStack(alignment: expanded ? .center : .leading, spacing: 12) {
            HStack {
                Label(session.phase, systemImage: session.resting ? "cup.and.saucer.fill" : "timer")
                    .foregroundStyle(lime).font(.headline)
                if let expand {
                    Spacer()
                    Button(action: expand) {
                        Image(
                            systemName: expanded
                                ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    }
                    .buttonStyle(.plain).accessibilityLabel(expanded ? "Back to plan" : "Expand")
                }
            }
            Text(session.title).font(expanded ? .largeTitle.bold() : .title3.bold()).lineLimit(2)
            Clock(session: session, end: store.plan.end(session))
                .font(.system(size: expanded ? 68 : 36, weight: .medium, design: .rounded))
            HStack(spacing: 16) {
                Button(session.pause == nil ? "Pause" : "Resume") {
                    store.send(session.pause == nil ? "pause" : "resume", ["target": session.id])
                }.buttonStyle(.borderedProminent).tint(lime).foregroundStyle(forest)
                Button(session.resting ? "Skip break" : "Stop") {
                    store.send("stop", ["target": session.id])
                }.buttonStyle(.bordered)
            }.controlSize(.large)
        }
        .frame(maxWidth: .infinity, alignment: expanded ? .center : .leading)
        .foregroundStyle(.white).padding(20).background(forest, in: RoundedRectangle(cornerRadius: 22))
    }
}

struct Agenda: View {
    @ObservedObject var store: Store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = "Today"
    @State private var date = Date.now
    @State private var editing: Item?
    @State private var settings = false
    @State private var expanded = false
    #if os(macOS)
        @State private var expandedWindow: NSWindow?
    #endif
    private var day: String { page == "Inbox" ? "" : page == "Today" ? Date.now.day : date.day }
    private var items: [Item] {
        store.plan.tasks.filter {
            $0.day == day || (page == "Today" && !$0.day.isEmpty && $0.day < day && !$0.done)
        }
    }
    private func group(_ t: Item) -> String {
        if t.done { return "Completed" }
        if t.day.isEmpty { return "Unscheduled" }
        if t.day < day { return "Overdue" }
        return t.minute == nil ? "Anytime" : "Schedule"
    }
    private var accent: Color { scheme == .dark ? lime : forest }
    var body: some View {
        ZStack {
            (scheme == .dark ? Color.black : Color("BrandPaper")).ignoresSafeArea()
            VStack(spacing: 14) {
                HStack {
                    Text(page).font(.largeTitle.bold())
                    Spacer()
                    Button {
                        settings = true
                    } label: {
                        Label(store.plan.status, systemImage: "slider.horizontal.3")
                    }.buttonStyle(.plain).foregroundStyle(accent)
                }
                Picker("View", selection: $page) {
                    ForEach(["Today", "Plan", "Inbox"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented).labelsHidden()
                HStack {
                    if page == "Plan" {
                        DatePicker("Day", selection: $date, displayedComponents: .date).labelsHidden()
                    } else if page == "Today" {
                        Text(Date.now.formatted(.dateTime.weekday().month().day()))
                    }
                    Spacer()
                    Text("\(items.filter { !$0.done }.reduce(0) { $0 + $1.minutes }) min planned")
                }.font(.subheadline).foregroundStyle(.secondary)
                if let s = store.plan.session, !expanded {
                    TimerCard(store: store, session: s, expanded: false) { expanded = true }
                        .id(s.id).transition(.move(edge: .top).combined(with: .opacity))
                }
                if !store.moment.isEmpty {
                    Label(store.moment, systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(
                        accent
                    )
                    .transition(.scale.combined(with: .opacity))
                }
                taskList
                Button {
                    editing = Item(day: day)
                } label: {
                    Label("Add task", systemImage: "plus").font(.headline).frame(maxWidth: .infinity).padding(
                        .vertical, 6)
                }.buttonStyle(.borderedProminent).tint(forest).controlSize(.large).keyboardShortcut("n")
            }.frame(maxWidth: 720).padding(20)
            if expanded, let s = store.plan.session {
                forest.ignoresSafeArea()
                TimerCard(store: store, session: s, expanded: true) { expanded = false }.frame(maxWidth: 540)
                    .id(s.id).transition(.scale.combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: store.plan.session?.id)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: expanded)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: store.moment)
        .onChange(of: store.plan.session?.id) { _, id in if id == nil { expanded = false } }
        #if os(macOS)
            .onExitCommand { expanded = false }
            .onChange(of: expanded) { _, active in
                if active, let window = NSApp.keyWindow, !window.styleMask.contains(.fullScreen) {
                    expandedWindow = window
                    window.toggleFullScreen(nil)
                } else if !active, let window = expandedWindow {
                    expandedWindow = nil
                    if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
                }
            }
            .onDisappear { expandedWindow = nil }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            store.objectWillChange.send()
        }
        .sheet(item: $editing) { Editor(store: store, item: $0) }
        .sheet(isPresented: $settings) { Preferences(store: store, url: store.plan.url, rest: store.plan.rest) }
        .alert(
            appName,
            isPresented: Binding(
                get: { !store.error.isEmpty && editing == nil && !settings }, set: { _ in store.error = "" })
        ) {
            Button("OK") { store.error = "" }
        } message: {
            Text(store.error)
        }
    }
    private var taskList: some View {
        let groups = Dictionary(grouping: items, by: group)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if items.isEmpty {
                    ContentUnavailableView(
                        "Nothing planned", systemImage: "sun.horizon",
                        description: Text("Add a time slot or keep a task flexible."))
                }
                ForEach(["Overdue", "Schedule", "Anytime", "Unscheduled", "Completed"], id: \.self) { name in
                    if let tasks = groups[name] {
                        Text(name).font(.subheadline.bold()).foregroundStyle(.secondary).padding(.top, 10)
                        ForEach(tasks) { task in
                            HStack(spacing: 12) {
                                Button {
                                    store.act("done", task)
                                } label: {
                                    Image(systemName: task.done ? "checkmark.circle.fill" : "circle").font(
                                        .title2)
                                }.accessibilityLabel(task.done ? "Reopen" : "Complete").foregroundStyle(accent)
                                Button {
                                    editing = task
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(task.title).font(.headline).strikethrough(task.done)
                                            .multilineTextAlignment(.leading)
                                        Text((task.day < day ? task.day + "   ·   " : "") + task.details).font(
                                            .subheadline
                                        ).foregroundStyle(.secondary)
                                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }
                                if !task.done && store.plan.session == nil {
                                    Button {
                                        store.act("start", task)
                                    } label: {
                                        Image(systemName: "play.fill").frame(width: 40, height: 40)
                                            .foregroundStyle(accent).background(
                                                accent.opacity(0.12), in: Circle())
                                    }.accessibilityLabel("Start \(task.title)")
                                }
                            }.buttonStyle(.plain).padding(14)
                                .background(
                                    scheme == .dark ? Color(white: 0.12) : .white,
                                    in: RoundedRectangle(cornerRadius: 16))
                        }
                    }
                }
            }
        }
    }
}
