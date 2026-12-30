import SwiftUI

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

// Keep the original player mounted, including its draft, responder and
// expansion state. Only this presentation owns the display sleep exception.
@MainActor
final class ImmersiveMode: NSObject {
    private var root: String?
    var isPresented: Bool { root != nil }

    func reconcile(_ session: Session?) {
        // Automatic breaks and interval continuations share the same root.
        if isPresented && session?.rootID != root { dismiss() }
    }

    func present(_ store: Store, session: Session) {
        guard !isPresented, store.current(session) else { return }
        let timer = ImmersiveTimer(store: store, root: session.rootID) { [weak self] in self?.dismiss() }
        #if os(macOS)
            guard NSApp.isActive, let plan = NSApp.keyWindow, let screen = plan.screen else { return }
            // AppKit's view-level fullscreen leaves the original window, its
            // Space and its fullscreen/zoom state untouched. Supplying explicit
            // presentation options avoids capturing other displays.
            let view = NSHostingView(rootView: timer.environmentObject(store.menuClock))
            view.sizingOptions = []
            let options: NSApplication.PresentationOptions = [.hideDock, .hideMenuBar]
            guard view.enterFullScreenMode(screen, withOptions: [
                .fullScreenModeAllScreens: false,
                .fullScreenModeApplicationPresentationOptions: options.rawValue,
                .fullScreenModeWindowLevel: NSWindow.Level.statusBar.rawValue + 1
            ]) else { return }
            original = plan
            host = view
            view.window?.backgroundColor = .black
            view.window?.makeKeyAndOrderFront(nil)
            root = session.rootID
            activity = ProcessInfo.processInfo.beginActivity(options: .idleDisplaySleepDisabled,
                                                            reason: Design.immersiveMode)
            view.window?.acceptsMouseMovedEvents = true
            hidePointer()
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(interrupted), name: NSApplication.willResignActiveNotification, object: nil)
            center.addObserver(self, selector: #selector(interrupted), name: NSWindow.didResignKeyNotification, object: view.window)
            center.addObserver(self, selector: #selector(interrupted), name: NSWindow.willCloseNotification, object: plan)
            center.addObserver(self, selector: #selector(resize), name: NSApplication.didChangeScreenParametersNotification, object: nil)
            let workspace = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
                workspace.addObserver(self, selector: #selector(interrupted), name: name, object: nil)
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .mouseMoved, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                guard let self, self.isPresented else { return event }
                if event.type == .mouseMoved {
                    NSObject.cancelPreviousPerformRequests(withTarget: self)
                    self.perform(#selector(self.hidePointer), with: nil, afterDelay: 1.5)
                    return event
                }
                let command = event.modifierFlags.contains(.command)
                if event.type != .keyDown || event.keyCode == 53 || (command && event.charactersIgnoringModifiers == "w") {
                    self.dismiss()
                    return nil
                }
                // Don't route planner shortcuts to controls behind this view.
                if command && ["n", "m", "f", ","].contains(event.charactersIgnoringModifiers?.lowercased() ?? "") {
                    return nil
                }
                return event
            }
        #else
            guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }), let plan = scene.keyWindow else { return }
            let controller = ImmersiveHost(rootView: timer)
            controller.view.backgroundColor = .black
            controller.view.accessibilityViewIsModal = true
            let window = UIWindow(windowScene: scene)
            window.backgroundColor = .black
            window.rootViewController = controller
            window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
            original = plan
            host = window
            root = session.rootID
            previousAccessibility = plan.accessibilityElementsHidden
            previousFocus = UIAccessibility.focusedElement(using: .notificationVoiceOver)
            plan.accessibilityElementsHidden = true
            previousIdleSetting = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            window.makeKeyAndVisible()
            controller.becomeFirstResponder()
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(interrupted), name: UIScene.willDeactivateNotification, object: scene)
            center.addObserver(self, selector: #selector(restore), name: UIScene.didActivateNotification, object: scene)
            center.addObserver(self, selector: #selector(disconnect), name: UIScene.didDisconnectNotification, object: scene)
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        #endif
    }

    func dismiss() {
        guard isPresented else { return }
        #if os(macOS)
            finish(restoreFocus: true)
        #else
            interrupted()
            restore()
        #endif
    }

    #if os(macOS)
        private weak var original: NSWindow?
        private var host: NSView?
        private var activity: NSObjectProtocol?
        private var monitor: Any?

        @objc private func hidePointer() {
            if host?.window?.frame.contains(NSEvent.mouseLocation) == true {
                NSCursor.setHiddenUntilMouseMoves(true)
            }
        }

        @objc private func resize() {
            guard let window = host?.window, let screen = window.screen else { dismiss(); return }
            window.setFrame(screen.frame, display: true)
        }

        @objc private func interrupted() { finish(restoreFocus: false) }

        private func finish(restoreFocus: Bool) {
            guard let host else { return }
            root = nil
            NotificationCenter.default.removeObserver(self)
            NSWorkspace.shared.notificationCenter.removeObserver(self)
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
            NSObject.cancelPreviousPerformRequests(withTarget: self)
            NSCursor.setHiddenUntilMouseMoves(false)
            if host.isInFullScreenMode { host.exitFullScreenMode(options: nil) }
            self.host = nil
            if restoreFocus, NSApp.isActive, original?.isVisible == true { original?.makeKey() }
            original = nil
        }
    #else
        private weak var original: UIWindow?
        private var host: UIWindow?
        private var previousIdleSetting = false
        private var previousAccessibility = false
        private var previousFocus: Any?

        // Leave only an opaque black window for the system's app-switcher
        // snapshot. Release the timer, focus and idle exception immediately.
        @objc private func interrupted() {
            guard isPresented else { return }
            root = nil
            UIApplication.shared.isIdleTimerDisabled = previousIdleSetting
            host?.rootViewController?.view.isHidden = true
            let cover = UIViewController()
            cover.view.backgroundColor = .black
            host?.rootViewController = cover
        }

        @objc private func disconnect() {
            interrupted()
            original = nil
            restore()
        }

        @objc private func restore() {
            guard !isPresented, let host else { return }
            NotificationCenter.default.removeObserver(self)
            original?.accessibilityElementsHidden = previousAccessibility
            host.isHidden = true
            self.host = nil
            original?.makeKey()
            original = nil
            UIAccessibility.post(notification: .screenChanged, argument: previousFocus)
            previousFocus = nil
        }
    #endif
}

#if os(iOS)
private final class ImmersiveHost: UIHostingController<ImmersiveTimer> {
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var canBecomeFirstResponder: Bool { true }
    override var keyCommands: [UIKeyCommand]? {
        let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(closeTimer))
        escape.wantsPriorityOverSystemBehavior = true
        return [escape]
    }
    @objc private func closeTimer() { rootView.exit() }
}
#endif
