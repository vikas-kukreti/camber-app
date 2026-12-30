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
                MobileAgenda(store: store)
                    .task { await PreviewUpdates.check() }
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
            let label = hidden ? "" : clock.label
            let kind = session.resting ? "Break" : "Focus"
            let phase = session.pause != nil ? "\(kind) paused" : session.preparing && !hidden ? "\(kind) in" : kind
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
                Text("\(store.hideTime ? session.style.phase : session.phase) · \(session.displayTitle)")
                if session.pause == nil && !store.hideTime {
                    Text(store.plan.phaseDetail(session))
                }
                if let next = store.breakPreview {
                    Text("\(Design.nextUp) · \(next)")
                }
                // Keep each native command's title, symbol and action together.
                if session.pause == nil {
                    Button(Design.pauseTimer, systemImage: session.toggleSymbol) { store.send("pause", ["target": session.id]) }
                } else {
                    Button(Design.resumeTimer, systemImage: session.toggleSymbol) { store.send("resume", ["target": session.id]) }
                }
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

#if os(macOS)
private let timerMotion = Animation.smooth(duration: 0.32)

// A pull mounts the second clock only for the preview. Only the offset
// reads the finger position, keeping the agenda and clocks out of drag updates.
@Observable
private final class TimerLift {
    var preview = false
    var distance: CGFloat = 0

    func reset() {
        preview = false
        distance = 0
    }
}

private struct LiftOffset: ViewModifier {
    let lift: TimerLift
    let expanded: Bool

    func body(content: Content) -> some View {
        let distance = lift.distance
        return GeometryReader { viewport in
            content.offset(y: expanded ? 0 : max(0, viewport.size.height - distance))
        }
    }
}

private struct LiftTimer: ViewModifier {
    let lift: TimerLift
    @Binding var expanded: Bool
    let current: () -> Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @GestureState private var tracking = false

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            DragGesture(minimumDistance: 12, coordinateSpace: .global)
                .updating($tracking) { _, active, _ in active = true }
                .onChanged { drag in
                    guard !expanded, !reduced, current() else { return }
                    let delta = drag.translation
                    guard lift.preview || -delta.height > abs(delta.width) else { return }
                    lift.distance = max(0, -delta.height - 12)
                    if !lift.preview { lift.preview = true }
                }
                .onEnded { drag in
                    let delta = drag.translation
                    if current(), -delta.height > max(36, abs(delta.width)), drag.predictedEndTranslation.height < -36,
                       -delta.height > 100 || drag.predictedEndTranslation.height < -160 {
                        expanded = true
                    }
                }
        )
        .onChange(of: tracking) { _, active in
            guard !active, !expanded, lift.preview else { return }
            withAnimation(reduced ? nil : Design.arrivalMotion) {
                lift.distance = 0
            } completion: {
                if !tracking && lift.distance == 0 { lift.preview = false }
            }
        }
        .onDisappear { lift.reset() }
    }
}

#endif

// Settings keeps the agenda in place behind its form so returning preserves
// the scroll position. A timer pull brings it back just for the gesture.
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
                .background(suggested ? actionFill : Design.surface(scheme), in: RoundedRectangle(cornerRadius: Design.cardRadius))
                .contentShape(Rectangle())
        }.accessibilityHint(Design.startFocus)
    }
}

#if os(iOS)
// Only page placement, labels and the dock selection read the live drag.
// Keep task rows and the running timer out of per-frame updates.
@Observable
final class TabDrag {
    var distance: CGFloat = 0
    var width: CGFloat = 1

    func selection(from destination: Destination, rtl: Bool) -> CGFloat {
        let pages = Destination.allCases
        let index = CGFloat(pages.firstIndex(of: destination)!)
        return min(CGFloat(pages.count - 1), max(0, index + (rtl ? distance : -distance) / max(1, width)))
    }
}

private struct TabOffset: ViewModifier {
    let drag: TabDrag
    let position: Int
    let width: CGFloat
    let animated: Bool

    func body(content: Content) -> some View {
        content.offset(x: CGFloat(position) * width + (animated ? drag.distance : 0))
            .animation(animated ? .smooth(duration: 0.26) : nil, value: position)
    }
}

// Animate distance from the selected tab, then derive opacity per frame.
// Two independent opacity animations would overlap the titles when settling.
private struct HeadingFade: ViewModifier, Animatable {
    var animatableData: CGFloat

    func body(content: Content) -> some View {
        let x = min(1, max(0, 1 - 2 * animatableData))
        return content.opacity(Double(x * (2 - x)))
    }
}

private struct TabHeading: ViewModifier {
    let drag: TabDrag
    let position: Int
    let width: CGFloat
    let animated: Bool

