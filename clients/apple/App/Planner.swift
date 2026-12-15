import SwiftUI

#if os(macOS)
    import AppKit
    import QuartzCore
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
        @State private var menuVisible = true
    #endif

    var body: some Scene {
        #if os(macOS)
            Window(appName, id: "plan") {
                Agenda(store: store).frame(minWidth: 720, minHeight: 510)
                    .environmentObject(updates)
                    .environmentObject(store.menuClock.window)
                    .background(PlanVisibility(clock: store.menuClock))
                    // On Tahoe an active status item can leave AppKit's fullscreen
                    // snapshot over the live window. Restore it only after exit.
                    .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { _ in
                        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 26 {
                            menuVisible = false
                        }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
                        menuVisible = true
                    }
                    .onDisappear { menuVisible = true }
            }.defaultSize(width: 940, height: 740).windowStyle(.hiddenTitleBar)
                .commands {
                    CommandGroup(replacing: .newItem) {
                        Button(Design.addTask) {
                            openPlan()
                            NotificationCenter.default.post(name: .focusQuickEntry, object: nil)
                        }.keyboardShortcut("n")
                    }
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
            MenuBarExtra(isInserted: $menuVisible) {
                QuickPlan(store: store)
            } label: {
                if let session = store.plan.session {
                    MenuTime(clock: store.menuClock, phase: session.phase)
                } else {
                    Image("BrandMark").accessibilityLabel(Text(appName))
                }
            }.menuBarExtraStyle(.menu)
        #else
            WindowGroup { Agenda(store: store).task { await PreviewUpdates.check() } }
                .onChange(of: phase) { _, newPhase in
                    guard store.plan.serial > 0 else { return }
                    store.send("visible", ["value": newPhase != .background])
                    if newPhase == .active {
                        store.send("read")
                        Task { await PreviewUpdates.check() }
                    }
                }
        #endif
    }
    #if os(macOS)
        @Environment(\.openWindow) private var openWindow
        private func openPlan() { openWindow(id: "plan") }
    #endif
}

