"""Only on a fresh, disposable hosted runner, BEFORE the diagnostic build."""
import os
from pathlib import Path
import sys

if not (sys.platform == "darwin" and os.getenv("GITHUB_ACTIONS") == "true"
        and os.getenv("RUNNER_ENVIRONMENT") == "github-hosted"
        and any(Path.cwd().is_relative_to(Path(os.environ[key]).resolve())
                for key in ("GITHUB_WORKSPACE", "RUNNER_TEMP"))):
    sys.exit("Refusing to instrument outside a disposable hosted macOS checkout")

base = Path("clients/apple")
files = {}

def change(file, old, new):
    path = base / file
    text = files.get(path, path.read_text())
    if text.count(old) != 1:
        sys.exit(f"Ambiguous or missing diagnostic anchor in {path}: {old!r}")
    files[path] = text.replace(old, new)

# Separate preferences and saved window state. Never open the normal plan,
# register a notification request, or start Sparkle from the diagnostic build.
change("project.yml", "PRODUCT_BUNDLE_IDENTIFIER: app.focuscore.planner\n",
       "PRODUCT_BUNDLE_IDENTIFIER: app.focuscore.camberstates.c144\n")
change("App/Store.swift", "#if FOCUS_SMOKE_TEST\n                let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment[\"TEST_PLAN\"]!)",
       "#if os(macOS)\n                let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment[\"C144_DIR\"]!).appendingPathComponent(\"plan\")")
change("App/Store.swift", "            let center = UNUserNotificationCenter.current()",
       '            if ProcessInfo.processInfo.environment["C144_DIR"] != nil { return }\n            let center = UNUserNotificationCenter.current()')
change("App/Store.swift", "@MainActor func refreshReminders() {",
       '@MainActor func refreshReminders() {\n        if ProcessInfo.processInfo.environment["C144_DIR"] != nil { return }')
change("App/MacUpdates.swift", "            let updater = controller.updater",
       '            if ProcessInfo.processInfo.environment["C144_DIR"] != nil { return }\n            let updater = controller.updater')
change("App/Planner.swift", "        let initial = Store()", r'''        #if os(macOS)
        guard ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted",
              ProcessInfo.processInfo.environment["C144_DIR"] != nil else { fatalError("Disposable runner only") }
        #endif
        let initial = Store()
        #if os(macOS)
        C144StateProbe.shared.install(initial)
        #endif''')

# A separate observer leaves AppDelegate, status item creation, menu presentation,
# timer rendering, and activation policy entirely up to the build under test.
anchor = "    import QuartzCore\n"
change("App/Planner.swift", anchor, anchor + r'''
    @MainActor
    private final class C144StateProbe: NSObject {
        static let shared = C144StateProbe()
        private weak var probeStore: Store?
        private let output = URL(fileURLWithPath: ProcessInfo.processInfo.environment["C144_DIR"]!)
        private let mode = ProcessInfo.processInfo.environment["C144_MODE"]!
        private var started = false
        private var didPause = false
        private var changedWindow = false
        private var previous: String?
        private var lastFrame: NSRect?
        private var polls = 0

        func install(_ store: Store) {
            guard probeStore == nil else { return }
            probeStore = store
            for name in [NSMenu.didBeginTrackingNotification, NSMenu.didEndTrackingNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(recordTracking(_:)),
                                                       name: name, object: nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.prepareProbe() }
        }

        private var plans: [NSWindow] {
            NSApp.windows.filter {
                ($0.isVisible || $0.isMiniaturized) && $0.level == .normal &&
                $0.frame.width >= 550 && $0.frame.height >= 460
            }
        }

        private var windowState: String {
            let windows = plans
            if windows.isEmpty { return "closed" }
            if windows.count > 1 { return "multiple" }
            return windows[0].isMiniaturized ? "minimized" : "visible"
        }

        private func record(_ state: String) {
            guard let store = probeStore else { return }
            let session = store.plan.session
            let phase = session == nil ? "idle" : (session?.pause == nil ? "running" : "paused")
            let label = session == nil ? "-" : store.menuClock.label
            let snapshot = "\(state) \(windowState) \(phase) \(label)"
            try? snapshot.write(to: output.appendingPathComponent("tracking"), atomically: true, encoding: .utf8)
            print("Camber \(snapshot) active=\(NSApp.isActive) policy=\(NSApp.activationPolicy().rawValue)")
            fflush(stdout)
        }

        @objc private func recordTracking(_ notification: Notification) {
            let state = notification.name == NSMenu.didBeginTrackingNotification ? "open" : "closed"
            record(state)
            if state == "closed" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    let file = self.output.appendingPathComponent("tracking")
                    if (try? String(contentsOf: file, encoding: .utf8))?.hasPrefix("closed ") == true {
                        self.record("closed")
                    }
                }
            }
        }

        private func prepareProbe() {
            polls += 1
            guard polls <= 25 else { return }
            var ready = false
            defer {
                if !ready {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.prepareProbe() }
                }
            }
            guard let store = probeStore, store.plan.serial > 0 else { return }
            let timed = mode == "running" || mode == "paused"
            if (mode == "minimized" || mode == "closed") && !changedWindow {
                guard plans.count == 1, windowState == "visible" else { return }
                let plan = plans[0]
                changedWindow = true
                print("Camber requested \(mode), original plan=\(plan.frame)")
                if mode == "minimized" { plan.miniaturize(nil) }
                else { plan.performClose(nil) }
                return
            }
            let expected = changedWindow ? mode : "visible"
            guard windowState == expected else { return }
            if timed && !started {
                started = true
                store.start(nil)
                return
            }
            if timed {
                guard let session = store.plan.session, !session.preparing else { return }
                if mode == "paused" && !didPause {
                    didPause = true
                    store.togglePause(session)
                    return
                }
                guard (session.pause != nil) == (mode == "paused") else { return }
            } else if store.plan.session != nil { return }
            let height = CGDisplayBounds(CGMainDisplayID()).height
            let buttons = NSApp.windows.filter {
                $0.level.rawValue >= NSWindow.Level.mainMenu.rawValue &&
                $0.frame.width >= 12 && $0.frame.width < 300 &&
                $0.frame.height >= 16 && $0.frame.height <= 50 &&
                $0.frame.midY < height && height - $0.frame.midY < NSStatusBar.system.thickness + 2
            }
            let label = timed ? store.menuClock.label : "idle"
            print("Camber status=\(buttons.map(\.frame)) plan=\(windowState) clock=\(label)")
            fflush(stdout)
            guard buttons.count == 1 else { return }
            let frame = buttons[0].frame
            defer { lastFrame = frame; previous = label }
            guard lastFrame == frame, !timed || (frame.width > 65 && (mode == "running" ? label != previous : label == previous)) else { return }
            let planID = changedWindow ? 0 : plans[0].windowNumber
            let row = "\(frame.midX) \(height - frame.midY) \(frame.width) \(planID)"
            record("ready")
            try? row.write(to: output.appendingPathComponent("buttons"), atomically: true, encoding: .utf8)
            ready = true
        }
    }
''')
for path, text in files.items():
    path.write_text(text)
print("Disposable Camber menu diagnostic instrumented; do not publish this build.")
