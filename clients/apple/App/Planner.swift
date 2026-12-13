import SwiftUI

#if os(macOS)
    import AppKit
#endif

let forest = Color("BrandPrimary")
let lime = Color("BrandHighlight")
let appName =
    Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
    ?? ProcessInfo.processInfo.processName

@main
struct PlannerApp: App {
    @StateObject private var store = Store()
    @Environment(\.scenePhase) private var phase
    #if os(macOS)
        @StateObject private var updates = MacUpdates()
    #endif

    var body: some Scene {
        #if os(macOS)
            Window(appName, id: "plan") {
                Agenda(store: store).frame(minWidth: 720, minHeight: 510)
                    .environmentObject(updates)
                    #if FOCUS_SMOKE_TEST
                        .task { await checkFocusRestart(store) }
                    #endif
            }.defaultSize(width: 940, height: 740).windowStyle(.hiddenTitleBar)
                .commands {
                    CommandGroup(after: .appInfo) {
                        if case .ready = updates.phase {
                            Button("Restart to Update", action: updates.restart)
                        } else {
                            Button("Check for Updates…", action: updates.check)
                                .disabled(!updates.canCheck)
                        }
                    }
                }
            // Native menu tracking consumes the dismissing click, including on the wallpaper.
            MenuBarExtra {
                QuickPlan(store: store)
            } label: {
                if store.plan.session != nil {
                    MenuTime(clock: store.menuClock)
                } else {
                    Image("BrandMark").accessibilityLabel(Text(appName))
                }
            }.menuBarExtraStyle(.menu)
        #else
            WindowGroup { Agenda(store: store).task { await PreviewUpdates.check() } }
                .onChange(of: phase) { _, newPhase in
                    store.send("visible", ["value": newPhase != .background])
                    if newPhase == .active {
                        store.send("read")
                        Task { await PreviewUpdates.check() }
                    }
                }
        #endif
    }
}

#if os(macOS)
    // A live SwiftUI timer in MenuBarExtra can continually invalidate the status button.
    // Give the host a plain label, independent of the window's render schedule.
    private struct MenuTime: View {
        @ObservedObject var clock: MenuClock
        var body: some View { Text(verbatim: clock.label) }
    }

    private struct QuickPlan: View {
        @ObservedObject var store: Store
        @Environment(\.openWindow) private var openWindow
        var body: some View {
            if let session = store.plan.session {
                let running = session.pause == nil
                Text("\(session.phase) · \(session.title)")
                Button(running ? "Pause" : "Resume", systemImage: running ? "pause.fill" : "play.fill") {
                    store.send(running ? "pause" : "resume", ["target": session.id])
                }
                if !session.resting, let task = store.plan.tasks.first(where: { $0.id == session.task }) {
                    Button(Design.finishTask, systemImage: "checkmark.circle") { store.act("done", task) }
                }
                Button(session.resting ? "Skip break" : "Stop", systemImage: "stop.fill") {
                    store.send("stop", ["target": session.id])
                }
            } else {
                let today = Date.now.day
                let tasks = store.plan.tasks.filter {
                    !$0.done && !$0.day.isEmpty && $0.day <= today
                }
                Text(tasks.isEmpty ? Design.emptyDay : "Today")
                ForEach(tasks.prefix(5)) { task in
                    Button("\(task.title) · \(task.minutes) min", systemImage: "play.circle") {
                        store.act("start", task)
                    }
                }
            }
            Divider()
            Button("Open plan", systemImage: "calendar") {
                openWindow(id: "plan")
                NSApp.activate(ignoringOtherApps: true)
            }
            Button("Quit \(appName)") { NSApp.terminate(nil) }
        }
    }
#endif

private enum Page: String, CaseIterable {
    case today = "Today"
    case plan = "Plan"
    case inbox = "Inbox"
    var icon: String {
        switch self {
        case .today: "sun.max"
        case .plan: "calendar"
        case .inbox: "tray"
        }
    }
}

