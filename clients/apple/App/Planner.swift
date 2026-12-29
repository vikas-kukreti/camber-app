import SwiftUI

#if os(macOS)
    import AppKit
    import QuartzCore

    private final class AppDelegate: NSObject, NSApplicationDelegate {
        func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    }
#endif

let actionFill = Design.actionFill(.dark)
let appName =
    Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
    ?? ProcessInfo.processInfo.processName

@main
struct PlannerApp: App {
    @StateObject private var store: Store
    @Environment(\.scenePhase) private var phase
    #if os(macOS)
        @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
        @StateObject private var updates = MacUpdates()
        @State private var menuVisible = true
    #endif

    init() {
        // Install the notification delegate before a cold-launch tap is delivered.
        let initial = Store()
        _store = StateObject(wrappedValue: initial)
    }

    var body: some Scene {
        #if os(macOS)
            Window(appName, id: "plan") {
                Agenda(store: store).frame(minWidth: 560, minHeight: 480)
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
                    .onDisappear {
                        store.menuClock.setWindowVisible(false)
                        menuVisible = true
                    }
            }.defaultSize(width: 740, height: 660).windowStyle(.hiddenTitleBar)
                .onChange(of: store.anytimeOpened) { _, request in
                    if request != nil {
                        openPlan()
                        NSApp.activate(ignoringOtherApps: true)
                    }
                }
                .onChange(of: phase) { _, phase in
                    if phase == .active { store.refreshReminders() }
                }
                .commands {
                    CommandGroup(replacing: .newItem) {
                        Button(Design.addTask) {
                            openPlan()
                            NotificationCenter.default.post(name: .newTaskRequest, object: nil)
                        }.keyboardShortcut("n")
                        Button("Toggle Month View") {
                            openPlan()
                            NotificationCenter.default.post(name: .monthRequest, object: nil)
                        }.keyboardShortcut("m", modifiers: [.command, .shift])
                    }
                    CommandGroup(replacing: .appSettings) {
                        Button("Settings…") {
                            openPlan()
                            NotificationCenter.default.post(name: .settingsRequest, object: nil)
                        }.keyboardShortcut(",")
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
                    MenuTime(clock: store.menuClock, session: session)
                } else {
                    Image("BrandMark").accessibilityLabel(Text(appName))
                }
            }.menuBarExtraStyle(.menu)
        #else
            WindowGroup {
                MobileAgenda(store: store)
                    .dynamicTypeSize(Design.textSizes)
                    .task { await PreviewUpdates.check() }
            }.onChange(of: phase) { _, newPhase in
                guard store.plan.serial > 0 else { return }
                store.send("visible", ["value": newPhase != .background])
                if newPhase == .active {
                    store.refreshReminders()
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
    // MenuBarExtra ignores monospacedDigit on its text title. A template icon
    // draws the progress ring, what you are working on and a steady clock.
    private struct MenuTime: View {
        @ObservedObject var clock: MenuClock
        let session: Session
        private static let titleFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        private static let timeFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        private static let maxTitleWidth: CGFloat = 104
        private static let ringSize: CGFloat = 18

        private func fitted(_ text: String, width: CGFloat) -> String {
            let attrs: [NSAttributedString.Key: Any] = [.font: Self.titleFont]
            func measure(_ value: String) -> CGFloat {
                (value as NSString).size(withAttributes: attrs).width
            }
            if measure(text) <= width { return text }
            let chars = Array(text)
            var low = 0
            var high = chars.count
            while low < high {
                let mid = (low + high + 1) / 2
                if measure(String(chars.prefix(mid)) + "…") <= width { low = mid } else { high = mid - 1 }
            }
            return low == 0 ? "…" : String(chars.prefix(low)) + "…"
        }

        private func renderIcon(
            label: String, title: String, fraction: Double, paused: Bool, description: String
        ) -> NSImage {
            let concise = fitted(title, width: Self.maxTitleWidth)
            let text = NSMutableAttributedString(
                string: concise,
                attributes: [.font: Self.titleFont, .foregroundColor: NSColor.black])
            text.append(NSAttributedString(
                string: "  " + label,
                attributes: [.font: Self.timeFont, .foregroundColor: NSColor.black]))
            let textSize = text.size()
            let gap: CGFloat = 5
            let height = max(Self.ringSize, ceil(textSize.height))
            let width = ceil(Self.ringSize + gap + textSize.width)
            // Template alpha separates a quiet track, solid remaining arc and pause bars.
            let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
                let center = NSPoint(x: Self.ringSize / 2, y: height / 2)
                let radius: CGFloat = 6.8
                let box = NSRect(
                    x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                let track = NSBezierPath(ovalIn: box)
                track.lineWidth = 2
                NSColor.black.withAlphaComponent(0.28).setStroke()
                track.stroke()
                let remaining = min(1, max(0, fraction))
                if remaining >= 0.999 {
                    let ring = NSBezierPath(ovalIn: box)
                    ring.lineWidth = 2
                    NSColor.black.setStroke()
                    ring.stroke()
                } else if remaining > 0 {
                    let arc = NSBezierPath()
                    arc.appendArc(withCenter: center, radius: radius, startAngle: 90,
                                  endAngle: 90 - 360 * CGFloat(remaining), clockwise: true)
                    arc.lineWidth = 2
                    arc.lineCapStyle = .round
                    NSColor.black.setStroke()
                    arc.stroke()
                }
                NSColor.black.setFill()
                if paused {
                    for x in [center.x - 2.3, center.x + 0.3] {
                        let bar = NSBezierPath(
                            roundedRect: NSRect(x: x, y: center.y - 2.5, width: 2, height: 5),
                            xRadius: 1, yRadius: 1)
                        bar.fill()
                    }
                } else {
                    NSBezierPath(ovalIn: NSRect(
                        x: center.x - 1.7, y: center.y - 1.7, width: 3.4, height: 3.4)).fill()
                }
                text.draw(at: NSPoint(x: Self.ringSize + gap, y: floor((height - textSize.height) / 2)))
                return true
            }
            image.isTemplate = true
            image.accessibilityDescription = description
            return image
        }

        var body: some View {
            let label = clock.label
            let kind = session.resting ? "Break" : "Focus"
            let phase = session.pause != nil ? "\(kind) paused" : session.preparing ? "\(kind) in" : kind
            // Speak a duration rather than a time of day, including while paused.
            let time = TimerStyle.remainingDescription(Int(ceil(clock.remaining)))
            let description = "\(appName), \(phase), \(session.displayTitle), \(time)"
            let raw = session.resting ? "Break" : session.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = raw.isEmpty ? (session.resting ? "Break" : "Focus") : raw
            let duration = session.preparing ? 5 : max(1, Double(session.end - session.start) / 1000)
            let fraction = min(1, max(0, clock.remaining / duration))
            let image = renderIcon(
                label: label, title: title, fraction: fraction, paused: session.pause != nil,
                description: description)
            #if FOCUS_SMOKE_TEST
                let _ = ClockRenderProbe.menu(image, label: label, phase: phase, title: title)
            #endif
            Image(nsImage: image).accessibilityLabel(Text(verbatim: description))
                .help(session.displayTitle)
        }
    }

    private struct QuickPlan: View {
        @ObservedObject var store: Store
        @Environment(\.openWindow) private var openWindow
        var body: some View {
            if store.plan.serial == 0 {
                Text(store.openError.isEmpty ? Design.openingPlan : Design.openFailed)
            } else if let session = store.plan.session {
                Text("\(session.phase) · \(session.displayTitle)")
                if session.pause == nil {
                    Text(store.plan.phaseDetail(session))
                }
                if let next = store.plan.afterBreak(session) {
                    Text("\(Design.nextUp) · \(next)")
                }
                // Keep each native command's title, symbol and action together.
                if session.pause == nil {
                    Button("Pause", systemImage: "pause") { store.send("pause", ["target": session.id]) }
                } else {
                    Button("Resume", systemImage: "play") { store.send("resume", ["target": session.id]) }
                }
                if !session.resting, let task = store.plan.tasks.first(where: { $0.id == session.task }) {
                    Button(Design.finishTask, systemImage: "checkmark.circle") {
                        store.act("finish", task, session: session)
                    }
                }
                Button(session.resting ? Design.skipBreak : Design.endSession, systemImage: "stop") {
                    store.stop(session)
                }
            } else {
                let tasks = store.plan.nextChoices(today: Date.now.day)
                if store.plan.breakPrompt != nil { Text(Design.whatsNext) }
                else { Text(tasks.isEmpty ? Design.emptyDay : "Today · \(tasks.count) open") }
                ForEach(tasks.prefix(5)) { task in
                    let label = task.id == store.plan.continueTask ? "Continue this task · \(task.title)" : task.title
                    Button("\(label) · \(task.minutes) min", systemImage: "play.circle") {
                        store.act("start", task)
                    }
                }
                Button(Design.continueFocus, systemImage: "timer") {
                    store.send("free", ["minutes": Design.defaultMinutes])
                }
                Button(Design.focusDuration + "…", systemImage: "clock") {
                    openWindow(id: "plan")
                    NSApp.activate(ignoringOtherApps: true)
                    store.choosingDuration = true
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

// The timer mounts the compact clock only during a pull. Settings keeps the
// agenda in place behind its form so returning preserves the scroll position.
struct PagePull: ViewModifier {
    @Binding var expanded: Bool
    @Binding var preview: Bool
    let atTop: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @GestureState private var tracking = false
    @State private var distance: CGFloat = 0
    @State private var accepted: Bool?

    func body(content: Content) -> some View {
        content.offset(y: reduced ? 0 : distance)
            .simultaneousGesture(
                DragGesture(minimumDistance: 12, coordinateSpace: .global)
                    .updating($tracking) { _, active, _ in active = true }
                    .onChanged { drag in
                        let delta = drag.translation
                        if accepted == nil { accepted = atTop && delta.height > abs(delta.width) }
                        guard accepted == true else { return }
                        if !preview && !reduced { preview = true }
                        distance = max(0, delta.height - 12)
                    }
                    .onEnded { drag in
                        guard accepted == true else { return }
                        if distance > 100 || (distance > 32 && drag.predictedEndTranslation.height > 180) {
                            expanded = false
                        }
                    }
            )
            .onChange(of: tracking) { _, active in
                guard !active else { return }
                accepted = nil
                if expanded {
                    withAnimation(reduced ? nil : Design.arrivalMotion) {
                        distance = 0
                        preview = false
                    }
                }
            }
            .onDisappear { preview = false }
    }
}

private struct NextTaskChoice: View {
    let task: Item
    let today: String
    let suggested: Bool
    var continuing = false
    var previewText: String?
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    private var accent: Color { Design.focusSignal(scheme) }

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    if suggested {
                        Text(continuing ? "Continue this task" : Design.startFocus).font(Design.actionLabel)
                    }
                    Text(task.title).font(suggested ? Design.summaryHeading : Design.taskHeading)
                    Text((task.day == today ? "" : task.dateLabel + "  ·  ") + task.details(duration: previewText))
                        .foregroundStyle(suggested ? Color.white : Design.muted(scheme)).font(.subheadline)
                }
                Spacer()
                Image(systemName: "play").controlSymbol().foregroundStyle(suggested ? Color.white : accent)
            }.multilineTextAlignment(.leading).padding(16)
                .foregroundStyle(suggested ? Color.white : Design.ink(scheme))
                .background(suggested ? actionFill : Design.surface(scheme), in: RoundedRectangle(cornerRadius: Design.cardRadius))
                .contentShape(Rectangle())
        }.accessibilityHint(Design.startFocus)
    }
}

#if os(iOS)
private struct CompletionCheck: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var appeared = false

    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: Design.mobileIcon))
            .scaleEffect(reduced || appeared ? 1 : 0.55)
            .onAppear {
                if !reduced {
                    withAnimation(.spring(duration: 0.22, bounce: 0.25)) { appeared = true }
                }
            }
    }
}

