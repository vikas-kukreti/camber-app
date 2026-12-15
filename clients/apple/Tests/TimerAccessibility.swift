#if FOCUS_SMOKE_TEST
    import ApplicationServices
    import Foundation

    // Use the same AX hierarchy and actions an assistive client sees. Queries
    // run off the main thread so AppKit can answer them in this process.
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

        @MainActor static func checkMenu(_ clock: MenuClock, paused: Bool) async {
            let duration = Duration.seconds(Int(ceil(clock.remaining))).formatted(
                .units(allowed: [.hours, .minutes, .seconds], width: .wide)
            )
            let expected = "\(appName), \(paused ? Design.paused : Design.focusing), \(duration) remaining"
            let action = paused ? "Resume" : "Pause"
            let matched = await Task.detached {
                let app = AXUIElementCreateApplication(getpid())
                for _ in 0..<12 {
                    if let bar = element(app, "AXExtrasMenuBar"),
                       let item = children(bar).first(where: { attribute($0, "AXTitle") as? String == expected }),
                       attribute(item, "AXRole") as? String == "AXMenuBarItem",
                       attribute(item, "AXEnabled") as? Bool == true,
                       let menu = children(item).first,
                       children(menu).contains(where: {
                           attribute($0, "AXTitle") as? String == action && attribute($0, "AXEnabled") as? Bool == true
                       }) { return true }
                    try? await Task.sleep(for: .milliseconds(25))
                }
                return false
            }.value
            precondition(matched, "Missing accessible countdown or \(action): \(expected)")
            print("AX menu: \(expected) · \(action) enabled")
        }

        static func pressSwitchButton(task: String, confirm: Bool) async {
            let title = confirm ? Design.switchFocus : "Cancel"
            let result = await Task.detached {
                let app = AXUIElementCreateApplication(getpid())
                for _ in 0..<60 {
                    if let sheet = element(app, "AXFocusedWindow"),
                       attribute(sheet, "AXRole") as? String == "AXSheet",
                       let cancel = element(sheet, "AXCancelButton"),
                       let accept = element(sheet, "AXDefaultButton") {
                        let text = children(sheet).compactMap { attribute($0, "AXValue") as? String }
                        guard text.contains("Switch focus to “\(task)”?"), text.contains(Design.switchHint),
                              attribute(cancel, "AXTitle") as? String == "Cancel",
                              attribute(accept, "AXTitle") as? String == Design.switchFocus,
                              [cancel, accept].allSatisfy({
                                  attribute($0, "AXRole") as? String == "AXButton" && attribute($0, "AXEnabled") as? Bool == true
                              }) else { return false }
                        return AXUIElementPerformAction(confirm ? accept : cancel, "AXPress" as CFString) == .success
                    }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                return false
            }.value
            precondition(result, "Could not verify and press \(title) in the focused switch confirmation")
            print("AX sheet: verified task, consequence, cancel and default buttons · pressed \(title)")
        }
    }
#endif
