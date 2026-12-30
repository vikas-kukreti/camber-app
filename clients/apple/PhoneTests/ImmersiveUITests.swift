import XCTest

final class ImmersiveUITests: XCTestCase {
    @MainActor
    func testTimer() {
        continueAfterFailure = false
        let app = XCUIApplication()
        func capture(_ name: String, after timeout: TimeInterval = 0.6) {
            RunLoop.current.run(until: Date().addingTimeInterval(timeout))
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
            let exitControl = app.buttons["Exit immersive mode"].firstMatch
            let accessibleValue = exitControl.exists ? (exitControl.value as? String ?? "") : ""
            let tree = XCTAttachment(string: app.debugDescription + "\\nExit value: " + accessibleValue)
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
        func leave() {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.58, dy: 0.77)).tap()
            XCTAssertTrue(app.buttons["Immersive mode"].firstMatch.waitForExistence(timeout: 5))
        }
        app.launchEnvironment["TEST_IMMERSIVE"] = "seed"
        app.launch()
        let eye = app.buttons["Immersive mode"].firstMatch
        XCTAssertTrue(eye.waitForExistence(timeout: 15), app.debugDescription)
        capture("before", after: 6)
        verifyVisiblePlayer("Pause", privateTime: false)
        press("Immersive mode")
        capture("center", after: 2.5)
        XCTAssertTrue(app.buttons["Exit immersive mode"].firstMatch.exists, app.debugDescription)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label == %@ AND enabled == YES", "Pause")).firstMatch.exists)
        let running = app.buttons["Exit immersive mode"].firstMatch.value as? String ?? ""
        XCTAssertTrue(running.contains("Focusing") && running.contains("Write the project brief") && running.contains("remaining"), running)
        capture("running", after: 2)
        capture("shift", after: 57)
        leave()
        capture("restored")
        verifyVisiblePlayer("Pause", privateTime: false)
        press("Pause")
        capture("paused")
        verifyVisiblePlayer("Resume", privateTime: false)
        press("Immersive mode")
        capture("still", after: 2.5)
        let exit = app.buttons["Exit immersive mode"].firstMatch
        XCTAssertTrue(exit.isHittable)
        XCTAssertTrue(String(describing: exit.value).localizedCaseInsensitiveContains("paused"))
        XCUIDevice.shared.orientation = .landscapeLeft
        capture("landscape", after: 2)
        XCUIDevice.shared.orientation = .portrait
        capture("portrait", after: 2)
        XCTAssertTrue(exit.waitForExistence(timeout: 5))
        leave()
        XCTAssertTrue(app.buttons["Resume"].firstMatch.waitForExistence(timeout: 5))
        press("Timer options")
        press("Hide time")
        capture("private-before")
        verifyVisiblePlayer("Resume", privateTime: true)
        press("Immersive mode")
        capture("private", after: 2.5)
        XCTAssertTrue(exit.isHittable)
        let privateValue = String(describing: exit.value)
        XCTAssertTrue(privateValue.localizedCaseInsensitiveContains("paused"))
        XCTAssertNil(privateValue.rangeOfCharacter(from: .decimalDigits))
        leave()
        capture("private-exit")
        verifyVisiblePlayer("Resume", privateTime: true)
        press("Immersive mode")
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
