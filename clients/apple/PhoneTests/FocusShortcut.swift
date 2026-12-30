import XCTest

final class FocusShortcutTests: XCTestCase {
    @MainActor
    func testPreferredTimer() {
        checkShortcut(enlarged: false, countUp: false)
    }

    @MainActor
    func testEnlargedCountUp() {
        checkShortcut(enlarged: true, countUp: true)
    }

    @MainActor
    private func checkShortcut(enlarged: Bool, countUp: Bool) {
        continueAfterFailure = false
        func capture(_ name: String) {
            let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            a.name = name
            a.lifetime = .keepAlways
            add(a)
        }
        let app = XCUIApplication()
        if enlarged { app.launchArguments.append("-enlarged") }
        if countUp { app.launchArguments.append("-countUp") }
        app.launch()
        let preference = countUp ? "Count up" : "45 min"
        let start = app.buttons["Start focus, \(preference) without a task"]
        let duration = app.buttons["Focus duration"]
        let option = app.buttons["Start 5 minutes"]
        let pause = app.buttons["Pause"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        XCTAssertTrue(start.isHittable && duration.isHittable)
        capture("entry")
        for button in [start, duration] {
            XCTAssertEqual(button.frame.width, 48, accuracy: 1)
            XCTAssertEqual(button.frame.height, 48, accuracy: 1)
        }
        XCTAssertEqual(start.frame.maxX, duration.frame.minX, accuracy: 1)
        XCTAssertEqual(start.frame.midY, duration.frame.midY, accuracy: 1)

        // Dragging off the clock must cancel. Dismissing the menu by
        // touching outside it must leave the same two actions available.
        let outside = app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.18))
        start.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.15, thenDragTo: outside)
        XCTAssertFalse(pause.waitForExistence(timeout: 1))
        XCTAssertFalse(option.exists)
        duration.tap()
        XCTAssertTrue(option.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Start \(preference)"].exists)
        XCTAssertFalse(pause.exists)
        capture("duration")
        outside.tap()
        XCTAssertFalse(pause.waitForExistence(timeout: 1))
        XCTAssertFalse(option.exists)
        XCTAssertTrue(start.isHittable && duration.isHittable)

        start.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        XCTAssertFalse(option.exists)
        let clock = NSPredicate(format: "label CONTAINS %@", countUp ? "elapsed" : "44 minutes")
        // The preferred countdown starts after a five-second preparation.
        XCTAssertTrue(app.staticTexts.matching(clock).firstMatch.waitForExistence(timeout: 12))
        capture("timer")
        app.buttons["End session"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
    }
}
