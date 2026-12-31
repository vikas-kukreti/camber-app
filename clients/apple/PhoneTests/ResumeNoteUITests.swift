import XCTest

final class ResumeNoteUITests: XCTestCase {
    @MainActor func testSessionActions() { checkSessionActions(enlarged: false) }
    @MainActor func testEnlargedSessionActions() { checkSessionActions(enlarged: true) }

    @MainActor
    private func checkSessionActions(enlarged: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-countUp")
        if enlarged { app.launchArguments.append("-enlarged") }
        app.launch()

        func wait(_ message: String, timeout: TimeInterval = 10, line: UInt = #line, until ready: () -> Bool) {
            let end = ProcessInfo.processInfo.systemUptime + timeout
            repeat {
                if ready() { return }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
            } while ProcessInfo.processInfo.systemUptime < end
            XCTFail(message, line: line)
        }
        let screen = app.frame
        func onScreen(_ frame: CGRect) -> Bool {
            !frame.isEmpty && !frame.isInfinite && frame.midX.isFinite && frame.midY.isFinite && screen.contains(frame)
        }
        func settled(_ name: String, roles: [XCUIElement.ElementType], timeout: TimeInterval = 10,
                     line: UInt = #line) -> XCUIElement {
            let enabled = NSPredicate(format: "label == %@ AND isEnabled == YES", name)
            let queries = roles.map { app.descendants(matching: $0).matching(enabled) }
            var previous: [(XCUIElement.ElementType, CGRect)] = []
            var target: XCUIElement?
            wait("Missing \(name)", timeout: timeout, line: line) {
                let last = previous
                previous.removeAll()
                for (role, query) in zip(roles, queries) {
                    for candidate in query.allElementsBoundByIndex {
                        // During menu presentation XCTest can fail the test just
                        // by asking a transient wrapper for its activation point.
                        let frame = candidate.frame
                        guard onScreen(frame), candidate.elementType == role else { continue }
                        previous.append((role, frame))
                        guard last.contains(where: { $0.0 == role && $0.1 == frame }),
                              candidate.isHittable else { continue }
                        target = candidate
                        return true
                    }
                    if !previous.isEmpty { break }
                }
                return false
            }
            return target ?? queries[0].firstMatch
        }
        func button(_ name: String, menuItem: Bool = false, line: UInt = #line) -> XCUIElement {
            settled(name, roles: menuItem ? [.button, .menuItem, .staticText] : [.button],
                    timeout: menuItem ? 20 : 10, line: line)
        }
        func open(_ action: String) -> XCUIElement {
            button("Timer options").tap()
            button(action, menuItem: true).tap()
            return settled("Resume note", roles: [.textView])
        }
        func checkActions() {
            let save = button("Save").frame
            let end = button("Save & end session").frame
            let editor = app.textViews["Resume note"].frame
            XCTAssertFalse(save.intersects(end))
            // The field surface is 12 pt above the first action. UIKit
            // may expose just the text view inside its 8 pt padding.
            XCTAssertLessThanOrEqual(min(save.minY, end.minY) - editor.maxY, 21)
            for frame in [save, end] {
                XCTAssertLessThanOrEqual(editor.maxY, frame.minY)
                XCTAssertGreaterThanOrEqual(frame.height, 47)
                XCTAssertGreaterThanOrEqual(frame.width, 47)
                if app.keyboards.firstMatch.exists {
                    XCTAssertLessThanOrEqual(frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
                }
            }
        }

        let title = "Read report"
        let entry = settled("Add task", roles: [.textField])
        entry.tap()
        wait("Capture did not take focus") { !app.buttons["Open Today"].exists }
        app.typeText(title)
        button("Add task").tap()
        button("Start \(title)").tap()
        _ = button("Back to plan")
        let note = open("Add resume note")
        let original = "Page 10\nPage 11\nPage 12\nPage 13\nPage 14\nPage 15"
        note.typeText(original)
        wait("Missing note lines") { note.value as? String == original }
        checkActions()
        button("Save").tap()
        wait("Save must leave the session running") { !note.exists && app.buttons["Pause"].exists }

        let edit = open("Edit resume note")
        XCTAssertEqual(edit.value as? String, original)
        edit.typeText("9")
        wait("Draft did not change") { edit.value as? String != original }
        button("Cancel").tap()
        wait("Cancel ended the session") { !edit.exists && app.buttons["Pause"].exists }

        let restored = open("Edit resume note")
        XCTAssertEqual(restored.value as? String, original)
        restored.typeText("7")
        wait("Second edit did not change the note") { restored.value as? String != original }
        let revised = restored.value as? String
        checkActions()
        button("Save & end session").tap()
        let restart = app.buttons["Start \(title)"]
        wait("The session did not end") { restart.exists && !app.buttons["Timer options"].exists }
        XCTAssertTrue(app.buttons["Complete \(title)"].exists)
        // The notice temporarily covers the list and changes its scroll range.
        // Start each drag inside the list, clear of both floating controls.
        let notice = app.staticTexts["Session ended. Task left open."]
        let capture = app.otherElements["capture.entry"]
        wait("Plan did not settle after ending focus") { capture.exists && !notice.exists }
        for _ in 0..<4 {
            let bottom = capture.frame.minY
            let frame = restart.frame
            let overflow = frame.maxY - bottom
            // Let button() check hittability once scrolling has settled.
            if overflow <= 1 && onScreen(frame) { break }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
                .withOffset(CGVector(dx: 0, dy: bottom - app.frame.minY - 24))
            let distance = min(200, max(80, overflow + 16))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -distance)))
        }
        let play = button("Start \(title)")
        XCTAssertLessThanOrEqual(play.frame.maxY, capture.frame.minY + 1)
        play.tap()
        _ = button("Back to plan")
        XCTAssertEqual(open("Edit resume note").value as? String, revised)
    }
}
