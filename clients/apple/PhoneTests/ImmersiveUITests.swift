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
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = name + "-tree"
            tree.lifetime = .keepAlways
            add(tree)
        }
        func press(_ name: String) {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10), app.debugDescription)
            XCTAssertTrue(button.isHittable)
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
        press("Immersive mode")
        capture("center", after: 2.5)
        XCTAssertTrue(app.buttons["Exit immersive mode"].firstMatch.exists, app.debugDescription)
        capture("running", after: 2)
        capture("shift", after: 57)
        leave()
        capture("restored")
        press("Pause")
        capture("paused")
        press("Immersive mode")
        capture("still", after: 2.5)
        XCUIDevice.shared.orientation = .landscapeLeft
        capture("landscape", after: 2)
        XCUIDevice.shared.orientation = .portrait
        capture("portrait", after: 2)
        if app.buttons["Exit immersive mode"].firstMatch.exists { leave() }
        press("Timer options")
        press("Hide time")
        capture("private-before")
        press("Immersive mode")
        capture("private", after: 2.5)
        leave()
        capture("private-exit")
        app.terminate()
        for (index, kind) in ["running", "paused", "break", "free", "count-up", "long", "long", "hidden", "running"].enumerated() {
            app.launchEnvironment = ["TEST_IMMERSIVE":"timer", "TEST_CASE":kind, "TEST_STEP":String(index)]
            app.launchArguments = index >= 5 ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"] : []
            app.launch()
            capture("position-\(index)-\(kind)", after: 4)
            app.terminate()
        }
    }
}
