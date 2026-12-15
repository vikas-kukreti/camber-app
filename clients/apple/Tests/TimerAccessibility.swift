#if FOCUS_SMOKE_TEST
    import AppKit
    import ApplicationServices
    import Foundation

    // In-process AX calls dispatch directly to AppKit, including sheet dismissal.
    @MainActor
    enum TimerAccessibility {
        private static func attribute(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(node, key as CFString, &result) == .success else { return nil }
            return result
        }

        private static func element(_ node: AXUIElement, _ key: String) -> AXUIElement? {
            guard let value = attribute(node, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            return (value as! AXUIElement)
        }

        private static func children(_ node: AXUIElement) -> [AXUIElement] {
            attribute(node, "AXChildren") as? [AXUIElement] ?? []
        }

        private static func enabledActions(_ item: AXUIElement) -> [String] {
            children(item).flatMap { menu in
                children(menu).compactMap { child -> String? in
                    guard attribute(child, "AXEnabled") as? Bool == true else { return nil }
                    return attribute(child, "AXTitle") as? String
                }
            }
        }

        // AppKit may retain a closed menu's old children until menu tracking
        // starts. Inspect the open menu in its tracking run loop, then cancel.
        private static func checkOpenMenu(_ item: AXUIElement, action: String) async {
            var observed: [String]?
            let inspect = Timer(timeInterval: 0.15, repeats: false) { _ in
                MainActor.assumeIsolated {
                    observed = enabledActions(item)
                    print("Tracking AX actions:", observed ?? [])
                    let escape = NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: NSApp.keyWindow?.windowNumber ?? 0,
                        context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                        isARepeat: false, keyCode: 53
                    )!
                    NSApp.postEvent(escape, atStart: true)
                }
            }
            RunLoop.main.add(inspect, forMode: .common)
            let result = AXUIElementPerformAction(item, "AXPress" as CFString)
            // Depending on the OS, AXPress can also enqueue tracking and return.
            if result == .success && observed == nil { try? await Task.sleep(for: .milliseconds(300)) }
            inspect.invalidate()
            precondition(result == .success && observed?.contains(action) == true, "Missing action in the open menu")
        }

        static func checkMenu(_ clock: MenuClock, paused: Bool) async {
            let duration = Duration.seconds(Int(ceil(clock.remaining))).formatted(
                .units(allowed: [.hours, .minutes, .seconds], width: .wide)
            )
            let expected = "\(appName), \(paused ? Design.paused : Design.focusing), \(duration) remaining"
            let action = paused ? "Resume" : "Pause"
            let app = AXUIElementCreateApplication(getpid())
            print("Checking AX menu: \(expected) · \(action)")
            for attempt in 0..<12 {
                if let bar = element(app, "AXExtrasMenuBar"),
                   let item = children(bar).first(where: { attribute($0, "AXTitle") as? String == expected }),
                   attribute(item, "AXRole") as? String == "AXMenuBarItem",
                   attribute(item, "AXEnabled") as? Bool == true {
                    let actions = enabledActions(item)
                    if actions.contains(action) {
                        print("AX menu: \(expected) · \(action) enabled")
                        return
                    }
                    if attempt >= 4 {
                        print("Closed AX actions:", actions)
                        await checkOpenMenu(item, action: action)
                        return
                    }
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
            if let bar = element(app, "AXExtrasMenuBar") {
                for item in children(bar) {
                    print("Observed AX item:", attribute(item, "AXTitle") as? String ?? "untitled",
                          "enabled:", attribute(item, "AXEnabled") as? Bool ?? false, enabledActions(item))
                }
            }
            preconditionFailure("Missing accessible countdown or \(action): \(expected)")
        }

        static func pressSwitchButton(task: String, confirm: Bool) async {
            let title = confirm ? Design.switchFocus : "Cancel"
            let app = AXUIElementCreateApplication(getpid())
            for _ in 0..<60 {
                if let sheet = element(app, "AXFocusedWindow"),
                   attribute(sheet, "AXRole") as? String == "AXSheet",
                   let cancel = element(sheet, "AXCancelButton"),
                   let accept = element(sheet, "AXDefaultButton") {
                    let text = children(sheet).compactMap { attribute($0, "AXValue") as? String }
                    precondition(text.contains("Switch focus to “\(task)”?") && text.contains(Design.switchHint))
                    precondition(attribute(cancel, "AXTitle") as? String == "Cancel")
                    precondition(attribute(accept, "AXTitle") as? String == Design.switchFocus)
                    for button in [cancel, accept] {
                        precondition(attribute(button, "AXRole") as? String == "AXButton")
                        precondition(attribute(button, "AXEnabled") as? Bool == true)
                    }
                    let result = AXUIElementPerformAction(confirm ? accept : cancel, "AXPress" as CFString)
                    precondition(result == .success, "Could not press \(title): \(result)")
                    print("AX sheet: verified \(task), consequence, cancel and default buttons · pressed \(title)")
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
            preconditionFailure("Missing focused switch confirmation")
        }
    }
#endif