// The window's preferred scheme controls the status icons. Keep the user's
// actual appearance for the task list even under a dark sky in light mode.
private struct SceneAppearance: UIViewRepresentable {
    @Binding var scheme: ColorScheme?

    final class Reader: UIView {
        var changed: ((ColorScheme) -> Void)?
        private weak var observed: UIWindowScene?
        private var registration: (any UITraitChangeRegistration)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let registration { observed?.unregisterForTraitChanges(registration) }
            observed = window?.windowScene
            guard let observed else { return }
            registration = observed.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (_: UIWindowScene, _: UITraitCollection) in
                self?.update()
            }
            update()
        }

        private func update() {
            DispatchQueue.main.async { [weak self] in
                guard let scene = self?.observed else { return }
                self?.changed?(scene.traitCollection.userInterfaceStyle == .dark ? .dark : .light)
            }
        }
    }

    func makeUIView(context: Context) -> Reader { Reader() }
    func updateUIView(_ view: Reader, context: Context) { view.changed = { scheme = $0 } }
}

private struct MobileAgenda: View {
    let store: Store
    @Environment(\.colorScheme) private var scheme
    @State private var appearance: ColorScheme?

    var body: some View {
        Agenda(store: store)
            .environment(\.colorScheme, appearance ?? scheme)
            .background { SceneAppearance(scheme: $appearance).allowsHitTesting(false) }
    }
}
#endif

// Keep unfinished titles with their original destination across date changes,
// timer starts, search and editor cancellation. Only a successful save clears one.
@Observable
private final class CaptureDrafts {
    var titles = [String: String]()
    var saving = false

    func clear(_ item: Item) {
        if titles[item.day] == item.title { titles[item.day] = nil }
    }
}

