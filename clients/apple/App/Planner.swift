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
                    store.syncPhaseChanged(phase)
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
                        Button("Start \(store.timerLabel) without a task") {
                            store.start(nil)
                        }.keyboardShortcut("p", modifiers: [.command, .shift])
                            .disabled(store.plan.serial == 0 || store.plan.session != nil)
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
                    MenuTime(clock: store.menuClock, session: session, hidden: store.hideTime)
                } else {
                    Image("BrandMark").accessibilityLabel(Text(appName))
                }
            }.menuBarExtraStyle(.menu)
        #else
            WindowGroup {
                #if FOCUS_SHORTCUT_TEST
                let enlarged = ProcessInfo.processInfo.arguments.contains("-enlarged")
                MobileAgenda(store: store)
                    .frame(width: ProcessInfo.processInfo.environment["TEST_IMMERSIVE"] == nil ? 320 : nil, height: enlarged ? 568 : nil)
                    .dynamicTypeSize(enlarged ? .accessibility3 : .large)
                #else
                let narrow = ProcessInfo.processInfo.environment["NARROW"] == "1"
                MobileAgenda(store: store)
                    .frame(width: narrow ? 320 : nil, height: narrow ? 568 : nil)
                    .task { await PreviewUpdates.check() }
                #endif
            }.onChange(of: phase) { _, newPhase in
                guard store.plan.serial > 0 else { return }
                store.send("visible", ["value": newPhase != .background || store.plan.session != nil])
                store.syncPhaseChanged(newPhase)
                if newPhase == .active {
                    store.refreshReminders()
                    store.send("read")
                    Task { await PreviewUpdates.check() }
                }
            }.onChange(of: store.plan.session?.id) { _, id in
                if phase == .background { store.send("visible", ["value": id != nil]) }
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
        let hidden: Bool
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
                    for x in [center.x - 2.2, center.x + 0.7] {
                        let bar = NSBezierPath(
                            roundedRect: NSRect(x: x, y: center.y - 2.5, width: 1.5, height: 5),
                            xRadius: 0.75, yRadius: 0.75)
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
            let label = hidden ? "" : clock.label
            let kind = session.resting ? "Break" : "Focus"
            let phase = session.preparing ? session.desktopPhase(hideTime: hidden)
                : session.pause != nil ? "\(kind) paused" : kind
            // Speak a duration rather than a time of day, including while paused.
            let time = session.timeDescription(session.seconds(clock.remaining))
            let description = "\(appName), \(phase), \(session.displayTitle)" + (hidden ? "" : ", \(time)")
            let raw = session.resting ? "Break" : session.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = raw.isEmpty ? (session.resting ? "Break" : "Focus") : raw
            let duration = session.preparing ? 5 : max(1, Double(session.end - session.start) / 1000)
            let fraction = hidden || session.countUp ? 1 : min(1, max(0, clock.remaining / duration))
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
                Text("\(session.desktopRowPhase) · \(session.displayTitle)")
                if session.pause == nil && !store.hideTime {
                    Text(store.plan.phaseDetail(session))
                }
                if let next = store.breakPreview {
                    Text("\(Design.nextUp) · \(next)")
                }
                // Keep each native command's title, symbol and action together.
                Button(session.toggleLabel, systemImage: session.toggleSymbol) { store.togglePause(session) }
                if !session.resting, let task = store.plan.tasks.first(where: { $0.id == session.task }) {
                    Button(Design.finishTask, systemImage: session.finishSymbol) {
                        store.act("finish", task, session: session)
                    }
                }
                Button(session.stopLabel, systemImage: session.resting ? session.finishSymbol : "stop") {
                    store.stop(session)
                }
            } else {
                let tasks = store.plan.nextChoices(today: Date.now.day, suggested: store.suggestFocus()?.task)
                if store.plan.breakPrompt != nil { Text(Design.whatsNext) }
                else { Text(tasks.isEmpty ? Design.emptyDay : "Today · \(tasks.count) open") }
                ForEach(tasks.prefix(5)) { task in
                    let label = task.id == store.plan.continueTask ? "Continue this task · \(task.title)" : task.title
                    let minutes = store.startLength(task)
                    Button(label + " · " + (minutes > 0 ? Design.durationText(minutes) : "Count up"), systemImage: "play.fill") {
                        store.start(task)
                    }
                }
                Button("\(store.timerLabel) without a task", systemImage: "timer") {
                    store.start(nil)
                }
                Button(Design.focusDuration + "…", systemImage: "clock") {
                    openWindow(id: "plan")
                    NSApp.activate(ignoringOtherApps: true)
                    store.choosingDuration = true
                }
            }
            Divider()
            Button("Capture to Inbox", systemImage: "tray.and.arrow.down") { store.quickPanel.show() }
                .disabled(store.plan.serial == 0)
            Button("Open plan", systemImage: "calendar") {
                openWindow(id: "plan")
                NSApp.activate(ignoringOtherApps: true)
            }
            Button("Quit \(appName)") { NSApp.terminate(nil) }
        }
    }
#endif

#if os(iOS)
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
                        let projected = drag.predictedEndTranslation.height
                        if projected > 44 && (distance > 100 || (distance > 32 && projected > 180)) {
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
                    } completion: {
                        if !tracking && distance == 0 { preview = false }
                    }
                }
            }
            .onDisappear { preview = false }
    }
}
#endif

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
                    let detail = task.details(duration: previewText)
                    let parts = [task.day == today ? "" : task.dateLabel, detail, task.resumeNote].filter { !$0.isEmpty }
                    if !parts.isEmpty {
                        Text(parts.joined(separator: " · ")).lineLimit(3)
                            .foregroundStyle(suggested ? Color.white : Design.muted(scheme)).font(Design.detailLabel)
                    }
                }
                Spacer()
                Image(systemName: "play.fill").font(.system(size: 16)).foregroundStyle(suggested ? Color.white : accent)
            }.multilineTextAlignment(.leading).padding(16)
                .foregroundStyle(suggested ? Color.white : Design.ink(scheme))
                .cardSurface(suggested ? actionFill : Design.surface(scheme))
                .contentShape(Rectangle())
        }.accessibilityHint(Design.startFocus)
    }
}

#if os(iOS)
private struct CompletionCheck: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var appeared = false

    var body: some View {
        Image(systemName: "checkmark.circle")
            .font(.system(size: Design.mobileIcon)).controlSymbol()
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

// Leave the planner mounted at its exact scroll position. This layer stays
// below the moving player and follows its displayed fraction in both directions.
private struct PlannerFade: View {
    let player: PlayerMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // Keep the rows visible during the initial lift, then fade them
        // before the card reaches the calendar.
        let fade = min(1, max(0, (player.fraction - 0.15) / 0.5))
        Design.canvas(scheme).opacity(Double(fade)).ignoresSafeArea()
            .allowsHitTesting(false).accessibilityHidden(true)
            .transaction { $0.animation = nil }
    }
}

// Both endpoints supply their real anchors throughout travel. Once settled,
// preserve the scroll margins without leaving disabled native controls under
// the visible page. Replacing the entire plan would discard scroll and drafts.
private struct MeasuredSlot<Content: View>: View {
    let mounted: Bool
    @ViewBuilder let content: () -> Content
    @State private var height: CGFloat = 0

    var body: some View {
        if mounted {
            content()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                .transition(.identity)
        } else {
            Color.clear.frame(height: height).allowsHitTesting(false).accessibilityHidden(true)
                .transition(.identity)
        }
    }
}

private struct PlayerLayer: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        content.disabled(!active)
            .accessibilityElement(children: active ? .contain : .ignore)
            .accessibilityHidden(!active)
            .allowsHitTesting(active)
    }
}

// A mounted ScrollView can expose its document even when the enclosing
// ScrollViewReader is hidden. Keep the document and its focus bindings alive,
// but remove its children from accessibility while the picker or day is open.
private struct UpcomingDocument: ViewModifier {
    let overview: Bool
    let active: Bool

    func body(content: Content) -> some View {
        if overview {
            content.accessibilityElement(children: active ? .contain : .ignore)
                .accessibilityHidden(!active)
        } else {
            content
        }
    }
}

private struct CaptureFades: EnvironmentKey {
    static let defaultValue = CaptureFades()
    var text: Double = 1
    var draftActions: Double = 1
    var timer: Double = 1
}

private extension EnvironmentValues {
    var captureFades: CaptureFades {
        get { self[CaptureFades.self] }
        set { self[CaptureFades.self] = newValue }
    }
}

// A vertical TextField still truncates its native placeholder to one line.
// Reserve the same space on the three capture tabs so their controls stay
// aligned through a drag. Only the prompt yields; typed text keeps body size.
private struct PhoneCapturePrompt: ViewModifier {
    let label: String
    let empty: Bool
    let focused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    @ViewBuilder private var narrowPrompt: some View {
        // Keep the destination (including a selected date) together. Size
        // each line independently so "tomorrow" never splits mid-word.
        let prefix = "Add to "
        ZStack(alignment: .leading) {
            Text(Design.addTask).lineLimit(2, reservesSpace: true).hidden()
            if label.hasPrefix(prefix) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(prefix.trimmingCharacters(in: .whitespaces))
                    Text(String(label.dropFirst(prefix.count)))
                }
            } else {
                Text(label)
            }
        }
        .font(Design.actionLabel).lineLimit(1).minimumScaleFactor(0.5)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 6).padding(.trailing, Design.controlGap)
    }

    @ViewBuilder private var prompt: some View {
        if typeSize.isAccessibilitySize {
            ViewThatFits(in: .horizontal) {
                ZStack(alignment: .leading) {
                    Text(Design.addToTomorrow).hidden()
                    Text(label)
                }.fixedSize()
                narrowPrompt
            }
        } else {
            Text(label).lineLimit(1).minimumScaleFactor(0.6)
        }
    }

    func body(content: Content) -> some View {
        ZStack(alignment: .leading) {
            content
            if empty {
                // Only the native field should announce the prompt. A regular
                // overlay still exports each visible line as a static label.
                prompt.hidden().overlay {
                    GeometryReader { bounds in
                        Canvas { context, size in
                            if let symbol = context.resolveSymbol(id: 0) {
                                context.draw(symbol, at: CGPoint(x: size.width / 2, y: size.height / 2))
                            }
                        } symbols: {
                            prompt.frame(width: bounds.size.width, height: bounds.size.height, alignment: .leading)
                                .foregroundStyle(Design.muted(scheme)).tag(0)
                        }
                    }
                }.padding(.leading, focused ? 3 : 0)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }.font(.body)
    }
}
#endif

// Keep unfinished titles with their original destination across date changes,
// timer starts, search and editor cancellation. Only a successful save clears one.
@Observable
private final class CaptureDrafts {
    var titles = [String: String]()
    var saving = false

    func clear(_ title: String, at destination: String) {
        if titles[destination] == title { titles[destination] = nil }
    }
}

#if os(macOS)
// AppKit dims the native prompt. Size quick entry with a full-contrast label
// and let long destinations wrap at enlarged type.
private struct CapturePrompt: ViewModifier {
    let label: String
    let empty: Bool
    let focused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    private var prompt: some View {
        Text(label).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
            #if FOCUS_SMOKE_TEST
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("desktopHeader")) } action: {
                ClockRenderProbe.capturePrompt = $0
                ClockRenderProbe.captureLabel = label
            }
            #endif
    }

    func body(content: Content) -> some View {
        ZStack(alignment: .leading) {
            content
            if empty {
                prompt.padding(.leading, focused ? 2 : 0)
                    .padding(.vertical, typeSize.isAccessibilitySize ? 4 : 0)
                    .foregroundStyle(Design.muted(scheme))
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }.font(typeSize.formFont(Design.actionLabel, size: Design.actionLabelSize))
    }
}
#endif