struct Agenda: View {
    @ObservedObject var store: Store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = Page.today
    @State private var date = Date.now
    @State private var editing: Item?
    @State private var settings = false
    @State private var expanded = false
    @State private var folded = false
    @State private var draft = Draft()
    #if os(macOS)
        @State private var expandedWindow: NSWindow?
        private let desktop = true
    #else
        @Environment(\.horizontalSizeClass) private var size
        private var desktop: Bool { size == .regular }
    #endif
    private var selected: Date { page == .today ? .now : date }
    private var day: String { page == .inbox ? "" : selected.day }
    private var accent: Color { scheme == .dark ? lime : forest }
    private var surface: Color { Design.surface(scheme) }
    private var muted: Color { Design.muted(scheme) }
    private var motion: Animation? { reduceMotion ? nil : .snappy(duration: 0.23) }

    private func choose(_ value: Date) {
        date = value
        page = Calendar.current.isDateInToday(value) ? .today : .plan
    }

    var body: some View {
        ZStack {
            Design.canvas(scheme).ignoresSafeArea()
            if expanded, let session = store.plan.session {
                forest.ignoresSafeArea()
                ScrollView {
                    TimerCard(store: store, session: session, expanded: true) { expanded = false }
                        .frame(maxWidth: 570).padding()
                }.defaultScrollAnchor(.center)
                    .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.97)))
            } else {
                HStack(spacing: 0) {
                    if desktop {
                        sidebar
                        Design.divider(scheme).frame(width: 1).ignoresSafeArea(edges: .vertical)
                    }
                    VStack(spacing: 0) {
                        agenda
                        if let notice = store.notice {
                            HStack {
                                Label(notice.message, systemImage: "checkmark.circle.fill")
                                Spacer()
                                if let task = notice.undo {
                                    Button("Undo") {
                                        store.notice = nil
                                        store.act("done", task)
                                    }
                                    .keyboardShortcut("z")
                                } else if let destination = notice.destination {
                                    Button("View") {
                                        if let d = Date.localDay.date(from: destination) {
                                            choose(d)
                                        } else {
                                            page = .inbox
                                        }
                                        store.notice = nil
                                    }
                                }
                            }.buttonStyle(Press()).font(.headline).foregroundStyle(.white)
                                .padding(.horizontal, 18).frame(maxWidth: 680, minHeight: 48)
                                .background(forest, in: RoundedRectangle(cornerRadius: 16)).padding(
                                    .horizontal, 16
                                )
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                        if desktop {
                            QuickEntry(store: store, day: day, draft: draft)
                                .background(
                                    surface, in: RoundedRectangle(cornerRadius: Design.cardRadius)
                                )
                                .frame(maxWidth: Design.desktopWidth).padding(
                                    .horizontal, Design.desktopGutter
                                ).padding(.vertical, 14)
                        }
                        if !desktop {
                            Divider()
                            HStack(spacing: 4) {
                                navigation
                                addTask.padding(.leading, 8)
                            }.padding(.horizontal, 12).padding(.vertical, 10)
                                .background(surface.ignoresSafeArea())
                        }
                    }
                }.tint(accent).foregroundStyle(Design.ink(scheme))
            }
        }
        .animation(motion, value: expanded)
        .animation(motion, value: store.notice?.id)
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
        .sheet(item: $editing) { Editor(store: store, item: $0, sourceDay: day).tint(accent) }
        .sheet(isPresented: $settings) {
            Preferences(store: store, url: store.plan.url, rest: store.plan.rest).tint(accent)
        }
        .alert(
            appName,
            isPresented: Binding(
                get: { !store.error.isEmpty && editing == nil && !settings },
                set: { _ in store.error = "" }
            )
        ) {
            Button("OK") { store.error = "" }
        } message: {
            Text(store.error)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image("BrandMark").renderingMode(.template).foregroundStyle(lime)
                    .frame(width: 34, height: 34).background(
                        forest, in: RoundedRectangle(cornerRadius: 10))
                Text(appName).font(.system(size: 21, weight: .bold, design: .rounded))
            }.padding(.leading, 10).padding(.bottom, 26)
            navigation
            Spacer()
            #if os(macOS)
                UpdateNotice()
            #endif
            Divider().padding(.bottom, 8)
            Button {
                settings = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "gearshape").font(.title3)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Settings").font(.headline)
                        Text(store.plan.status).foregroundStyle(muted).font(.subheadline)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }.padding(10).contentShape(Rectangle())
            }.buttonStyle(Press()).keyboardShortcut(",")
        }.padding(.horizontal, 14).padding(.top, 28).padding(.bottom, 14)
            .frame(width: Design.sidebarWidth).background(surface.ignoresSafeArea())
    }

    private var navigation: some View {
        ForEach(Page.allCases, id: \.self) { p in
            let active = p == page
            Button {
                if p == .plan && page != .plan { date = .now }
                page = p
            } label: {
                let layout =
                    desktop ? AnyLayout(HStackLayout(spacing: 9)) : AnyLayout(VStackLayout(spacing: 4))
                layout {
                    Image(systemName: p.icon).frame(width: 21).font(.body.weight(.medium))
                    Text(p.rawValue).font(
                        .system(size: desktop ? 15 : 12, weight: active ? .semibold : .medium))
                    if desktop {
                        Spacer()
                        if p == .inbox {
                            let count = store.plan.tasks.filter { !$0.done && $0.day.isEmpty }.count
                            if count > 0 {
                                Text("\(count)").font(.caption.bold()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }.padding(.horizontal, desktop ? 12 : 0)
                    .frame(
                        maxWidth: .infinity,
                        minHeight: desktop ? Design.desktopTarget : Design.mobileTarget
                    )
                    .contentShape(Rectangle())
                    .foregroundStyle(active ? accent : muted)
                    .background(
                        active ? Design.selection(scheme) : .clear,
                        in: RoundedRectangle(
                            cornerRadius: desktop ? Design.dayRadius : Design.cardRadius)
                    )
                    .animation(motion, value: active)
            }.buttonStyle(Press(radius: Design.dayRadius)).accessibilityAddTraits(active ? .isSelected : [])
        }
    }

    private var addTask: some View {
        Button {
            editing = Item(day: day)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "plus")
                if desktop { Text(Design.addTask) }
            }.font(.headline).foregroundStyle(.white).padding(.horizontal, desktop ? 18 : 0)
                .frame(
                    minWidth: desktop ? Design.desktopTarget : 54,
                    minHeight: desktop ? Design.desktopTarget : 54
                )
                .background(
                    forest,
                    in: RoundedRectangle(cornerRadius: desktop ? Design.bannerRadius : Design.cardRadius)
                )
        }.buttonStyle(Press(radius: Design.bannerRadius)).accessibilityLabel(Design.addTask).keyboardShortcut("n")
            .help("Add a task with details")
    }

    private var heading: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(page.rawValue).font(
                    .system(size: Design.pageTitle, weight: .bold, design: .rounded))
                if page == .inbox {
                    Text("Tasks without a date").foregroundStyle(muted)
                } else {
                    #if os(macOS)
                        MacDayPicker(selection: Binding(get: { selected }, set: choose), inHeader: true)
                    #else
                        Text(selected, format: .dateTime.weekday(.wide).month(.wide).day())
                            .foregroundStyle(muted).font(.callout)
                    #endif
                }
            }.layoutPriority(1)
            Spacer()
            if desktop {
                addTask
            } else {
                Button {
                    settings = true
                } label: {
                    Image(systemName: "gearshape").font(.title3)
                        .frame(width: Design.mobileTarget, height: Design.mobileTarget)
                        .background(surface, in: Circle())
                }.accessibilityLabel("Settings, \(store.plan.status)").buttonStyle(Press())
            }
        }
    }

    private var agenda: some View {
        let key = day
        let items = store.plan.tasks.filter {
            $0.day == key || (page == .today && !$0.day.isEmpty && $0.day < key && !$0.done)
        }
        let open = items.filter { !$0.done }
        let remaining = open.reduce(0) { $0 + $1.minutes }
        let count = items.count - open.count
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: desktop ? 20 : 15) {
                    heading
                    #if os(iOS)
                        if page == .plan {
                            DatePicker("Jump to date", selection: $date, displayedComponents: .date)
                                .font(.headline)
                        }
                    #endif
                    if page != .inbox {
                        WeekStrip(date: selected, tasks: store.plan.tasks, choose: choose)
                    }
                    VStack(spacing: 0) {
                        if let s = store.plan.session {
                            TimerCard(store: store, session: s, expanded: false) { expanded = true }
                                .id(s.id).transition(.opacity)
                        } else if !items.isEmpty {
                            Overview(count: count, total: items.count, remaining: remaining)
                        }
                    }.clipShape(RoundedRectangle(cornerRadius: Design.bannerRadius))
                        .shadow(color: .black.opacity(0.05), radius: 8, y: 4)
                        .animation(motion, value: store.plan.session?.id)
                    if items.isEmpty && store.plan.session == nil {
                        OpenDay(inbox: page == .inbox)
                    } else {
                        taskList(items, key: key)
                    }
                }.padding(.horizontal, desktop ? Design.desktopGutter : Design.mobileGutter).padding(
                    .top, desktop ? 26 : 16
                ).padding(
                    .bottom, 12
                ).frame(maxWidth: Design.desktopWidth + 2 * Design.desktopGutter).frame(
                    maxWidth: .infinity
                ).id("top")
            }.onChange(of: page) { _, _ in proxy.scrollTo("top", anchor: .top) }
                .onChange(of: store.plan.session?.id) { _, id in
                    if id != nil { withAnimation(motion) { proxy.scrollTo("top", anchor: .top) } }
                }
        }
    }

    private func taskList(_ items: [Item], key: String) -> some View {
        let groups = Dictionary(grouping: items) { t in
            if t.done { return "Completed" }
            if t.day.isEmpty { return "Unscheduled" }
            if t.day < key { return "Overdue" }
            return t.minute == nil ? "Anytime" : "Schedule"
        }
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(["Overdue", "Schedule", "Anytime", "Unscheduled", "Completed"], id: \.self) { name in
                if let tasks = groups[name] {
                    let collapsible = name == "Completed"
                    let header = HStack {
                        Text(name).font(.system(size: Design.taskTitle, weight: .semibold))
                            .foregroundStyle(
                                name == "Overdue" ? Design.danger(scheme) : Design.ink(scheme))
                        Text("\(tasks.count)").font(.subheadline).foregroundStyle(muted)
                        if collapsible {
                            Spacer()
                            Image(systemName: "chevron.down").rotationEffect(.degrees(folded ? -90 : 0))
                        }
                    }.padding(.vertical, 10).contentShape(Rectangle())
                    if collapsible {
                        Button {
                            folded.toggle()
                        } label: {
                            header
                        }.buttonStyle(Press())
                    } else {
                        header.accessibilityAddTraits(.isHeader)
                    }
                    if !collapsible || !folded {
                        ForEach(tasks) { task in
                            let first = tasks.first?.id == task.id
                            let last = tasks.last?.id == task.id
                            TaskRow(
                                task: task, overdue: task.day < key, session: store.plan.session,
                                edit: { editing = task }, act: { store.act($0, task) }
                            )
                            .background(
                                surface,
                                in: UnevenRoundedRectangle(
                                    topLeadingRadius: first ? Design.cardRadius : 0,
                                    bottomLeadingRadius: last ? Design.cardRadius : 0,
                                    bottomTrailingRadius: last ? Design.cardRadius : 0,
                                    topTrailingRadius: first ? Design.cardRadius : 0)
                            )
                            .overlay(alignment: .bottom) {
                                if !last {
                                    Design.divider(scheme).frame(height: 1).padding(.leading, 58)
                                }
                            }
                            .transition(.opacity)
                        }
                        Color.clear.frame(height: 10)
                    }
                }
            }
        }.animation(motion, value: folded).animation(motion, value: groups["Completed"]?.count)
    }
}
