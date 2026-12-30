import XCTest

final class FocusShortcutTests: XCTestCase {
    // XCTest can include the inactive player underneath the active one.
    // Filter snapshots by enabled state, then hit-test live elements.
    @MainActor
    private func enabledButtons(_ app: XCUIApplication, _ label: String) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label == %@ AND isEnabled == YES", label))
    }

    @MainActor
    private func button(_ app: XCUIApplication, _ label: String, timeout: TimeInterval = 5,
                        file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let matches = enabledButtons(app, label)
        if matches.firstMatch.waitForExistence(timeout: timeout) {
            if let target = matches.allElementsBoundByIndex.first(where: { $0.isHittable }) { return target }
            // The expanded actions can be below the fold on a short viewport.
            if ["Pause", "Resume", "End session"].contains(label),
               enabledButtons(app, "Back to plan").firstMatch.exists {
                app.swipeUp()
                if let target = matches.allElementsBoundByIndex.first(where: { $0.isHittable }) { return target }
            }
        }
        capture(app, "missing-\(label)")
        XCTFail("No enabled, hittable button named \(label)", file: file, line: line)
        return matches.firstMatch
    }

    @MainActor
    private func expandedPause(_ app: XCUIApplication) -> XCUIElement {
        _ = button(app, "Back to plan")
        let pause = button(app, "Pause")
        XCTAssertEqual(enabledButtons(app, "Pause").count, 1, "Only one player may accept Pause")
        return pause
    }

    @MainActor
    private func checkPlayerTree(_ app: XCUIApplication, expanded: Bool, paused: Bool) {
        // Check the unfiltered tree separately: a disabled duplicate still
        // exposes a stale time or an extra action to assistive technology.
        for name in [paused ? "Resume" : "Pause", "End session", "Timer options"] {
            let matches = app.buttons.matching(NSPredicate(format: "label == %@", name))
            XCTAssertEqual(matches.count, 1, "Duplicate or missing \(name)")
            XCTAssertTrue(matches.firstMatch.isEnabled, name)
        }
        let clock = NSPredicate(format: "label ENDSWITH %@ OR label ENDSWITH %@", " remaining", " elapsed")
        let digits = app.staticTexts.matching(clock)
        XCTAssertEqual(digits.count, 1, "Only the live clock should appear in the tree")
        XCTAssertTrue(digits.firstMatch.isEnabled)
        if expanded {
            XCTAssertEqual(app.buttons.matching(clock).count, 0, "Compact readout behind expanded timer")
            XCTAssertFalse(app.buttons["Open Today"].exists)
        } else {
            XCTAssertFalse(app.buttons["Back to plan"].exists)
        }
    }

    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String) {
        let screen = XCTAttachment(screenshot: app.screenshot())
        screen.name = "\(name)-screen"
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "\(name)-tree"
        for attachment in [screen, tree] {
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testPreferredTimer() {
        checkShortcut(enlarged: false, countUp: false)
    }

    @MainActor
    func testEnlargedCountUp() {
        checkShortcut(enlarged: true, countUp: true)
    }

    @MainActor
    func testEnlargedDestinations() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-enlarged", "-countUp"]
        app.launch()
        let prefix = "320pt-enlarged"
        func checkCapture(_ label: String, stage: String) {
            let details = button(app, "\(label) with details", timeout: 10)
            let field = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@ AND isEnabled == YES", label)).firstMatch
            capture(app, "\(prefix)-\(stage)")
            XCTAssertTrue(field.waitForExistence(timeout: 5) && field.isHittable)
            XCTAssertGreaterThanOrEqual(field.frame.minX, details.frame.maxX - 1)
            XCTAssertGreaterThanOrEqual(details.frame.height, 47)
        }
        checkCapture("Add task", stage: "01-today-empty-clock")
        let heading = app.staticTexts.matching(NSPredicate(format: "label == %@ AND isEnabled == YES", "Your day is open")).firstMatch
        XCTAssertTrue(heading.exists)
        XCTAssertGreaterThan(heading.frame.height, 70, "Enlarged empty heading needs both lines")
        let search = button(app, "Search open tasks")
        let more = button(app, "More options")
        XCTAssertEqual(search.frame.midY, more.frame.midY, accuracy: 1)
        let today = app.staticTexts.matching(NSPredicate(format: "label == %@ AND isEnabled == YES", "Today"))
            .allElementsBoundByIndex.min { $0.frame.minY < $1.frame.minY }
        XCTAssertNotNil(today)
        if let today, today.frame.width + 8 <= search.frame.minX - today.frame.minX {
            XCTAssertEqual(today.frame.midY, search.frame.midY, accuracy: 2, "Title fits beside Search and More")
        }
        button(app, "Open Inbox").tap()
        checkCapture("Add to Inbox", stage: "02-inbox")
        button(app, "Open Upcoming").tap()
        checkCapture("Add to tomorrow", stage: "03-upcoming")
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date.now)!
        let day = tomorrow.formatted(date: .complete, time: .omitted)
        let calendarDay = enabledButtons(app, day).firstMatch
        XCTAssertTrue(calendarDay.waitForExistence(timeout: 5))
        if !calendarDay.isHittable {
            app.swipeUp()
        }
        button(app, day).tap()
        let stamp = Calendar.current.isDate(tomorrow, equalTo: .now, toGranularity: .year)
            ? tomorrow.formatted(.dateTime.month().day()) : tomorrow.formatted(.dateTime.month().day().year())
        checkCapture("Add to \(stamp)", stage: "04-upcoming-selected-date")
        button(app, "Open Progress").tap()
        _ = button(app, "Previous week")
        XCTAssertTrue(button(app, "Open Progress").isSelected)
        capture(app, "\(prefix)-05-progress")
        XCTAssertFalse(enabledButtons(app, "Focus duration").firstMatch.exists)
        button(app, "Open Today").tap()
        checkCapture("Add task", stage: "06-today-restored")
    }

    @MainActor
    func testPreferredMenuStart() {
        checkMenu("Start 45 min", minutes: 45, name: "preferred-45min")
    }

    @MainActor
    func testFiveMinutesFromEnlargedUpcoming() {
        checkMenu("Start 5 minutes", minutes: 5, name: "five-minutes", enlarged: true)
    }

    @MainActor
    func testCountUpFromEnlargedUpcoming() {
        checkMenu("Count up", minutes: 0, name: "count-up", enlarged: true)
    }

    @MainActor
    func testCustomDurationAndCancellation() {
        checkMenu("Choose task or duration…", minutes: 40, name: "custom-40min", custom: true)
    }

    @MainActor
    private func checkMenu(_ choice: String, minutes: Int, name: String, enlarged: Bool = false, custom: Bool = false) {
        continueAfterFailure = false
        let app = XCUIApplication()
        if enlarged { app.launchArguments.append("-enlarged") }
        app.launch()
        let prefix = "320pt-upcoming-\(enlarged ? "enlarged" : "default")-menu-\(name)"
        let startLabel = "Start focus, 45 min without a task"
        let detailsLabel = "Add to tomorrow with details"
        button(app, "Open Upcoming", timeout: 10).tap()
        let details = button(app, detailsLabel)
        let upcoming = button(app, "Open Upcoming")
        let start = button(app, startLabel)
        let duration = button(app, "Focus duration")
        let entry = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ AND isEnabled == YES", "Add to tomorrow")).firstMatch
        capture(app, "\(prefix)-01-clock")
        XCTAssertTrue(entry.waitForExistence(timeout: 5) && entry.isHittable)
        XCTAssertTrue(upcoming.isSelected)
        // The test host presents a 320-point planner even on a larger simulator.
        for button in [upcoming, details, start, duration] {
            XCTAssertGreaterThanOrEqual(button.frame.width, 47)
            XCTAssertGreaterThanOrEqual(button.frame.height, 47)
            XCTAssertLessThanOrEqual(abs(button.frame.midX - app.frame.midX) + button.frame.width / 2, 161)
        }
        XCTAssertLessThanOrEqual(details.frame.maxX, entry.frame.minX + 1)
        XCTAssertLessThanOrEqual(entry.frame.maxX, start.frame.minX + 1)
        XCTAssertEqual(start.frame.maxX, duration.frame.minX, accuracy: 1)

        func choose(_ stage: String) {
            button(app, "Focus duration").tap()
            let option = button(app, choice)
            capture(app, "\(prefix)-\(stage)")
            XCTAssertFalse(enabledButtons(app, "Pause").firstMatch.exists)
            option.tap()
        }
        choose("02-menu")
        if custom {
            let cancel = button(app, "Cancel")
            capture(app, "\(prefix)-03-duration")
            cancel.tap()
            _ = button(app, detailsLabel)
            XCTAssertTrue(button(app, "Open Upcoming").isSelected)
            _ = button(app, startLabel)
            XCTAssertFalse(enabledButtons(app, "Pause").firstMatch.exists || enabledButtons(app, "Back to plan").firstMatch.exists)
            capture(app, "\(prefix)-04-cancelled")
            choose("05-menu-reopened")
            button(app, "Subtract 5 minutes").tap()
            XCTAssertEqual(button(app, "Subtract 5 minutes").value as? String, "40 minutes")
            capture(app, "\(prefix)-06-configured")
            button(app, "Start focus").tap()
        }

        _ = expandedPause(app)
        _ = button(app, "End session")
        let clock = minutes == 0 ? NSPredicate(format: "isEnabled == YES AND label ENDSWITH %@", " elapsed")
            : NSPredicate(format: "isEnabled == YES AND label BEGINSWITH %@ AND label ENDSWITH %@", "\(minutes - 1) minutes", " remaining")
        XCTAssertTrue(app.staticTexts.matching(clock).firstMatch.waitForExistence(timeout: 12))
        capture(app, "\(prefix)-07-timer-running")
        checkPlayerTree(app, expanded: true, paused: false)
        button(app, "Pause").tap()
        _ = button(app, "Resume")
        capture(app, "\(prefix)-08-timer-paused")
        checkPlayerTree(app, expanded: true, paused: true)
        button(app, "Back to plan").tap()
        XCTAssertTrue(button(app, "Open Upcoming").isSelected)
        _ = button(app, "Resume")
        XCTAssertFalse(enabledButtons(app, startLabel).firstMatch.exists || enabledButtons(app, "Back to plan").firstMatch.exists)
        capture(app, "\(prefix)-09-compact-paused")
        checkPlayerTree(app, expanded: false, paused: true)
        button(app, "End session").tap()
        _ = button(app, detailsLabel)
        XCTAssertTrue(button(app, "Open Upcoming").isSelected)
        _ = button(app, startLabel)
        _ = button(app, "Focus duration")
        capture(app, "\(prefix)-10-restored")
        for label in ["Pause", "Resume", "End session"] {
            XCTAssertFalse(enabledButtons(app, label).firstMatch.exists)
        }
    }

    @MainActor
    private func checkShortcut(enlarged: Bool, countUp: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        if enlarged { app.launchArguments.append("-enlarged") }
        if countUp { app.launchArguments.append("-countUp") }
        app.launch()
        let preference = countUp ? "Count up" : "45 min"
        let prefix = "320pt-today-\(enlarged ? "enlarged" : "default")-direct-\(countUp ? "count-up" : "45min")"
        let startLabel = "Start focus, \(preference) without a task"
        let start = button(app, startLabel, timeout: 10)
        let duration = button(app, "Focus duration")
        let option = enabledButtons(app, "Start 5 minutes").firstMatch
        let pause = enabledButtons(app, "Pause").firstMatch
        capture(app, "\(prefix)-01-clock")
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
        button(app, "Focus duration").tap()
        _ = button(app, "Start 5 minutes", timeout: 3)
        _ = button(app, "Start \(preference)")
        capture(app, "\(prefix)-02-menu")
        XCTAssertFalse(pause.exists)
        outside.tap()
        XCTAssertFalse(pause.waitForExistence(timeout: 1))
        XCTAssertFalse(option.exists)
        _ = button(app, "Focus duration")
        capture(app, "\(prefix)-03-cancelled")

        button(app, startLabel).tap()
        _ = expandedPause(app)
        XCTAssertFalse(option.exists)
        let clock = NSPredicate(format: "isEnabled == YES AND label CONTAINS %@", countUp ? "elapsed" : "44 minutes")
        // The preferred countdown starts after a five-second preparation.
        XCTAssertTrue(app.staticTexts.matching(clock).firstMatch.waitForExistence(timeout: 12))
        capture(app, "\(prefix)-04-timer-running")
        checkPlayerTree(app, expanded: true, paused: false)
        button(app, "End session").tap()
        _ = button(app, startLabel)
        _ = button(app, "Focus duration")
        capture(app, "\(prefix)-05-restored")
    }
}