private struct QuickCapture: View {
    let store: Store
    let drafts: CaptureDrafts
    let destination: String
    let focused: FocusState<Bool>.Binding
    let details: () -> Void
    @Environment(\.colorScheme) private var scheme
    private var label: String { destination.isEmpty ? Design.addToInbox : Design.addTask }
    private var title: String { drafts.titles[destination] ?? "" }
    private var blank: Bool { title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func submit() {
        guard !blank, !drafts.saving else { return }
        let task = Item(title: title, day: destination)
        drafts.saving = true
        store.save(task, failure: { message in
            drafts.saving = false
            store.error = message
        }) {
            drafts.clear(task)
            drafts.saving = false
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: details) {
                Image(systemName: blank ? "plus" : "ellipsis.circle").font(.title3).controlSymbol()
                    .foregroundStyle(Design.focusSignal(scheme))
                    .frame(width: Design.controlTarget, height: Design.controlTarget)
            }.accessibilityLabel("Add a task with details").help("Add a task with details")
                .disabled(drafts.saving)
                #if os(iOS)
                    .keyboardShortcut("n")
                #endif
            TextField(label, text: Binding(get: { title }, set: { drafts.titles[destination] = $0 }))
                .textFieldStyle(.plain).font(Design.actionLabel).focused(focused)
                .padding(.trailing, blank ? 10 : 0).frame(minHeight: Design.controlTarget)
                .accessibilityLabel(label).accessibilityHint("Press Return to add the task")
                .submitLabel(.done).onSubmit {
                    submit()
                    #if os(iOS)
                        focused.wrappedValue = false
                    #endif
                }
            if !blank {
                Button(action: submit) {
                    Image(systemName: "arrow.up.circle").font(.title2).controlSymbol().foregroundStyle(Design.focusSignal(scheme))
                        .frame(width: Design.controlTarget, height: Design.controlTarget)
                }.accessibilityLabel(label).help(label).disabled(drafts.saving)
            }
        }.buttonStyle(Press()).frame(maxWidth: .infinity, minHeight: Design.controlTarget)
            .background(Design.surface(scheme), in: RoundedRectangle(cornerRadius: Design.fieldRadius))
            .overlay {
                RoundedRectangle(cornerRadius: Design.fieldRadius)
                    .strokeBorder(focused.wrappedValue ? Design.focusSignal(scheme) : Color.clear)
                    .allowsHitTesting(false)
            }
    }
}

struct Agenda: View {
    #if FOCUS_SMOKE_TEST
        @Environment(\.openWindow) private var openWindow
    #endif
    @ObservedObject var store: Store
    #if os(iOS)
        @Environment(\.timeZone) private var zone
        @State private var dayShift: CGFloat = 0
    #endif
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var chosenDay: DateComponents?
    @State private var calendarPull = CalendarPull()
    @State private var inboxOpen = false
    @State private var searching = false
    @State private var suggestions = false
    @State private var drafts = CaptureDrafts()
    @FocusState private var capturing: Bool
    @State private var found: Item?
    @State private var suggestedAnytime: String?
    @State private var editing: Item?
    @State private var reopening: Item?
    @AccessibilityFocusState(for: .voiceOver) private var addFocused: Bool
    @State private var returnToAdd = false
    @State private var settings = false
    @State private var expanded = false
    @State private var previewPlan = false
    @State private var choicePrompt: String?
    @State private var timerAtTop = true
    @State private var folded = true
    @State private var hoveringCompleted = false
    @State private var highlighted: String?
    @FocusState private var navigating: Bool
    @Environment(\.layoutDirection) private var direction
    #if os(macOS)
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
    private var inbox: [Item] { store.plan.tasks.filter { $0.day.isEmpty } }
    private var title: String {
        if today { return "Today" }
        if Calendar.current.isDate(selected, equalTo: .now, toGranularity: .year) {
            return selected.formatted(.dateTime.month().day())
        }
        return selected.formatted(.dateTime.month().day().year())
    }
    private var accent: Color { Design.focusSignal(scheme) }
    private var surface: Color { Design.surface(scheme) }
    private var muted: Color { Design.muted(scheme) }
    private var motion: Animation? { reduceMotion ? nil : Design.arrivalMotion }

    private func choose(_ value: Date) {
        highlighted = nil
        suggestedAnytime = nil
        if !Calendar.current.isDate(value, inSameDayAs: selected) {
            #if os(iOS)
                dayShift = (value > selected) == (direction == .leftToRight) ? 12 : -12
            #endif
            folded = true
        }
        // A selected day stays on that calendar date across a time-zone change.
        let calendar = Calendar.current
        var selection = Transaction()
        selection.disablesAnimations = true
        withTransaction(selection) {
            chosenDay = calendar.isDateInToday(value) ? nil : calendar.dateComponents([.era, .year, .month, .day], from: value)
        }
    }

    private func switchHint(_ session: Session) -> String {
        if session.intermediateBreak { return "The break and remaining intervals will end. The new timer will start." }
        return session.resting ? Design.skipHint : session.task.isEmpty ? Design.switchFreeHint : Design.switchHint
    }

    // Defer navigation during loading or an open draft. Never discard an
    // editor or sync credentials in response to a notification.
    private var pendingReminder: UUID? {
        guard store.plan.serial > 0, editing == nil, !settings else { return nil }
        return store.anytimeOpened
    }