private struct QuickCapture<Trailing: View>: View {
    let store: Store
    let drafts: CaptureDrafts
    let destination: String
    let label: String
    let focused: FocusState<Bool>.Binding
    let voiceFocus: AccessibilityFocusState<Bool>.Binding
    let details: (Item) -> Void
    let saved: () -> Void
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    #if os(iOS)
        @Environment(\.accessibilityReduceMotion) private var reduced
        @Environment(\.verticalSizeClass) private var heightClass
        @Environment(\.captureFades) private var fades
    #endif
    private var title: String { drafts.titles[destination] ?? "" }
    private var blank: Bool { title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private let target = Design.controlTarget

    private func submit() {
        guard !blank, !drafts.saving else { return }
        let raw = title
        let task = Store.parseCapture(raw, day: destination)
        if task.needsDateReview {
            details(task)
            return
        }
        drafts.saving = true
        store.save(task, failure: { message in
            drafts.saving = false
            store.error = message
        }) {
            if title == raw {
                drafts.clear(raw, at: destination)
                saved()
            }
            drafts.saving = false
            if task.day != destination { store.destination(task.day) }
        }
    }

    var body: some View {
        let task = Store.parseCapture(title, day: destination)
        VStack(alignment: .leading, spacing: 0) {
            #if os(iOS)
                if !blank && focused.wrappedValue && heightClass != .compact && !typeSize.isAccessibilitySize {
                    preview(task).padding(.horizontal, 14)
                        .planMaterial(Design.surface(scheme), in: Capsule())
                        .padding(.bottom, 6)
                        .transition(reduced ? .identity : .offset(y: 8).combined(with: .opacity))
                }
                HStack(spacing: Design.controlGap) {
                    entry(task)
                    trailing().opacity(fades.timer)
                }
                // Keep tab visibility and row-level accessibility modifiers on
                // the row, even when the native field and menu have their own
                // containers and the clock is the only plain SwiftUI button.
                .accessibilityElement(children: .contain)
            #else
                HStack(spacing: Design.controlGap) {
                    entry(task)
                    trailing()
                }
                if !blank {
                    preview(task).padding(.horizontal, Design.groupInset)
                }
            #endif
        }
        #if os(iOS)
            .animation(reduced ? nil : Design.arrivalMotion, value: blank)
        #endif
    }

    private func preview(_ task: Item) -> some View {
        let detail = [task.dateLabel, task.details].filter { !$0.isEmpty }.joined(separator: " · ")
        return Button { details(task) } label: {
            HStack(spacing: 6) {
                Image(systemName: task.day.isEmpty ? "tray" : "calendar").controlSymbol()
                Text(detail).lineLimit(2)
                Image(systemName: "pencil").controlSymbol()
            }.font(typeSize.formFont(Design.detailLabel, size: Design.metadata)).foregroundStyle(Design.focusSignal(scheme))
                .frame(minHeight: target)
        }.buttonStyle(Press()).accessibilityHint("Edit task details").help("Edit task details")
            .disabled(drafts.saving)
    }

    private func entry(_ task: Item) -> some View {
        let add = task.day == destination ? label : Design.captureLabel(day: task.day)
        let detailsLabel = "\(add) with details"
        #if os(macOS)
        let iconFont = Font.system(size: 19)
        let symbol = "calendar.badge.plus"
        #else
        let iconFont = Font.title3
        let symbol = blank ? "plus" : "ellipsis.circle"
        #endif
        return HStack(spacing: 0) {
            IconButton(label: detailsLabel, symbol: symbol, font: iconFont) { details(task) }
                .foregroundStyle(Design.focusSignal(scheme))
                .disabled(drafts.saving)
                #if os(iOS)
                    .keyboardShortcut("n")
                    .opacity(fades.draftActions)
                #endif
            TextField(label, text: Binding(get: { title }, set: { drafts.titles[destination] = $0 }),
                      prompt: Text(""),
                      axis: typeSize.isAccessibilitySize ? .vertical : .horizontal)
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                .textFieldStyle(.plain)
                .focused(focused)
                #if os(iOS)
                .accessibilityLabel(label).accessibilityHint("Press Return to add the task").accessibilityFocused(voiceFocus)
                #endif
                #if os(macOS)
                .modifier(CapturePrompt(label: label, empty: title.isEmpty, focused: focused.wrappedValue))
                #else
                .modifier(PhoneCapturePrompt(label: label, empty: title.isEmpty, focused: focused.wrappedValue))
                #endif
                .padding(.trailing, blank ? 10 : 0).frame(minHeight: target)
                .background {
                    Color.clear.contentShape(Rectangle()).onTapGesture { focused.wrappedValue = true }
                        .accessibilityHidden(true)
                }
                #if os(macOS)
                .accessibilityLabel(label).accessibilityHint("Press Return to add the task").accessibilityFocused(voiceFocus)
                #endif
                .submitLabel(.done).onSubmit {
                    submit()
                    #if os(iOS)
                        focused.wrappedValue = false
                    #endif
                }
                #if os(iOS)
                    .opacity(fades.text)
                #endif
            if !blank {
                IconButton(label: add, symbol: "arrow.up.circle.fill", font: .title2, action: submit)
                    .foregroundStyle(Design.focusSignal(scheme)).disabled(drafts.saving)
                    #if os(iOS)
                        .opacity(fades.draftActions)
                    #endif
            }
        }.buttonStyle(Press()).frame(maxWidth: .infinity, minHeight: target)
            #if os(iOS)
            .floatingCapsule(focused: focused.wrappedValue)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("capture.entry")
            #else
            .fieldSurface(scheme, focused: focused.wrappedValue)
            #endif
            #if os(macOS) && FOCUS_SMOKE_TEST
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("desktopHeader")) } action: {
                ClockRenderProbe.captureField = $0
            }
            #endif
    }
}

struct Agenda: View {
    #if FOCUS_SMOKE_TEST
        @Environment(\.openWindow) private var openWindow
        @State private var enlargedSuggestions = false
        @State private var enlargedDuration = false
        @State private var planTypeSize = DynamicTypeSize.large
        @State private var previewCount: Int?
    #endif
    @ObservedObject var store: Store
    @FocusState private var focusedPage: Destination?
    private var navigating: Bool {
        get { focusedPage == destination }
        nonmutating set { focusedPage = newValue ? destination : nil }
    }
    #if os(iOS)
        @State private var dayShift: CGFloat = 0
        @State private var tabDrag = TabDrag()
        @State private var captureHeight = Design.mobileTarget
        @State private var actionsWidth: CGFloat = 0
        @State private var todayTitleWidth: CGFloat = 0
        @AccessibilityFocusState(for: .voiceOver) private var durationFocus: Bool
        @FocusState private var durationKeyboardFocus: Bool
        @State private var inboxFolded = true
        @State private var collapsedFinishedDay: String?
        private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    #else
        private let phone = false
    #endif
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var upcoming = UpcomingCalendar()
    @State private var overviewPull = CalendarPull()
    @State private var detailPull = CalendarPull()
    private var calendarPull: CalendarPull { upcoming.selected == nil ? overviewPull : detailPull }
    @State private var calendarRequest = 0
    @State private var restoreDateAction = false
    @FocusState private var dateActionFocused: Bool
    @AccessibilityFocusState private var dateActionVoiceFocus: Bool
    @State private var weeksBack = 0
    @State private var reportDay: Date?
    @State private var returnLocation: (page: Destination, calendar: UpcomingCalendar)?
    @State private var destination = Destination.day
    @State private var captureSource: (day: String, text: String, overview: Bool, selected: Bool)?
    @State private var searching = false
    @State private var suggestions = false
    #if os(macOS)
        // The sheet keeps keyboard focus through its dismissal animation.
        @State private var sidebarSheetPresented = false
        @State private var settingsExit: SettingsExit?
    #endif
    @State private var drafts = CaptureDrafts()
    @State private var capturePresented = false
    @FocusState private var capturing: Bool
    @State private var found: Item?
    @State private var suggestedAnytime: String?
    @State private var editing: Item?
    @State private var reopening: Item?
    @AccessibilityFocusState(for: .voiceOver) private var addFocused: Bool
    @State private var returnToAdd = false
    @State private var settings = false
    @State private var showSyncFirst = false
    @State private var prolongedSending = false
    @State private var expanded = false
    @State private var player = PlayerMotion()
    #if os(macOS)
        @FocusState private var timerFocused: Bool
    #else
        @State private var openingSession: String?
        #if IMMERSIVE_FIXTURE
            @State private var ranFixture = false
        #endif
    #endif
    @State private var choicePrompt: String?
    @State private var timerAtTop = true
    @State private var folded = true
    @State private var highlighted: String?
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
        @Environment(\.verticalSizeClass) private var heightClass
        private var desktop: Bool { size == .regular }
    #endif
    private var inbox: [Item] { store.plan.tasks.filter { $0.day.isEmpty } }
    private var overview: Bool { destination == .upcoming && upcoming.selected == nil }
    private var planningDay: Bool { destination == .upcoming && upcoming.selected != nil }
    private var captureDay: String {
        switch destination {
        case .day: return Date.now.day
        case .upcoming: return upcoming.captureDay
        case .inbox: return ""
        case .progress: return Date.now.day
        }
    }
    private var captureLabel: String {
        if destination == .progress { return "Add task for today" }
        return Design.captureLabel(day: captureDay, upcoming: overview, selected: planningDay)
    }
    private var accent: Color { Design.focusSignal(scheme) }
    private var surface: Color { Design.surface(scheme) }
    private var muted: Color { Design.muted(scheme) }
    private var motion: Animation? { reduceMotion ? nil : Design.arrivalMotion }

    private func choose(_ value: Date) {
        closeCapture()
        highlighted = nil
        suggestedAnytime = nil
        found = nil
        if upcoming.selected != value.day {
            #if os(iOS)
                dayShift = (value.day > (upcoming.selected ?? Date.now.day)) == (direction == .leftToRight) ? 12 : -12
            #endif
            folded = true
        }
        if upcoming.selected == nil && detailPull.expanded {
            detailPull.toggle(reduced: true)
        }
        upcoming.select(value)
        destination = .upcoming
    }

    private func browse(_ step: Int) {
        upcoming.browse(step, expanded: calendarPull.expanded)
    }

    private func chooseDate() {
        closeCapture()
        highlighted = nil
        found = nil
        if !overviewPull.expanded { overviewPull.toggle(reduced: true) }
        restoreDateAction = true
        upcoming.chooseDate()
    }

    private func toggleMonth() {
        guard !settings, !searching, !suggestions, !store.choosingDuration, editing == nil,
              !expanded, store.timerSheet == nil, store.plan.breakPrompt == nil else { return }
        if destination != .upcoming { openDestination(.upcoming) }
        if upcoming.selected == nil && !upcoming.choosingDate {
            chooseDate()
            return
        }
        calendarRequest += 1
        calendarPull.toggle(reduced: reduceMotion)
    }

    private func allUpcoming() {
        closeCapture()
        highlighted = nil
        found = nil
        returnLocation = nil
        upcoming.select(nil)
        if restoreDateAction {
            restoreDateAction = false
            dateActionFocused = true
            dateActionVoiceFocus = true
        }
    }

    // Progress and search are temporary jumps. Keep the report filter, the
    // previous calendar page and the overview's scroll position on return.
    private func reveal(_ date: Date?) {
        let prior = (page: destination, calendar: upcoming)
        if let date {
            if Calendar.current.isDateInToday(date) { openDestination(.day) }
            else { choose(date) }
        } else { openDestination(.inbox) }
        if destination != prior.page || upcoming.selected != prior.calendar.selected {
            returnLocation = prior
        }
    }

    private func goBack() {
        if capturing || capturePresented { closeCapture(); return }
        if overview && upcoming.choosingDate {
            allUpcoming()
        } else if planningDay && calendarPull.expanded {
            calendarRequest += 1
            calendarPull.toggle(reduced: reduceMotion)
        } else if let prior = returnLocation {
            returnLocation = nil
            found = nil
            highlighted = nil
            upcoming = prior.calendar
            destination = prior.page
        } else if planningDay {
            allUpcoming()
        } else { openDestination(.day) }
    }

    private func switchHint(_ session: Session) -> String {
        if session.intermediateBreak { return "The break and remaining intervals will end. The new timer will start." }
        if session.countUp && session.task.isEmpty { return "The stopwatch will stop and your focus time will be saved." }
        return session.resting ? Design.skipHint : session.task.isEmpty ? Design.switchFreeHint : Design.switchHint
    }

    // Defer navigation during loading or an open draft. Never discard an
    // editor or sync credentials in response to a notification.
    private var pendingReminder: UUID? {
        guard store.plan.serial > 0, editing == nil, !settings, store.timerSheet == nil else { return nil }
        return store.anytimeOpened
    }