    func body(content: Content) -> some View {
        let distance = CGFloat(position) + (animated ? drag.distance / max(1, width) : 0)
        let progress = min(1, max(-1, distance))
        return content.modifier(HeadingFade(animatableData: abs(progress)))
            .offset(x: animated ? 12 * progress : 0)
            .animation(animated ? .smooth(duration: 0.26) : nil, value: position)
    }
}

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

    func clear(_ title: String, at destination: String) {
        if titles[destination] == title { titles[destination] = nil }
    }
}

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
    #endif
    private var title: String { drafts.titles[destination] ?? "" }
    private var blank: Bool { title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private let target = Design.controlTarget
    #if os(macOS)
        private let radius: CGFloat = 10
    #else
        private let radius = Design.fieldRadius
    #endif

    private func submit() {
        guard !blank, !drafts.saving else { return }
        let raw = title
        let task = Store.parseCapture(raw, day: destination)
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
                        .transition(reduced ? .identity : .offset(y: 8).combined(with: .opacity))
                }
            #endif
            entry(task)
        }
        #if os(iOS)
            .animation(reduced ? nil : Design.arrivalMotion, value: blank)
        #endif
    }

    private func preview(_ task: Item) -> some View {
        let detail = [task.dateLabel, task.details].filter { !$0.isEmpty }.joined(separator: " · ")
        return Button { details(task) } label: {
            HStack(spacing: 6) {
                Image(systemName: task.day.isEmpty ? "tray" : "calendar")
                Text(detail).lineLimit(2)
                Image(systemName: "pencil").controlSymbol()
            }.font(Design.detailLabel).foregroundStyle(Design.focusSignal(scheme))
                .frame(minHeight: target)
        }.buttonStyle(Press()).accessibilityHint("Edit task details").help("Edit task details")
            .disabled(drafts.saving)
    }

    private func entry(_ task: Item) -> some View {
        let add = task.day == destination ? label : Design.captureLabel(day: task.day)
        let detailsLabel = "\(add) with details"
        return HStack(spacing: 0) {
            Button { details(task) } label: {
                Image(systemName: blank ? "plus" : "ellipsis.circle").font(.title3).controlSymbol()
                    .foregroundStyle(Design.focusSignal(scheme))
                    .frame(width: target, height: target)
            }.accessibilityLabel(detailsLabel).help(detailsLabel)
                .disabled(drafts.saving)
                #if os(iOS)
                    .keyboardShortcut("n")
                #endif
            TextField(label, text: Binding(get: { title }, set: { drafts.titles[destination] = $0 }),
                      prompt: Text(label).foregroundStyle(Design.muted(scheme)),
                      axis: typeSize.isAccessibilitySize ? .vertical : .horizontal)
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                .textFieldStyle(.plain).font(.body).focused(focused)
                .padding(.trailing, blank ? 10 : 0).frame(minHeight: target)
                .background {
                    Color.clear.contentShape(Rectangle()).onTapGesture { focused.wrappedValue = true }
                        .accessibilityHidden(true)
                }
                .accessibilityLabel(label).accessibilityHint("Press Return to add the task").accessibilityFocused(voiceFocus)
                .submitLabel(.done).onSubmit {
                    submit()
                    #if os(iOS)
                        focused.wrappedValue = false
                    #endif
                }
            if !blank {
                #if os(macOS)
                    preview(task).frame(maxWidth: 188, alignment: .trailing).padding(.leading, 8)
                #endif
                Button(action: submit) {
                    Image(systemName: "arrow.up.circle.fill").font(.title2).controlSymbol().foregroundStyle(Design.focusSignal(scheme))
                        .frame(width: target, height: target)
                }.accessibilityLabel(add).help(add).disabled(drafts.saving)
            }
            #if os(macOS)
                if blank && !focused.wrappedValue {
                    Text("⌘N").font(Design.detailLabel).foregroundStyle(Design.muted(scheme))
                        .padding(.trailing, 12).accessibilityHidden(true)
                }
            #endif
            trailing()
        }.buttonStyle(Press()).frame(maxWidth: .infinity, minHeight: target)
            .background(Design.surface(scheme), in: RoundedRectangle(cornerRadius: radius))
            .overlay {
                RoundedRectangle(cornerRadius: radius)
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
        @State private var dayShift: CGFloat = 0
        @State private var tabDrag = TabDrag()
        @State private var inboxFolded = true
        @State private var collapsedFinishedDay: String?
        @FocusState private var focusedPage: Destination?
        private var navigating: Bool {
            get { focusedPage == destination }
            nonmutating set { focusedPage = newValue ? destination : nil }
        }
        private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    #else
        @FocusState private var navigating: Bool
        private let phone = false
    #endif
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var chosenDay: DateComponents?
    @State private var calendarPull = CalendarPull()
    @State private var destination = Destination.day
    @State private var captureSource: (day: String, text: String, upcoming: Bool)?
    @State private var searching = false
    @State private var suggestions = false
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
    #if os(macOS)
        @State private var lift = TimerLift()
        @State private var previewPlan = false
    #else
        @State private var player = PlayerMotion()
        @State private var openingSession: String?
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
    private var selected: Date { chosenDay.flatMap { Calendar.current.date(from: $0) } ?? .now }
    private var day: String { selected.day }
    private var today: Bool { Calendar.current.isDateInToday(selected) }
    private var inbox: [Item] { store.plan.tasks.filter { $0.day.isEmpty } }
    private var captureDay: String {
        switch destination {
        case .day: return day
        case .upcoming: return Calendar.current.date(byAdding: .day, value: 1, to: .now)?.day ?? Date.now.day
        case .inbox: return ""
        case .progress: return Date.now.day
        }
    }
    private var captureLabel: String { Design.captureLabel(day: captureDay, upcoming: destination == .upcoming) }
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
        destination = .day
        highlighted = nil
        suggestedAnytime = nil
        if !Calendar.current.isDate(value, inSameDayAs: selected) {
            #if os(iOS)
                dayShift = (value > selected) == (direction == .leftToRight) ? 12 : -12
                collapsedFinishedDay = nil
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

    private func startFocus(_ task: Item, replacing previous: String? = nil, minutes: Int? = nil) {
        if let current = store.plan.session, previous == nil {
            #if os(macOS)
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
        captureSource = (key, raw, destination == .upcoming)
        capturing = false
        returnToAdd = true
        editing = parsed ?? Store.parseCapture(raw, day: key)
    }

    private func showCapture() {
        if store.plan.session != nil && !capturePresented {
            capturePresented = true
        } else {
            capturing = true
        }
    }

    private func closeCapture() {
        let wasEditing = capturing || capturePresented
        capturing = false
        capturePresented = false
        if desktop && wasEditing && !expanded && editing == nil && !searching && !settings { navigating = true }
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
        store.scheduleFromInbox(task, on: day) {
            destination = .day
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
        #else
            workspace
                #if FOCUS_SMOKE_TEST
                    .task {
                        await checkFocusRestart(store, expanded: $expanded, settings: $settings, calendar: calendarPull,
                                                destination: $destination,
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
                        choose(d)
                    } else { self.destination = .inbox }
                    store.notice = nil
                } label: {
                    Text("View").frame(minWidth: Design.controlTarget, minHeight: Design.controlTarget)
                }
            }
            if notice.undo != nil {
                Button {
                    store.undoNotice(notice) { destination = .inbox }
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
            .background(Design.selection(scheme).opacity(0.94), in: RoundedRectangle(cornerRadius: Design.cardRadius))
            .overlay { RoundedRectangle(cornerRadius: Design.cardRadius).strokeBorder(Design.edge(scheme)).allowsHitTesting(false) }
            .padding(.horizontal, paneWidth != nil ? 0 : desktop ? 16 : Design.mobileGutter)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var refreshIdleToday: Bool {
        guard phase != .background, store.plan.session == nil, !settings,
              (destination == .day && today) || suggestions || store.plan.breakPrompt != nil else { return false }
        let currentDay = Date.now.day
        return store.plan.tasks.contains { !$0.done && $0.day == currentDay }
    }

    private var workspace: some View {
        plan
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
            .sheet(isPresented: $store.choosingDuration) {
                FocusDuration(store: store) {
                    #if os(iOS)
                    requestPlayer()
                    #else
                    if phase == .active { expanded = true }
                    #endif
                }
                    .tint(accent)
            }
            .sheet(isPresented: $suggestions) {
                DaySuggestions(store: store, added: { task in
                    choose(.now)
                    found = task
                }, focus: { startFocus($0, minutes: $1) })
                    .tint(accent)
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

    private var keepPlan: Bool {
        #if os(macOS)
            !expanded || previewPlan || store.plan.session == nil
        #else
            // Retain the selected tab's scroll, draft and the exact landing frame.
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
            } else if let prompt = store.plan.breakPrompt {
                nextTask(prompt)
            } else if keepPlan {
                planContent
                    #if os(iOS)
                    .disabled(player.moving).accessibilityHidden(player.moving)
                    #endif
                    .disabled(expanded).allowsHitTesting(!expanded).accessibilityHidden(expanded)
                    .transition(reduceMotion ? .identity : .opacity)
            }
            #if os(macOS)
            if expanded || lift.preview, let session = store.plan.session, store.plan.breakPrompt == nil {
                expandedTimer(session)
                    .overlay(alignment: .bottom) {
                        if let notice = store.notice, !notice.completed {
                            feedback(notice).padding(.bottom, 8)
                        }
                    }
                    .modifier(PagePull(expanded: $expanded, preview: $previewPlan, atTop: timerAtTop))
                    .modifier(LiftOffset(lift: lift, expanded: expanded))
                    .disabled(!expanded)
                    .allowsHitTesting(expanded)
                    .accessibilityHidden(!expanded)
                    .accessibilityAction(.escape) { expanded = false }
                    .transition(timerTransition)
                    .zIndex(1)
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
            if let session = store.plan.session, store.plan.breakPrompt == nil {
                expandedTimer(session)
                    .id(session.id)
                    .transition(.identity)
                    .environment(\.liveTimerFace, expanded && !player.moving)
                    .opacity(expanded && (!player.moving || reduceMotion) ? 1 : 0)
                    .disabled(!expanded || player.moving)
                    .allowsHitTesting(expanded && !player.moving)
                    .accessibilityHidden(!expanded || player.moving)
                    .accessibilityAction(.escape) { expanded = false }
            }
            if player.moving {
                Color.clear.contentShape(Rectangle()).accessibilityHidden(true)
            }
            #endif
        }
        // Keep narrow timer content centered on a window-sized canvas.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Design.canvas(scheme).ignoresSafeArea() }
        #if os(macOS)
            .animation(reduceMotion ? nil : timerMotion, value: expanded && store.plan.session != nil)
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
        .animation(motion, value: store.notice?.id)
    }

    #if os(macOS)
    private var timerTransition: AnyTransition {
        if reduceMotion { return .identity }
        return .scale(scale: 0.95, anchor: .bottom).combined(with: .opacity)
    }
    #endif

    private var plan: some View {
        planLayers
        .onChange(of: expanded) { _, open in
            if open {
                #if os(macOS)
                    lift.reset()
                #endif
                capturePresented = false
            }
        }
        .onChange(of: store.plan.session?.id) { previous, id in
            #if os(macOS)
                lift.reset()
            #else
                timerAtTop = true
            #endif
            if id != nil { suggestedAnytime = nil; highlighted = nil }
            #if os(macOS)
                if previous == nil || id == nil { closeCapture() }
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
                capturing = false
                settings = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .monthRequest)) { _ in
                guard !settings, !searching, !suggestions, !store.choosingDuration, editing == nil,
                      destination == .day, !expanded, store.plan.breakPrompt == nil else { return }
                calendarPull.toggle(reduced: reduceMotion)
            }
            .onReceive(NotificationCenter.default.publisher(for: .newTaskRequest)) { _ in
                guard !settings, !searching, !suggestions, !store.choosingDuration, editing == nil, store.timerSheet == nil else { return }
                if expanded { store.timerSheet = .capture; return }
                if capturing || store.plan.breakPrompt != nil { editCapture() }
                else { showCapture() }
            }
            .onExitCommand {
                if settings || searching || suggestions || store.choosingDuration || editing != nil || store.timerSheet != nil { return }
                if capturing || capturePresented { closeCapture(); return }
                if let prompt = store.plan.breakPrompt { store.send("dismissBreak", ["target": prompt]); return }
                if expanded { expanded = false }
                else if destination != .day { destination = .day }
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
            captureSource = nil
            if returnToAdd {
                returnToAdd = false
                addFocused = true
            }
        }) { task in
            Editor(store: store, item: task, sourceDay: captureSource?.day ?? captureDay, details: captureSource != nil,
                   upcoming: captureSource?.upcoming == true) {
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
                if let value = Date.localDay.date(from: task.day) { choose(value) }
                else { destination = .inbox }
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
    #endif

    private func timerHeader(_ session: Session) -> some View {
        HStack(spacing: 0) {
                #if os(macOS)
                    BackToPlan { expanded = false }.keyboardShortcut(.cancelAction)
                #else
                    Button {
                        guard player.acceptsControls, expanded, store.current(session) else { return }
                        player.settle(open: false, reduced: reduceMotion)
                        expanded = false
                    } label: {
                        Image(systemName: "chevron.down").controlSymbol()
                            .frame(width: Design.mobileTarget, height: Design.mobileTarget)
                    }.accessibilityLabel(Design.backToPlan).keyboardShortcut(.cancelAction)
                        .playerPart(.chevron, full: true)
                #endif
                Spacer()
                if store.plan.syncNeedsAttention { syncRecovery(compact: true) }
                #if os(macOS)
                    Button { store.timerSheet = .capture } label: {
                        Label("Capture", systemImage: "tray.and.arrow.down").font(Design.actionLabel)
                            .frame(minHeight: Design.controlTarget)
                    }.accessibilityLabel("Capture to Inbox").help("Capture to Inbox (⌘N)")
                #endif
                Button {
                    #if os(iOS)
                        guard player.acceptsControls, expanded, store.current(session) else { return }
                    #endif
                    store.hideTime.toggle()
                } label: {
                    Image(systemName: store.hideTime ? "eye" : "eye.slash").controlSymbol()
                        .frame(width: Design.controlTarget, height: Design.controlTarget)
                }.accessibilityLabel(store.hideTime ? "Show time" : "Hide time")
                    .help(store.hideTime ? "Show time" : "Hide time")
                    #if os(iOS)
                        .playerPart(.eye, full: true)
                    #endif
                #if os(iOS)
                    let active = store.plan.tasks.first { session.isActive($0) }
                    TimerTools(store: store, session: session, edit: {
                        if let active { editTask(active) }
                    }, fullscreen: true).playerPart(.more, full: true)
                #endif
        }.buttonStyle(Press()).foregroundStyle(muted).padding(.horizontal, desktop ? 16 : 8)
    }

    private func timerScroll(_ session: Session, viewport: CGSize) -> some View {
        ScrollView {
            #if os(macOS)
                TimerCard(store: store, session: session, viewport: viewport)
                    .frame(maxWidth: .infinity)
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
                VStack(spacing: 0) {
                    timerHeader(session)
                    GeometryReader { viewport in timerScroll(session, viewport: viewport.size) }
                }
            #else
                ScrollStage {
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
            Label(Design.backToPlan, systemImage: "chevron.backward").frame(minHeight: Design.controlTarget)
        }.foregroundStyle(muted)
        let content = LazyVStack(alignment: .leading, spacing: 12) {
                #if os(macOS)
                    back
                #endif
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
                        Label("\(store.timerLabel) without a task", systemImage: "timer")
                            .foregroundStyle(tasks.isEmpty ? Color.white : accent)
                            .frame(maxWidth: .infinity, minHeight: Design.controlTarget)
                            .controlCapsule(tasks.isEmpty ? actionFill : Design.selection(scheme), scheme: scheme, primary: tasks.isEmpty)
                    }
                    durationButton
                }
                Button {
                    store.send("dismissBreak", ["target": prompt]) {
                        choose(.now)
                        editing = Item(day: today)
                    }
                } label: {
                    Label(Design.addTask, systemImage: "plus").font(Design.actionLabel).foregroundStyle(accent)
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
    #endif

    private func openDestination(_ item: Destination) {
        closeCapture()
        #if os(iOS)
            if phone && item != destination { destination = item; return }
        #endif
        if item == .day { choose(.now) } else { destination = item }
    }

    private var addInTimerMenu: Bool {
        #if os(iOS)
            guard phone, let session = store.plan.session else { return false }
            return !session.resting && !session.task.isEmpty
        #else
            return false
        #endif
    }

    private func planActions(solo: Bool, compact: Bool = false) -> some View {
        #if os(iOS)
            let showingTimer = store.plan.session != nil && !capturePresented && !capturing
            let swap: AnyTransition = reduceMotion ? .identity : .offset(y: 12).combined(with: .opacity)
        #else
            let showingTimer = store.plan.session != nil && !capturePresented
            let swap = AnyTransition.opacity
        #endif
        return VStack(spacing: 8) {
            if let session = store.plan.session, showingTimer {
                HStack(spacing: 6) {
                    activeTimer(session, solo: solo, compact: compact)
                        #if os(macOS)
                        .modifier(LiftTimer(lift: lift, expanded: $expanded, current: { session.id == store.plan.session?.id }))
                        #else
                        .playerPart(.surface, full: false)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                            guard store.plan.session?.id == session.id else { return }
                            player.compactID = session.id
                            player.compact = frame
                            openMeasuredPlayer()
                        }
                        .environment(\.liveTimerFace, !expanded && !player.moving)
                        .opacity(player.moving && !reduceMotion ? 0 : 1)
                        .disabled(player.moving)
                        .id(session.id)
                        #endif
                    #if os(macOS)
                        addShortcut
                    #else
                        if !showsDock && !addInTimerMenu { addShortcut }
                    #endif
                }.transition(swap)
                if solo { Spacer(minLength: 0) }
            } else {
                captureActions.transition(swap)
            }
            #if os(iOS)
            if showsDock {
                HStack(spacing: 8) {
                    PlanDock(destination: destination, today: today, inboxCount: inbox.filter { !$0.done }.count,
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

    private var addShortcut: some View {
        let label = captureLabel
        return Button(action: showCapture) {
            Image(systemName: "plus").font(.title3.weight(.medium)).controlSymbol().foregroundStyle(accent)
                #if os(macOS)
                    .frame(width: Design.controlTarget, height: Design.controlTarget)
                    .background(surface, in: RoundedRectangle(cornerRadius: 9))
                #else
                    .frame(width: Design.mobileTarget, height: Design.mobileTarget)
                    .background(surface, in: Circle())
                #endif
        }.buttonStyle(Press(scale: 0.91))
            .accessibilityLabel(label).accessibilityFocused($addFocused).help("\(label) (⌘N)")
            #if os(iOS)
                .keyboardShortcut("n")
            #endif
    }

    private var captureActions: some View {
        let key = captureDay
        return QuickCapture(store: store, drafts: drafts, destination: key, label: captureLabel,
                            focused: $capturing, voiceFocus: $addFocused, details: { editCapture($0, source: key) }, saved: {
            if key == captureDay && (capturePresented || !desktop) { closeCapture() }
        }) {
            if store.plan.session != nil {
                Button(action: closeCapture) {
                    Image(systemName: "xmark").controlSymbol().foregroundStyle(muted)
                        .frame(width: actionSize, height: actionSize)
                }.accessibilityLabel("Back to timer").help("Back to timer")
                    #if os(iOS)
                        .keyboardShortcut(.cancelAction)
                    #endif
            } else if desktop || !capturing {
                Divider().frame(height: 18)
                durationButton
            }
        }.id(key).frame(minWidth: 146)
            .onAppear {
                if capturePresented {
                    capturing = true
                    addFocused = true
                }
            }
            .accessibilityAction(.escape) { closeCapture() }
    }

    private let actionSize = Design.controlTarget

    private func startPomodoro() {
        store.start(nil) {
            if store.plan.session?.task == "" && phase == .active {
                #if os(iOS)
                requestPlayer()
                #else
                expanded = true
                #endif
            }
        }
    }

    private var durationButton: some View {
        Menu {
            Button("Start \(store.timerLabel)", systemImage: "play.fill", action: startPomodoro)
                #if os(iOS)
                .keyboardShortcut("p", modifiers: [.command, .shift])
                #endif
            if store.preferredMinutes != 5 {
                Button("Start 5 minutes") { store.start(nil, minutes: 5) }
            }
            if store.preferredMinutes != 0 {
                Button("Count up", systemImage: "stopwatch") { store.start(nil, minutes: 0) }
            }
            Divider()
            Button("Choose task or duration…", systemImage: "slider.horizontal.3") { store.choosingDuration = true }
        } label: {
            Image(systemName: "timer").font(.title3).controlSymbol()
                .foregroundStyle(muted).frame(width: actionSize, height: actionSize)
                .contentShape(Rectangle())
        }
        #if os(macOS)
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        #else
            .buttonStyle(.plain).menuOrder(.fixed)
        #endif
            .accessibilityLabel(Design.focusDuration).help("Start a timer · \(store.timerLabel)")
    }

    private var searchButton: some View {
        Button { closeCapture(); found = nil; searching = true } label: {
            Image(systemName: "magnifyingglass").font(.title3).controlSymbol()
                .frame(width: actionSize, height: actionSize)
                .foregroundStyle(Design.ink(scheme))
        }.buttonStyle(Press()).accessibilityLabel(Design.searchTasks)
            .help(Design.searchTasks).keyboardShortcut("f")
    }

    private var returnToday: some View {
        Button { choose(.now) } label: {
            if typeSize.isAccessibilitySize {
                Image(systemName: "sun.max").controlSymbol().foregroundStyle(accent)
                    .frame(width: Design.controlTarget, height: Design.controlTarget)
            } else {
                Text("Today").font(Design.actionLabel).foregroundStyle(accent)
                    .padding(.horizontal, 12).frame(minHeight: desktop ? 32 : Design.mobileTarget)
                    .controlCapsule(Design.selection(scheme), scheme: scheme)
                    .frame(minHeight: Design.controlTarget)
            }
        }.buttonStyle(Press()).accessibilityLabel("Today")
    }

    private func shiftDay(_ step: Int) {
        if let date = Calendar.current.date(byAdding: .day, value: step, to: selected) { choose(date) }
    }

    private func swipeDate(_ dx: CGFloat) {
        shiftDay((dx < 0) != (direction == .rightToLeft) ? 1 : -1)
    }

    private func toggleCalendar() {
        #if os(iOS)
            calendarPull.toggleVisibility(reduced: reduceMotion)
        #else
            calendarPull.toggleVisibility()
        #endif
    }

    private var dateButton: some View {
        let hint = calendarPull.visible ? "Hide calendar" : Design.showWeek
        return Button {
            closeCapture()
            toggleCalendar()
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(today ? "Today" : selected.formatted(.dateTime.month().day()))
                        .font(Design.agendaHeading).tracking(-0.7)
                        .lineLimit(1).minimumScaleFactor(0.75).accessibilityAddTraits(.isHeader)
                    Image(systemName: "chevron.down").font(.subheadline.weight(.medium)).controlSymbol()
                        .foregroundStyle(muted)
                        #if os(iOS)
                            .modifier(CalendarChevron(pull: calendarPull))
                        #else
                            .rotationEffect(.degrees(calendarPull.visible ? 180 : 0))
                            .animation(motion, value: calendarPull.visible).accessibilityHidden(true)
                        #endif
                }
                if today {
                    ViewThatFits(in: .horizontal) {
                        Text(selected.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                        Text(selected.formatted(.dateTime.weekday().month().day()))
                    }.font(Design.detailLabel).foregroundStyle(muted)
                } else {
                    let currentYear = Calendar.current.isDate(selected, equalTo: .now, toGranularity: .year)
                    Text(currentYear ? selected.formatted(.dateTime.weekday(.wide))
                                     : selected.formatted(.dateTime.weekday(.wide).year()))
                        .font(Design.detailLabel).foregroundStyle(muted)
                }
            }.frame(minHeight: Design.controlTarget).contentShape(Rectangle())
        }.buttonStyle(Press()).accessibilityHint(hint).help(hint)
            .accessibilityValue(calendarPull.visible ? "Calendar visible" : "Calendar hidden")
            .accessibilityAction(named: Text("Previous day")) { shiftDay(-1) }
            .accessibilityAction(named: Text("Next day")) { shiftDay(1) }
            #if os(iOS)
                .modifier(DateDrag(pull: calendarPull, swipe: swipeDate))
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

    #if os(iOS)
    private func mobileHeading(width: CGFloat) -> some View {
        let pages = Destination.allCases
        let current = pages.firstIndex(of: destination)!
        let sign = direction == .leftToRight ? 1 : -1
        let gutter = desktop ? Design.desktopGutter : Design.mobileGutter
        let available = min(Design.desktopWidth, width - 2 * gutter) - (showSyncRecovery ? 3 : 2) * actionSize
        return HStack(spacing: 0) {
            if typeSize.isAccessibilitySize {
                // Let larger page titles and dates scroll. Only the action
                // buttons stay pinned above the list and keyboard.
                if destination == .day && today && store.plan.goal > 0 {
                    FocusGoal(goal: store.plan.goal, log: store.dayLog(selected), offset: store.plan.offset)
                }
                if destination == .day && !today { returnToday }
                Spacer(minLength: 0)
            } else {
                ZStack {
                    ForEach(pages, id: \.self) { page in
                        let active = page == destination
                        let position = (pages.firstIndex(of: page)! - current) * sign
                        mobileTitle(page, available: available)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .disabled(!active).allowsHitTesting(active).accessibilityHidden(!active)
                            .environment(\.layoutDirection, direction)
                            .modifier(TabHeading(drag: tabDrag, position: position, width: width,
                                                 animated: showsDock && !reduceMotion))
                            .environment(\.layoutDirection, .leftToRight)
                    }
                }
            }
            headingActions.fixedSize()
        }
        .frame(maxWidth: Design.desktopWidth)
        .padding(.horizontal, gutter)
        .padding(.top, heightClass == .compact || typeSize.isAccessibilitySize ? 0 : 14)
        .padding(.bottom, heightClass == .compact || typeSize.isAccessibilitySize ? 4 : 12)
    }

    private func mobileTitle(_ page: Destination, available: CGFloat) -> some View {
        let stacked = (typeSize.isAccessibilitySize || available < (typeSize >= .xLarge ? 265 : 215))
            && heightClass != .compact
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                             : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            if page == .day {
                dateButton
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
            if !typeSize.isAccessibilitySize && page == .day && today && store.plan.goal > 0 {
                FocusGoal(goal: store.plan.goal, log: store.dayLog(selected), offset: store.plan.offset)
            }
            if !typeSize.isAccessibilitySize && ((page == .day && !today) || (page != .day && !showsDock)) { returnToday }
        }
    }
    #else
    private func heading(_ destination: Destination, narrow: Bool, log: DayLog) -> some View {
        let isDay = destination == .day
        let crowded = !today || !isDay || (showSyncRecovery && store.plan.goal > 0)
        let stacked = typeSize.isAccessibilitySize || (crowded && narrow && showSyncRecovery)
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                             : AnyLayout(HStackLayout(spacing: desktop ? 12 : 5))
        return layout {
            if isDay { dateButton }
            else {
                Text(destination.rawValue)
                    .font(Design.agendaHeading).tracking(-0.7)
                    .accessibilityAddTraits(.isHeader)
            }
            if !stacked { Spacer(minLength: 0) }
            HStack(spacing: 0) {
                if isDay && today && store.plan.goal > 0 {
                    FocusGoal(goal: store.plan.goal, log: log, offset: store.plan.offset)
                }
                if isDay && !today { returnToday }
                headingActions
            }
        }
    }
    #endif

    private var showSyncRecovery: Bool {
        store.plan.syncNeedsAttention || (store.plan.status == "Sending" && prolongedSending)
    }

    private var headingActions: some View {
        HStack(spacing: 0) {
            #if os(iOS)
                if showSyncRecovery { syncRecovery(compact: false) }
            #endif
            searchButton
            #if os(macOS)
                if showSyncRecovery { syncRecovery(compact: false) }
            #endif
            Menu {
                #if os(iOS)
                if !showsDock {
                    ForEach(Destination.allCases, id: \.self) { item in
                        if destination != item || (item == .day && !today) {
                            Button(item.rawValue, systemImage: item.symbol) {
                                closeCapture()
                                if item == .day { choose(.now) } else { destination = item }
                            }
                        }
                    }
                    Divider()
                }
                #endif
                Button("Suggestions", systemImage: "lightbulb") { suggestions = true }
                Button("Settings", systemImage: "slider.horizontal.3") {
                    capturing = false
                    settings = true
                }
                #if os(iOS)
                    .keyboardShortcut(",")
                #endif
            } label: {
                Image(systemName: "ellipsis").font(.title3).controlSymbol()
                    .frame(width: actionSize, height: actionSize)
                    .foregroundStyle(Design.ink(scheme)).contentShape(Rectangle())
            }
            #if os(macOS)
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            #else
                .buttonStyle(.plain).menuOrder(.fixed)
            #endif
                .accessibilityLabel("More options").help("More options")
        }
    }

    private func syncRecovery(compact: Bool) -> some View {
        let status = store.plan.syncLabel
        let symbol: String
        switch store.plan.status {
        case "Check token": symbol = "key"
        case "Offline": symbol = "icloud.slash"
        case "Sending": symbol = "arrow.triangle.2.circlepath"
        default: symbol = "exclamationmark.circle"
        }
        return Button {
            capturing = false
            showSyncFirst = true
            settings = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).controlSymbol()
                #if os(macOS)
                    if !compact { Text(status).font(Design.detailLabel) }
                #endif
            }.foregroundStyle(Design.pauseSignal(scheme))
                .frame(minWidth: actionSize, minHeight: actionSize).contentShape(Rectangle())
        }.buttonStyle(Press()).accessibilityLabel("Sync: \(status)").accessibilityHint("Open sync settings")
            .help("Sync: \(status). Open sync settings")
    }

    private func calendar(_ repeats: Set<String>) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                 : AnyLayout(HStackLayout())
        return VStack(spacing: 0) {
            layout {
                Text(selected.formatted(.dateTime.month(.wide).year())).font(Design.sectionHeading)
                if !typeSize.isAccessibilitySize { Spacer() }
                Button { calendarPull.toggle(reduced: reduceMotion) } label: {
                    Text(calendarPull.expanded ? Design.showWeek : Design.showMonth).font(Design.actionLabel)
                        .frame(minHeight: Design.controlTarget)
                }.foregroundStyle(accent)
                    #if os(iOS)
                        .keyboardShortcut("m", modifiers: [.command, .shift])
                    #endif
                Button(action: toggleCalendar) {
                    Image(systemName: "xmark").controlSymbol().foregroundStyle(muted)
                        .frame(width: Design.controlTarget, height: Design.controlTarget)
                }.accessibilityLabel("Hide calendar").help("Hide calendar")
            }.buttonStyle(Press())
                #if os(iOS)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { calendarPull.heading = $0 }
                #endif
            WeekStrip(date: selected, tasks: store.plan.tasks, repeats: repeats, pull: calendarPull, choose: choose)
                #if FOCUS_SMOKE_TEST
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { ClockRenderProbe.calendarHeight = $0 }
                    .onDisappear { ClockRenderProbe.calendarHeight = nil }
                #endif
        }
    }

    private func pageData(_ destination: Destination) -> (AgendaSections, Set<String>, DayLog) {
        if destination == .upcoming { return (store.upcoming(), [], DayLog()) }
        let key = day
        let repeats = destination == .day ? store.occurrences(on: key) : Store.Occurrences()
        let log = destination == .day ? store.dayLog(selected) : DayLog()
        let suggested = destination == .day && today && store.plan.session == nil ? store.suggestFocus()?.task : nil
        let sections = AgendaSections(store.plan, destination: destination, day: key, today: Date.now.day,
                                      previews: repeats.ids, history: log.completed, suggested: suggested)
        return (sections, repeats.busy, log)
    }

    @ViewBuilder private var planContent: some View {
        #if os(macOS)
            let (sections, busy, log) = pageData(destination)
            // On a clear Today, split the available space above and below
            // the same timer strip. Keep it pinned when there are rows to browse.
            let solo = destination == .day && today && store.plan.session != nil && !capturePresented
                && !calendarPull.visible && sections.open.isEmpty && sections.overdue.isEmpty
                && sections.completed.isEmpty && !typeSize.isAccessibilitySize
            GeometryReader { window in
                let layout = DesktopLayout(width: window.size.width)
                let short = window.size.height < 600
                HStack(spacing: 0) {
                    PlanSidebar(width: layout.sidebar, short: short, destination: destination,
                                today: today, inboxCount: inbox.filter { !$0.done }.count, open: openDestination)
                    VStack(spacing: 0) {
                        GeometryReader { available in
                            agendaContent(destination, sections, busy: busy, log: log,
                                          width: available.size.width, height: available.size.height,
                                          narrow: layout.content < 520, gutter: layout.gutter, short: short)
                        }.frame(minHeight: solo ? 102 : nil)
                        UpdateNotice().frame(maxWidth: layout.content)
                        if let notice = store.notice { feedback(notice, paneWidth: layout.content) }
                        planActions(solo: solo, compact: layout.content < 520)
                            .frame(maxWidth: layout.content).padding(.vertical, short ? 8 : 16)
                    }
                }
            }.tint(accent).foregroundStyle(Design.ink(scheme))
                .animation(reduceMotion ? nil : timerMotion, value: solo)
        #else
            GeometryReader { available in
                ScrollStage {
                    mobileHeading(width: available.size.width)
                } footer: {
                    VStack(spacing: 0) {
                        if let notice = store.notice { feedback(notice) }
                        planActions(solo: false).frame(maxWidth: Design.desktopWidth)
                            .environment(tabDrag)
                            .padding(.horizontal, desktop ? Design.desktopGutter : Design.mobileGutter)
                            .padding(.vertical, 8)
                    }
                } pages: { visible in
                    if phone {
                        tabPages(size: visible)
                    } else {
                        mobilePage(destination, size: visible)
                    }
                }
            }.tint(accent).foregroundStyle(Design.ink(scheme))
        #endif
    }

    #if os(iOS)
        private func mobileCalendar(_ busy: Set<String>) -> some View {
            // Keep the scroll recognizer installed while a pull mounts or
            // unmounts the grid. Only the clip and week window track motion.
            VStack(spacing: 0) {
                if calendarPull.mounted {
                    calendar(busy).modifier(CalendarWindow(pull: calendarPull))
                }
            }.frame(maxWidth: .infinity)
                .background {
                    CalendarPan(pull: capturing ? nil : calendarPull, reduced: reduceMotion) { dx in
                        let step = (dx < 0) != (direction == .rightToLeft) ? 1 : -1
                        if let next = WeekStrip.shifted(selected, step: step, expanded: calendarPull.expanded) {
                            choose(next)
                        }
                    }
                }
                .onChange(of: capturing || expanded || settings || phase != .active || destination != .day) { _, inactive in
                    if inactive { calendarPull.cancel(reduced: true) }
                }
                .onChange(of: reduceMotion) { _, reduced in if reduced { calendarPull.cancel(reduced: true) } }
                .onDisappear { calendarPull.cancel(reduced: true) }
        }

        private func mobilePage(_ page: Destination, size: CGSize) -> some View {
            let (sections, busy, log) = pageData(page)
            return agendaContent(page, sections, busy: busy, log: log,
                                 width: nil, height: size.height, narrow: size.width < 375)
        }

        private func tabPages(size: CGSize) -> some View {
            let pages = Destination.allCases
            let current = pages.firstIndex(of: destination)!
            let sign = direction == .leftToRight ? 1 : -1
            let enabled = showsDock && !capturePresented && !expanded && !settings && phase == .active
            // Stable page identities retain vertical scroll and the selected
            // progress week. Only the foreground page participates in input.
            return ZStack {
                ForEach(pages, id: \.self) { page in
                    let active = page == destination
                    let position = (pages.firstIndex(of: page)! - current) * sign
                    mobilePage(page, size: size)
                        .frame(width: size.width).frame(maxHeight: .infinity)
                        .environment(\.tabPan, enabled && active ? swipeTab : nil)
                        .disabled(!active).allowsHitTesting(active).accessibilityHidden(!active)
                        .environment(\.layoutDirection, direction)
                        .modifier(TabOffset(drag: tabDrag, position: position, width: size.width,
                                            animated: showsDock && !reduceMotion))
                        // Drag translation is in physical window coordinates.
                        .environment(\.layoutDirection, .leftToRight)
                }
            }.clipped()
                .onChange(of: enabled) { _, _ in tabDrag.distance = 0 }
                .onChange(of: destination) { _, _ in tabDrag.distance = 0 }
                .onDisappear { tabDrag.distance = 0 }
        }

        private func swipeTab(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view, view.bounds.width > 0 else { return }
            let pages = Destination.allCases
            let index = pages.firstIndex(of: destination)!
            let width = view.bounds.width
            let dx = gesture.translation(in: view.window).x
            let next = index + ((dx < 0) == (direction == .leftToRight) ? 1 : -1)
            switch gesture.state {
            case .began, .changed:
                if !reduceMotion {
                    if tabDrag.width != width { tabDrag.width = width }
                    tabDrag.distance = pages.indices.contains(next) ? min(width, max(-width, dx)) : 0
                }
            case .ended:
                let projected = dx + gesture.velocity(in: view.window).x * 0.16
                if pages.indices.contains(next), abs(dx) > 20, dx * projected > 0, abs(projected) > width * 0.3 {
                    tabDrag.distance = 0
                    destination = pages[next]
                    return
                }
                fallthrough
            default:
                withAnimation(motion) { tabDrag.distance = 0 }
            }
        }
    #endif

    private func completedFolded(_ page: Destination, _ sections: AgendaSections) -> Binding<Bool> {
        #if os(iOS)
            if phone && page == .inbox { return $inboxFolded }
            if phone && page == .day && sections.finished && store.plan.session == nil {
                let date = day
                return Binding(get: { collapsedFinishedDay == date },
                               set: { collapsedFinishedDay = $0 ? date : nil })
            }
        #endif
        return $folded
    }

    private func agendaContent(_ page: Destination, _ sections: AgendaSections, busy: Set<String>, log: DayLog,
                               width: CGFloat?, height: CGFloat, narrow: Bool = false,
                               gutter: CGFloat = Design.desktopGutter, short: Bool = false) -> some View {
        let key = day
        #if os(macOS)
            let spacing: CGFloat = short ? 10 : 18
            let maxWidth = Design.workspaceWidth
            let pin = height > 310 && !typeSize.isAccessibilitySize
            let header = heading(page, narrow: narrow, log: log).padding(.top, short ? 12 : 22)
        #else
            let spacing: CGFloat = 0
            let maxWidth = Design.desktopWidth
        #endif
        return ScrollViewReader { proxy in
            VStack(spacing: 0) {
                #if os(macOS)
                    if pin {
                        header.frame(maxWidth: maxWidth).padding(.horizontal, gutter)
                    }
                #endif
                ScrollView {
                    VStack(alignment: .leading, spacing: spacing) {
                        #if os(macOS)
                            if !pin { header }
                            if page == .day && calendarPull.visible {
                                calendar(busy)
                                    .transition(reduceMotion ? .identity : .offset(y: -8).combined(with: .opacity))
                            }
                        #else
                            if typeSize.isAccessibilitySize {
                                mobileTitle(page, available: maxWidth).padding(.bottom, 8)
                            }
                            if page == .day { mobileCalendar(busy) }
                        #endif
                        if page == .progress {
                            WeekProgress(store: store, open: choose)
                        } else {
                            taskList(page, sections, log: log, height: height, compact: short || narrow || height < 350)
                                #if os(iOS)
                                .keyframeAnimator(initialValue: CGFloat.zero, trigger: page == .day ? key : "") { content, offset in
                                    content.offset(x: reduceMotion ? 0 : offset)
                                } keyframes: { _ in
                                    MoveKeyframe(dayShift)
                                    CubicKeyframe(CGFloat.zero, duration: Double(Design.arrivalMs) / 1000)
                                }
                                #endif
                        }
                    }.padding(.horizontal, desktop ? gutter : Design.mobileGutter)
                        #if os(macOS)
                        .padding(.top, pin ? (short ? 10 : 16) : 0)
                        #else
                            .padding(.top, 6)
                        #endif
                        .padding(.bottom, 12)
                        .frame(maxWidth: maxWidth + 2 * gutter)
                        .frame(width: width)
                        .frame(maxWidth: .infinity, alignment: width == nil ? .center : .leading)
                        .id("top")
                        #if os(macOS)
                            .animation(motion, value: calendarPull.visible)
                        #else
                            .background {
                                if phone && page != .day {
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
                }
                .focusable(page == destination)
                #if os(iOS)
                    .focused($focusedPage, equals: page)
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: calendarPull.mounted) { _, mounted in
                        if mounted && page == .day { proxy.scrollTo("top", anchor: .top) }
                    }
                    .onChange(of: sections.finished && store.plan.session == nil) { _, finished in
                        if phone && page == .day {
                            if finished { proxy.scrollTo("top", anchor: .top) }
                            else { collapsedFinishedDay = nil }
                        }
                    }
                #else
                    .focused($navigating)
                #endif
                .focusEffectDisabled()
                .onAppear { if desktop && !expanded { navigating = true } }
                .onChange(of: expanded) { _, open in
                    if desktop && !open { navigating = true }
                }
                .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .return, .space]) { key in
                    guard page == destination else { return .ignored }
                    let visible = sections.visible(completedExpanded: !completedFolded(page, sections).wrappedValue)
                    return navigate(key, choices: visible, previews: sections.previews)
                }
                .onKeyPress(keys: ["z"], phases: .down) { key in
                    guard page == destination, key.modifiers == .control || key.modifiers == .command,
                          !capturing, !settings, editing == nil, !searching, !suggestions,
                          !store.choosingDuration, store.timerSheet == nil,
                          let notice = store.notice, notice.undo != nil else { return .ignored }
                    store.undoNotice(notice) { destination = .inbox }
                    return .handled
                }
                .onChange(of: highlighted) { _, id in
                    if page == destination, let id { proxy.scrollTo(id, anchor: .center) }
                }
                .onChange(of: day) { _, _ in
                    #if os(iOS)
                        if phone && page != .day { return }
                    #endif
                    proxy.scrollTo("top", anchor: .top)
                }
                .onChange(of: destination) { _, _ in
                    guard page == destination else { return }
                    closeCapture()
                    highlighted = nil
                    suggestedAnytime = nil
                    #if os(iOS)
                        if focusedPage != nil { focusedPage = page }
                        if phone { return }
                    #endif
                    folded = true
                    if found == nil { proxy.scrollTo("top", anchor: .top) }
                }
                .onChange(of: found, initial: true) { _, task in
                    guard page == destination, let task else { return }
                    proxy.scrollTo(task.id, anchor: .center)
                }
            }
        }
    }

    private func activeTimer(_ session: Session, solo: Bool, compact: Bool) -> some View {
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
            let card = TimerCard(store: store, session: session, solo: solo, stackedControls: compact,
                                 expand: { expanded = true }, edit: edit)
        #endif
        return card
        .background {
            RoundedRectangle(cornerRadius: Design.cardRadius)
                .fill(session.style.field(scheme))
                .animation(reduceMotion ? nil : Design.phaseMotion, value: session.style.phase)
        }
        .overlay {
            if let active, found?.id == active.id {
                RoundedRectangle(cornerRadius: Design.cardRadius).strokeBorder(.tint, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
    }

    private func navigate(_ key: KeyPress, choices: [AgendaChoice], previews: Set<String>) -> KeyPress.Result {
        guard !capturing, !settings, editing == nil, !searching, !suggestions, !store.choosingDuration else { return .ignored }
        if destination == .day && (key.key == .leftArrow || key.key == .rightArrow) {
            shiftDay(key.key == .leftArrow ? -1 : 1)
            return .handled
        }
        if key.key == .space && highlighted == nil, let session = store.plan.session {
            #if os(iOS)
            guard player.acceptsControls, !expanded else { return .ignored }
            store.togglePause(session)
            #else
            store.send(session.pause == nil ? "pause" : "resume", ["target": session.id])
            #endif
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
                Image(systemName: "chevron.forward").font(.caption.weight(.medium)).frame(width: 14)
                    .rotationEffect(.degrees(expanded ? (direction == .rightToLeft ? -90 : 90) : 0))
                Text(label).font(Design.sectionHeading).foregroundStyle(Design.ink(scheme))
                Text("\(count)").font(Design.detailLabel).monospacedDigit()
                Spacer()
            }.foregroundStyle(muted).frame(minHeight: Design.controlTarget).contentShape(Rectangle())
        }.buttonStyle(Press()).accessibilityLabel(label).accessibilityValue("\(count), \(expanded ? "Expanded" : "Collapsed")")
    }

    private func taskList(_ destination: Destination, _ sections: AgendaSections,
                          log: DayLog, height: CGFloat, compact: Bool) -> some View {
        let folded = completedFolded(destination, sections)
        let times = Dictionary(uniqueKeysWithValues: log.entries.map { ($0.task, $0) })
        let noSession = store.plan.session == nil
        let empty = sections.open.isEmpty && sections.overdue.isEmpty && noSession
        return VStack(alignment: .leading, spacing: 4) {
            if destination == .upcoming {
                UpcomingList(days: sections.upcoming, height: height, highlighted: navigating ? highlighted : nil,
                             open: choose, edit: editTask)
            } else {
                if empty && destination == .day && (phone || folded.wrappedValue || sections.completed.isEmpty) {
                    let sceneHeight = calendarPull.visible || (phone && sections.finished) ? 0 : max(0, height - 200)
                    OpenDay(completed: sections.completed.count, focused: log.total, timerLabel: store.timerLabel,
                            today: today, start: startPomodoro)
                        .frame(minHeight: sceneHeight)
                }
                if empty && destination == .inbox && sections.completed.isEmpty {
                    Label(Design.emptyInbox, systemImage: "tray").font(Design.sectionHeading)
                    Text(Design.inboxHint).foregroundStyle(muted)
                }
                if let featured = sections.featured {
                    rows(destination, [featured], compact: compact, featured: true, times: times, log: log)
                }
                if !sections.overdue.isEmpty {
                    Text("\(Design.overdue) · \(sections.overdue.count)")
                        .font(Design.sectionHeading).foregroundStyle(Design.danger(scheme))
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, sections.featured == nil ? 4 : 12).padding(.bottom, 4)
                    rows(destination, sections.overdue, compact: compact, overdue: true, times: times, log: log)
                }
                if destination == .day, let groups = sections.splitRemaining {
                    dayGroup("Schedule", groups.scheduled, compact: compact, previews: sections.previews, times: times, log: log)
                    dayGroup("Anytime", groups.anytime, compact: compact, previews: sections.previews, times: times, log: log)
                } else if !sections.remaining.isEmpty {
                    rows(destination, sections.remaining, compact: compact, previews: sections.previews, times: times, log: log)
                        .padding(.top, sections.featured != nil || !sections.overdue.isEmpty ? 10 : 0)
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
                .modifier(AgendaMoves(sections: sections, completed: !folded.wrappedValue,
                                      enabled: destination == self.destination && !expanded && !reduceMotion))
            #endif
    }

    @ViewBuilder private func dayGroup(_ title: String, _ tasks: [Item], compact: Bool, previews: Set<String>,
                                       times: [String: DayLog.Entry], log: DayLog) -> some View {
        Text(title).font(Design.sectionHeading).foregroundStyle(muted).accessibilityAddTraits(.isHeader)
            .padding(.top, 12).padding(.bottom, 4)
        rows(.day, tasks, compact: compact, previews: previews, times: times, log: log)
    }

    private func rows(_ destination: Destination, _ tasks: [Item], compact: Bool, featured: Bool = false,
                      overdue: Bool = false, previews: Set<String> = [],
                      times: [String: DayLog.Entry], log: DayLog) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(tasks, id: \.agendaRowID) { task in
                let preview = previews.contains(task.id)
                let minutes = featured ? store.startLength(task) : nil
                TaskRow(
                    task: task, preview: preview, overdue: overdue,
                    schedule: destination == .inbox ? (today ? "Today" : title) : nil,
                    switching: store.plan.session != nil, suggested: task.id == suggestedAnytime,
                    focusMinutes: minutes, compact: compact, first: task.id == tasks.first?.id, last: task.id == tasks.last?.id,
                    breakMinutes: intervalBreak(task, minutes: minutes),
                    worked: times[task.id].map { WorkedTime(entry: $0, log: log, offset: store.plan.offset) },
                    edit: {
                        if preview, let date = Date.localDay.date(from: task.day) { choose(date) }
                        else { editTask(task) }
                    }, act: { op in
                        switch op {
                        case "start": startFocus(task)
                        case "five": startFocus(task, minutes: 5)
                        case "countUp": startFocus(task, minutes: 0)
                        case "schedule": schedule(task)
                        case "moveToday": store.act("moveToday", task)
                        default: toggle(task)
                        }
                    }
                )
                #if os(iOS)
                .modifier(RowMove(id: preview ? "preview:\(day):\(task.id)" : task.id))
                #endif
                .overlay {
                    if (navigating && highlighted == task.agendaRowID) || (found?.id == task.id && !preview) {
                        RoundedRectangle(cornerRadius: Design.cardRadius).strokeBorder(.tint, lineWidth: 2)
                            .allowsHitTesting(false)
                    }
                }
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
    var finished: Bool { open.isEmpty && overdue.isEmpty && !completed.isEmpty }

    // Remaining tasks are already ordered timed-first, including previews.
    // Split after promotion so the keyboard and screen keep the same order.
    var splitRemaining: (scheduled: [Item], anytime: [Item])? {
        let tasks = remaining
        guard let split = tasks.firstIndex(where: { $0.minute == nil }), split > 0 else { return nil }
        return (Array(tasks[..<split]), Array(tasks[split...]))
    }
}
