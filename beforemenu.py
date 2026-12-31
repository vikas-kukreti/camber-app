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
       "PRODUCT_BUNDLE_IDENTIFIER: app.focuscore.cambercompare.c144\n")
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
        AppDelegate.probeStore = initial
        #endif''')

anchor = "    private final class AppDelegate: NSObject, NSApplicationDelegate {"
change("App/Planner.swift", anchor, anchor + r'''
        static weak var probeStore: Store?
        private let output = URL(fileURLWithPath: ProcessInfo.processInfo.environment["C144_DIR"]!)
        private var direct: NSStatusItem?
        private var manual: NSStatusItem?
        private let directMenu = NSMenu(title: "Attached")
        private let popupMenu = NSMenu(title: "Manual")
        private var lastFrames: [NSRect] = []
        private var polls = 0

        func applicationDidFinishLaunching(_ notification: Notification) {
            for menu in [directMenu, popupMenu] {
                for title in ["First command", "Second command"] {
                    menu.addItem(withTitle: title, action: #selector(unused(_:)), keyEquivalent: "").target = self
                }
            }
            direct = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            direct?.button?.title = "NS"
            direct?.menu = directMenu
            manual = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            manual?.button?.title = "Pop"
            manual?.button?.target = self
            manual?.button?.action = #selector(presentPopup(_:))
            for name in [NSMenu.didBeginTrackingNotification, NSMenu.didEndTrackingNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(recordTracking(_:)),
                                                       name: name, object: nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.prepareProbe() }
        }

        @objc private func unused(_ sender: NSMenuItem) {
            print("INCONCLUSIVE: comparison command invoked unexpectedly")
            fflush(stdout)
        }

        @objc private func presentPopup(_ sender: NSStatusBarButton) {
            let origin = NSPoint(x: sender.bounds.minX,
                                 y: sender.isFlipped ? sender.bounds.maxY : sender.bounds.minY)
            print("Camber manual popUp entered; active=\(NSApp.isActive)")
            fflush(stdout)
            let chosen = popupMenu.popUp(positioning: nil, at: origin, in: sender)
            print("Camber manual popUp returned; chosen=\(chosen) active=\(NSApp.isActive)")
            fflush(stdout)
        }

        @objc private func recordTracking(_ notification: Notification) {
            let state = notification.name == NSMenu.didBeginTrackingNotification ? "open" : "closed"
            let menu = notification.object as? NSMenu
            let root = menu === directMenu ? "attached" : (menu === popupMenu ? "manual" : "other")
            try? state.write(to: output.appendingPathComponent("tracking"), atomically: true, encoding: .utf8)
            print("Camber tracking=\(state) root=\(root) active=\(NSApp.isActive) regular=\(NSApp.activationPolicy() == .regular)")
            fflush(stdout)
        }

        private func prepareProbe() {
            polls += 1
            guard polls <= 30 else { return }
            var ready = false
            defer {
                if !ready {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.prepareProbe() }
                }
            }
            guard let store = Self.probeStore, store.plan.serial > 0, store.plan.session == nil,
                  NSApp.activationPolicy() == .regular,
                  let attached = direct?.button?.window, let popup = manual?.button?.window else { return }
            let height = CGDisplayBounds(CGMainDisplayID()).height
            let buttons = NSApp.windows.filter {
                $0 !== attached && $0 !== popup &&
                $0.level.rawValue >= NSWindow.Level.mainMenu.rawValue &&
                $0.frame.width >= 12 && $0.frame.width < 300 &&
                $0.frame.height >= 16 && $0.frame.height <= 50 &&
                $0.frame.midY < height && height - $0.frame.midY < NSStatusBar.system.thickness + 2
            }
            let plans = NSApp.windows.filter {
                $0.isVisible && $0.level == .normal && $0.frame.width >= 550 && $0.frame.height >= 460
            }
            print("Camber regular policy idle, SwiftUI=\(buttons.map(\.frame)) attached=\(attached.frame) manual=\(popup.frame) plan=\(plans.map(\.frame))")
            fflush(stdout)
            guard buttons.count == 1, plans.count == 1 else { return }
            let frames = [buttons[0].frame, attached.frame, popup.frame]
            defer { lastFrames = frames }
            guard lastFrames == frames else { return }
            let row = frames.map { "\($0.midX) \(height - $0.midY) \($0.width)" }
                .joined(separator: " ") + " \(plans[0].windowNumber)"
            try? row.write(to: output.appendingPathComponent("buttons"), atomically: true, encoding: .utf8)
            ready = true
        }
''')
for path, text in files.items():
    path.write_text(text)
print("Disposable Camber menu diagnostic instrumented; do not publish this build.")