    private func openToday() {
        store.anytimeOpened = nil
        expanded = false
        searching = false
        suggestions = false
        store.choosingDuration = false
        openDestination(.day)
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

    private func startFocus(_ task: Item, replacing previous: String? = nil, minutes: Int? = nil) {
        if let current = store.plan.session, previous == nil {
            #if os(macOS)
                if current.isActive(task) { expanded = true; return }
                confirmSwitch(to: task, from: current)
            #else
                pendingSwitch = SwitchRequest(task: task, previous: current)
            #endif
            return
        }
        #if os(iOS)
            store.start(task, minutes: minutes, replacing: previous) {
                guard store.plan.session?.isActive(task) == true else { return }
                requestPlayer()
            }
        #else
            store.start(task, minutes: minutes, replacing: previous)
        #endif
    }

    private func editTask(_ task: Item) {
        if !task.archived { editing = task }
        else if let series = store.plan.tasks.first(where: { $0.id == task.series }) { editing = series }
        else { store.error = "This series is no longer available." }
    }

    private func editCapture(_ parsed: Item? = nil, source: String? = nil) {
        guard !drafts.saving else { return }
        let key = source ?? captureDay
        let raw = drafts.titles[key] ?? ""
        captureSource = (key, raw, overview, planningDay)
        capturing = false
        returnToAdd = true
        editing = parsed ?? Store.parseCapture(raw, day: key)
    }

    private func showCapture() {
        if destination == .progress { editCapture(); return }
        #if os(macOS)
        capturePresented = true
        capturing = true
        #else
        if store.plan.session != nil && !capturePresented {
            capturePresented = true
        } else {
            capturing = true
        }
        #endif
    }

    private func closeCapture() {
        let wasEditing = capturing || capturePresented
        capturing = false
        capturePresented = false
        if desktop && wasEditing && !expanded && editing == nil && !searching && !settings { navigating = true }
    }

    private func toggle(_ task: Item) {
        #if os(macOS)
            if let session = store.plan.session, session.isActive(task) {
                guard !session.resting else { return }
                store.act("finish", task, session: session)
                return
            }
        #endif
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
        store.scheduleFromInbox(task, on: Date.now.day) {
            openDestination(.day)
        }
    }

    var body: some View {
        #if os(iOS)
            NavigationStack {
                workspace
                    .navigationTitle("Plan")
                    .toolbar(.hidden, for: .navigationBar)
            }.tint(accent)
                .sensoryFeedback(.impact(weight: .light), trigger: store.notice?.id) { _, id in
                    id != nil && store.notice?.completed == true && phase == .active
                }
                #if IMMERSIVE_FIXTURE
                .task(id: phase == .active && store.plan.serial > 0) {
                    guard phase == .active, store.plan.serial > 0, !ranFixture else { return }
                    ranFixture = true
                    await runImmersiveFixture(store, expanded: $expanded)
                }
                #endif
        #else
            workspace.tint(accent)
                #if FOCUS_SMOKE_TEST
                    .dynamicTypeSize(planTypeSize)
                    .onChange(of: destination, initial: true) { _, page in ClockRenderProbe.page = page }
                    .onChange(of: highlighted) { _, row in ClockRenderProbe.selectedRow = row }
                    .onChange(of: capturing, initial: true) { _, focused in ClockRenderProbe.captureFocused = focused }
                    .onChange(of: drafts.titles[captureDay]) { _, text in ClockRenderProbe.draft = text ?? "" }
                    .onReceive(ClockRenderProbe.navigation) { action in
                        print("Planner \(destination): \(action), capture: \(capturing), month: \(calendarPull.expanded)")
                        switch action {
                        case .choose(let date): choose(date)
                        case .reveal(let date): reveal(date)
                        case .back: goBack()
                        case .suggestions(let show, let enlarged):
                            enlargedSuggestions = enlarged
                            suggestions = show
                        case .editor(let task): editing = task
                        case .enlargeDuration: enlargedDuration = true
                        case .sidebar(let count, let size):
                            previewCount = count
                            planTypeSize = size
                        case .draft(let text):
                            drafts.titles[captureDay] = text
                            if text.isEmpty { closeCapture() } else { showCapture() }
                        case .lift(let fraction):
                            guard fraction > 0, let id = store.plan.session?.id else {
                                player.reset(open: expanded)
                                return
                            }
                            if player.tracking == nil { player.begin(id) }
                            player.drag(up: fraction * (player.compact.minY - player.canvas.minY))
                        }
                    }
                    .task {
                        await checkFocusRestart(store, expanded: $expanded, settings: $settings, calendar: overviewPull,
                                                upcoming: $upcoming, destination: $destination,
                                                openPlan: { openWindow(id: "plan") }) {
                            startFocus($0)
                        }
                    }
                #endif
        #endif
    }

    private func feedback(_ notice: Store.Notice, paneWidth: CGFloat? = nil) -> some View {
        let message = Label {
            Text(notice.message)
        } icon: {
            #if os(iOS)
                if notice.completed {
                    CompletionCheck().foregroundStyle(accent).id(notice.id)
                } else {
                    Image(systemName: "checkmark.circle").controlSymbol()
                }
            #else
                Image(systemName: "checkmark.circle").controlSymbol()
            #endif
        }
        let actions = HStack(spacing: 12) {
            if let destination = notice.destination {
                Button {
                    reveal(Date.localDay.date(from: destination))
                    store.notice = nil
                } label: {
                    Text("View").frame(minWidth: Design.controlTarget, minHeight: Design.controlTarget)
                }
            }
            if notice.undo != nil {
                Button {
                    store.undoNotice(notice) { openDestination(.inbox) }
                } label: {
                    Text("Undo").frame(minWidth: Design.controlTarget, minHeight: Design.controlTarget)
                }.keyboardShortcut(capturing || editing != nil || searching || settings || suggestions ||
                    store.choosingDuration || store.timerSheet != nil
                    ? nil : KeyboardShortcut("z"))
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
            .padding(.horizontal, 16).frame(maxWidth: paneWidth ?? 680, minHeight: 48, alignment: .leading)
            .planMaterial(Design.selection(scheme), in: RoundedRectangle(cornerRadius: Design.cardRadius), tint: 0.55)
            .padding(.horizontal, paneWidth != nil ? 0 : desktop ? 16 : Design.mobileGutter)
            #if os(iOS)
            // Reserve the full slot above capture immediately. Only the check
            // animates; Undo never travels through a different control.
            .transition(.identity)
            #else
            .transition(.move(edge: .bottom).combined(with: .opacity))
            #endif
    }

    private var refreshIdleToday: Bool {
        guard phase != .background, store.plan.session == nil, !settings,
              destination == .day || suggestions || store.plan.breakPrompt != nil else { return false }
        let currentDay = Date.now.day
        return store.plan.tasks.contains { !$0.done && $0.day == currentDay }
    }

    private var workspace: some View {
        plan
            #if os(iOS)
            .disabled(settings)
            .allowsHitTesting(!settings)
            .accessibilityHidden(settings)
            .overlay {
                if settings {
                    Preferences(store: store, url: store.plan.url, presented: $settings, syncFirst: showSyncFirst)
                        .tint(accent)
                        .transition(reduceMotion ? .identity : .move(edge: .bottom))
                }
            }
            .animation(motion, value: settings)
            #endif
            .task(id: refreshIdleToday) {
                guard refreshIdleToday else { return }
                // Scheduled work can become the best choice without a plan
                // edit. Sleep to the wall-clock boundary, independent of ticks.
                while !Task.isCancelled {
                    store.refreshSuggestion()
                    guard let next = Calendar.current.dateInterval(of: .minute, for: .now)?.end else { return }
                    try? await Task.sleep(for: .seconds(max(0.01, next.timeIntervalSinceNow)))
                }
            }
            .onChange(of: settings) { _, open in
                if !open { showSyncFirst = false }
            }
            .task(id: store.plan.status) {
                prolongedSending = false
                guard store.plan.status == "Sending" else { return }
                try? await Task.sleep(for: .seconds(30))
                if !Task.isCancelled { prolongedSending = true }
            }
            .onChange(of: pendingReminder, initial: true) { _, request in
                if request != nil { openToday() }
            }
            .sheet(isPresented: $store.choosingDuration, onDismiss: {
                #if os(iOS)
                if store.plan.session == nil && !expanded {
                    durationKeyboardFocus = true
                    durationFocus = true
                }
                #endif
            }) {
                FocusDuration(store: store, started: openStartedTimer)
                    .tint(accent)
                    #if FOCUS_SMOKE_TEST
                    .dynamicTypeSize(enlargedDuration ? .accessibility5 : .large)
                    #endif
            }
            .sheet(isPresented: $suggestions, onDismiss: {
                #if os(macOS)
                sidebarSheetPresented = false
                #endif
            }) {
                DaySuggestions(store: store, added: { task in
                    openDestination(.day)
                    found = task
                }, focus: { startFocus($0, minutes: $1) })
                    .tint(accent)
                    #if FOCUS_SMOKE_TEST
                    .dynamicTypeSize(enlargedSuggestions ? .accessibility2 : .large)
                    #endif
            }
            .sheet(item: $store.timerSheet) { sheet in
                Group {
                    switch sheet {
                    case .capture:
                        InboxCapture(store: store) { store.timerSheet = nil }
                    case .note(let task, let session):
                        LeaveOffNote(store: store, task: task, session: session, note: task.resumeNote)
                    }
                }.tint(accent)
            }
    }

    private var showBreakPrompt: Bool {
        #if os(macOS)
            !settings
        #else
            true
        #endif
    }

    private var planLayers: some View {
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
            } else if let prompt = store.plan.breakPrompt, showBreakPrompt {
                nextTask(prompt)
            } else {
                planContent
                    #if os(iOS)
                    .overlay {
                        if player.moving && !reduceMotion { PlannerFade(player: player) }
                    }
                    .opacity(expanded && (!player.moving || reduceMotion) ? 0 : 1)
                    .modifier(PlayerLayer(active: !expanded && !player.moving))
                    #else
                    .modifier(MacPlanLayer(motion: player))
                    #endif
                    .transition(reduceMotion ? .identity : .opacity)
            }
            #if os(macOS)
            if player.showingExpanded || player.moving, let session = store.plan.session, store.plan.breakPrompt == nil {
                expandedTimer(session)
                    .id(session.id)
                    .environment(\.liveTimerFace, !player.moving)
                    .modifier(MacFocusLayer(motion: player))
                    .disabled(player.moving)
                    .allowsHitTesting(!player.moving)
                    .accessibilityHidden(player.moving)
                    .accessibilityAction(.escape) { expanded = false }
                    .transition(.identity)
            }
            if player.moving {
                Color.clear.contentShape(Rectangle()).accessibilityHidden(true)
                    .onTapGesture { expanded.toggle() }
                    .background {
                        // Neither endpoint is accepting key events mid-flight.
                        Button("Collapse timer") { expanded = false }
                            .keyboardShortcut(.cancelAction)
                            .frame(width: 0, height: 0).clipped()
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
            }
            #else
            // Retire only the canvas on session end. Never retain the old
            // session's controls, timeline or accessibility elements.
            ZStack {
                if expanded && !player.moving && store.plan.session != nil {
                    Design.canvas(scheme).ignoresSafeArea()
                        .transition(.asymmetric(insertion: .identity, removal: .move(edge: .bottom)))
                }
            }.animation(motion, value: store.plan.session == nil)
                .accessibilityHidden(true).allowsHitTesting(false)
            // A transparent ScrollStage still leaves a screen-sized native
            // container above the dock. Keep both endpoints through the last
            // moving frame, then remove the entire expanded layer on landing.
            if expanded || player.moving, let session = store.plan.session, store.plan.breakPrompt == nil {
                expandedTimer(session)
                    .id(session.id)
                    .transition(.identity)
                    .environment(\.liveTimerFace, expanded && !player.moving)
                    .opacity(expanded && (!player.moving || reduceMotion) ? 1 : 0)
                    .accessibilityAction(.escape) { collapsePlayer(session) }
                    .modifier(PlayerLayer(active: expanded && !player.moving))
            }
            if player.moving {
                Color.clear.contentShape(Rectangle()).accessibilityHidden(true)
                    .transition(.identity)
            }
            #endif
        }
        // Keep narrow timer content centered on a window-sized canvas.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Design.canvas(scheme).ignoresSafeArea() }
        #if os(macOS)
            .overlayPreferenceValue(PlayerBounds.self) { anchors in
                if player.moving, let session = store.plan.session, store.plan.breakPrompt == nil {
                    MacPlayerOverlay(store: store, session: session, motion: player, anchors: anchors)
                }
            }
            .modifier(PlayerGesture(motion: player, session: store.plan.session?.id, open: $expanded,
                                    atTop: timerAtTop, enabled: store.plan.breakPrompt == nil && !searching &&
                                    !suggestions && editing == nil && store.timerSheet == nil && !store.choosingDuration))
            .environment(player)
        #else
            .overlayPreferenceValue(PlayerBounds.self) { anchors in
                if player.moving, !reduceMotion, let session = store.plan.session, store.plan.breakPrompt == nil {
                    PlayerOverlay(store: store, session: session, task: timerTask(session), motion: player, anchors: anchors)
                }
            }
            .modifier(PlayerGesture(motion: player, session: store.plan.session?.id, open: $expanded,
                                    atTop: timerAtTop, enabled: store.plan.breakPrompt == nil && !capturePresented && !capturing
                                        && !settings && !searching && editing == nil && store.timerSheet == nil))
            .environment(player)
            .onChange(of: openingSession) { _, _ in openMeasuredPlayer() }
        #endif
        .animation(motion, value: store.plan.breakPrompt)
        #if os(macOS)
        .animation(motion, value: store.notice?.id)
        #endif
    }

    private var plan: some View {
        planLayers

        .task {
            let key = ProcessInfo.processInfo.environment["FIXTURE"] ?? "today"
            if key == "seed" {
                let today = Date.now
                let late = Calendar.current.date(byAdding: .day, value: -1, to: today)!
                let next = Calendar.current.date(byAdding: .day, value: 1, to: today)!
                store.save(Item(title: "Write the project brief", day: today.day, minutes: 25)) {}
                store.save(Item(title: "Review the proposal", day: late.day, minutes: 30)) {}
                store.save(Item(title: "Team meeting", day: today.day, minute: 720, minutes: 45)) {}
                store.save(Item(title: "Read a chapter", day: today.day, repeat: "daily")) {}
                store.save(Item(title: "Plan the workshop", day: next.day)) {}
                store.save(Item(title: "Book train tickets")) {}
                store.send("goal", ["minutes":60])
                for name in ["Water the plants", "Book tickets", "Call the print shop", "Check the mail", "Go for a walk", "Organize photos", "Pack for the weekend", "Pick up groceries", "Plan the team workshop", "Plan tomorrow", "Read the proposal", "Send a note", "Walk the dog", "Look at the designs", "Finish the report", "Make dinner", "Schedule the review", "Read a book", "Budget for next week", "Update board", "Lunch", "Clean the desk"] {
                    store.save(Item(title: name, day: today.day)) {
                        if name == "Clean the desk" && store.plan.tasks.count >= 28 {
                            try! Data("seeded".utf8).write(to: URL.documentsDirectory.appendingPathComponent("ready"))
                        }
                    }
                }
            } else if key == "progress" || key == "filtered" { destination = .progress }
            else if key == "upcoming" { destination = .upcoming }
            else if key == "detail" { choose(UpcomingCalendar.tomorrow()) }
            else if key == "month" { destination = .upcoming; chooseDate() }
            else if key == "inbox" { destination = .inbox }
            else if ["swipe","jump","reverse","jumpStart","jumpEnd","cancel"].contains(key) {
                try? await Task.sleep(for: .milliseconds(1300))
                tabDrag.begin()
                let amount: CGFloat = key == "jumpStart" ? 0.20 : (key == "jump" || key == "swipe" ? 0.50 : 0.80)
                tabDrag.drag(to: key == "swipe" ? .inbox : .progress, fraction: amount)
                if key == "reverse" || key == "cancel" {
                    tabDrag.begin()
                    tabDrag.drag(by: -0.60)
                    precondition(abs(tabDrag.frame[.day] - 0.8) < 0.001 && tabDrag.frame[.upcoming] == 0)
                    if key == "cancel" { tabDrag.settle(.day, animated: true) }
                }
            } else if ["lift","early","late","lower","quarter","initial","approach","pass","threeQuarter","last","third","midpoint","after","almost","final"].contains(key) {
                destination = .upcoming
                try? await Task.sleep(for: .milliseconds(1300))
                if let id = store.plan.session?.id {
                    player.begin(id)
                    let span = player.compact.minY - player.canvas.minY
                    if key == "lower" { player.drag(up: span * 0.85) }
                    let samples: [String: CGFloat] = ["initial":0.03, "approach":0.08, "early":0.12, "pass":0.18, "quarter":0.25, "third":0.33, "midpoint":0.42, "after":0.60, "threeQuarter":0.75, "late":0.85, "almost":0.92, "last":0.97, "final":0.995]
                    player.drag(up: span * (samples[key] ?? 0.50))
                }
            } else if key == "month-end" || key == "detail-end" || key == "scrolled" || key == "opaque" || key == "header" || key.hasPrefix("today-") {
                if !key.hasPrefix("today-") { destination = .upcoming }
                if key == "month-end" { chooseDate() }
                if key == "detail-end" { choose(UpcomingCalendar.tomorrow()) }
                try? await Task.sleep(for: .milliseconds(1300))
                func scroll(_ view: UIView) {
                    if let list = view as? UIScrollView, list.contentSize.height + list.adjustedContentInset.top + list.adjustedContentInset.bottom > list.bounds.height {
                        if key.hasSuffix("-end") {
                            list.setContentOffset(CGPoint(x: 0, y: max(0, list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom)), animated: false)
                            return
                        }
                        list.setContentOffset(CGPoint(x: 0, y: list.contentOffset.y + (key == "today-more" ? 218 : key == "today-half" ? 179 : key == "today-edge" ? 75 : key == "header" ? 300 : 65)), animated: false)
                    }
                    for subview in view.subviews { scroll(subview) }
                }
                for attempt in 0..<(key.hasSuffix("-end") ? 3 : 1) {
                    if attempt > 0 { try? await Task.sleep(for: .milliseconds(280)) }
                    for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                    for window in scene.windows { scroll(window) } }
                }
            } else if key == "keyboard" {
                try? await Task.sleep(for: .milliseconds(1100))
                capturing = true
            } else if key == "start" {
                if let item = store.plan.tasks.first(where: { $0.title == "Write the project brief" }) {
                    store.start(item)
                }
            } else if key == "route-tabs" {
                try? await Task.sleep(for: .milliseconds(6000))
                destination = .progress
                try? await Task.sleep(for: .milliseconds(750))
                destination = .day
                try? await Task.sleep(for: .milliseconds(750))
                tabDrag.begin()
                for i in 1...21 {
                    tabDrag.drag(to: .progress, fraction: CGFloat(i) / 25)
                    try? await Task.sleep(for: .milliseconds(52))
                }
                let previous = tabDrag.frame[.progress]
                tabDrag.begin()
                precondition(abs(previous - tabDrag.frame[.progress]) < 0.001)
                for i in 1...18 {
                    tabDrag.drag(by: -CGFloat(i) / 25)
                    try? await Task.sleep(for: .milliseconds(52))
                }
                tabDrag.settle(.day, animated: true)
            } else if key == "route-player" {
                destination = .upcoming
                try? await Task.sleep(for: .milliseconds(2000))
                if let id = store.plan.session?.id {
                    let span = player.compact.minY - player.canvas.minY
                    precondition(span > 0)
                    for target in [80, 8, 100, 0] {
                        let initial = player.fraction
                        player.begin(id)
                        precondition(player.fraction == initial)
                        let points = Int((initial * 100).rounded())
                        let step = points < target ? 4 : -4
                        for next in stride(from: points + step, through: target, by: step) {
                            player.drag(up: span * (CGFloat(next) / 100 - initial))
                            try? await Task.sleep(for: .milliseconds(48))
                        }
                        precondition(abs(player.fraction - CGFloat(target) / 100) < 0.005)
                        if target == 100 {
                            player.settle(open: true, reduced: false)
                            expanded = true
                            try? await Task.sleep(for: .milliseconds(750))
                        }
                    }
                    player.settle(open: false, reduced: false)
                    expanded = false
                }
            } else if key == "playback" {
                try? await Task.sleep(for: .milliseconds(1800))
                if let session = store.plan.session {
                    for open in [false, true] {
                        if open {
                            player.settle(open: true, reduced: false)
                            expanded = true
                            try? await Task.sleep(for: .milliseconds(900))
                        }
                        for (cmd, delay) in [("pause", 750), ("resume", 750), ("pause", 110), ("resume", 900)] {
                            store.send(cmd, ["target":session.id])
                            try? await Task.sleep(for: .milliseconds(delay))
                        }
                    }
                    player.settle(open: false, reduced: false)
                    expanded = false
                }
            } else if key == "resume" {
                if let session = store.plan.session { store.send("resume", ["target":session.id]) }
                try? await Task.sleep(for: .milliseconds(1100))
                player.settle(open: true, reduced: reduceMotion)
                expanded = true
            } else if key == "phase" {
                try? await Task.sleep(for: .milliseconds(1300))
                if let session = store.plan.session { store.send("pause", ["target":session.id]) }
            } else if key == "full" || key == "pause" || key == "reduced" {
                if key == "pause", let session = store.plan.session {
                    store.send("pause", ["target":session.id])
                }
                try? await Task.sleep(for: .milliseconds(1300))
                player.settle(open: true, reduced: reduceMotion)
                expanded = true
                if key == "reduced" { precondition(reduceMotion && !player.moving && player.fraction == 1) }
            } else if key == "stop", let session = store.plan.session {
                store.stop(session)
            } else if key == "finish" {
                for task in store.plan.tasks where !task.day.isEmpty && task.day <= Date.now.day && !task.done {
                    store.act("done", task)
                }
            }
        }
        .onChange(of: destination) { _, page in
            closeCapture()
            highlighted = nil
            if suggestedAnytime != found?.id { suggestedAnytime = nil }
            if focusedPage != nil || desktop { focusedPage = page }
            if !phone { folded = true }
        }
        .onChange(of: expanded) { _, open in
            if open {
                #if os(macOS)
                    capturing = false
                #else
                    capturePresented = false
                #endif
            }
        }
        .onChange(of: store.plan.session?.id) { previous, id in
            timerAtTop = true
            if id != nil { suggestedAnytime = nil; highlighted = nil }
            #if os(macOS)
                if !settings && (previous == nil || id == nil) { closeCapture() }
            #else
                if openingSession != id { openingSession = nil }
                if pendingSwitch?.previous.id != id { pendingSwitch = nil }
                if id == nil { capturePresented = false }
                else if capturing { capturePresented = true }
            #endif
            if id == nil { expanded = false }
            else if previous != nil, let session = store.plan.session, session.resting,
                    session.pause == nil, phase == .active, !settings, !searching, !suggestions,
                    !capturePresented, editing == nil {
                #if os(iOS)
                requestPlayer()
                #else
                expanded = true
                #endif
            }
        }
        #if os(macOS)
            .onReceive(NotificationCenter.default.publisher(for: .settingsRequest)) { _ in
                guard !searching, !suggestions, !store.choosingDuration, editing == nil, store.timerSheet == nil else { return }
                openSettings()
            }
            .onReceive(NotificationCenter.default.publisher(for: .monthRequest)) { _ in
                if settings && !expanded { settingsExit = .month } else { toggleMonth() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .newTaskRequest)) { _ in
                guard !searching, !suggestions, !store.choosingDuration, editing == nil, store.timerSheet == nil else { return }
                if expanded { store.timerSheet = .capture; return }
                if settings || store.plan.breakPrompt != nil { editing = Item(day: Date.now.day); return }
                showCapture()
            }
            .onExitCommand {
                if searching || suggestions || store.choosingDuration || editing != nil || store.timerSheet != nil { return }
                if expanded { expanded = false; return }
                if settings { settingsExit = .previous; return }
                if capturing || capturePresented { closeCapture(); return }
                if let prompt = store.plan.breakPrompt { store.send("dismissBreak", ["target": prompt]); return }
                goBack()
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
            captureSource = nil
            if returnToAdd {
                returnToAdd = false
                addFocused = true
                #if os(macOS)
                    if capturePresented {
                        capturing = true
                    } else {
                        navigating = true
                    }
                #endif
            }
        }) { task in
            Editor(store: store, item: task, sourceDay: captureSource?.day ?? captureDay, details: captureSource != nil,
                   upcoming: captureSource?.overview == true, selected: captureSource?.selected == true) {
                if task.id.isEmpty, let source = captureSource {
                    drafts.clear(source.text, at: source.day)
                    capturePresented = false
                }
            }
                .tint(accent)
        }
        .sheet(isPresented: $searching, onDismiss: {
            if let found { highlighted = found.id; navigating = true }
        }) {
            TaskSearch(store: store) { task in
                searching = false
                reveal(Date.localDay.date(from: task.day))
                found = task
            }.tint(accent)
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

    #if os(iOS)
        private func timerTask(_ session: Session) -> Item? {
            guard !session.resting, !session.task.isEmpty else { return nil }
            return store.plan.tasks.first { session.isActive($0) }
        }

        private func requestPlayer() {
            guard phase == .active, !expanded, !capturing, !capturePresented, !settings,
                  editing == nil, !searching, store.timerSheet == nil else { return }
            openingSession = store.plan.session?.id
        }

        private func openMeasuredPlayer() {
            guard let id = openingSession, player.compactID == id, !player.compact.isEmpty else { return }
            openingSession = nil
            guard store.plan.session?.id == id, phase == .active, !capturing, !capturePresented,
                  !settings, editing == nil, !searching, store.timerSheet == nil else { return }
            player.settle(open: true, reduced: reduceMotion)
            expanded = true
        }

        private func collapsePlayer(_ session: Session) {
            guard player.acceptsControls, expanded, store.current(session) else { return }
            // Keep the expanded anchors mounted when VoiceOver initiates Back, too.
            player.settle(open: false, reduced: reduceMotion)
            expanded = false
        }
    #endif

    private func timerHeader(_ session: Session) -> some View {
        HStack(spacing: 0) {
                #if os(macOS)
                    BackToPlan { expanded = false }.keyboardShortcut(.cancelAction)
                #else
                    IconButton(label: Design.backToPlan, symbol: "chevron.down") {
                        collapsePlayer(session)
                    }.keyboardShortcut(.cancelAction)
                        .playerPart(.chevron, full: true)
                #endif
                Spacer()
                if store.plan.syncNeedsAttention {
                    syncRecovery(compact: true)
                        #if os(iOS)
                        .playerPart(.sync, full: true)
                        #endif
                }
                #if os(macOS)
                    Button { store.timerSheet = .capture } label: {
                        Label("Capture", systemImage: "tray.and.arrow.down")
                            .font(typeSize.formFont(Design.actionLabel, size: Design.actionLabelSize))
                            .labelStyle(ControlLabelStyle())
                            .frame(minHeight: Design.controlTarget)
                    }.accessibilityLabel("Capture to Inbox").help("Capture to Inbox (⌘N)")
                #endif
                IconButton(label: Design.immersiveMode, symbol: "eye") {
                    #if os(iOS)
                        guard player.acceptsControls else { return }
                    #endif
                    guard expanded else { return }
                    store.immersive.present(store, session: session)
                }
                    #if os(iOS)
                        .playerPart(.eye, full: true)
                    #endif
                let active = store.plan.tasks.first { session.isActive($0) }
                TimerTools(store: store, session: session, edit: {
                    if let active { editTask(active) }
                }, fullscreen: true)
                    #if os(iOS)
                    .playerPart(.more, full: true)
                    #endif
        }.buttonStyle(Press()).foregroundStyle(muted).padding(.horizontal, desktop ? 16 : 8)
    }

    private func timerScroll(_ session: Session, viewport: CGSize) -> some View {
        ScrollView {
            #if os(macOS)
                TimerCard(store: store, session: session, viewport: viewport)
                    .frame(maxWidth: .infinity)
                    .onChange(of: viewport, initial: true) { _, size in player.viewport = size }
                    .background { MacScrollDocument(revision: store.plan.serial).frame(width: 1, height: 1) }
                    .onGeometryChange(for: Bool.self) { proxy in
                        proxy.frame(in: .scrollView).minY >= -1
                    } action: { timerAtTop = $0 }
            #else
                MobilePlayer(store: store, session: session, task: timerTask(session), viewport: viewport)
                    .frame(maxWidth: .infinity)
                    .onChange(of: viewport, initial: true) { _, size in player.viewport = size }
                    .background(ScrollTop(atTop: $timerAtTop))
            #endif
        }.scrollBounceBehavior(.basedOnSize)
            #if os(iOS)
                .scrollDisabled(player.moving)
            #endif
    }

    private func expandedTimer(_ session: Session) -> some View {
        Group {
            #if os(macOS)
                MacScrollStage {
                    timerHeader(session)
                } footer: {
                    VStack(spacing: 0) {
                        if let notice = store.notice, !notice.completed {
                            feedback(notice).padding(.bottom, 8)
                        }
                        PinnedFocusActions(store: store, session: session)
                    }
                } pages: { visible in
                    timerScroll(session, viewport: visible)
                }
                .focusable(expanded && !player.moving).focused($timerFocused).focusEffectDisabled()
                .onChange(of: expanded && !player.moving, initial: true) { _, open in
                    if open { timerFocused = true }
                }
                .onKeyPress(.space, phases: .down) { key in
                    guard key.modifiers.isEmpty, expanded, timerFocused, player.acceptsControls,
                          editing == nil, store.timerSheet == nil else { return .ignored }
                    store.togglePause(session)
                    return .handled
                }
            #else
                ScrollStage(minimumHeaderHeight: Design.mobileTarget) {
                    timerHeader(session)
                } footer: {
                    if let notice = store.notice, !notice.completed {
                        feedback(notice).padding(.bottom, 8)
                    }
                } pages: { visible in
                    timerScroll(session, viewport: visible)
                }
            #endif
        }.background { Design.canvas(scheme).ignoresSafeArea() }
    }

    private func nextTask(_ prompt: String) -> some View {
        let today = Date.now.day
        let tasks = store.plan.nextChoices(today: today, suggested: store.suggestFocus()?.task)
        let choicesOpen = choicePrompt == prompt
        let back = Button {
            store.send("dismissBreak", ["target": prompt])
        } label: {
            Label(Design.backToPlan, systemImage: "chevron.backward").labelStyle(ControlLabelStyle())
                .frame(minHeight: Design.controlTarget)
        }.foregroundStyle(muted)
        let content = LazyVStack(alignment: .leading, spacing: 12) {
                #if os(macOS)
                    back
                #endif
                Label(store.promptAfterFocus ? "Focus complete" : Design.breakComplete, systemImage: "sun.max")
                    .labelStyle(ControlLabelStyle())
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
                        Label("\(store.timerLabel) without a task", systemImage: "timer")
                            .labelStyle(ControlLabelStyle())
                            .foregroundStyle(tasks.isEmpty ? Color.white : accent)
                            .frame(maxWidth: .infinity, minHeight: Design.controlTarget)
                            .controlCapsule(tasks.isEmpty ? actionFill : Design.selection(scheme), scheme: scheme, primary: tasks.isEmpty)
                    }
                    durationButton()
                }
                Button {
                    store.send("dismissBreak", ["target": prompt]) {
                        openDestination(.day)
                        editing = Item(day: today)
                    }
                } label: {
                    Label(Design.addTask, systemImage: "plus").font(Design.actionLabel).foregroundStyle(accent)
                        .labelStyle(ControlLabelStyle())
                        .frame(maxWidth: .infinity, minHeight: Design.controlTarget)
                }
        }.frame(maxWidth: 560).padding(20).frame(maxWidth: .infinity)
            .buttonStyle(Press()).foregroundStyle(Design.ink(scheme))
        #if os(iOS)
            return ScrollStage {
                back.buttonStyle(Press()).frame(maxWidth: 560, alignment: .leading).padding(.horizontal, 20)
            } footer: { EmptyView() } pages: { _ in
                ScrollView { content }
            }
        #else
            return ScrollView { content }
        #endif
    }

