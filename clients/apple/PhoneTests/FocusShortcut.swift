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
    func testPreferredMenuStart() {
        checkMenu("Start 45 min", minutes: 45)
    }

    @MainActor
    func testFiveMinutesFromEnlargedUpcoming() {
        checkMenu("Start 5 minutes", minutes: 5, enlarged: true)
    }

    @MainActor
    func testCountUpFromEnlargedUpcoming() {
        checkMenu("Count up", minutes: 0, enlarged: true)
    }

    @MainActor
    func testCustomDurationAndCancellation() {
        checkMenu("Choose task or duration…", minutes: 40, custom: true)
    }

    @MainActor
    private func checkMenu(_ choice: String, minutes: Int, enlarged: Bool = false, custom: Bool = false) {
        continueAfterFailure = false
        let app = XCUIApplication()
        if enlarged { app.launchArguments.append("-enlarged") }
        app.launch()
        let upcoming = app.buttons["Open Upcoming"]
        let start = app.buttons["Start focus, 45 min without a task"]
        let duration = app.buttons["Focus duration"]
        let details = app.buttons["Add to tomorrow with details"]
        let entry = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Add to tomorrow")).firstMatch
        let back = app.buttons["Back to plan"]
        let pause = app.buttons["Pause"]
        let end = app.buttons["End session"]
        XCTAssertTrue(upcoming.waitForExistence(timeout: 10))
        upcoming.tap()
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        XCTAssertTrue(entry.waitForExistence(timeout: 5) && entry.isHittable)
        XCTAssertTrue(upcoming.isSelected && details.isHittable && start.isHittable && duration.isHittable)
        // The test host presents a 320-point planner even on a larger simulator.
        for button in [upcoming, details, start, duration] {
            XCTAssertGreaterThanOrEqual(button.frame.width, 47)
            XCTAssertGreaterThanOrEqual(button.frame.height, 47)
            XCTAssertLessThanOrEqual(abs(button.frame.midX - app.frame.midX) + button.frame.width / 2, 161)
        }
        XCTAssertLessThanOrEqual(details.frame.maxX, entry.frame.minX + 1)
        XCTAssertLessThanOrEqual(entry.frame.maxX, start.frame.minX + 1)
        XCTAssertEqual(start.frame.maxX, duration.frame.minX, accuracy: 1)

        func choose() {
            duration.tap()
            let option = app.buttons[choice]
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            XCTAssertFalse(pause.exists)
            option.tap()
        }
        choose()
        if custom {
            let cancel = app.buttons["Cancel"]
            XCTAssertTrue(cancel.waitForExistence(timeout: 5))
            cancel.tap()
            XCTAssertTrue(details.waitForExistence(timeout: 5))
            XCTAssertTrue(upcoming.isSelected && start.isHittable && duration.isHittable)
            XCTAssertFalse(pause.exists || back.exists)
            choose()
            let subtract = app.buttons["Subtract 5 minutes"]
            XCTAssertTrue(subtract.waitForExistence(timeout: 5))
            subtract.tap()
            XCTAssertEqual(subtract.value as? String, "40 minutes")
            app.buttons["Start focus"].tap()
        }

        // Pause is also present in the strip. Only the expanded timer owns Back.
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertTrue(pause.isHittable && end.isHittable)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "Pause")).count, 1)
        let clock = minutes == 0 ? NSPredicate(format: "label ENDSWITH %@", " elapsed")
            : NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", "\(minutes - 1) minutes", " remaining")
        XCTAssertTrue(app.staticTexts.matching(clock).firstMatch.waitForExistence(timeout: 12))
        pause.tap()
        let resume = app.buttons["Resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(upcoming.waitForExistence(timeout: 5))
        XCTAssertTrue(upcoming.isSelected && resume.isHittable && end.isHittable)
        XCTAssertFalse(start.exists || back.exists)
        end.tap()
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        XCTAssertTrue(upcoming.isSelected && start.isHittable && duration.isHittable)
        XCTAssertFalse(pause.exists || resume.exists || end.exists)
    }

    @MainActor
    private func checkShortcut(enlarged: Bool, countUp: Bool) {
        continueAfterFailure = false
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
        outside.tap()
        XCTAssertFalse(pause.waitForExistence(timeout: 1))
        XCTAssertFalse(option.exists)
        XCTAssertTrue(start.isHittable && duration.isHittable)

        start.tap()
        XCTAssertTrue(app.buttons["Back to plan"].waitForExistence(timeout: 5))
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        XCTAssertFalse(option.exists)
        let clock = NSPredicate(format: "label CONTAINS %@", countUp ? "elapsed" : "44 minutes")
        // The preferred countdown starts after a five-second preparation.
        XCTAssertTrue(app.staticTexts.matching(clock).firstMatch.waitForExistence(timeout: 12))
        app.buttons["End session"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
    }
}