#if os(macOS)
    // MenuBarExtra ignores monospacedDigit on its text title. A template preserves
    // the system tint and keeps the status item's width steady as the digits change.
    private struct MenuTime: View {
        @ObservedObject var clock: MenuClock
        let phase: String
        private static let digits = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)

        private func template(_ label: String, description: String) -> NSImage {
            let text = NSAttributedString(string: label, attributes: [.font: Self.digits, .foregroundColor: NSColor.black])
            let size = text.size()
            let icon = NSImage(size: NSSize(width: ceil(size.width), height: ceil(size.height)), flipped: false) { _ in
                text.draw(at: NSPoint(x: 0, y: 1))
                return true
            }
            icon.isTemplate = true
            icon.accessibilityDescription = description
            return icon
        }

        var body: some View {
            let label = clock.label
            // Speak a duration rather than a time of day, including while paused.
            let time = TimerStyle.remainingDescription(Int(ceil(clock.remaining)))
            let description = "\(appName), \(phase), \(time)"
            let icon = template(label, description: description)
            #if FOCUS_SMOKE_TEST
                let _ = ClockRenderProbe.menu(icon, label: label)
            #endif
            Image(nsImage: icon).accessibilityLabel(Text(verbatim: description))
        }
    }

    private struct QuickPlan: View {
        @ObservedObject var store: Store
        @Environment(\.openWindow) private var openWindow
        var body: some View {
            if store.plan.serial == 0 {
                Text(store.openError.isEmpty ? Design.openingPlan : Design.openFailed)
            } else if let session = store.plan.session {
                Text("\(session.phase) · \(session.resting ? Design.breakTitle : session.title)")
                // Keep each native command's title, symbol and action together.
                if session.pause == nil {
                    Button("Pause", systemImage: "pause.fill") { store.send("pause", ["target": session.id]) }
                } else {
                    Button("Resume", systemImage: "play.fill") { store.send("resume", ["target": session.id]) }
                }
                if !session.resting, let task = store.plan.tasks.first(where: { $0.id == session.task }) {
                    Button(Design.finishTask, systemImage: "checkmark.circle") {
                        store.act("finish", task, session: session)
                    }
                }
                Button(session.resting ? Design.skipBreak : Design.endSession, systemImage: "stop.fill") {
                    store.stop(session)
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

private extension Item {
    // When the app returns from the background, LazyVStack can reuse the
    // outgoing timer row in Completed if both sections have the same ID.
    // Keep the open ID unchanged for search and scroll-to-result.
    var agendaRowID: String { done ? "completed:\(id)" : id }
}

struct Agenda: View {
    @ObservedObject var store: Store
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var chosenDay: DateComponents?
    @State private var calendarPull = CalendarPull()
    @State private var inboxOpen = false
    @State private var revealInbox = false
    @State private var searching = false
    @State private var found: Item?
    @State private var editing: Item?
    @AccessibilityFocusState(for: .voiceOver) private var addFocused: Bool
    @State private var returnToAdd = false
    @State private var settings = false
    @State private var expanded = false
    @State private var folded = false
    @State private var draft = Draft()
    @State private var focusEntry = false
    #if os(macOS)
        @State private var expandedWindow: NSWindow?
        private let desktop = true
    #else
        private struct SwitchRequest {
            let task: Item
            let previous: Session
        }
        @State private var pendingSwitch: SwitchRequest?
        @Environment(\.horizontalSizeClass) private var size
        @Environment(\.verticalSizeClass) private var verticalSize
        private var desktop: Bool { size == .regular }
    #endif
    private var selected: Date { chosenDay.flatMap { Calendar.current.date(from: $0) } ?? .now }
    private var day: String { selected.day }
    private var today: Bool { Calendar.current.isDateInToday(selected) }
    private var showingInbox: Bool { !desktop && inboxOpen }
    private var inbox: [Item] { store.plan.tasks.filter { $0.day.isEmpty } }
    private var title: String {
        if today { return "Today" }
        if Calendar.current.isDateInTomorrow(selected) { return "Tomorrow" }
        if Calendar.current.isDateInYesterday(selected) { return "Yesterday" }
        return selected.formatted(.dateTime.weekday(.wide))
    }
    private var accent: Color { scheme == .dark ? lime : forest }
    private var surface: Color { Design.surface(scheme) }
    private var muted: Color { Design.muted(scheme) }
    private var motion: Animation? { reduceMotion ? nil : Design.arrivalMotion }

    private func choose(_ value: Date) {
        // A selected day stays on that calendar date across a time-zone change.
        let calendar = Calendar.current
        chosenDay = calendar.isDateInToday(value) ? nil : calendar.dateComponents([.era, .year, .month, .day], from: value)
    }

    private func switchHint(_ session: Session) -> String {
        session.resting ? Design.skipHint : session.task.isEmpty ? Design.switchFreeHint : Design.switchHint
    }

    #if os(macOS)
        private func confirmSwitch(to task: Item, from current: Session) {
            guard let window = NSApp.keyWindow else { return }
            // Finish any in-flight countdown paint before attaching the sheet.
            // Present directly so the whole agenda isn't rebuilt on open and cancel.
            CATransaction.begin()
            CATransaction.setCompletionBlock {
                DispatchQueue.main.async {
                    guard window.isKeyWindow, window.attachedSheet == nil,
                          let session = store.plan.session, session.id == current.id else { return }
                    let alert = NSAlert()
                    alert.messageText = "Switch focus to “\(task.title)”?"
                    alert.informativeText = switchHint(session)
                    alert.addButton(withTitle: Design.switchFocus)
                    alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
                    alert.beginSheetModal(for: window) { response in
                        if response == .alertFirstButtonReturn {
                            startFocus(task, replacing: session.id)
                        }
                    }
                }
            }
            CATransaction.commit()
        }
    #endif

    private func startFocus(_ task: Item, replacing previous: String? = nil) {
        if let current = store.plan.session, previous == nil {
            #if os(macOS)
                confirmSwitch(to: task, from: current)
            #else
                pendingSwitch = SwitchRequest(task: task, previous: current)
            #endif
            return
        }
        store.send(previous == nil ? "start" : "switch",
                   ["target": task.id, "version": task.version, "previous": previous ?? ""]) {
            if store.plan.session?.task == task.id && phase == .active {
                expanded = true
            }
        }
    }

    private func schedule(_ task: Item) {
        var scheduled = task
        scheduled.day = day
        store.save(scheduled) {
            inboxOpen = false
            store.offerReturnToInbox(scheduled)
        }
    }

    var body: some View {
        #if os(iOS)
            NavigationStack {
                workspace
                    // Keep scrolling rows behind an opaque status bar with the toolbar hidden.
                    .safeAreaInset(edge: .top, spacing: 0) {
                        Design.canvas(scheme).frame(height: 1)
                            .background(Design.canvas(scheme), ignoresSafeAreaEdges: .top)
                            .accessibilityHidden(true)
                    }
                    .navigationTitle("Plan")
                    .toolbar(.hidden, for: .navigationBar)
                    .navigationDestination(isPresented: $settings) {
                        Preferences(store: store, url: store.plan.url)
                            .navigationTitle("Settings")
                            .toolbar(.visible, for: .navigationBar)
                    }
            }.tint(accent)
        #else
            ZStack {
                workspace.opacity(settings ? 0 : 1).allowsHitTesting(!settings).accessibilityHidden(settings)
                if settings {
                    Preferences(store: store, url: store.plan.url) { quick in
                        settings = false
                        if quick { focusEntry.toggle() }
                    }.frame(maxWidth: 600).padding(Design.desktopGutter)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Design.canvas(scheme)).tint(accent)
                        .transition(reduceMotion ? .identity : .move(edge: .trailing).combined(with: .opacity))
                }
            }.animation(motion, value: settings)
                #if FOCUS_SMOKE_TEST
                    .task {
                        await checkFocusRestart(store, expanded: $expanded) { startFocus($0) }
                    }
                #endif
        #endif
    }

    private func feedback(_ notice: Store.Notice) -> some View {
        let message = Label(notice.message, systemImage: "checkmark.circle.fill")
        let actions = HStack(spacing: 12) {
            if let destination = notice.destination {
                Button {
                    if let d = Date.localDay.date(from: destination) {
                        inboxOpen = false
                        choose(d)
                    } else if desktop { revealInbox.toggle() } else { inboxOpen = true }
                    store.notice = nil
                } label: {
                    Text("View").frame(minWidth: Design.controlTarget, minHeight: Design.controlTarget)
                }
            }
            if let task = notice.returnToInbox ?? notice.undo {
                Button {
                    store.notice = nil
                    if notice.returnToInbox != nil {
                        store.save(task) { if !desktop { inboxOpen = true } }
                    } else {
                        store.act(task.repeat == "none" ? "done" : "undoRepeat", task)
                    }
                } label: {
                    Text("Undo").frame(minWidth: Design.controlTarget, minHeight: Design.controlTarget)
                }.keyboardShortcut("z")
            }
        }.buttonStyle(Press()).foregroundStyle(lime)
        return ViewThatFits(in: .horizontal) {
            HStack {
                message.fixedSize()
                Spacer(minLength: 4)
                actions.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                message.fixedSize(horizontal: false, vertical: true)
                actions.frame(maxWidth: .infinity, alignment: .trailing)
            }.padding(.vertical, 8)
        }.font(.headline).foregroundStyle(.white)
            .padding(.horizontal, 16).frame(maxWidth: 680, minHeight: 48, alignment: .leading)
            .background(forest, in: RoundedRectangle(cornerRadius: 16)).padding(.horizontal, 16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var workspace: some View {
        ZStack {
            if store.plan.serial == 0 {
                VStack(spacing: 12) {
                    if store.openError.isEmpty {
                        Text(Design.openingPlan).foregroundStyle(muted)
                    } else {
                        Text(Design.openFailed).font(Design.summaryHeading).foregroundStyle(Design.ink(scheme))
                            .accessibilityAddTraits(.isHeader)
                        Text(store.openError).foregroundStyle(muted).frame(maxWidth: 480)
                        Button(action: store.retryOpen) {
                            Text(Design.retry).font(.headline).foregroundStyle(.white)
                                .padding(.horizontal, 18).frame(minHeight: Design.controlTarget)
                                .background(forest, in: Capsule())
                        }.buttonStyle(Press(radius: Design.bannerRadius))
                    }
                }.multilineTextAlignment(.center).padding()
            } else if let prompt = store.plan.breakPrompt {
                nextTask(prompt)
            } else if expanded, let session = store.plan.session {
                // Center a short timer, but start at Back to plan when the content overflows.
                GeometryReader { viewport in
                    ScrollView {
                        TimerCard(store: store, session: session, expanded: true) { expanded = false }
                            .frame(maxWidth: 570).padding()
                            .frame(minHeight: viewport.size.height)
                    }
                }.transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.97)))
            } else {
                HStack(spacing: 0) {
                    if desktop {
                        sidebar
                        Design.divider(scheme).frame(width: 1).ignoresSafeArea(edges: .vertical)
                    }
                    VStack(spacing: 0) {
                        agenda
                        if let session = store.plan.session {
                            VStack(spacing: 0) {
                                #if os(iOS)
                                    if typeSize.isAccessibilitySize { timerTitle(session) }
                                #endif
                                HStack(spacing: 0) {
                                    TimerCard(store: store, session: session, expanded: false) { expanded = true }
                                    if !desktop { addTask.padding(.trailing, 12) }
                                }
                            }.background(surface.ignoresSafeArea()).overlay(alignment: .top) { Divider() }
                                .frame(maxWidth: Design.desktopWidth)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                        if let notice = store.notice { feedback(notice) }
                        if desktop {
                            QuickEntry(store: store, day: day, draft: draft, focusEntry: focusEntry)
                                .background(
                                    surface, in: RoundedRectangle(cornerRadius: Design.cardRadius)
                                )
                                .frame(maxWidth: Design.desktopWidth).padding(
                                    .horizontal, Design.desktopGutter
                                ).padding(.vertical, 14)
                        }
                        if !desktop && store.plan.session == nil {
                            captureActions
                                .padding(.horizontal, Design.mobileGutter).padding(.vertical, 10)
                        }
                    }
                }.tint(accent).foregroundStyle(Design.ink(scheme))
            }
        }
        // Keep narrow timer content centered on a window-sized canvas, even during a crossfade.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Design.canvas(scheme).ignoresSafeArea() }
        .animation(motion, value: expanded)
        .animation(motion, value: store.plan.breakPrompt)
        .animation(motion, value: store.notice?.id)
        .onChange(of: store.plan.session?.id) { previous, id in
            if id == nil { expanded = false }
            else if previous != nil, let session = store.plan.session, session.resting,
                    session.pause == nil, phase == .active, !settings, !searching, editing == nil, draft.title.isEmpty {
                expanded = true
            }
        }
        #if os(macOS)
            .onReceive(NotificationCenter.default.publisher(for: .focusQuickEntry)) { _ in
                guard !settings else { return }
                expanded = false
                focusEntry.toggle()
            }
            .onExitCommand {
                if settings { return }
                if let prompt = store.plan.breakPrompt { store.send("dismissBreak", ["target": prompt]) }
                expanded = false
            }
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
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            Date.localDay.timeZone = .current
            store.objectWillChange.send()
        }
        .sheet(item: $editing, onDismiss: {
            if returnToAdd {
                returnToAdd = false
                addFocused = true
            }
        }) { Editor(store: store, item: $0, sourceDay: showingInbox ? "" : day).tint(accent) }
        .sheet(isPresented: $searching) {
            TaskSearch(store: store) { task in
                searching = false
                inboxOpen = task.day.isEmpty && !desktop
                if let value = Date.localDay.date(from: task.day) { choose(value) }
                found = task
            }.tint(accent)
        }
        .task(id: found?.id) {
            guard found != nil else { return }
            try? await Task.sleep(for: .milliseconds(2500))
            if !Task.isCancelled { found = nil }
        }
        #if os(iOS)
            .alert("Switch focus to “\(pendingSwitch?.task.title ?? "")”?", isPresented: Binding(
                get: { pendingSwitch != nil }, set: { if !$0 { pendingSwitch = nil } }
            ), presenting: pendingSwitch) { request in
                Button(Design.switchFocus) { startFocus(request.task, replacing: request.previous.id) }
                Button("Cancel", role: .cancel) {}
            } message: { request in
                Text(switchHint(request.previous))
            }
        #endif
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

    private func nextTask(_ prompt: String) -> some View {
        let today = Date.now.day
        let tasks = store.plan.tasks.filter { !$0.done && !$0.day.isEmpty && $0.day <= today }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Button {
                    store.send("dismissBreak", ["target": prompt])
                } label: {
                    Label(Design.backToPlan, systemImage: "chevron.backward").frame(minHeight: Design.controlTarget)
                }.foregroundStyle(muted)
                Label(Design.breakComplete, systemImage: "sun.max")
                    .font(.headline).foregroundStyle(Design.breakSignal(scheme)).padding(.top, 18)
                Text(Design.whatsNext).font(Design.pageHeading)
                if tasks.isEmpty { Text(Design.emptyDay).foregroundStyle(muted) }
                ForEach(tasks) { task in
                    Button { startFocus(task) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(task.title).font(Design.taskHeading)
                                Text((task.day == today ? "" : task.dateLabel + "  ·  ") + task.details)
                                    .foregroundStyle(muted).font(.subheadline)
                            }
                            Spacer()
                            Image(systemName: "play.fill").foregroundStyle(accent)
                        }.multilineTextAlignment(.leading).padding(16)
                            .background(surface, in: RoundedRectangle(cornerRadius: Design.cardRadius))
                            .contentShape(Rectangle())
                    }.accessibilityHint(Design.startFocus)
                }
                Button {
                    store.send("dismissBreak", ["target": prompt]) {
                        inboxOpen = false
                        choose(.now)
                        editing = Item(day: today)
                    }
                } label: {
                    Label(Design.addTask, systemImage: "plus").font(.headline).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48).background(forest, in: Capsule())
                }.padding(.top, 8)
            }.frame(maxWidth: 560).padding(20).buttonStyle(Press()).foregroundStyle(Design.ink(scheme))
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(decorative: "BrandMark").renderingMode(.template).foregroundStyle(lime)
                    .frame(width: 34, height: 34).background(
                        forest, in: RoundedRectangle(cornerRadius: 10))
                Text(appName).font(.system(size: 21, weight: .bold, design: .rounded))
            }.padding(.leading, 10).padding(.bottom, 26)
            ScrollViewReader { proxy in
                ScrollView {
                    inboxList.id("inbox")
                }.onChange(of: revealInbox) { _, _ in proxy.scrollTo("inbox", anchor: .top) }
                    .onChange(of: found) { _, task in
                        if let task, task.day.isEmpty { proxy.scrollTo(task.id, anchor: .center) }
                    }
            }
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

    private var inboxList: some View {
        InboxList(
            store: store, items: inbox, date: selected, sidebar: desktop,
            edit: { editing = $0 }, schedule: schedule, foundID: found?.id)
    }

    @ViewBuilder private var captureActions: some View {
        if today && !showingInbox {
            ViewThatFits(in: .horizontal) {
                HStack {
                    freeFocus.fixedSize()
                    Spacer()
                    addTask.fixedSize()
                }
                VStack(spacing: 4) {
                    freeFocus
                    addTask
                }
            }
        } else {
            addTask.frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    #if os(iOS)
        private func timerTitle(_ session: Session) -> some View {
            let name = session.resting ? Design.breakTitle : session.title
            let title = Text(name).font(.subheadline).multilineTextAlignment(.leading)
            // Size the viewport in whole lines, even at the largest Dynamic Type setting.
            return title.lineLimit(verticalSize == .compact ? 1 : 2)
                .frame(maxWidth: .infinity, minHeight: Design.mobileTarget).fixedSize(horizontal: false, vertical: true)
                .hidden().overlay {
                    ScrollView {
                        Button { expanded = true } label: {
                            title.frame(maxWidth: .infinity, minHeight: Design.mobileTarget, alignment: .leading)
                        }.buttonStyle(Press()).accessibilityHint(Design.expandTimer)
                    }.scrollBounceBehavior(.basedOnSize).id(name)
                }
                .padding(.horizontal, Design.mobileGutter).padding(.top, 8)
        }
    #endif

    private var addTask: some View {
        let label = showingInbox ? Design.addToInbox : Design.addTask
        let compact = store.plan.session != nil
        return Button {
            returnToAdd = addFocused
            editing = Item(day: showingInbox ? "" : day)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "plus").controlSymbol()
                if !compact { Text(label) }
            }.font(.headline).foregroundStyle(.white).padding(.horizontal, compact ? 0 : 18)
                .frame(minWidth: Design.mobileTarget, minHeight: Design.mobileTarget)
                .background(forest, in: Capsule())
        }.buttonStyle(Press(radius: Design.bannerRadius)).accessibilityLabel(label).keyboardShortcut("n")
            .accessibilityFocused($addFocused)
            .help("Add a task with details")
    }

    private var freeFocus: some View {
        Menu {
            ForEach(Design.presets, id: \.self) { minutes in
                Button("\(minutes) min") {
                    store.send("free", ["minutes": minutes]) {
                        if store.plan.session?.task == "" && phase == .active { expanded = true }
                    }
                }
            }
        } label: {
            Label(Design.freeFocus, systemImage: "timer").font(.headline)
                .frame(minHeight: Design.controlTarget)
        }.help("Focus without a task")
        #if os(macOS)
            .menuStyle(.borderlessButton).fixedSize(horizontal: true, vertical: false)
        #endif
    }

    private var searchButton: some View {
        Button { found = nil; searching = true } label: {
            Image(systemName: "magnifyingglass").font(.title3).controlSymbol()
                .frame(width: Design.mobileTarget, height: Design.mobileTarget)
                .background(surface, in: Circle())
        }.buttonStyle(Press()).accessibilityLabel(Design.searchTasks)
            .help(Design.searchTasks).keyboardShortcut("f")
    }

    private var dateControl: some View {
        #if os(macOS)
            MacDayPicker(selection: Binding(get: { selected }, set: choose), inHeader: true)
        #else
            DatePicker("Jump to date", selection: Binding(get: { selected }, set: choose),
                       displayedComponents: .date).labelsHidden()
        #endif
    }

    private var returnToday: some View {
        Button { choose(.now) } label: {
            Text("Today").font(.callout.weight(.semibold)).foregroundStyle(accent)
                .padding(.horizontal, 12).frame(minHeight: desktop ? 32 : Design.mobileTarget)
                .background(Design.selection(scheme), in: Capsule())
                .frame(minHeight: Design.controlTarget)
        }.buttonStyle(Press(radius: 16))
    }

    private var heading: some View {
        let stacked = !desktop && typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                             : AnyLayout(HStackLayout(spacing: desktop ? 12 : 5))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text(title).font(Design.pageHeading).tracking(-0.7).lineLimit(stacked ? 2 : 1).minimumScaleFactor(0.65)
                    if !today && desktop { returnToday }
                }
                if desktop { dateControl }
            }
            if !stacked { Spacer(minLength: 0) }
            headingActions
        }
    }

    private var headingActions: some View {
        HStack(spacing: desktop ? 12 : 5) {
            if desktop && today && store.plan.session == nil { freeFocus }
            searchButton
            if !desktop {
                Button { inboxOpen = true } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "tray").controlSymbol()
                        let count = inbox.filter { !$0.done }.count
                        if count > 0 { Text("\(count)").monospacedDigit() }
                    }.font(.headline).foregroundStyle(accent).padding(.horizontal, 10)
                        .frame(minWidth: Design.mobileTarget, minHeight: Design.mobileTarget)
                        .background(surface, in: Capsule())
                }.buttonStyle(Press()).accessibilityLabel(Design.inbox)
                    .accessibilityValue("\(inbox.filter { !$0.done }.count) open")
                Button {
                    settings = true
                } label: {
                    Image(systemName: "gearshape").font(.title3).controlSymbol()
                        .frame(width: Design.mobileTarget, height: Design.mobileTarget)
                        .background(surface, in: Circle())
                }.accessibilityLabel("Settings, \(store.plan.status)").buttonStyle(Press())
            }
        }
    }

    private var agenda: some View {
        #if os(macOS)
            // Let the legacy scrollbar use the trailing page gutter instead of
            // changing all seven column widths when the month stops fitting.
            GeometryReader { available in
                agendaContent(width: available.size.width)
            }
        #else
            agendaContent(width: nil)
        #endif
    }

    private func agendaContent(width: CGFloat?) -> some View {
        let key = day
        let repeats = store.occurrences(on: key)
        let log = showingInbox ? DayLog() : store.dayLog(selected)
        let previews = today ? Set<String>() : repeats.ids
        var items = store.plan.tasks.filter {
            $0.day == key || previews.contains($0.id) || (today && !$0.day.isEmpty && $0.day < key && !$0.done)
        }
        if !previews.isEmpty {
            items.sort { ($0.minute ?? 1440, $0.title) < ($1.minute ?? 1440, $1.title) }
        }
        items.append(contentsOf: log.completed)
        let open = items.filter { !$0.done }
        let next = open.first { !previews.contains($0.id) }?.id
        let remaining = open.reduce(0) { $0 + $1.minutes }
        let count = items.count - open.count
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: desktop ? 20 : 15) {
                    if showingInbox {
                        HStack {
                            Button { inboxOpen = false } label: {
                                Label(Design.backToDay, systemImage: "chevron.backward")
                                    .font(.headline).foregroundStyle(accent).frame(minHeight: Design.mobileTarget)
                            }.buttonStyle(Press())
                            Spacer()
                            searchButton
                        }
                        inboxList
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            heading
                            if !desktop {
                                HStack { dateControl; if !today { returnToday } }
                                    .frame(minHeight: Design.mobileTarget)
                            }
                        }
                        WeekStrip(date: selected, tasks: store.plan.tasks, repeats: repeats.busy, pull: calendarPull, choose: choose)
                        if items.isEmpty && store.plan.session == nil && log.entries.isEmpty {
                            Button {
                                if desktop { focusEntry.toggle() } else { editing = Item(day: day) }
                            } label: {
                                OpenDay().contentShape(Rectangle())
                            }.buttonStyle(Press())
                        }
                        if !open.isEmpty {
                            DayProgress(count: count, total: items.count, remaining: remaining)
                        } else if !items.isEmpty { caughtUp }
                        taskList(items, key: key, next: next, previews: previews, log: log)
                    }
                }.padding(.horizontal, desktop ? Design.desktopGutter : Design.mobileGutter).padding(
                    .top, desktop ? 26 : 16
                ).padding(
                    .bottom, 12
                ).frame(maxWidth: Design.desktopWidth + 2 * Design.desktopGutter)
                    .frame(width: width)
                    .frame(maxWidth: .infinity, alignment: width == nil ? .center : .leading)
                    .id("top").animation(motion, value: open.isEmpty)
            }.onChange(of: day) { _, _ in proxy.scrollTo("top", anchor: .top) }
                .onChange(of: showingInbox) { _, _ in proxy.scrollTo("top", anchor: .top) }
                .onChange(of: found) { _, task in
                    guard let task, !desktop || !task.day.isEmpty else { return }
                    proxy.scrollTo(task.id, anchor: .center)
                }
        }
    }

    private var caughtUp: some View {
        HStack {
            Label(Design.caughtUp, systemImage: "checkmark.circle.fill")
                .font(Design.summaryHeading)
                .foregroundStyle(accent)
            Spacer()
            OpenDay.meadow?.resizable().scaledToFit().frame(width: 84, height: 52).accessibilityHidden(true)
        }.transition(.opacity.combined(with: .scale(scale: 0.97)))
    }

    private func taskList(_ items: [Item], key: String, next: String?, previews: Set<String>, log: DayLog) -> some View {
        let groups = Dictionary(grouping: items) { t in
            if t.done { return "Completed" }
            if t.day < key && !previews.contains(t.id) { return "Overdue" }
            return t.minute == nil ? "Anytime" : "Schedule"
        }
        // Keep the four section headers and live summary out of row height estimation.
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(["Overdue", "Schedule", "Anytime", "Completed"], id: \.self) { name in
                if name == "Completed" && !log.entries.isEmpty {
                    FocusTime(log: log, offset: store.plan.offset)
                }
                if let tasks = groups[name] {
                    let collapsible = name == "Completed"
                    let header = HStack {
                        HStack(alignment: .firstTextBaseline) {
                            Text(name).font(Design.sectionHeading)
                                .foregroundStyle(
                                    name == "Overdue" ? Design.danger(scheme) : Design.ink(scheme))
                            Text("\(tasks.count)").font(.subheadline).foregroundStyle(muted)
                        }
                        if collapsible {
                            Spacer()
                            Image(systemName: "chevron.down").rotationEffect(.degrees(folded ? -90 : 0))
                        }
                    }.padding(.vertical, 10).contentShape(Rectangle())
                    if collapsible {
                        Button {
                            folded.toggle()
                        } label: {
                            header.frame(minHeight: Design.controlTarget)
                        }.buttonStyle(Press()).accessibilityValue(folded ? "Collapsed" : "Expanded")
                    } else {
                        header.accessibilityAddTraits(.isHeader)
                    }
                    if !collapsible || !folded {
                        let rows = ForEach(tasks, id: \.agendaRowID) { task in
                            let first = tasks.first?.id == task.id
                            let last = tasks.last?.id == task.id
                            TaskRow(
                                task: task, preview: previews.contains(task.id), overdue: name == "Overdue",
                                next: task.id == next, session: store.plan.session,
                                edit: {
                                    if previews.contains(task.id) {
                                        if let date = Date.localDay.date(from: task.day) { choose(date) }
                                    } else { editing = task }
                                }, act: { op in
                                    if op == "start" { startFocus(task) }
                                    else if op == "expand" { expanded = true }
                                    else { store.act(op, task) }
                                }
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
                                    Design.divider(scheme).frame(height: 1).padding(.leading, Design.controlTarget + 15)
                                }
                            }
                            .overlay {
                                if found?.id == task.id && !previews.contains(task.id) {
                                    RoundedRectangle(cornerRadius: 12).strokeBorder(.tint, lineWidth: 2)
                                        .allowsHitTesting(false)
                                }
                            }.id(task.agendaRowID)
                            .transition(.opacity)
                        }
                        LazyVStack(spacing: 0) { rows }
                        Color.clear.frame(height: 10)
                    }
                }
            }
        }.animation(motion, value: folded).animation(motion, value: groups["Completed"]?.count)
    }
}
