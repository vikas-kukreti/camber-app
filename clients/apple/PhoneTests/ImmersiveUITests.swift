import XCTest

final class ImmersiveUITests: XCTestCase {
    @MainActor
    func testTimer() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let eye = app.buttons["Immersive mode"].firstMatch
        let exit = app.buttons["Exit immersive mode"].firstMatch
        let immersiveWindow = app.windows.containing(.button, identifier: "Exit immersive mode").firstMatch
        func capture(_ name: String, after timeout: TimeInterval = 0.6) {
            RunLoop.current.run(until: Date().addingTimeInterval(timeout))
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
            let accessibleValue = exit.exists ? (exit.value as? String ?? "") : ""
            let tree = XCTAttachment(string: app.debugDescription + "\nExit value: " + accessibleValue)
            tree.name = name + "-tree"
            tree.lifetime = .keepAlways
            add(tree)
        }
        func verifyVisiblePlayer(_ action: String, privateTime: Bool = false) {
            for label in [action, "Timer options", "Finish task"] {
                let buttons = app.buttons.matching(NSPredicate(format: "label == %@", label))
                XCTAssertEqual(buttons.count, 1, "Unexpected count: " + label)
                XCTAssertTrue(buttons.firstMatch.isEnabled)
            }
            let clock = NSPredicate(format: "label ENDSWITH %@ OR label ENDSWITH %@", " remaining", " elapsed")
            XCTAssertEqual(app.buttons.matching(clock).count, 0)
            XCTAssertEqual(app.staticTexts.matching(clock).count, privateTime ? 0 : 1)
        }
        func press(_ name: String) {
            let button = app.buttons.matching(NSPredicate(format: "label == %@ AND enabled == YES", name)).firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10), app.debugDescription)
            XCTAssertTrue(button.isHittable, app.debugDescription)
            button.tap()
        }
        func failTransition(_ stage: String, _ reason: String, line: UInt) {
            capture("failed-\(stage)", after: 0)
            XCTFail("\(stage): \(reason); app state \(app.state.rawValue)", line: line)
        }
        func enter(_ stage: String, line: UInt = #line) {
            guard eye.waitForExistence(timeout: 10), eye.isEnabled, eye.isHittable, !exit.exists else {
                return failTransition(stage, "Expected an actionable eye on the player", line: line)
            }
            eye.tap()
            guard exit.waitForExistence(timeout: 5), exit.isEnabled, exit.isHittable,
                  immersiveWindow.exists, !eye.exists else {
                return failTransition(stage, "Eye tap did not isolate the fullscreen exit", line: line)
            }
        }
        func leave(_ stage: String, line: UInt = #line) {
            guard immersiveWindow.exists, exit.exists, exit.isHittable, !eye.exists else {
                return failTransition(stage, "Missing immersive window before dismissal", line: line)
            }
            // The timer is a separate UIWindow. Anchor the same off-center
            // screen point to its exit element so XCTest resolves the display
            // and window for the touch. Use one physical tap, with no retry.
            let windowFrame = immersiveWindow.frame
            let frame = exit.frame
            let point = CGPoint(x: windowFrame.minX + windowFrame.width * 0.58,
                                y: windowFrame.minY + windowFrame.height * 0.77)
            guard !windowFrame.isEmpty, !frame.isEmpty, frame.contains(point) else {
                return failTransition(stage, "Off-center tap \(point) outside exit \(frame), window \(windowFrame)", line: line)
            }
            let tap = exit.coordinate(withNormalizedOffset: CGVector(dx: (point.x - frame.minX) / frame.width,
                                                                     dy: (point.y - frame.minY) / frame.height))
            let resolved = tap.screenPoint
            let detail = XCTAttachment(string: "Window: \(windowFrame)\nExit: \(frame)\nRequested: \(point)\nResolved: \(resolved)")
            detail.name = "\(stage)-tap"
            detail.lifetime = .keepAlways
            add(detail)
            guard abs(resolved.x - point.x) <= 1, abs(resolved.y - point.y) <= 1 else {
                return failTransition(stage, "XCTest resolved \(point) to \(resolved)", line: line)
            }
            tap.tap()
            guard eye.waitForExistence(timeout: 5), eye.isEnabled, eye.isHittable,
                  !exit.exists, !immersiveWindow.exists else {
                return failTransition(stage, "Single tap at \(point) did not restore the player", line: line)
            }
        }
        app.launchEnvironment["TEST_IMMERSIVE"] = "seed"
        app.launch()
        XCTAssertTrue(eye.waitForExistence(timeout: 15), app.debugDescription)
        capture("before", after: 6)
        verifyVisiblePlayer("Pause", privateTime: false)
        enter("running-entry")
        capture("center", after: 2.5)
        XCTAssertTrue(app.buttons["Exit immersive mode"].firstMatch.exists, app.debugDescription)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label == %@ AND enabled == YES", "Pause")).firstMatch.exists)
        let running = app.buttons["Exit immersive mode"].firstMatch.value as? String ?? ""
        XCTAssertTrue(running.contains("Focusing") && running.contains("Write the project brief") && running.contains("remaining"), running)
        capture("running", after: 2)
        capture("shift", after: 57)
        leave("running-exit")
        capture("restored")
        verifyVisiblePlayer("Pause", privateTime: false)
        press("Pause")
        capture("paused")
        verifyVisiblePlayer("Resume", privateTime: false)
        enter("paused-entry")
        capture("still", after: 2.5)
        XCTAssertTrue(exit.isHittable)
        XCTAssertTrue(String(describing: exit.value).localizedCaseInsensitiveContains("paused"))
        XCUIDevice.shared.orientation = .landscapeLeft
        capture("landscape", after: 2)
        XCUIDevice.shared.orientation = .portrait
        capture("portrait", after: 2)
        XCTAssertTrue(exit.waitForExistence(timeout: 5))
        leave("rotated-exit")
        capture("rotated-restored")
        XCTAssertTrue(app.buttons["Resume"].firstMatch.waitForExistence(timeout: 5))
        press("Timer options")
        press("Hide time")
        capture("private-before")
        verifyVisiblePlayer("Resume", privateTime: true)
        enter("private-entry")
        capture("private", after: 2.5)
        XCTAssertTrue(exit.isHittable)
        let privateValue = String(describing: exit.value)
        XCTAssertTrue(privateValue.localizedCaseInsensitiveContains("paused"))
        XCTAssertNil(privateValue.rangeOfCharacter(from: .decimalDigits))
        leave("private-exit")
        capture("private-exit")
        verifyVisiblePlayer("Resume", privateTime: true)
        enter("background-entry")
        capture("background-entered", after: 0)
        XCTAssertTrue(exit.waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 8) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(eye.waitForExistence(timeout: 10))
        XCTAssertFalse(exit.exists)
        capture("foreground")
        verifyVisiblePlayer("Resume", privateTime: true)
        app.terminate()
        for (index, kind) in ["break", "free", "count-up", "hidden"].enumerated() {
            app.launchEnvironment = ["TEST_IMMERSIVE":"timer", "TEST_CASE":kind, "TEST_STEP":String(index)]
            app.launchArguments = []
            app.launch()
            capture("position-\(index)-\(kind)", after: 4)
            app.terminate()
        }
    }
}