    #if os(iOS)
    private var showsDock: Bool { !capturing && heightClass != .compact }
    private var idleCaptureSpace: CGFloat {
        guard phone, store.plan.session == nil else { return 0 }
        return captureHeight + (showsDock ? Design.controlGap : 0)
    }

    private func phoneCapture(_ page: Destination, frame: TabFrame) -> some View {
        func key(_ item: Destination) -> String {
            item == .upcoming ? upcoming.captureDay : item == .inbox ? "" : Date.now.day
        }
        func selected(_ item: Destination) -> Bool { item == .upcoming && upcoming.selected != nil }
        func hasDraft(_ item: Destination) -> Bool {
            !(drafts.titles[key(item)] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let day = key(page)
        let detail = selected(page)
        let label = Design.captureLabel(day: day, upcoming: page == .upcoming && !detail, selected: detail)
        let fades = CaptureFades(
            text: frame.captureOpacity { $0 == page },
            draftActions: frame.captureOpacity { hasDraft($0) == hasDraft(page) },
            timer: frame.captureOpacity { selected($0) == detail })
        return captureActions(key: day, label: label, planningDay: detail)
            .environment(\.captureFades, fades)
    }
    #endif

    private func openDestination(_ item: Destination) {
        closeCapture()
        returnLocation = nil
        if item == .upcoming && (planningDay || (overview && upcoming.choosingDate)) { allUpcoming() }
        destination = item
    }

    private var addInTimerMenu: Bool {
        #if os(iOS)
            guard phone, let session = store.plan.session else { return false }
            // Leave the widest selected label room beside three full-size
            // targets. On a narrow phone Add remains in the player menu.
            let narrow = showsDock && actionsWidth < 4 * Design.mobileTarget + 142 + 2 * Design.controlGap
            return narrow || typeSize.isAccessibilitySize || (!session.resting && !session.task.isEmpty)
        #else
            return false
        #endif
    }

    private func planActions(width: CGFloat = Design.workspaceWidth) -> some View {
        #if os(iOS)
            let showingTimer = store.plan.session != nil && !capturePresented && !capturing
            let swap: AnyTransition = reduceMotion ? .identity : .offset(y: 12).combined(with: .opacity)
        #else
            let showingTimer = store.plan.session != nil
            let swap = AnyTransition.opacity
        #endif
        return VStack(spacing: 8) {
            #if os(macOS)
            if !settings, let session = store.plan.session, session.pause != nil, !session.resting,
                      let task = store.plan.tasks.first(where: { session.isActive($0) }), !task.resumeNote.isEmpty {
                Button {
                    if store.current(session, task: task) { store.timerSheet = .note(task, session) }
                } label: {
                    Label(task.resumeNote, systemImage: "note.text").labelStyle(ControlLabelStyle())
                        .font(Design.detailLabel).lineLimit(2).foregroundStyle(Design.ink(scheme))
                        .padding(.horizontal, 16).frame(minHeight: Design.desktopTarget)
                        .floatingCapsule()
                }.buttonStyle(Press()).help(Design.editResumeNote)
                    .accessibilityLabel("\(Design.resumeNote): \(task.resumeNote)")
                    .accessibilityHint(Design.editResumeNote)
            }
            #endif
            if let session = store.plan.session, showingTimer {
                HStack(spacing: 6) {
                    activeTimer(session, width: width)
                        #if os(macOS)
                        .playerPart(.surface, full: false)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                            player.compact = frame
                        }
                        .environment(\.liveTimerFace, !player.showingExpanded && !player.moving)
                        .opacity(player.moving || player.showingExpanded ? 0 : 1)
                        #if FOCUS_SMOKE_TEST
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { ClockRenderProbe.player = $0 }
                        #endif
                        #else
                        .playerPart(.surface, full: false)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                            guard store.plan.session?.id == session.id else { return }
                            player.compactID = session.id
                            player.compact = frame
                            openMeasuredPlayer()
                        }
                        .environment(\.liveTimerFace, !expanded && !player.moving)
                        .opacity(expanded || (player.moving && !reduceMotion) ? 0 : 1)
                        .modifier(PlayerLayer(active: !expanded && !player.moving))
                        .id(session.id)
                        #endif
                    #if os(iOS)
                        if !showsDock && !addInTimerMenu { addShortcut.modifier(PlayerDockFade(motion: player)) }
                    #endif
                }.transition(swap)
            } else {
                #if os(iOS)
                if phone {
                    TabCapture(drag: tabDrag, destination: destination, height: $captureHeight, row: phoneCapture)
                        .transition(swap)
                } else if destination != .progress {
                    captureActions(key: captureDay, label: captureLabel, planningDay: planningDay).transition(swap)
                }
                #endif
            }
            #if os(iOS)
            if showsDock {
                HStack(spacing: 8) {
                    PlanDock(destination: destination, inboxCount: inbox.filter { !$0.done }.count,
                             desktop: desktop, open: openDestination)
                    if showingTimer && !addInTimerMenu { addShortcut }
                }
                .modifier(PlayerDockFade(motion: player))
                .transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
            }
            #endif
        }.animation(motion, value: showingTimer)
            #if os(iOS)
                .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: showsDock)
            #endif
    }

    #if os(iOS)
    private var addShortcut: some View {
        let label = captureLabel
        return Button(action: showCapture) {
            Image(systemName: "plus").font(.title3).controlSymbol().foregroundStyle(accent)
                .frame(width: Design.mobileTarget, height: Design.mobileTarget)
                .planMaterial(surface, in: Circle())
        }.buttonStyle(Press(scale: 0.91))
            .accessibilityLabel(label).accessibilityFocused($addFocused).help("\(label) (⌘N)")
            .keyboardShortcut("n")
    }
    #endif

    private func captureActions(key: String, label: String, planningDay: Bool) -> some View {
        QuickCapture(store: store, drafts: drafts, destination: key, label: label,
                            focused: $capturing, voiceFocus: $addFocused, details: { editCapture($0, source: key) }, saved: {
            #if os(macOS)
            if key == captureDay && capturePresented && !settings && !expanded { capturing = true }
            #else
            if key == captureDay && (capturePresented || !desktop) { closeCapture() }
            #endif
        }) {
            #if os(macOS)
            IconButton(label: "Close quick entry", symbol: "xmark", action: closeCapture)
                .foregroundStyle(muted).help("Close quick entry, keeping the draft (Esc)")
                .keyboardShortcut(.cancelAction)
            #else
            if store.plan.session != nil {
                IconButton(label: "Back to timer", symbol: "xmark", action: closeCapture)
                    .foregroundStyle(muted).floatingCapsule()
                    #if os(iOS)
                        .keyboardShortcut(.cancelAction)
                    #endif
            } else if (desktop || !capturing) && !planningDay {
                // Only the background is shared. Both native controls own
                // their press, cancellation and accessibility independently.
                HStack(spacing: 0) {
                    IconButton(label: "\(Design.startFocus), \(store.timerLabel) without a task",
                               symbol: "clock", font: shortcutFont,
                               hint: "Start \(store.timerLabel) without a task (⇧⌘P)", action: startPomodoro)
                        .foregroundStyle(Design.ink(scheme))
                        #if os(iOS)
                        .keyboardShortcut("p", modifiers: [.command, .shift])
                        #endif
                    durationButton(floating: true)
                }.fixedSize().floatingCapsule()
                #if os(iOS)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("focus.shortcuts")
                #endif
            }
            #endif
        }.id(key).frame(minWidth: 146)
            .onAppear {
                if capturePresented {
                    capturing = true
                    addFocused = true
                }
            }
            #if os(macOS)
            .accessibilityAction(.escape) { closeCapture() }
            #endif
    }

    private let actionSize = Design.controlTarget
    #if os(macOS)
    private let shortcutFont = Font.system(size: 19)
    #else
    private let shortcutFont = Font.title3
    #endif

    private func openStartedTimer() {
        guard phase == .active, store.plan.session != nil else { return }
        #if os(iOS)
        requestPlayer()
        #else
        expanded = true
        #endif
    }

    private func startPomodoro() { startFreeTimer(minutes: nil) }

    private func startFreeTimer(minutes: Int?) {
        store.start(nil, minutes: minutes) {
            guard store.plan.session?.task == "" else { return }
            openStartedTimer()
        }
    }

    private func durationButton(floating: Bool = false) -> some View {
        Menu {
            Button("Start \(store.timerLabel)", systemImage: "play.fill", action: startPomodoro)
                #if os(iOS)
                .keyboardShortcut(floating ? nil : KeyboardShortcut("p", modifiers: [.command, .shift]))
                #endif
            if store.preferredMinutes != 5 {
                Button("Start 5 minutes") { startFreeTimer(minutes: 5) }
            }
            if store.preferredMinutes != 0 {
                Button("Count up", systemImage: "stopwatch") { startFreeTimer(minutes: 0) }
            }
            Divider()
            Button("Choose task or duration…", systemImage: "slider.horizontal.3") { store.choosingDuration = true }
        } label: {
            #if os(iOS)
            if floating {
                ControlIcon(symbol: "chevron.down", font: .callout).foregroundStyle(muted)
            } else {
                durationIcon
            }
            #else
                ControlIcon(symbol: "chevron.down", font: .system(size: 14)).foregroundStyle(muted)
            #endif
        }.controlMenu()
            .controlTarget()
            .accessibilityLabel(Design.focusDuration).help("Choose task or duration")
            #if os(iOS)
            .focused($durationKeyboardFocus)
            .accessibilityFocused($durationFocus)
            #endif
    }

    private var durationIcon: some View {
        ControlIcon(symbol: "timer", font: .title3).foregroundStyle(muted)
    }

    private func searchButton(active: Bool) -> some View {
        #if os(macOS)
        let font = Font.system(size: 20)
        #else
        let font = Font.title3
        #endif
        return IconButton(label: Design.searchTasks, symbol: "magnifyingglass", font: font) {
            #if os(macOS)
            if settings { settingsExit = .search; return }
            #endif
            closeCapture(); found = nil; searching = true
        }.foregroundStyle(Design.ink(scheme)).keyboardShortcut(active ? KeyboardShortcut("f") : nil)
    }

    private var dateAction: some View {
        let picker = upcoming.choosingDate
        return IconButton(label: picker ? "Cancel" : Design.chooseDate, symbol: picker ? "xmark" : "calendar",
                          font: .system(size: 20), action: picker ? allUpcoming : chooseDate)
            .foregroundStyle(Design.ink(scheme))
            .focused($dateActionFocused)
            .accessibilityFocused($dateActionVoiceFocus)
            #if os(macOS) && FOCUS_SMOKE_TEST
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("desktopHeader")) } action: {
                ClockRenderProbe.dateButton = $0
            }
            #endif
    }

    private var todayTitle: some View {
        Text("Today").font(Design.agendaHeading).tracking(-0.7)
            .lineLimit(1).minimumScaleFactor(0.75).accessibilityAddTraits(.isHeader)
    }

    private var todayDate: some View {
        let date = Date.now
        return ViewThatFits(in: .horizontal) {
            Text(date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
            Text(date.formatted(.dateTime.weekday().month().day()))
        }.font(Design.detailLabel).foregroundStyle(muted)
    }

    private var todayHeading: some View {
        VStack(alignment: .leading, spacing: 3) {
            todayTitle
            todayDate
        }.frame(minHeight: Design.controlTarget)
    }

    private var backLabel: String? {
        if let prior = returnLocation, prior.page != destination || prior.calendar.selected != nil {
            return "Back to \(prior.page.rawValue)"
        }
        #if os(iOS)
            if !showsDock && destination != .day { return "Back" }
        #endif
        return nil
    }

    @ViewBuilder private var backButton: some View {
        if let backLabel {
            let label = planningDay && calendarPull.expanded ? Design.showWeek : backLabel
            IconButton(label: label, symbol: "arrow.backward", action: goBack).foregroundStyle(accent)
        }
    }

    #if os(iOS)
    private var inlineToday: Bool {
        guard phone, typeSize.isAccessibilitySize, store.plan.goal == 0, todayTitleWidth > 0 else { return false }
        let controls = (showSyncRecovery ? 3 : 2) + (backLabel == nil ? 0 : 1)
        return todayTitleWidth + Design.controlGap + CGFloat(controls) * actionSize <= actionsWidth
    }

    private func mobileHeading(width: CGFloat) -> some View {
        let pages = Destination.allCases
        let gutter = desktop ? Design.desktopGutter : Design.mobileGutter
        let controls = (showSyncRecovery ? 3 : 2) + (backLabel == nil ? 0 : 1)
        let available = min(Design.desktopWidth, width - 2 * gutter) - CGFloat(controls) * actionSize
        let dateInMenu = !typeSize.isAccessibilitySize && available - actionSize < 100
        return HStack(spacing: 0) {
            backButton
            if typeSize.isAccessibilitySize {
                // Keep the date scrollable. The measured title can share
                // the action row without disturbing Search or More on swipes.
                HStack(spacing: 0) {
                    if inlineToday {
                        todayTitle.fixedSize()
                            .disabled(destination != .day).accessibilityHidden(destination != .day)
                            .modifier(TabHeading(drag: tabDrag, page: .day, rtl: direction == .rightToLeft))
                    } else if destination == .day && store.plan.goal > 0 {
                        FocusGoal(goal: store.plan.goal, log: store.dayLog(.now), offset: store.plan.offset)
                    }
                    Spacer(minLength: 0)
                }
                    .frame(minHeight: Design.controlTarget)
                    .overlay(alignment: .trailing) {
                        if upcoming.selected == nil {
                            dateAction
                                .disabled(!overview).allowsHitTesting(overview).accessibilityHidden(!overview)
                                .modifier(TabHeading(drag: tabDrag, page: .upcoming, rtl: direction == .rightToLeft))
                        }
                    }
                    .background {
                        if phone {
                            todayTitle.fixedSize().hidden().accessibilityHidden(true)
                                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { todayTitleWidth = $0 }
                        }
                    }
            } else {
                ZStack {
                    ForEach(pages, id: \.self) { page in
                        let active = page == destination
                        HStack(spacing: 0) {
                            mobileTitle(page, available: available)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if page == .upcoming && upcoming.selected == nil && !dateInMenu { dateAction }
                        }
                            .disabled(!active).allowsHitTesting(active).accessibilityHidden(!active)
                            .environment(\.layoutDirection, direction)
                            .modifier(TabHeading(drag: tabDrag, page: page, rtl: direction == .rightToLeft))
                            .environment(\.layoutDirection, .leftToRight)
                    }
                }
            }
            headingActions(active: true, dateInMenu: dateInMenu).fixedSize()
        }
        .frame(maxWidth: Design.desktopWidth)
        .padding(.horizontal, gutter)
        .padding(.top, heightClass == .compact || typeSize.isAccessibilitySize ? 0 : 10)
        .padding(.bottom, heightClass == .compact || typeSize.isAccessibilitySize ? 4 : 8)
    }

    private func mobileTitle(_ page: Destination, available: CGFloat) -> some View {
        let stacked = (typeSize.isAccessibilitySize || available < (typeSize >= .xLarge ? 265 : 215))
            && heightClass != .compact
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                             : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            if page == .day {
                todayHeading
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(page.rawValue)
                        .font(Design.agendaHeading).tracking(-0.7)
                        .lineLimit(1).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                    if page == .inbox {
                        let count = inbox.filter { !$0.done }.count
                        Text("\(count)").font(Design.sectionHeading).monospacedDigit().foregroundStyle(muted)
                            .accessibilityLabel("\(count) open tasks")
                    }
                }
            }
            if !stacked { Spacer(minLength: 0) }
            if !typeSize.isAccessibilitySize && page == .day && store.plan.goal > 0 {
                FocusGoal(goal: store.plan.goal, log: store.dayLog(.now), offset: store.plan.offset)
            }
        }
    }
    #else
    private func openSettings(sync: Bool = false) {
        capturing = false
        expanded = false
        if settings && !sync { return }
        showSyncFirst = sync
        settings = true
    }

    private func showSuggestions() {
        capturing = false
        sidebarSheetPresented = true
        suggestions = true
    }

    private func leaveSettings(_ request: SettingsExit) {
        settings = false
        settingsExit = nil
        switch request {
        case .previous: break
        case .page(let page):
            if page != destination { openDestination(page) }
            navigating = true
        case .suggestions: showSuggestions()
        case .month: toggleMonth()
        case .search: searching = true
        }
    }

    private var desktopTitle: some View {
        let date = Date.now
        return VStack(alignment: .leading, spacing: 2) {
            Text(settings ? "Settings" : destination.rawValue)
                .font(.system(size: typeSize.desktopPointSize(Design.desktopHeadingSize), weight: .semibold, design: .rounded))
                .tracking(-0.45).lineLimit(1).fixedSize()
                .foregroundStyle(Design.ink(scheme))
                .accessibilityAddTraits(.isHeader)
                #if FOCUS_SMOKE_TEST
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("desktopHeader")) } action: {
                    ClockRenderProbe.titleFrame = $0
                }
                #endif
            if !settings && destination == .day {
                ViewThatFits(in: .horizontal) {
                    Text(date.formatted(.dateTime.weekday(.wide).month(.wide).day())).fixedSize()
                    Text(date.formatted(.dateTime.weekday().month().day())).fixedSize()
                    Text(date.formatted(.dateTime.month().day())).fixedSize()
                    Text(date.formatted(.dateTime.month(.twoDigits).day(.twoDigits))).fixedSize()
                }.font(typeSize.formFont(Design.detailLabel, size: Design.metadata))
                    .foregroundStyle(Design.ink(scheme).toward(muted, by: 0.7)).lineLimit(1)
                    #if FOCUS_SMOKE_TEST
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("desktopHeader")) } action: {
                        ClockRenderProbe.dateFrame = $0
                    }
                    #endif
            }
        }
    }

    private func stackedHeader(width: CGFloat) -> Bool {
        typeSize.isAccessibilitySize || (!settings && width < 480 && backLabel != nil && showSyncRecovery)
    }

    private func desktopCommands(width: CGFloat) -> some View {
        let full = width >= 580 && !typeSize.isAccessibilitySize && !showSyncRecovery && backLabel == nil
        // The date can shorten under Today before giving up the Add label.
        // Enlarged commands use their own row and never share it with Back.
        let stacked = stackedHeader(width: width)
        let available = width - (backLabel == nil || stacked ? 0 : actionSize)
            - (showSyncRecovery ? actionSize : 0)
        let compactAdd = !stacked && store.plan.session == nil && available < 422
        let start = store.preferredMinutes == 0 ? store.timerLabel : "Focus \(store.timerLabel)"
        return HStack(spacing: 0) {
            if !settings && destination != .progress {
                Button(action: showCapture) {
                    HStack(spacing: 6) {
                        if compactAdd {
                            Image(systemName: "plus").font(shortcutFont).controlSymbol()
                        } else {
                            Image(systemName: "plus").controlSymbol()
                            Text(Design.addTask)
                        }
                    }.fixedSize().padding(.horizontal, compactAdd ? 0 : available < 480 ? 8 : 12)
                        .frame(minWidth: Design.desktopTarget, minHeight: Design.desktopTarget)
                        .foregroundStyle(Design.canvas(scheme))
                        .background { RoundedRectangle(cornerRadius: 10).fill(accent).padding(.vertical, 4) }
                }
                .accessibilityLabel(captureLabel).help("\(captureLabel) (⌘N)")
                #if FOCUS_SMOKE_TEST
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("desktopHeader")) } action: {
                    ClockRenderProbe.addButton = $0
                }
                #endif
                .padding(.trailing, 8)
                if store.plan.session == nil {
                    HStack(spacing: 0) {
                        Button(action: startPomodoro) {
                            HStack(spacing: 7) {
                                Image(systemName: "clock").font(shortcutFont).controlSymbol()
                                if full { Text(start).fixedSize() }
                            }.padding(.horizontal, full ? 12 : 0)
                                .frame(minWidth: actionSize, minHeight: actionSize)
                        }.accessibilityLabel("\(start) without a task").help("\(start) without a task (⇧⌘P)")
                        durationButton(floating: true)
                            .overlay(alignment: .leading) {
                                Rectangle().fill(Design.divider(scheme)).frame(width: 1, height: 18)
                                    .allowsHitTesting(false)
                            }
                    }.background {
                        RoundedRectangle(cornerRadius: 10).fill(surface)
                            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Design.edge(scheme)) }
                            .padding(.vertical, 4)
                    }.padding(.trailing, 4)
                }
            }
            if !settings {
                if destination == .day && store.plan.goal > 0 {
                    FocusGoal(goal: store.plan.goal, log: store.dayLog(.now), offset: store.plan.offset)
                }
                if showSyncRecovery { syncRecovery(compact: true) }
                if overview { dateAction }
            }
            searchButton(active: !expanded)
        }.fixedSize()
            .font(typeSize.formFont(Design.actionLabel, size: Design.actionLabelSize))
            .buttonStyle(Press())
    }

    private func desktopHeader(width: CGFloat) -> some View {
        let stacked = stackedHeader(width: width)
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                             : AnyLayout(HStackLayout(spacing: 8))
        return VStack(spacing: 6) {
            layout {
                HStack(spacing: 0) {
                    if !settings { backButton }
                    desktopTitle
                }
                // Reserve the two-line Today height on every destination so
                // Search and the command row keep their vertical position.
                .frame(maxWidth: .infinity, minHeight: typeSize.desktopPointSize(50), alignment: .leading)
                desktopCommands(width: width)
                    #if FOCUS_SMOKE_TEST
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("desktopHeader")) } action: {
                        ClockRenderProbe.commandFrame = $0
                    }
                    #endif
                    .frame(maxWidth: stacked ? .infinity : nil, alignment: .trailing)
                    .layoutPriority(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if capturePresented && !settings && destination != .progress {
                captureActions(key: captureDay, label: captureLabel, planningDay: planningDay)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: -6)))
            }
        }
        .frame(maxWidth: width).padding(.top, 13).padding(.bottom, 8)
        .animation(motion, value: capturePresented)
        #if FOCUS_SMOKE_TEST
        .coordinateSpace(name: "desktopHeader")
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { ClockRenderProbe.headerHeight = $0 }
        .onChange(of: capturePresented && !settings && destination != .progress, initial: true) { _, open in
            ClockRenderProbe.inlineEntry = open
        }
        #endif
    }
    #endif

    private var showSyncRecovery: Bool {
        store.plan.syncNeedsAttention || (store.plan.status == "Sending" && prolongedSending)
    }

    #if os(iOS)
    private func headingActions(active: Bool, dateInMenu: Bool) -> some View {
        HStack(spacing: 0) {
            if showSyncRecovery { syncRecovery(compact: false) }
            searchButton(active: active)
            Menu {
                if overview && dateInMenu {
                    if upcoming.choosingDate {
                        Button("Cancel", systemImage: "xmark", action: allUpcoming)
                    } else {
                        Button(Design.chooseDate, systemImage: "calendar", action: chooseDate)
                    }
                }
                if !showsDock {
                    ForEach(Destination.allCases, id: \.self) { item in
                        if destination != item {
                            Button(item.rawValue, systemImage: item.symbol) {
                                openDestination(item)
                            }
                        }
                    }
                    Divider()
                }
                Button("Suggestions", systemImage: "lightbulb") { suggestions = true }
                Button("Settings", systemImage: "slider.horizontal.3") {
                    capturing = false
                    settings = true
                }.keyboardShortcut(",")
            } label: {
                OverflowIcon().controlTarget().foregroundStyle(Design.ink(scheme))
            }.controlMenu()
                .accessibilityLabel("More options").help("More options")
                .accessibilityHint(overview && dateInMenu ? (upcoming.choosingDate ? "Cancel date selection" : Design.chooseDate) : "")
        }
    }
    #endif

    private func syncRecovery(compact: Bool) -> some View {
        let status = store.plan.syncLabel
        return Button {
            #if os(macOS)
            openSettings(sync: true)
            #else
            capturing = false
            showSyncFirst = true
            settings = true
            #endif
        } label: {
            HStack(spacing: 5) {
                Image(systemName: store.plan.syncSymbol).controlSymbol()
                #if os(macOS)
                    if !compact { Text(status).font(Design.detailLabel) }
                #endif
            }.foregroundStyle(Design.pauseSignal(scheme))
                .frame(minWidth: actionSize, minHeight: actionSize).contentShape(Rectangle())
        }.buttonStyle(Press()).accessibilityLabel("Sync: \(status)").accessibilityHint("Open sync settings")
            .help("Sync: \(status). Open sync settings")
    }

    private func calendar(detail: Date?, active: Bool, visibleHeight: CGFloat = .infinity) -> some View {
        let anchor = upcoming.anchor
        let pull = detail == nil ? overviewPull : detailPull
        let repeats = store.occurrences(on: anchor.day).busy
        let hint = pull.expanded ? Design.showWeek : Design.showMonth
        let previous = pull.expanded ? "Previous month" : "Previous week"
        let next = pull.expanded ? "Next month" : "Next week"
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button { pull.toggle(reduced: reduceMotion) } label: {
                    HStack(spacing: 8) {
                        #if os(iOS)
                        ViewThatFits(in: .horizontal) {
                            Text(anchor.formatted(.dateTime.month(.wide).year())).fixedSize()
                            Text(anchor.formatted(.dateTime.month(.abbreviated).year())).fixedSize()
                            VStack(alignment: .leading, spacing: 0) {
                                Text(anchor.formatted(.dateTime.month(.abbreviated)))
                                Text(anchor.formatted(.dateTime.year()))
                            }.lineLimit(1).minimumScaleFactor(0.5)
                        }.font(Design.sectionHeading.weight(.medium))
                        #else
                        Text(anchor.formatted(.dateTime.month(.wide).year())).font(Design.sectionHeading.weight(.medium))
                            .multilineTextAlignment(.leading)
                        #endif
                        Image(systemName: "chevron.down").font(.footnote).controlSymbol().foregroundStyle(muted)
                            .rotationEffect(.degrees(pull.expanded ? 180 : 0)).animation(motion, value: pull.expanded)
                    }.frame(minHeight: Design.controlTarget)
                }.accessibilityHint(hint).help(hint)
                    #if os(iOS)
                    .accessibilityLabel(anchor.formatted(.dateTime.month(.wide).year()))
                    #endif
                    .accessibilityValue(pull.expanded ? "Month" : "Week")
                Spacer(minLength: 4)
                PageControls(previous: previous, next: next, browse: browse).foregroundStyle(muted)
            }.buttonStyle(Press())
            WeekStrip(date: anchor, selection: detail?.day, tasks: store.plan.tasks, repeats: repeats,
                      pull: pull, browse: browse, choose: choose)
                #if FOCUS_SMOKE_TEST
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                        if detail == nil { ClockRenderProbe.calendarHeight = $0 }
                    }
                    .onDisappear { if detail == nil { ClockRenderProbe.calendarHeight = nil } }
                #endif
        }
        #if os(iOS)
            .background {
                CalendarPan(pull: active && !capturing ? pull : nil, reduced: reduceMotion, visibleHeight: visibleHeight) { dx in
                    browse((dx < 0) != (direction == .rightToLeft) ? 1 : -1)
                }
            }
            .onChange(of: capturing || expanded || settings || phase != .active || !active || reduceMotion) { _, inactive in
                if inactive { pull.cancel(reduced: true) }
            }
            .onDisappear { pull.cancel(reduced: true) }
        #endif
    }

    private func dayHeading(_ date: Date) -> some View {
        let title = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
            ? date.formatted(.dateTime.weekday().month().day())
            : date.formatted(.dateTime.weekday().month().day().year())
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                 : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Button(action: allUpcoming) {
                Label("All upcoming", systemImage: "chevron.backward").font(Design.actionLabel)
                    .labelStyle(ControlLabelStyle())
                    .foregroundStyle(accent).frame(minHeight: Design.controlTarget)
            }.buttonStyle(Press()).help("All upcoming")
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Text(title).font(Design.sectionHeading.weight(.medium)).accessibilityAddTraits(.isHeader)
                .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
        }
    }

    private func pageData(_ page: Destination, detail: Date? = nil) -> (AgendaSections, DayLog) {
        if page == .upcoming && detail == nil { return (store.upcoming(), DayLog()) }
        let date = detail ?? .now
        let scope: Destination = detail == nil ? page : .day
        let repeats = detail == nil ? Store.Occurrences() : store.occurrences(on: date.day)
        let log = scope == .day ? store.dayLog(date) : DayLog()
        let suggested = page == .day && store.plan.session == nil ? store.suggestFocus()?.task : nil
        let sections = AgendaSections(store.plan, destination: scope, day: date.day, today: Date.now.day,
                                      previews: repeats.ids, history: log.completed, suggested: suggested,
                                      planning: detail != nil)
        return (sections, log)
    }

    // Phones already keep all tabs mounted. In a single-pane layout retain
    // just the source of a temporary jump, including its native scroll view.
    private func pane(width: CGFloat?, height: CGFloat, narrow: Bool,
                      gutter: CGFloat = Design.desktopGutter, short: Bool = false) -> some View {
        let pages = Destination.allCases.filter { $0 == destination || $0 == returnLocation?.page }
        return ZStack {
            ForEach(pages, id: \.self) { page in
                let active = page == destination
                let (sections, log) = pageData(page)
                agendaPage(page, sections, log: log, width: width, height: height,
                           narrow: narrow, gutter: gutter, short: short)
                    .opacity(active ? 1 : 0)
                    .disabled(!active).allowsHitTesting(active).accessibilityHidden(!active)
            }
        }
    }

    @ViewBuilder private var planContent: some View {
        #if os(macOS)
            GeometryReader { window in
                let layout = DesktopLayout(width: window.size.width)
                let short = window.size.height < 600
                let narrow = layout.narrow
                #if FOCUS_SMOKE_TEST
                let count = previewCount ?? inbox.filter { !$0.done }.count
                #else
                let count = inbox.filter { !$0.done }.count
                #endif
                HStack(spacing: 0) {
                    PlanSidebar(width: layout.sidebar, short: short, destination: destination,
                                settings: settings, inboxCount: count, open: { page in
                                    if settings { settingsExit = .page(page) } else { openDestination(page) }
                                },
                                showingTool: sidebarSheetPresented || suggestions,
                                suggest: {
                                    if settings { settingsExit = .suggestions } else { showSuggestions() }
                                },
                                preferences: { openSettings() })
                    MacScrollStage {
                        desktopHeader(width: layout.content)
                    } footer: {
                        VStack(spacing: 0) {
                            UpdateNotice()
                            if !settings, let notice = store.notice { feedback(notice, paneWidth: layout.content) }
                            if store.plan.session != nil {
                                planActions(width: layout.content).padding(.top, 10)
                                    .padding(.bottom, short ? 10 : 16)
                                    #if FOCUS_SMOKE_TEST
                                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                                        ClockRenderProbe.playerFooter = $0
                                    }
                                    #endif
                            }
                        }.frame(maxWidth: layout.content)
                    } pages: { visible in
                        ZStack {
                            pane(width: visible.width, height: visible.height, narrow: narrow,
                                 gutter: layout.gutter, short: short)
                                .opacity(settings ? 0 : 1)
                                .disabled(settings).allowsHitTesting(!settings).accessibilityHidden(settings)
                            if settings {
                                Preferences(store: store, url: store.plan.url, presented: Binding(
                                    get: { settings }, set: { if !$0 { leaveSettings(settingsExit ?? .previous) } }
                                ), syncFirst: showSyncFirst, exitRequest: $settingsExit, layout: layout)
                            }
                        }
                    }
                    // Only the document column can extend into the title bar.
                    // The rail retains AppKit's full window-control clearance.
                    .ignoresSafeArea(.container, edges: .top)
                }
            }.tint(accent).foregroundStyle(Design.ink(scheme))
        #else
            GeometryReader { available in
                ScrollStage(tabDrag: tabDrag, captureSpace: idleCaptureSpace) {
                    MeasuredSlot(mounted: !expanded || player.moving) {
                        mobileHeading(width: available.size.width)
                            .modifier(PlayerDockFade(motion: player))
                    }
                } footer: {
                    MeasuredSlot(mounted: !expanded || player.moving) {
                        VStack(spacing: 0) {
                            if let notice = store.notice {
                                feedback(notice).modifier(TabNoticeOffset(drag: tabDrag, height: idleCaptureSpace))
                            }
                            planActions().frame(maxWidth: Design.desktopWidth)
                                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { actionsWidth = $0 }
                                .environment(tabDrag)
                                .padding(.horizontal, desktop ? Design.desktopGutter : Design.mobileGutter)
                                .padding(.vertical, 8)
                        }
                    }
                } pages: { visible in
                    if phone {
                        tabPages(size: visible)
                    } else {
                        pane(width: nil, height: visible.height, narrow: visible.width < 375)
                    }
                }
                // Seed the first lift from the same safe bounds as the full
                // stage, without putting an invisible view above the plan.
                // During travel the timer's measured viewport takes over.
                .onChange(of: store.plan.session != nil && !expanded && !player.moving ? available.size : nil,
                          initial: true) { _, size in
                    if let size {
                        player.viewport = CGSize(width: size.width, height: max(0, size.height - Design.mobileTarget))
                    }
                }
            }.tint(accent).foregroundStyle(Design.ink(scheme))
                .background {
                    if !expanded && !player.moving {
                        mobileShortcuts.hidden().accessibilityRepresentation { EmptyView() }
                    }
                }
                .accessibilityAction(.escape) { goBack() }
                .onChange(of: destination, initial: true) { previous, page in
                    tabDrag.settle(page, animated: previous != page && showsDock && !reduceMotion)
                }
                .onChange(of: showsDock && !reduceMotion && !expanded && !settings && phase == .active) { _, enabled in
                    if !enabled { tabDrag.settle(destination, animated: false) }
                }
                .onDisappear { tabDrag.settle(destination, animated: false) }
        #endif
    }

    #if os(iOS)
        // Register once above the mounted pages. A hidden calendar or a
        // duplicate shortcut on the previous page must never win a key press.
        private var mobileShortcuts: some View {
            VStack {
                Button("Toggle Month View", action: toggleMonth).keyboardShortcut("m", modifiers: [.command, .shift])
                if destination == .progress && store.plan.session == nil {
                    Button(Design.addTask, action: showCapture).keyboardShortcut("n")
                }
                if store.plan.session == nil && (planningDay || destination == .progress) {
                    Button(Design.startFocus, action: startPomodoro).keyboardShortcut("p", modifiers: [.command, .shift])
                }
                if !capturePresented && (capturing || destination != .day || returnLocation != nil) {
                    Button("Back", action: goBack).keyboardShortcut(.cancelAction)
                }
            }.frame(width: 0, height: 0).clipped().allowsHitTesting(false).accessibilityHidden(true)
        }

        private func mobilePage(_ page: Destination, size: CGSize) -> some View {
            let (sections, log) = pageData(page)
            return agendaPage(page, sections, log: log,
                                 width: nil, height: size.height, narrow: size.width < 375)
        }

        private func tabPages(size: CGSize) -> some View {
            let pages = Destination.allCases
            let enabled = showsDock && !capturePresented && !expanded && !settings && phase == .active
            // Stable page identities retain vertical scroll and the selected
            // progress week. Only the foreground page participates in input.
            return ZStack {
                ForEach(pages, id: \.self) { page in
                    let active = page == destination
                    mobilePage(page, size: size)
                        .frame(width: size.width).frame(maxHeight: .infinity)
                        .environment(\.tabPan, enabled && active ? swipeTab : nil)
                        .disabled(!active).allowsHitTesting(active).accessibilityHidden(!active)
                        .environment(\.layoutDirection, direction)
                        .modifier(TabOffset(drag: tabDrag, page: page, width: size.width,
                                            rtl: direction == .rightToLeft))
                        // Drag translation is in physical window coordinates.
                        .environment(\.layoutDirection, .leftToRight)
                }
            }.clipped()
            .overlay {
                if enabled && tabDrag.intercepting {
                    TabCatch(swipe: swipeTab).accessibilityHidden(true)
                }
            }
        }

        private func swipeTab(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view, view.bounds.width > 0 else { return }
            let width = view.bounds.width
            let sign: CGFloat = direction == .leftToRight ? -1 : 1
            let dx = sign * gesture.translation(in: view.window).x
            switch gesture.state {
            case .began:
                tabDrag.begin()
                fallthrough
            case .changed:
                if !reduceMotion { tabDrag.drag(by: dx / width) }
            case .ended:
                let velocity = sign * gesture.velocity(in: view.window).x
                if let page = tabDrag.landing(translation: dx, velocity: velocity, width: width), page != destination {
                    openDestination(page)
                    return
                }
                fallthrough
            default:
                tabDrag.settle(destination, animated: !reduceMotion)
            }
        }
    #endif

    private func completedFolded(_ page: Destination, _ sections: AgendaSections) -> Binding<Bool> {
        #if os(iOS)
            if phone && page == .inbox { return $inboxFolded }
            if phone && page == .day && sections.finished && store.plan.session == nil {
                let date = Date.now.day
                return Binding(get: { collapsedFinishedDay == date },
                               set: { collapsedFinishedDay = $0 ? date : nil })
            }
        #endif
        return $folded
    }

    private func agendaPage(_ page: Destination, _ sections: AgendaSections, log: DayLog,
                            width: CGFloat?, height: CGFloat, narrow: Bool,
                            gutter: CGFloat = Design.desktopGutter, short: Bool = false) -> some View {
        let date = page == .upcoming ? upcoming.selected.flatMap { Date.localDay.date(from: $0) } : nil
        let detail = date.map { pageData(page, detail: $0) }
        let active = page == destination
        let picker = page == .upcoming && upcoming.choosingDate
        let showList = detail == nil && !picker
        // Keep the overview's scroll view alive, including the exact offset
        // within a partially visible row. Only one layer handles focus or keys.
        return ZStack {
            agendaContent(page, sections, log: log, detail: nil, active: active && showList,
                          width: width, height: height, narrow: narrow, gutter: gutter, short: short)
                .opacity(showList ? 1 : 0)
                .disabled(!showList).allowsHitTesting(showList).accessibilityHidden(!showList)
            if let detail, let date {
                agendaContent(page, detail.0, log: detail.1, detail: date, active: active,
                              width: width, height: height, narrow: narrow, gutter: gutter, short: short)
            } else if picker {
                agendaContent(page, sections, log: log, detail: nil, active: active, picker: true,
                              width: width, height: height, narrow: narrow, gutter: gutter, short: short)
            }
        }
        .focusable(active)
        .focused($focusedPage, equals: page)
        .focusEffectDisabled()
        .onAppear { if active && desktop && !expanded { navigating = true } }
        #if os(macOS)
        .onChange(of: !player.showingExpanded && !player.moving) { _, ready in
            if ready && active && !settings { navigating = true }
        }
        #else
        .onChange(of: expanded) { _, open in
            if active && desktop && !open { navigating = true }
        }
        #endif
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .return, .space]) { key in
            guard active else { return .ignored }
            #if os(macOS)
            guard !expanded, player.acceptsControls, store.timerSheet == nil,
                  key.key != .space || key.modifiers.isEmpty else { return .ignored }
            if key.phase == .repeat && (key.key == .space || key.key == .return) { return .handled }
            #endif
            let current = detail?.0 ?? sections
            let visible = picker ? [] : current.visible(completedExpanded: !completedFolded(page, current).wrappedValue)
            return navigate(key, choices: visible, previews: current.previews)
        }
        .onKeyPress(keys: ["z"], phases: .down) { key in
            guard active, key.modifiers == .control || key.modifiers == .command,
                  !capturing, !settings, editing == nil, !searching, !suggestions,
                  !store.choosingDuration, store.timerSheet == nil,
                  let notice = store.notice, notice.undo != nil else { return .ignored }
            store.undoNotice(notice) { openDestination(.inbox) }
            return .handled
        }
    }

    private func agendaContent(_ page: Destination, _ sections: AgendaSections, log: DayLog, detail: Date?, active: Bool,
                               picker: Bool = false,
                               width: CGFloat?, height: CGFloat, narrow: Bool = false,
                               gutter: CGFloat = Design.desktopGutter, short: Bool = false) -> some View {
        let key = detail?.day ?? (page == .day ? Date.now.day : "")
        #if os(macOS)
            let spacing: CGFloat = page == .upcoming ? 4 : short ? 8 : 12
            let maxWidth = Design.workspaceWidth
            let contextFirst = false
        #else
            let spacing: CGFloat = 0
            let maxWidth = Design.desktopWidth
            // At enlarged sizes the dock and player can leave too little room
            // below the week. Use the selected date as the page title.
            let contextFirst = phone && narrow && typeSize.isAccessibilitySize
        #endif
        return ScrollViewReader { proxy in
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: spacing) {
                        #if os(iOS)
                            if typeSize.isAccessibilitySize {
                                Group {
                                    if let detail, contextFirst {
                                        dayHeading(detail)
                                    } else if page == .day && inlineToday {
                                        todayDate.fixedSize(horizontal: false, vertical: true)
                                    } else {
                                        mobileTitle(page, available: maxWidth)
                                    }
                                }.padding(.bottom, 8)
                                    .modifier(PlayerDockFade(motion: player))
                            }
                        #endif
                        if detail != nil || picker {
                            #if os(iOS)
                            MeasuredSlot(mounted: !expanded || player.moving) {
                                calendar(detail: detail, active: active, visibleHeight: height)
                            }
                            #else
                            calendar(detail: detail, active: active)
                            #endif
                            if let detail, !contextFirst {
                                dayHeading(detail)
                                    #if FOCUS_SMOKE_TEST
                                        .onAppear { ClockRenderProbe.detailDay = detail.day }
                                        .onDisappear { ClockRenderProbe.detailDay = nil }
                                    #endif
                            }
                        }
                        if page == .progress {
                            WeekProgress(store: store, weeksBack: $weeksBack, selectedDay: $reportDay) { reveal($0) }
                        } else if !picker {
                            taskList(page, sections, detail: detail, log: log, height: height,
                                     compact: short || narrow || height < 350)
                                #if os(iOS)
                                .keyframeAnimator(initialValue: CGFloat.zero, trigger: detail?.day) { content, offset in
                                    content.offset(x: reduceMotion ? 0 : offset)
                                } keyframes: { _ in
                                    MoveKeyframe(dayShift)
                                    CubicKeyframe(CGFloat.zero, duration: Double(Design.arrivalMs) / 1000)
                                }
                                #endif
                        }
                    }.padding(.horizontal, desktop ? gutter : Design.mobileGutter)
                        #if os(macOS)
                        .padding(.top, 4)
                        #else
                            .padding(.top, 6)
                        #endif
                        .padding(.bottom, 12)
                        .frame(maxWidth: maxWidth + 2 * gutter)
                        .frame(width: width)
                        .frame(maxWidth: .infinity, alignment: width == nil ? .center : .leading)
                        #if os(macOS)
                        .background {
                            MacScrollDocument(active: active && !settings, revision: store.plan.serial).frame(width: 1, height: 1)
                        }
                        #endif
                        .id("top")
                        #if os(iOS)
                            .background {
                                if phone && detail == nil && !picker {
                                    CalendarPan(reduced: reduceMotion)
                                }
                            }
                        #endif
                        .keyframeAnimator(initialValue: CGFloat.zero, trigger: page) { content, distance in
                            content.offset(y: reduceMotion ? 0 : distance)
                        } keyframes: { _ in
                            MoveKeyframe(8)
                            CubicKeyframe(CGFloat.zero, duration: Double(Design.arrivalMs) / 1000)
                        }
                        #if os(iOS)
                        .modifier(UpcomingDocument(overview: page == .upcoming && detail == nil && !picker,
                                                   active: active))
                        #endif
                }
                #if os(iOS)
                    .accessibilityHidden(!active)
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: sections.finished && store.plan.session == nil) { _, finished in
                        if phone && page == .day {
                            if finished { proxy.scrollTo("top", anchor: .top) }
                            else { collapsedFinishedDay = nil }
                        }
                    }
                #endif
                .onChange(of: highlighted) { _, id in
                    if active, let id { proxy.scrollTo(id, anchor: .center) }
                }
                #if os(macOS)
                #if FOCUS_SMOKE_TEST
                .onReceive(ClockRenderProbe.scroll) { id in
                    if active { proxy.scrollTo(id, anchor: id == "top" ? .top : .center) }
                }
                #endif
                .onChange(of: sections.current?.id) { _, id in
                    if active, id != nil, page == .day {
                        withAnimation(motion) { proxy.scrollTo("top", anchor: .top) }
                    }
                }
                #endif
                .onChange(of: key) { _, _ in
                    if found == nil { proxy.scrollTo("top", anchor: .top) }
                }
                .onChange(of: calendarRequest) { _, _ in
                    if active && page == .upcoming { proxy.scrollTo("top", anchor: .top) }
                }
                .onChange(of: found, initial: true) { _, task in
                    guard active, let task else { return }
                    proxy.scrollTo(task.id, anchor: .center)
                }
            }
        }
    }

    private func activeTimer(_ session: Session, width: CGFloat) -> some View {
        let active = store.plan.tasks.first { session.isActive($0) }
        let edit = { if let active { editTask(active) } }
        #if os(iOS)
            let add = addInTimerMenu
                ? TimerAdd(label: captureLabel, show: showCapture) : nil
            let card = MobilePlayer(store: store, session: session, task: session.resting ? nil : active, expand: {
                guard store.plan.session?.id == session.id, !player.moving else { return }
                player.settle(open: true, reduced: reduceMotion)
                expanded = true
            }, edit: edit, add: add)
        #else
            let card = TimerCard(store: store, session: session, size: PlayerSize(width: width),
                                 expand: {
                                     if player.acceptsControls && store.current(session) { expanded = true }
                                 }, edit: edit,
                                 add: settings ? nil : TimerAdd(label: captureLabel, show: showCapture))
        #endif
        return card
        .background {
            PlayerSurface(style: session.style)
                #if os(macOS)
                .animation(Design.timerPhaseMotion(reduced: reduceMotion), value: session.style.phase)
                #else
                .animation(reduceMotion ? nil : Design.phaseMotion, value: session.style.phase)
                #endif
        }
        #if os(iOS)
        .overlay {
            if let active, found?.id == active.id {
                RoundedRectangle(cornerRadius: Design.cardRadius).strokeBorder(.tint, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        #endif
    }

    private func navigate(_ key: KeyPress, choices: [AgendaChoice], previews: Set<String>) -> KeyPress.Result {
        guard !capturing, !settings, editing == nil, !searching, !suggestions, !store.choosingDuration else { return .ignored }
        #if os(macOS)
        // Space belongs to the player when the focused row is the current
        // occurrence. Only its explicit completion button finishes the task.
        if key.key == .space, let session = store.plan.session, let highlighted,
           let choice = choices.first(where: { $0.id == highlighted }), choice.projectedDay == nil,
           !previews.contains(choice.task.id), session.isActive(choice.task) {
            store.togglePause(session)
            return .handled
        }
        #endif
        if destination == .upcoming && (planningDay || upcoming.choosingDate) &&
            (key.key == .leftArrow || key.key == .rightArrow) {
            calendarRequest += 1
            browse((key.key == .rightArrow) == (direction == .leftToRight) ? 1 : -1)
            return .handled
        }
        if key.key == .space && highlighted == nil, let session = store.plan.session {
            #if os(iOS)
            guard player.acceptsControls, !expanded else { return .ignored }
            #endif
            store.togglePause(session)
            return .handled
        }
        guard !choices.isEmpty else { return .ignored }
        let index = choices.firstIndex { $0.id == highlighted }
        if key.key == .upArrow || key.key == .downArrow {
            let down = key.key == .downArrow
            let next = (index ?? (down ? -1 : choices.count)) + (down ? 1 : -1)
            highlighted = choices[min(choices.count - 1, max(0, next))].id
        } else if let index, key.key == .space || key.key == .return {
            let choice = choices[index]
            let task = choice.task
            #if os(iOS)
            if phone && destination == .day && store.undoingCompletion[task.id] == task.version { return .handled }
            #endif
            if let day = choice.projectedDay ?? (previews.contains(task.id) ? task.day : nil) {
                if let date = Date.localDay.date(from: day) { choose(date) }
            } else if key.key == .space { toggle(task) }
            else if key.modifiers.contains(.command) && !task.done {
                startFocus(task)
            } else { editTask(task) }
        } else { return .ignored }
        return .handled
    }

    private func disclosure(_ label: String, count: Int, expanded: Bool, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.forward").font(.caption).controlSymbol().frame(width: 14)
                    .rotationEffect(.degrees(expanded ? (direction == .rightToLeft ? -90 : 90) : 0))
                Text(label).font(Design.sectionHeading).foregroundStyle(Design.ink(scheme))
                Text("\(count)").font(Design.detailLabel).monospacedDigit()
                Spacer()
            }.foregroundStyle(muted).frame(minHeight: Design.controlTarget).contentShape(Rectangle())
        }.buttonStyle(Press()).accessibilityLabel(label).accessibilityValue("\(count), \(expanded ? "Expanded" : "Collapsed")")
    }

    @ViewBuilder private func taskList(_ destination: Destination, _ sections: AgendaSections, detail: Date?,
                                       log: DayLog, height: CGFloat, compact: Bool) -> some View {
        #if os(iOS)
        if phone && destination == .day {
            let today = store.plan.session == nil ? sections.previewingUndo(store.undoingCompletion) : sections
            TodayList(sections: today, animate: destination == self.destination && !expanded && !reduceMotion
                      && store.plan.session == nil) { visible in
                taskGroups(destination, visible, detail: detail, log: log, height: height, compact: compact)
            }
        } else {
            taskGroups(destination, sections, detail: detail, log: log, height: height, compact: compact)
        }
        #else
        taskGroups(destination, sections, detail: detail, log: log, height: height, compact: compact)
        #endif
    }

    private func taskGroups(_ destination: Destination, _ sections: AgendaSections, detail: Date?,
                            log: DayLog, height: CGFloat, compact: Bool) -> some View {
        let folded = completedFolded(destination, sections)
        let times = Dictionary(uniqueKeysWithValues: log.entries.map { ($0.task, $0) })
        let timerHere = store.plan.session.map { session in
            guard let detail else { return true }
            return store.plan.tasks.contains { $0.day == detail.day && session.isActive($0) }
        } ?? false
        #if os(macOS)
            let empty = sections.current == nil && sections.open.isEmpty && sections.overdue.isEmpty
                && (!timerHere || destination == .inbox)
        #else
            let empty = sections.open.isEmpty && sections.overdue.isEmpty && !timerHere
            let moves = destination == self.destination && !expanded && !reduceMotion
        #endif
        return VStack(alignment: .leading, spacing: 4) {
            if destination == .upcoming && detail == nil {
                UpcomingList(days: sections.upcoming, height: height, highlighted: navigating ? highlighted : nil,
                             visible: upcoming.selected == nil && !upcoming.choosingDate,
                             open: choose, edit: editTask, session: store.plan.session)
            } else {
                if empty && destination != .inbox && (phone || folded.wrappedValue || sections.completed.isEmpty) {
                    #if os(macOS)
                    let sceneHeight = detail == nil ? max(0, height - (sections.completed.isEmpty ? 16 : 64)) : 0
                    #else
                    let sceneHeight = detail != nil || (phone && sections.finished) ? 0 : max(0, height - 200)
                    #endif
                    OpenDay(completed: sections.completed.count, focused: log.total, timerLabel: store.timerLabel,
                            today: destination == .day, start: startPomodoro,
                            short: phone && typeSize.isAccessibilitySize && height < 400)
                        .frame(minHeight: sceneHeight)
                }
                if empty && destination == .inbox && sections.completed.isEmpty {
                    Label(Design.emptyInbox, systemImage: "tray").font(Design.sectionHeading)
                        .labelStyle(ControlLabelStyle())
                    Text(Design.inboxHint).foregroundStyle(muted)
                        #if os(iOS)
                        .font(phone && typeSize.isAccessibilitySize && height < 400 ? Design.detailLabel : .body)
                        .fixedSize(horizontal: false, vertical: true)
                        #endif
                }
                #if os(macOS)
                if let task = sections.current, let session = store.plan.session {
                    rows(destination, [task], compact: compact, overdue: !task.day.isEmpty && task.day < Date.now.day,
                         times: [:], log: log, active: session)
                }
                #endif
                if let featured = sections.featured {
                    rows(destination, [featured], compact: compact, featured: true, times: times, log: log)
                }
                if !sections.overdue.isEmpty {
                    Text("\(Design.overdue) · \(sections.overdue.count)")
                        .font(Design.sectionHeading).foregroundStyle(Design.danger(scheme))
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, sections.featured == nil && sections.current == nil ? 4 : 12).padding(.bottom, 4)
                    rows(destination, sections.overdue, compact: compact, overdue: true, times: times, log: log)
                }
                if destination != .inbox, let groups = sections.splitRemaining {
                    dayGroup("Schedule", groups.scheduled, compact: compact, previews: sections.previews, times: times, log: log)
                    dayGroup("Anytime", groups.anytime, compact: compact, previews: sections.previews, times: times, log: log)
                } else if !sections.remaining.isEmpty {
                    rows(destination, sections.remaining, compact: compact, previews: sections.previews, times: times, log: log)
                        .padding(.top, sections.featured != nil || sections.current != nil || !sections.overdue.isEmpty ? 10 : 0)
                }
                if !sections.completed.isEmpty {
                    disclosure("Completed", count: sections.completed.count, expanded: !folded.wrappedValue) {
                        folded.wrappedValue.toggle()
                    }
                    if !folded.wrappedValue { rows(destination, sections.completed, compact: compact, times: times, log: log) }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .animation(motion, value: folded.wrappedValue)
            #if os(iOS)
                .modifier(AgendaMoves(sections: sections, completed: !folded.wrappedValue, enabled: moves))
            #endif
    }

    @ViewBuilder private func dayGroup(_ title: String, _ tasks: [Item], compact: Bool, previews: Set<String>,
                                       times: [String: DayLog.Entry], log: DayLog) -> some View {
        Text(title).font(Design.sectionHeading).foregroundStyle(muted).accessibilityAddTraits(.isHeader)
            .padding(.top, 12).padding(.bottom, 4)
        rows(.day, tasks, compact: compact, previews: previews, times: times, log: log)
    }

    @ViewBuilder private func rowStack<Content: View>(singleLead: Bool, @ViewBuilder content: () -> Content) -> some View {
        #if os(macOS)
            // Keep the single featured or active row mounted for live blur
            // when its entire group is behind the header.
            if singleLead {
                VStack(spacing: Design.rowGap, content: content)
            } else {
                LazyVStack(spacing: Design.rowGap, content: content)
            }
        #else
            LazyVStack(spacing: Design.rowGap, content: content)
        #endif
    }

    private func rows(_ destination: Destination, _ tasks: [Item], compact: Bool, featured: Bool = false,
                      overdue: Bool = false, previews: Set<String> = [],
                      times: [String: DayLog.Entry], log: DayLog, active: Session? = nil) -> some View {
        rowStack(singleLead: featured || active != nil) {
            ForEach(tasks, id: \.agendaRowID) { task in
                let preview = previews.contains(task.id)
                let minutes = featured ? store.startLength(task) : nil
                #if os(iOS)
                let undoing = phone && destination == .day && store.undoingCompletion[task.id] == task.version
                #endif
                TaskRow(
                    task: task, preview: preview, overdue: overdue,
                    schedule: destination == .inbox ? "Today" : nil,
                    switching: store.plan.session != nil, suggested: task.id == suggestedAnytime,
                    focusMinutes: minutes, compact: compact, first: task.id == tasks.first?.id, last: task.id == tasks.last?.id,
                    selected: (navigating && highlighted == task.agendaRowID) || (found?.id == task.id && !preview),
                    breakMinutes: intervalBreak(task, minutes: minutes),
                    worked: times[task.id].map { WorkedTime(entry: $0, log: log, offset: store.plan.offset) },
                    edit: {
                        if preview, let date = Date.localDay.date(from: task.day) { choose(date) }
                        else { editTask(task) }
                    }, act: { op in
                        #if os(macOS)
                        if let active, !store.current(active, task: task) { return }
                        #else
                        if let active, store.plan.session?.id != active.id { return }
                        #endif
                        switch op {
                        case "expand": expanded = true
                        case "start": startFocus(task)
                        case "five": startFocus(task, minutes: 5)
                        case "countUp": startFocus(task, minutes: 0)
                        case "schedule": schedule(task)
                        case "moveToday": store.act("moveToday", task)
                        default: toggle(task)
                        }
                    }, active: active
                )
                #if os(iOS)
                .disabled(undoing).allowsHitTesting(!undoing).accessibilityHidden(undoing)
                .modifier(RowMove(id: preview ? "preview:\(upcoming.selected ?? ""):\(task.id)" : task.id))
                #endif
                .id(task.agendaRowID)
            }
        }
    }

    private func intervalBreak(_ task: Item, minutes: Int? = nil) -> Int {
        guard !task.done, store.preferredMinutes != 0, store.plan.intervals, store.plan.rest > 0, (minutes ?? task.minutes) > 30,
              task.id != store.plan.session?.task else { return 0 }
        return store.plan.rest
    }

    private func intervalPreview(_ task: Item) -> String? {
        intervalBreak(task) > 0 ? store.plan.focusPreview(task.minutes) : nil
    }
}

extension AgendaSections {
    var finished: Bool { current == nil && open.isEmpty && overdue.isEmpty && !completed.isEmpty }

    // Remaining tasks are already ordered timed-first, including previews.
    // Split after promotion so the keyboard and screen keep the same order.
    var splitRemaining: (scheduled: [Item], anytime: [Item])? {
        let tasks = remaining
        guard let split = tasks.firstIndex(where: { $0.minute == nil }), split > 0 else { return nil }
        return (Array(tasks[..<split]), Array(tasks[split...]))
    }
}