    private func openToday() {
        store.anytimeOpened = nil
        expanded = false
        searching = false
        suggestions = false
        store.choosingDuration = false
        inboxOpen = false
        choose(.now)
        if calendarPull.visible { calendarPull.toggleVisibility() }
        if let prompt = store.plan.breakPrompt { store.send("dismissBreak", ["target": prompt]) }
        found = store.plan.anytimeSuggestion(today: Date.now.day)
        suggestedAnytime = found?.id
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

    private func editTask(_ task: Item) {
        if !task.archived { editing = task }
        else if let series = store.plan.tasks.first(where: { $0.id == task.series }) { editing = series }
        else { store.error = "This series is no longer available." }
    }

    private func editCapture() {
        guard !drafts.saving else { return }
        let destination = inboxOpen ? "" : day
        capturing = false
        returnToAdd = addFocused
        editing = Item(title: drafts.titles[destination] ?? "", day: destination)
    }

    private func toggle(_ task: Item) {
        if task.done { store.notice = nil; reopening = task }
        else { store.act("done", task) }
    }

    private func reopen(_ task: Item) {
        if !task.archived { store.act("done", task); return }
        guard let next = store.plan.tasks.first(where: { $0.id == task.series }),
              task.id == "history:" + next.version, store.plan.repeatUndo?[next.id] != nil
        else { store.error = Design.repeatChanged; return }
        store.act("undoRepeat", next)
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
                        if !expanded || store.plan.session == nil || store.plan.breakPrompt != nil || settings {
                            Design.canvas(scheme).frame(height: 1)
                                .background(Design.canvas(scheme), ignoresSafeAreaEdges: [.top, .horizontal])
                                .accessibilityHidden(true)
                        }
                    }
                    .navigationTitle("Plan")
                    .toolbar(.hidden, for: .navigationBar)
            }.tint(accent)
                .sensoryFeedback(.impact(weight: .light), trigger: store.notice?.id) { _, id in
                    id != nil && store.notice?.completed == true && phase == .active
                }
        #else
            workspace
                #if FOCUS_SMOKE_TEST
                    .task {
                        await checkFocusRestart(store, expanded: $expanded, settings: $settings, calendar: calendarPull,
                                                openPlan: { openWindow(id: "plan") }) {
                            startFocus($0)
                        }
                    }
                #endif
        #endif
    }

    private func feedback(_ notice: Store.Notice) -> some View {
        let message = Label {
            Text(notice.message)
        } icon: {
            #if os(iOS)
                if notice.completed {
                    CompletionCheck().foregroundStyle(accent).id(notice.id)
                } else {
                    Image(systemName: "checkmark.circle")
                }
            #else
                Image(systemName: "checkmark.circle")
            #endif
        }
        let actions = HStack(spacing: 12) {
            if let destination = notice.destination {
                Button {
                    if let d = Date.localDay.date(from: destination) {
                        inboxOpen = false
                        choose(d)
                    } else { inboxOpen = true }
                    store.notice = nil
                } label: {
                    Text("View").frame(minWidth: Design.controlTarget, minHeight: Design.controlTarget)
                }
            }
            if let task = notice.returnToInbox ?? notice.undo {
                Button {
                    store.notice = nil
                    if notice.returnToInbox != nil {
                        store.save(task) { inboxOpen = true }
                    } else {
                        store.act(task.repeat == "none" ? "done" : "undoRepeat", task)
                    }
                } label: {
                    Text("Undo").frame(minWidth: Design.controlTarget, minHeight: Design.controlTarget)
                }.keyboardShortcut(capturing ? nil : KeyboardShortcut("z"))
            }
        }.buttonStyle(Press()).foregroundStyle(accent)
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
        }.font(Design.actionLabel).foregroundStyle(Design.ink(scheme))
            .padding(.horizontal, 16).frame(maxWidth: 680, minHeight: 48, alignment: .leading)
            .background(Design.selection(scheme).opacity(0.94), in: RoundedRectangle(cornerRadius: Design.cardRadius))
            .overlay { RoundedRectangle(cornerRadius: Design.cardRadius).strokeBorder(Design.edge(scheme)).allowsHitTesting(false) }
            .padding(.horizontal, desktop ? 16 : Design.mobileGutter)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var workspace: some View {
        plan
            .disabled(settings)
            .allowsHitTesting(!settings)
            .accessibilityHidden(settings)
            .overlay {
                if settings {
                    Preferences(store: store, url: store.plan.url, presented: $settings)
                        .tint(accent)
                        .transition(reduceMotion ? .identity : .move(edge: .bottom))
                }
            }
            .animation(motion, value: settings)
            .onChange(of: pendingReminder, initial: true) { _, request in
                if request != nil { openToday() }
            }
            .sheet(isPresented: $store.choosingDuration) {
                FocusDuration(store: store) {
                    if phase == .active { expanded = true }
                }
                    .dynamicTypeSize(Design.textSizes).tint(accent)
            }
            .sheet(isPresented: $suggestions) {
                DaySuggestions(store: store, added: { task in
                    choose(.now)
                    found = task
                }, focus: { startFocus($0) })
                    .dynamicTypeSize(Design.textSizes).tint(accent)
            }
    }

    private var plan: some View {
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
                            Text(Design.retry).font(Design.actionLabel).foregroundStyle(.white)
                                .padding(.horizontal, 18).frame(minHeight: Design.controlTarget)
                                .background(actionFill, in: Capsule())
                        }.buttonStyle(Press())
                    }
                }.multilineTextAlignment(.center).padding()
            } else if let prompt = store.plan.breakPrompt {
                nextTask(prompt)
            } else if !expanded || previewPlan || store.plan.session == nil {
                VStack(spacing: 0) {
                    agenda
                    #if os(macOS)
                        UpdateNotice().frame(maxWidth: Design.desktopWidth).padding(.horizontal, Design.desktopGutter)
                    #endif
                    #if os(iOS)
                        if let notice = store.notice { feedback(notice) }
                        mobileBar
                    #else
                        if let session = store.plan.session {
                            HStack(spacing: 0) {
                                TimerCard(store: store, session: session, expanded: false) { expanded = true }
                                addTask.padding(.trailing, 12)
                            }.background(surface.ignoresSafeArea()).overlay(alignment: .top) { Divider() }
                                .frame(maxWidth: Design.desktopWidth)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                        if let notice = store.notice { feedback(notice) }
                        if store.plan.session == nil {
                            captureActions.frame(maxWidth: Design.desktopWidth)
                                .padding(.horizontal, Design.desktopGutter).padding(.vertical, 18)
                        }
                    #endif
                }.tint(accent).foregroundStyle(Design.ink(scheme))
                    .disabled(expanded).accessibilityHidden(expanded)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
            if expanded, let session = store.plan.session, store.plan.breakPrompt == nil {
                expandedTimer(session)
                    .modifier(PagePull(expanded: $expanded, preview: $previewPlan, atTop: timerAtTop))
                    .transition(reduceMotion ? .identity : .move(edge: .bottom))
                    .zIndex(1)
            }
        }
        // Keep narrow timer content centered on a window-sized canvas.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Design.canvas(scheme).ignoresSafeArea() }
        .animation(motion, value: expanded && store.plan.session != nil)
        .animation(motion, value: store.plan.breakPrompt)
        .animation(motion, value: store.notice?.id)
        .onChange(of: store.plan.session?.id) { previous, id in
            if id != nil { suggestedAnytime = nil }
            if id == nil { expanded = false }
            else if previous != nil, let session = store.plan.session, session.resting,
                    session.pause == nil, phase == .active, !settings, !searching, !suggestions, editing == nil {
                expanded = true
            }
        }
        #if os(macOS)
            .onReceive(NotificationCenter.default.publisher(for: .settingsRequest)) { _ in
                guard !searching, !suggestions, !store.choosingDuration, editing == nil else { return }
                capturing = false
                settings = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .monthRequest)) { _ in
                guard !settings, !searching, !suggestions, !store.choosingDuration, editing == nil,
                      !inboxOpen, !expanded, store.plan.breakPrompt == nil else { return }
                calendarPull.toggle(reduced: reduceMotion)
            }
            .onReceive(NotificationCenter.default.publisher(for: .newTaskRequest)) { _ in
                guard !settings, !searching, !suggestions, !store.choosingDuration, editing == nil else { return }
                expanded = false
                editCapture()
            }
            .onExitCommand {
                if settings || searching || suggestions || store.choosingDuration || editing != nil { return }
                if capturing { capturing = false; navigating = true; return }
                if let prompt = store.plan.breakPrompt { store.send("dismissBreak", ["target": prompt]); return }
                if expanded { expanded = false }
                else if inboxOpen { inboxOpen = false }
                else if calendarPull.expanded { calendarPull.toggle(reduced: reduceMotion) }
                else if calendarPull.visible { calendarPull.toggleVisibility() }
            }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            suggestedAnytime = nil
            store.refreshReminders()
            store.objectWillChange.send()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            Date.localDay.timeZone = .current
            store.refreshReminders()
            store.objectWillChange.send()
        }
        .sheet(item: $editing, onDismiss: {
            if returnToAdd {
                returnToAdd = false
                addFocused = true
            }
        }) { task in
            // Presented sheets can start with the system size rather than the plan's range.
            Editor(store: store, item: task, sourceDay: inboxOpen ? "" : day) {
                if task.id.isEmpty { drafts.clear(task) }
            }
                .dynamicTypeSize(Design.textSizes).tint(accent)
        }
        .sheet(isPresented: $searching, onDismiss: {
            if let found { highlighted = found.id; navigating = true }
        }) {
            TaskSearch(store: store) { task in
                searching = false
                inboxOpen = task.day.isEmpty
                if let value = Date.localDay.date(from: task.day) { choose(value) }
                found = task
            }.dynamicTypeSize(Design.textSizes).tint(accent)
                #if os(iOS)
                    .presentationDragIndicator(.visible)
                #endif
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
        .alert(Design.undoCompletion, isPresented: Binding(
            get: { reopening != nil }, set: { if !$0 { reopening = nil } }
        ), presenting: reopening) { task in
            Button("Undo") { reopen(task) }
            Button("Cancel", role: .cancel) {}
        } message: { task in Text(task.title) }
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

    private func expandedTimer(_ session: Session) -> some View {
        #if os(iOS)
            // Only the fullscreen scenery follows wall time. The session keeps its synced deadline.
            TimelineView(.everyMinute) { tick in
                let trail = Trail.at(tick.date, zone: zone)
                timerViewport { size in
                    TimerCard(store: store, session: session, trail: trail, viewport: size) { expanded = false }
                        .frame(maxWidth: .infinity)
                }
                .background {
                    LinearGradient(colors: [trail.sky, trail.sky, trail.ground, trail.ground],
                                   startPoint: .top, endPoint: .bottom).ignoresSafeArea()
                }
                .preferredColorScheme(settings ? nil : (trail == .aurora ? .dark : .light))
            }
        #else
            timerViewport { size in
                // Leave room for the title and actions even in a short window.
                let diameter = min(420, max(240, size.height - 220))
                TimerCard(store: store, session: session, expanded: true, dialSize: diameter)
                    .frame(maxWidth: 570).padding(.horizontal)
                    .frame(maxWidth: .infinity, minHeight: size.height)
            }.background { Design.canvas(scheme).ignoresSafeArea() }
        #endif
    }

    private func timerViewport<Content: View>(@ViewBuilder content: @escaping (CGSize) -> Content) -> some View {
        VStack(spacing: 0) {
            #if os(macOS)
                BackToPlan { expanded = false }
                    .keyboardShortcut(.cancelAction).padding(.horizontal)
                    .frame(maxWidth: .infinity, alignment: .leading)
            #endif
            GeometryReader { viewport in
                ScrollView {
                    VStack(spacing: 0) {
                        content(viewport.size)
                    }
                    .onGeometryChange(for: Bool.self) { proxy in
                        proxy.frame(in: .scrollView).minY >= -1
                    } action: { timerAtTop = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private func nextTask(_ prompt: String) -> some View {
        let today = Date.now.day
        let tasks = store.plan.nextChoices(today: today)
        let choicesOpen = choicePrompt == prompt
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Button {
                    store.send("dismissBreak", ["target": prompt])
                } label: {
                    Label(Design.backToPlan, systemImage: "chevron.backward").frame(minHeight: Design.controlTarget)
                }.foregroundStyle(muted)
                Label(store.promptAfterFocus ? "Focus complete" : Design.breakComplete, systemImage: "sun.max")
                    .font(Design.actionLabel).foregroundStyle(Design.breakSignal(scheme)).padding(.top, 18)
                Text(Design.whatsNext).font(Design.pageHeading)
                if tasks.isEmpty { Text(Design.emptyDay).foregroundStyle(muted) }
                if let suggested = tasks.first {
                    NextTaskChoice(task: suggested, today: today, suggested: true,
                                   continuing: suggested.id == store.plan.continueTask, previewText: intervalPreview(suggested)) {
                        startFocus(suggested)
                    }
                }
                if tasks.count > 1 {
                    Button {
                        choicePrompt = choicesOpen ? nil : prompt
                    } label: {
                        HStack(spacing: 6) {
                            Text(choicesOpen ? Design.hideOtherTasks : Design.chooseAnother)
                            Image(systemName: "chevron.down").font(.footnote).controlSymbol()
                                .rotationEffect(.degrees(choicesOpen ? 180 : 0))
                        }.frame(minHeight: Design.controlTarget)
                    }.foregroundStyle(accent)
                    if choicesOpen {
                        ForEach(Array(tasks.dropFirst())) { task in
                            NextTaskChoice(task: task, today: today, suggested: false, previewText: intervalPreview(task)) {
                                startFocus(task)
                            }
                        }
                    }
                }
                HStack(spacing: 6) {
                    Button(action: startPomodoro) {
                        Label(Design.continueFocus, systemImage: "timer")
                            .foregroundStyle(tasks.isEmpty ? Color.white : accent)
                            .frame(maxWidth: .infinity, minHeight: Design.controlTarget)
                            .controlCapsule(tasks.isEmpty ? actionFill : Design.selection(scheme), scheme: scheme, primary: tasks.isEmpty)
                    }
                    durationButton
                }
                Button {
                    store.send("dismissBreak", ["target": prompt]) {
                        inboxOpen = false
                        choose(.now)
                        editing = Item(day: today)
                    }
                } label: {
                    Label(Design.addTask, systemImage: "plus").font(Design.actionLabel).foregroundStyle(accent)
                        .frame(maxWidth: .infinity, minHeight: Design.controlTarget)
                }
            }.frame(maxWidth: 560).padding(20).frame(maxWidth: .infinity)
                .buttonStyle(Press()).foregroundStyle(Design.ink(scheme))
        }
    }

    private var inboxList: some View {
        InboxList(
            store: store, items: inbox, date: selected,
            edit: editTask, schedule: schedule, toggle: toggle, expand: { expanded = true },
            foundID: navigating ? highlighted : found?.id)
    }

    #if os(iOS)
    private var mobileBar: some View {
        VStack(spacing: 0) {
            if let session = store.plan.session {
                Design.divider(scheme).opacity(0.55).frame(height: 1)
                HStack(spacing: 0) {
                    TimerCard(store: store, session: session) { expanded = true }
                    addTask.padding(.trailing, 12)
                }
                SessionTime(session: session, end: store.plan.clockEnd(session)) { remaining in
                    let duration = max(1, Double(session.end - session.start) / 1000)
                    let elapsed = session.preparing ? 0 : max(0, 1 - remaining / duration)
                    session.style.signal(scheme).scaleEffect(x: CGFloat(elapsed), y: 1, anchor: .leading)
                }.frame(height: 2).background(Design.selection(scheme)).clipShape(Capsule())
                    .padding(.horizontal, Design.mobileGutter).padding(.bottom, 8).accessibilityHidden(true)
            } else {
                captureActions.padding(.horizontal, Design.mobileGutter)
                    .padding(.vertical, verticalSize == .compact ? 2 : 8)
            }
        }.frame(maxWidth: Design.desktopWidth + 2 * Design.desktopGutter)
        .frame(maxWidth: .infinity)
        .background(Design.canvas(scheme), ignoresSafeAreaEdges: [.bottom, .horizontal])
    }
    #endif

    private var captureActions: some View {
        let layout = typeSize >= .xLarge ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
        let destination = inboxOpen ? "" : day
        return layout {
            QuickCapture(store: store, drafts: drafts, destination: destination,
                         focused: $capturing, details: editCapture)
                .id(destination).frame(minWidth: 146)
                .accessibilityFocused($addFocused)
            if !inboxOpen && (desktop || !capturing) {
                HStack(spacing: 0) {
                    pomodoro
                    Divider().frame(height: 18)
                    durationButton
                }.foregroundStyle(accent)
                    .background(Design.focusField(scheme), in: Capsule())
            }
        }
    }

    private var addTask: some View {
        let label = inboxOpen ? Design.addToInbox : Design.addTask
        return Button(action: editCapture) {
            Image(systemName: "plus").font(.title3).controlSymbol()
                .foregroundStyle(Design.ink(scheme))
                .frame(width: Design.controlTarget, height: Design.controlTarget)
                .controlCapsule(Design.selection(scheme), scheme: scheme)
        }.buttonStyle(Press()).accessibilityLabel(label)
            .accessibilityFocused($addFocused)
            .help("Add a task with details")
            #if os(iOS)
                .keyboardShortcut("n")
            #endif
    }

    private func startPomodoro() {
        store.send("free", ["minutes": Design.defaultMinutes]) {
            if store.plan.session?.task == "" && phase == .active { expanded = true }
        }
    }

    private var durationButton: some View {
        Button { store.choosingDuration = true } label: {
            Image(systemName: "chevron.down").font(.subheadline).controlSymbol()
                .foregroundStyle(accent).frame(width: Design.controlTarget, height: Design.controlTarget)
        }.buttonStyle(Press()).accessibilityLabel(Design.focusDuration).help(Design.focusDuration)
    }

    private var pomodoro: some View {
        Button(action: startPomodoro) {
            ViewThatFits(in: .horizontal) {
                Label(Design.quickFocus, systemImage: "clock")
                Label("\(Design.defaultMinutes) min", systemImage: "clock")
                Text("\(Design.defaultMinutes) min")
            }.font(Design.actionLabel).padding(.horizontal, desktop ? 16 : 12)
                .frame(minHeight: Design.controlTarget)
        }.buttonStyle(Press()).accessibilityLabel(Design.pomodoro)
            .accessibilityHint(store.plan.focusPreview(Design.defaultMinutes))
            .help(store.plan.focusPreview(Design.defaultMinutes)).keyboardShortcut("p", modifiers: [.command, .shift])
    }

    private var searchButton: some View {
        Button { found = nil; searching = true } label: {
            Image(systemName: "magnifyingglass").font(.title3).controlSymbol()
                .frame(width: Design.mobileTarget, height: Design.mobileTarget)
                .foregroundStyle(Design.ink(scheme))
        }.buttonStyle(Press()).accessibilityLabel(Design.searchTasks)
            .help(Design.searchTasks).keyboardShortcut("f")
    }

    private var returnToday: some View {
        Button { choose(.now) } label: {
            Text("Today").font(Design.actionLabel).foregroundStyle(accent)
                .padding(.horizontal, 12).frame(minHeight: desktop ? 32 : Design.mobileTarget)
                .controlCapsule(Design.selection(scheme), scheme: scheme)
                .frame(minHeight: Design.controlTarget)
        }.buttonStyle(Press())
    }

    private func shiftDay(_ step: Int) {
        if let date = Calendar.current.date(byAdding: .day, value: step, to: selected) { choose(date) }
    }

    private func swipeDate(_ dx: CGFloat) {
        shiftDay((dx < 0) != (direction == .rightToLeft) ? 1 : -1)
    }

    private var dateButton: some View {
        let hint = calendarPull.visible ? "Hide calendar" : Design.showWeek
        return Button {
            capturing = false
            calendarPull.toggleVisibility()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(today ? .custom("GoogleSans-Regular", size: 34, relativeTo: .largeTitle) : Design.pageHeading)
                        .lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                    Image(systemName: "chevron.down").font(.subheadline).controlSymbol()
                        .foregroundStyle(muted).rotationEffect(.degrees(calendarPull.visible ? 180 : 0))
                }
                if today {
                    ViewThatFits(in: .horizontal) {
                        Text(selected.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                        Text(selected.formatted(.dateTime.weekday().month().day()))
                    }.font(.subheadline).foregroundStyle(muted)
                }
            }.frame(minHeight: Design.controlTarget).contentShape(Rectangle())
        }.buttonStyle(Press()).accessibilityHint(hint).help(hint)
            .accessibilityValue(calendarPull.visible ? "Calendar visible" : "Calendar hidden")
            .accessibilityAction(named: Text("Previous day")) { shiftDay(-1) }
            .accessibilityAction(named: Text("Next day")) { shiftDay(1) }
            #if os(iOS)
                .background {
                    // Keep one pan recognizer on the scroll view. Once open,
                    // the strip takes over paging by week or month.
                    if !calendarPull.visible {
                        CalendarPan(pull: calendarPull, reduced: reduceMotion, page: swipeDate)
                    }
                }
                .keyboardShortcut(calendarPull.visible ? nil : KeyboardShortcut("m", modifiers: [.command, .shift]))
            #else
                .highPriorityGesture(DragGesture(minimumDistance: 20).onEnded { drag in
                    let delta = drag.translation
                    if abs(delta.width) > max(26, abs(delta.height)) {
                        swipeDate(delta.width)
                    } else if !calendarPull.visible {
                        calendarPull.finish(delta.height, reduced: reduceMotion)
                    }
                })
            #endif
    }

    private func heading(narrow: Bool, log: DayLog, summary: String) -> some View {
        let stacked = !desktop && (typeSize.isAccessibilitySize || (!today && (narrow || typeSize >= .xLarge)))
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                             : AnyLayout(HStackLayout(spacing: desktop ? 12 : 5))
        return layout {
            dateButton
            if !stacked { Spacer(minLength: 0) }
            HStack(spacing: 0) {
                if today && store.plan.goal > 0 {
                    FocusGoal(goal: store.plan.goal, log: log, offset: store.plan.offset)
                }
                if !today { returnToday }
                headingActions(summary: summary)
            }
        }
    }

    private func headingActions(summary: String? = nil) -> some View {
        HStack(spacing: 0) {
            searchButton
            Menu {
                if today && !inboxOpen {
                    Button("Suggestions", systemImage: "lightbulb") { suggestions = true }
                }
                if !inboxOpen {
                    let count = inbox.filter { !$0.done }.count
                    Button("\(Design.inbox) (\(count))", systemImage: "tray") {
                        capturing = false
                        inboxOpen = true
                    }
                }
                Button("Settings", systemImage: "slider.horizontal.3") {
                    capturing = false
                    settings = true
                }
                #if os(iOS)
                    .keyboardShortcut(",")
                #endif
                if let summary {
                    Divider()
                    Text(summary)
                }
            } label: {
                Image(systemName: "ellipsis").font(.title3).controlSymbol()
                    .frame(width: Design.controlTarget, height: Design.controlTarget)
                    .foregroundStyle(Design.ink(scheme)).contentShape(Rectangle())
            }
            #if os(macOS)
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            #else
                .buttonStyle(.plain).menuOrder(.fixed)
            #endif
                .accessibilityLabel("More options").help("More options · \(store.plan.status)")
        }
    }

    private func calendar(_ repeats: Set<String>) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(selected.formatted(.dateTime.month(.wide).year())).font(Design.sectionHeading)
                Spacer()
                Button { calendarPull.toggle(reduced: reduceMotion) } label: {
                    Text(calendarPull.expanded ? Design.showWeek : Design.showMonth).font(Design.actionLabel)
                        .frame(minHeight: Design.controlTarget)
                }.foregroundStyle(accent)
                    #if os(iOS)
                        .keyboardShortcut("m", modifiers: [.command, .shift])
                    #endif
                Button { calendarPull.toggleVisibility() } label: {
                    Image(systemName: "xmark").controlSymbol().foregroundStyle(muted)
                        .frame(width: Design.controlTarget, height: Design.controlTarget)
                }.accessibilityLabel("Hide calendar").help("Hide calendar")
            }.buttonStyle(Press())
            WeekStrip(date: selected, tasks: store.plan.tasks, repeats: repeats, pull: calendarPull, choose: choose)
                #if FOCUS_SMOKE_TEST
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { ClockRenderProbe.calendarHeight = $0 }
                    .onDisappear { ClockRenderProbe.calendarHeight = nil }
                #endif
        }
    }

    private var agenda: some View {
        #if os(macOS)
            // Let the legacy scrollbar use the trailing page gutter instead of
            // changing all seven column widths when the month stops fitting.
            GeometryReader { available in
                agendaContent(width: available.size.width, height: available.size.height)
            }
        #else
            GeometryReader { available in
                agendaContent(width: nil, height: available.size.height, narrow: available.size.width < 375)
            }
        #endif
    }

    private func agendaContent(width: CGFloat?, height: CGFloat, narrow: Bool = false) -> some View {
        let key = day
        let repeats = store.occurrences(on: key)
        let log = inboxOpen ? DayLog() : store.dayLog(selected)
        let previews = today ? Set<String>() : repeats.ids
        var items = store.plan.tasks.filter {
            $0.day == key || previews.contains($0.id) || (today && !$0.day.isEmpty && $0.day < key && !$0.done)
        }
        if !previews.isEmpty {
            items.sort { ($0.minute ?? 1440, $0.title) < ($1.minute ?? 1440, $1.title) }
        }
        items.append(contentsOf: log.completed)
        let open = items.filter { !$0.done }
        let suggestion = open.first { today && $0.id == suggestedAnytime && $0.day == key && $0.minute == nil }
        let remaining = open.reduce(0) { $0 + $1.minutes }
        let count = items.count - open.count
        let summary = "\(count) of \(items.count) completed · \(Design.durationText(remaining)) planned"
        let goal = today ? store.plan.goal : 0
        let focusedMinutes = goal > 0 ? 0 : max(0, Int((log.total + 30_000) / 60_000))
        let yesterday = desktop && today && !inboxOpen && open.isEmpty && count > 0 && !folded
            ? store.dayLog(Calendar.current.date(byAdding: .day, value: -1, to: .now) ?? .now) : DayLog()
        let yesterdayMinutes = max(0, Int((yesterday.total + 30_000) / 60_000))
        let finished = count > 0 && open.isEmpty
        let celebrate = finished && store.plan.session == nil && (!desktop || folded)
        let summaryOnly = desktop && celebrate
        let weekHeight = calendarPull.visible ? Design.weekdayHeight + 2 * Design.controlTarget + (desktop ? 20 : 15) : 0
        let sceneHeight = calendarPull.expanded || (!desktop && finished) ? 0 :
            max(0, height - (desktop ? 145 : 110) - weekHeight)
        let welcome = items.isEmpty && store.plan.session == nil && log.entries.isEmpty
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: desktop ? 20 : 15) {
                    if inboxOpen {
                        HStack {
                            Button { inboxOpen = false } label: {
                                Label(Design.backToDay, systemImage: "chevron.backward")
                                    .font(Design.actionLabel).foregroundStyle(accent).frame(minHeight: Design.mobileTarget)
                            }.buttonStyle(Press())
                            Spacer()
                            headingActions()
                        }
                        inboxList
                    } else {
                        heading(narrow: narrow, log: log, summary: summary)
                        if calendarPull.visible { calendar(repeats.busy) }
                        Group {
                            if welcome || celebrate {
                                OpenDay(completed: count, focused: focusedMinutes, showTasks: summaryOnly ? { folded = false } : nil)
                                    .frame(minHeight: sceneHeight)
                                    .transition(.opacity)
                            }
                            if !welcome && !summaryOnly {
                                taskList(items, key: key, suggestion: suggestion?.id, previews: previews, log: log,
                                         focused: focusedMinutes, yesterday: yesterdayMinutes)
                            }
                        }
                        #if os(iOS)
                        .keyframeAnimator(initialValue: CGFloat.zero, trigger: key) { content, offset in
                            content.offset(x: reduceMotion ? 0 : offset)
                        } keyframes: { _ in
                            MoveKeyframe(dayShift)
                            CubicKeyframe(CGFloat.zero, duration: Double(Design.arrivalMs) / 1000)
                        }
                        #endif
                    }
                }.padding(.horizontal, desktop ? Design.desktopGutter : Design.mobileGutter).padding(
                    .top, desktop ? 26 : 16
                ).padding(
                    .bottom, 12
                ).frame(maxWidth: Design.desktopWidth + 2 * Design.desktopGutter)
                    .frame(width: width)
                    .frame(maxWidth: .infinity, alignment: width == nil ? .center : .leading)
                    .id("top").animation(motion, value: open.isEmpty).animation(motion, value: celebrate)
                    .animation(motion, value: calendarPull.visible)
            }
                .focusable()
                .focused($navigating)
                .focusEffectDisabled()
                .onAppear { if desktop { navigating = true } }
                .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .return, .space]) { key in
                    navigate(key, items: items, previews: previews, folded: folded)
                }
                .onChange(of: highlighted) { _, id in
                    guard let id else { return }
                    proxy.scrollTo(id, anchor: .center)
                }
                .onChange(of: day) { _, _ in proxy.scrollTo("top", anchor: .top) }
                .onChange(of: finished) { _, done in
                    if done && !inboxOpen {
                        folded = true
                        proxy.scrollTo("top", anchor: .top)
                    }
                }
                .onChange(of: inboxOpen) { _, _ in
                    highlighted = nil
                    if inboxOpen { suggestedAnytime = nil }
                    if found == nil { proxy.scrollTo("top", anchor: .top) }
                }
                .onChange(of: found, initial: true) { _, task in
                    guard let task else { return }
                    proxy.scrollTo(task.id, anchor: .center)
                }
        }
    }

    private func navigate(_ key: KeyPress, items: [Item], previews: Set<String>, folded: Bool) -> KeyPress.Result {
        guard !capturing, !settings, editing == nil, !searching, !suggestions, !store.choosingDuration else { return .ignored }
        if !inboxOpen && (key.key == .leftArrow || key.key == .rightArrow) {
            shiftDay(key.key == .leftArrow ? -1 : 1)
            return .handled
        }
        let choices = inboxOpen ? inbox.filter { !$0.done } : items.filter { !$0.done || !folded }
        guard !choices.isEmpty else { return .ignored }
        let index = choices.firstIndex { $0.agendaRowID == highlighted }
        if key.key == .upArrow || key.key == .downArrow {
            let down = key.key == .downArrow
            let next = (index ?? (down ? -1 : choices.count)) + (down ? 1 : -1)
            highlighted = choices[min(choices.count - 1, max(0, next))].agendaRowID
        } else if let index {
            let task = choices[index]
            if !previews.contains(task.id), store.plan.session?.isActive(task) == true,
               key.key == .space || key.modifiers.contains(.command) { expanded = true }
            else if key.key == .space && !previews.contains(task.id) { toggle(task) }
            else if key.modifiers.contains(.command) && !task.done && !previews.contains(task.id) {
                startFocus(task)
            } else { editTask(task) }
        } else { return .ignored }
        return .handled
    }

    private func taskList(_ items: [Item], key: String, suggestion: String?, previews: Set<String>, log: DayLog,
                          focused: Int, yesterday: Int) -> some View {
        let groups = Dictionary(grouping: items) { t in
            if t.done { return "Completed" }
            if t.day < key && !previews.contains(t.id) { return "Overdue" }
            return t.minute == nil ? "Anytime" : "Schedule"
        }
        let times = Dictionary(uniqueKeysWithValues: log.entries.map { ($0.task, $0) })
        let visible = Set(items.map(\.id))
        let extra = ForEach(log.entries.filter { !visible.contains($0.task) }, id: \.task) { entry in
            HStack {
                Text(entry.title).font(Design.taskHeading)
                Spacer()
                WorkedTime(entry: entry, log: log, offset: store.plan.offset)
            }.padding(.vertical, 10)
        }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(["Overdue", "Schedule", "Anytime", "Completed"], id: \.self) { name in
                if desktop && name == "Completed" { extra }
                if let tasks = groups[name] {
                    let collapsible = name == "Completed"
                    let allDone = desktop && collapsible && tasks.count == items.count
                    let header = HStack {
                        HStack(alignment: .firstTextBaseline) {
                            Text(allDone ? Design.allDone : name).font(Design.actionLabel)
                                .foregroundStyle(name == "Overdue" ? Design.danger(scheme) : muted)
                            Text(allDone ? (tasks.count == 1 ? "1 task" : "\(tasks.count) tasks") : "\(tasks.count)")
                                .font(.subheadline).foregroundStyle(muted)
                        }
                        if collapsible {
                            Spacer()
                            if desktop && focused > 0 {
                                Text("\(Design.durationText(focused)) focused").font(.subheadline).foregroundStyle(muted)
                            }
                            Image(systemName: "chevron.down").controlSymbol().rotationEffect(.degrees(folded ? -90 : 0))
                                .frame(width: 30, height: 30)
                                .background(hoveringCompleted ? Design.selection(scheme) : .clear, in: Circle())
                        }
                    }.padding(.bottom, collapsible ? 0 : 8).contentShape(Rectangle())
                    if collapsible {
                        Button {
                            folded.toggle()
                        } label: {
                            header.frame(minHeight: Design.controlTarget)
                        }.buttonStyle(.plain).onHover { hoveringCompleted = $0 }.accessibilityValue(folded ? "Collapsed" : "Expanded")
                    } else if name == "Overdue" || groups.keys.filter({ $0 != "Completed" }).count > 1 {
                        header.accessibilityAddTraits(.isHeader)
                    }
                    if !collapsible || !folded {
                        if allDone && yesterday > 0 {
                            Text("\(Design.yesterday) · \(Design.durationText(yesterday)) focused")
                                .font(.subheadline).foregroundStyle(muted).padding(.bottom, 8)
                        }
                        let rows = ForEach(tasks, id: \.agendaRowID) { task in
                            TaskRow(
                                task: task, preview: previews.contains(task.id), overdue: name == "Overdue",
                                session: store.plan.session, suggested: task.id == suggestion,
                                breakMinutes: intervalBreak(task),
                                worked: times[task.id].map { WorkedTime(entry: $0, log: log, offset: store.plan.offset) },
                                edit: {
                                    if previews.contains(task.id) {
                                        if let date = Date.localDay.date(from: task.day) { choose(date) }
                                    } else { editTask(task) }
                                }, act: { op in
                                    if op == "start" { startFocus(task) }
                                    else if op == "expand" { expanded = true }
                                    else if op == "moveToday" { store.act("moveToday", task) }
                                    else { toggle(task) }
                                }
                            )
                            .overlay {
                                if (navigating && highlighted == task.agendaRowID) || (found?.id == task.id && !previews.contains(task.id)) {
                                    RoundedRectangle(cornerRadius: Design.fieldRadius).strokeBorder(.tint, lineWidth: 2)
                                        .allowsHitTesting(false)
                                }
                            }.id(task.agendaRowID)
                            .transition(.opacity)
                        }
                        LazyVStack(spacing: 7) { rows }
                        Color.clear.frame(height: 14)
                    }
                }
            }
            if !desktop && (groups["Completed"] == nil || !folded || store.plan.session != nil) { extra }
        }.animation(motion, value: folded).animation(motion, value: groups["Completed"]?.count)
    }

    private func intervalBreak(_ task: Item) -> Int {
        guard !task.done, store.plan.intervals, store.plan.rest > 0, task.minutes > 30,
              task.id != store.plan.session?.task else { return 0 }
        return store.plan.rest
    }

    private func intervalPreview(_ task: Item) -> String? {
        intervalBreak(task) > 0 ? store.plan.focusPreview(task.minutes) : nil
    }
}
